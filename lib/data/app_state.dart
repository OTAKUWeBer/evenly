import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../core/group.dart';
import '../core/money.dart';
import '../core/ops.dart';
import '../core/sync_codec.dart';

const _uuid = Uuid();

/// Result of importing a share code.
class ImportResult {
  ImportResult(this.group, this.added, this.isNew);
  final Group group;
  final int added; // how many changes were new to this device
  final bool isNew; // group did not exist here before
}

/// Everything the UI needs. All data lives in plain JSON files on the device.
class AppState extends ChangeNotifier {
  late Directory _dir;
  late String deviceId;
  Map<String, dynamic> _settings = {};
  final Map<String, Group> groups = {};

  /// Contact photos, by member id. They stay on this device only: they are
  /// never put in share codes, so nobody else's phone receives them.
  final Map<String, Uint8List> _photos = {};
  static const maxPhotoBytes = 1024 * 1024;

  Future<void> load({Directory? dir}) async {
    _dir = dir ?? Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}evenly');
    await Directory('${_dir.path}/groups').create(recursive: true);
    final s = File('${_dir.path}/settings.json');
    if (await s.exists()) {
      try {
        _settings = Map<String, dynamic>.from(jsonDecode(await s.readAsString()) as Map);
      } catch (e) {
        // Damaged settings must never stop the app from opening. Keep a copy
        // and start fresh: groups live in their own files and are safe.
        debugPrint('Settings unreadable, starting fresh: $e');
        await s.copy('${s.path}.broken');
        _settings = {};
      }
    }
    if (_settings['device'] is! String) _settings.remove('device');
    if (_settings['me'] is! Map) _settings.remove('me');
    if (_settings['shared'] is! Map) _settings.remove('shared');
    if (_settings['name'] is! String) _settings.remove('name');
    deviceId = (_settings['device'] as String?) ?? _uuid.v4().substring(0, 8);
    _settings['device'] = deviceId;
    await _saveSettings();
    await for (final f in Directory('${_dir.path}/groups').list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final ops = <Op>[];
        for (final o in j['ops'] as List) {
          try {
            ops.add(Op.fromJson(Map<String, dynamic>.from(o as Map)));
          } catch (_) {
            // skip one unreadable op instead of losing the whole group
          }
        }
        final g = Group(j['id'] as String)..merge(ops);
        groups[g.id] = g;
      } catch (e) {
        debugPrint('Skipping unreadable group file ${f.path}: $e');
      }
    }
    await _loadPhotos();
    notifyListeners();
  }

  List<Group> get sortedGroups => groups.values.toList()..sort((a, b) => b.lastChange.compareTo(a.lastChange));

  // ---------------------------------------------------------------- settings

  String get myName => (_settings['name'] as String?) ?? '';
  set myName(String v) {
    _settings['name'] = v;
    _saveSettings();
  }

  /// Which member of the group is the person using this device (local only).
  String? meIn(Group g) => (_settings['me'] as Map?)?[g.id] as String?;
  void setMe(Group g, String memberId) {
    (_settings['me'] ??= <String, dynamic>{}) as Map;
    (_settings['me'] as Map)[g.id] = memberId;
    _saveSettings();
    notifyListeners();
  }

  /// Changes made since this device last shared the group.
  int unshared(Group g) {
    final since = ((_settings['shared'] as Map?)?[g.id] as num?)?.toInt() ?? 0;
    return g.ops.values.where((o) => o.clock > since).length;
  }

  // ---------------------------------------------------------------- photos

  Directory get _photoDir => Directory('${_dir.path}/photos');
  static final _safeId = RegExp(r'^[A-Za-z0-9-]{1,64}$');

  Future<void> _loadPhotos() async {
    if (!await _photoDir.exists()) return;
    await for (final f in _photoDir.list()) {
      if (f is! File || !f.path.endsWith('.img')) continue;
      final id = f.uri.pathSegments.last.replaceAll('.img', '');
      if (!_safeId.hasMatch(id) || await f.length() > maxPhotoBytes) continue;
      try {
        _photos[id] = await f.readAsBytes();
      } catch (_) {}
    }
  }

  Uint8List? photoOf(String memberId) => _photos[memberId];

  /// Sets or (with null) removes a member's photo on this device.
  Future<void> setPhoto(String memberId, Uint8List? bytes) async {
    if (!_safeId.hasMatch(memberId)) return;
    if (bytes != null && (bytes.isEmpty || bytes.length > maxPhotoBytes)) return;
    final f = File('${_photoDir.path}/$memberId.img');
    if (bytes == null) {
      _photos.remove(memberId);
      notifyListeners();
      await _queue(f.path, () async {
        if (await f.exists()) await f.delete();
      });
      return;
    }
    _photos[memberId] = bytes;
    notifyListeners();
    await _photoDir.create(recursive: true);
    await _queue(f.path, () async {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(f.path);
    });
  }

  /// People from your other groups, newest groups first, for one-tap adding.
  /// Skips you, removed people, and names already in [except].
  List<({String id, String name})> knownPeople({Iterable<String> except = const []}) {
    final seen = {for (final n in except) n.trim().toLowerCase(), myName.trim().toLowerCase()};
    final out = <({String id, String name})>[];
    for (final g in sortedGroups) {
      final me = meIn(g);
      for (final m in g.activeMembers) {
        if (m.id == me || !seen.add(m.name.trim().toLowerCase())) continue;
        out.add((id: m.id, name: m.name));
        if (out.length == 20) return out;
      }
    }
    return out;
  }

  Future<void> _saveSettings() => _writeAtomic(File('${_dir.path}/settings.json'), jsonEncode(_settings));

  // ---------------------------------------------------------------- changes

  Op _op(Group g, String type, Map<String, dynamic> data) => Op(
    id: _uuid.v4(),
    group: g.id,
    device: deviceId,
    clock: g.clock + 1,
    time: DateTime.now().millisecondsSinceEpoch,
    type: type,
    data: data,
  );

  Future<void> _apply(Group g, List<Map<String, dynamic>> changes) async {
    // A screen left open (or an Undo button) must not bring back a group
    // that was removed from this device.
    if (g.ops.isNotEmpty && !groups.containsKey(g.id)) return;
    for (final c in changes) {
      final type = c.remove('_type') as String;
      final me = meIn(g);
      if (me != null) c['_by'] = me; // so everyone can see who changed what
      if (g.merge([_op(g, type, c)]) == 0 && type != OpType.member && type != OpType.group) {
        throw ArgumentError('This change is not valid and was not saved');
      }
    }
    groups[g.id] = g;
    await _saveGroup(g);
    notifyListeners();
  }

  Future<Group> createGroup({
    required String name,
    required String currency,
    required String emoji,
    required String myName,
    required List<String> others,
    List<Uint8List?> otherPhotos = const [],
  }) async {
    final g = Group(_uuid.v4());
    final meId = _uuid.v4().substring(0, 8);
    final ids = [for (final _ in others) _uuid.v4().substring(0, 8)];
    this.myName = myName;
    setMe(g, meId);
    await _apply(g, [
      {'_type': OpType.group, 'name': name, 'currency': currency, 'emoji': emoji},
      {'_type': OpType.member, 'id': meId, 'name': myName},
      for (var i = 0; i < others.length; i++) {'_type': OpType.member, 'id': ids[i], 'name': others[i]},
    ]);
    for (var i = 0; i < others.length && i < otherPhotos.length; i++) {
      if (otherPhotos[i] != null) await setPhoto(ids[i], otherPhotos[i]);
    }
    return g;
  }

  /// Currencies the group can switch to without changing what amounts mean.
  /// Amounts are stored in minor units, so once there are expenses only a
  /// currency with the same number of decimals keeps them correct.
  List<String> allowedCurrencies(Group g) {
    if (g.expenses.isEmpty && g.settlements.isEmpty) return currencies;
    return [
      for (final c in currencies)
        if (minorDigits(c) == minorDigits(g.currency)) c,
    ];
  }

  Future<void> updateGroup(Group g, {String? name, String? currency, String? emoji}) {
    if (currency != null && !allowedCurrencies(g).contains(currency)) {
      throw ArgumentError('Changing to $currency would change the value of existing amounts');
    }
    return _updateGroup(g, name: name, currency: currency, emoji: emoji);
  }

  Future<void> _updateGroup(Group g, {String? name, String? currency, String? emoji}) => _apply(g, [
    {'_type': OpType.group, 'name': ?name, 'currency': ?currency, 'emoji': ?emoji},
  ]);

  Future<String> addMember(Group g, String name, {Uint8List? photo}) async {
    final id = _uuid.v4().substring(0, 8);
    await _apply(g, [
      {'_type': OpType.member, 'id': id, 'name': name},
    ]);
    if (photo != null) await setPhoto(id, photo);
    return id;
  }

  Future<void> updateMember(Group g, String id, {String? name, bool? archived}) => _apply(g, [
    {'_type': OpType.member, 'id': id, 'name': ?name, 'archived': ?archived},
  ]);

  /// Creates or replaces an expense. Pass the data from Expense.toData().
  Future<void> saveExpense(Group g, Map<String, dynamic> data) => _apply(g, [
    {'_type': OpType.expense, ...data, 'id': data['id'] ?? _uuid.v4()},
  ]);

  Future<void> settle(Group g, String from, String to, int amount) => _apply(g, [
    {
      '_type': OpType.settle,
      'id': _uuid.v4(),
      'from': from,
      'to': to,
      'amount': amount,
      'date': DateTime.now().millisecondsSinceEpoch,
    },
  ]);

  Future<void> deleteItem(Group g, String id) => _apply(g, [
    {'_type': OpType.delete, 'id': id},
  ]);

  /// Brings back something from the group's trash (on every device, once shared).
  Future<void> restoreItem(Group g, String id) {
    final t = g.trash[id];
    if (t == null) return Future.value();
    final item = t.item;
    return _apply(g, [
      if (item is Expense) {'_type': OpType.expense, ...item.toData()},
      if (item is Settlement) {'_type': OpType.settle, ...item.toData()},
    ]);
  }

  /// Removes the group from this device only (friends keep their copy).
  Future<void> removeGroup(Group g) async {
    groups.remove(g.id);
    final f = File('${_dir.path}/groups/${g.id}.json');
    for (final id in g.members.keys) {
      if (_photos.containsKey(id)) await setPhoto(id, null); // photos leave with the group
    }
    notifyListeners();
    // Queued behind any save still running, so the file can't come back.
    await _queue(f.path, () async {
      if (await f.exists()) await f.delete();
    });
  }

  // ---------------------------------------------------------------- sync

  String shareCode(Group g) => encodeBundle(SyncBundle(g.id, g.name, g.ops.values.toList()));

  /// Call once the user actually sent, copied or saved the share message.
  void markShared(Group g) {
    (_settings['shared'] ??= <String, dynamic>{}) as Map;
    (_settings['shared'] as Map)[g.id] = g.clock;
    _saveSettings();
    notifyListeners();
  }

  String shareMessage(Group g) {
    final code = shareCode(g);
    return '${g.emoji.isEmpty ? '' : '${g.emoji} '}${g.name} on Evenly: copy this whole message, '
        'then open Evenly and tap Import.\n\n$code';
  }

  /// How many real changes importing [text] would bring, without importing.
  /// Null when there is no valid code in it.
  int? previewImport(String text) {
    final b = decodeBundle(text);
    if (b == null) return null;
    final have = groups[b.groupId];
    final copy = Group(b.groupId);
    if (have != null) copy.merge(have.ops.values);
    final n = copy.merge(b.ops);
    return have == null && copy.ops.isEmpty ? null : n;
  }

  /// Merges a share code found anywhere in [text]. Null if there is no code.
  Future<ImportResult?> importText(String text) async {
    final b = decodeBundle(text);
    if (b == null) return null;
    final isNew = !groups.containsKey(b.groupId);
    final g = groups[b.groupId] ?? Group(b.groupId);
    final added = g.merge(b.ops);
    if (isNew && g.ops.isEmpty) return null; // nothing usable in it
    groups[g.id] = g;
    if (added > 0 || isNew) await _saveGroup(g);
    notifyListeners();
    return ImportResult(g, added, isNew);
  }

  // ---------------------------------------------------------------- files

  Future<void> _saveGroup(Group g) => _writeAtomic(
    File('${_dir.path}/groups/${g.id}.json'),
    jsonEncode({
      'id': g.id,
      'ops': [for (final o in g.ops.values) o.toJson()],
    }),
  );

  /// Write to a temp file then rename, so a crash never leaves half a file.
  /// Writes to the same file run one after another, never at the same time.
  Future<void> _writeAtomic(File f, String content) => _queue(f.path, () async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(f.path);
  });

  final Map<String, Future<void>> _pending = {};

  Future<void> _queue(String path, Future<void> Function() job) {
    final next = (_pending[path] ?? Future<void>.value()).catchError((_) {}).then((_) => job());
    _pending[path] = next;
    return next;
  }

  /// Waits for every queued file write (used by tests).
  Future<void> flush() => Future.wait(_pending.values.map((f) => f.catchError((_) {})));
}
