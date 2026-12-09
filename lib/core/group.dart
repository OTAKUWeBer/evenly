/// A group's current state, computed by replaying its ops in order.
library;

import 'ops.dart';
import 'split.dart';

/// Largest amount accepted (10 billion in major units). Keeps every
/// calculation far away from integer overflow.
const maxAmount = 1000000000000;
const maxWeight = 1000000;
const maxPeople = 300;

/// Longest text accepted per field, so a bad share code can't flood the UI.
const maxTitle = 200;
const maxName = 60;
const maxNote = 2000;

class Member {
  Member(this.id, this.name, {this.archived = false});
  final String id;
  String name;
  bool archived;
}

class Expense {
  Expense({
    required this.id,
    required this.title,
    required this.amount,
    required this.paidBy,
    required this.mode,
    required this.split,
    required this.date,
    this.category = '',
    this.note = '',
    required this.updatedAt,
    this.author = '',
  });

  final String id;
  final String title;
  final int amount; // minor units
  final Map<String, int> paidBy; // member -> minor units paid
  final SplitMode mode;
  final Map<String, int> split; // see owedShares
  final int date; // ms since epoch
  final String category;
  final String note;
  final int updatedAt; // when it was last changed
  final String author; // member who last changed it ('' if unknown)

  Map<String, int> get owed => owedShares(amount, mode, split);

  Map<String, dynamic> toData() => {
    'id': id,
    'title': title,
    'amount': amount,
    'paidBy': paidBy,
    'mode': mode.name,
    'split': split,
    'date': date,
    if (category.isNotEmpty) 'category': category,
    if (note.isNotEmpty) 'note': note,
  };

  /// Throws [FormatException] if this expense could not have come from a
  /// working app: bad numbers would otherwise break every balance.
  void check() {
    _id(id);
    _text(title, maxTitle);
    _text(note, maxNote);
    _text(category, maxName);
    if (amount <= 0 || amount > maxAmount) throw const FormatException('bad amount');
    if (paidBy.isEmpty || paidBy.length > maxPeople || split.length > maxPeople) {
      throw const FormatException('bad people');
    }
    paidBy.keys.forEach(_id);
    split.keys.forEach(_id);
    if (paidBy.values.any((v) => v < 0) || paidBy.values.fold<int>(0, (s, v) => s + v) != amount) {
      throw const FormatException('payers must add up to the amount');
    }
    if (split.values.any((v) => v < 0 || v > maxAmount)) throw const FormatException('bad split value');
    if (mode == SplitMode.shares && split.values.any((v) => v > maxWeight)) {
      throw const FormatException('share weight too large');
    }
    final err = validateSplit(amount, mode, split);
    if (err != null) throw FormatException(err);
  }

  static Expense fromOp(Op op) {
    final d = op.data;
    Map<String, int> ints(Object? m) => {
      for (final e in (m as Map? ?? {}).entries) e.key as String: (e.value as num).toInt(),
    };
    return Expense(
      id: d['id'] as String,
      title: (d['title'] as String?) ?? '',
      amount: (d['amount'] as num).toInt(),
      paidBy: ints(d['paidBy']),
      mode: SplitMode.values.firstWhere((m) => m.name == d['mode'], orElse: () => SplitMode.equal),
      split: ints(d['split']),
      date: (d['date'] as num?)?.toInt() ?? op.time,
      category: (d['category'] as String?) ?? '',
      note: (d['note'] as String?) ?? '',
      updatedAt: op.time,
      author: (d['_by'] as String?) ?? '',
    );
  }
}

class Settlement {
  Settlement(this.id, this.from, this.to, this.amount, this.date, {this.author = ''});
  final String id;
  final String from; // member who paid back
  final String to; // member who received
  final int amount;
  final int date;
  final String author;

  Map<String, dynamic> toData() => {'id': id, 'from': from, 'to': to, 'amount': amount, 'date': date};

  static Settlement fromOp(Op op) {
    final d = op.data;
    final s = Settlement(
      d['id'] as String,
      d['from'] as String,
      d['to'] as String,
      (d['amount'] as num).toInt(),
      (d['date'] as num?)?.toInt() ?? op.time,
      author: (d['_by'] as String?) ?? '',
    );
    _id(s.id);
    _id(s.from);
    _id(s.to);
    if (s.from == s.to) throw const FormatException('cannot pay yourself');
    if (s.amount <= 0 || s.amount > maxAmount) throw const FormatException('bad amount');
    return s;
  }
}

/// Something that was deleted and can still be restored.
class Trashed {
  Trashed(this.item, this.deletedAt, this.deletedBy);
  final Object item; // Expense or Settlement
  final int deletedAt;
  final String deletedBy; // member id ('' if unknown)
}

void _id(String s) {
  if (s.isEmpty || s.length > 64) throw const FormatException('bad id');
}

void _text(String s, int max) {
  if (s.length > max) throw const FormatException('text too long');
}

/// Checks an op's data. Returns its parsed form, or throws [FormatException]
/// (or a cast error) when it is malformed. Ops of unknown future types are
/// accepted and ignored, so newer app versions can still sync with this one.
Object? parseOp(Op op) {
  final d = op.data;
  final by = d['_by'];
  if (by != null) _id(by as String);
  switch (op.type) {
    case OpType.group:
      final c = d['currency'];
      if (c != null && !(c is String && RegExp(r'^[A-Z]{3}$').hasMatch(c))) {
        throw const FormatException('bad currency');
      }
      if (d['name'] != null) _text(d['name'] as String, maxTitle);
      if (d['emoji'] != null) _text(d['emoji'] as String, 16);
      return d;
    case OpType.member:
      _id(d['id'] as String);
      if (d['name'] != null) _text(d['name'] as String, maxName);
      if (d['archived'] != null) d['archived'] as bool;
      return d;
    case OpType.expense:
      return Expense.fromOp(op)..check();
    case OpType.settle:
      return Settlement.fromOp(op);
    case OpType.delete:
      final id = d['id'] as String;
      _id(id);
      return id;
  }
  return null;
}

bool isValidOp(Op op) {
  try {
    parseOp(op);
    return true;
  } catch (_) {
    return false;
  }
}

class Group {
  Group(this.id);

  final String id;
  String name = 'Untitled group';
  String currency = 'USD';
  String emoji = '';
  final Map<String, Member> members = {};
  final Map<String, Expense> expenses = {};
  final Map<String, Settlement> settlements = {};
  final Map<String, Trashed> trash = {}; // deleted items that can be restored
  final Map<String, Op> ops = {}; // all ops that still matter, by id
  int clock = 0; // highest Lamport clock seen
  int lastChange = 0;

  /// Adds ops (from this device or a sync). Returns how many changed
  /// anything. Malformed ops are dropped, so one bad change can never break
  /// a group, and outdated ops are forgotten, so the history stays small.
  int merge(Iterable<Op> incoming) {
    final fresh = <String>[];
    for (final op in incoming) {
      if (op.group != id || ops.containsKey(op.id) || op.clock < 0 || !isValidOp(op)) continue;
      ops[op.id] = op;
      fresh.add(op.id);
    }
    if (fresh.isEmpty) return 0;
    _rebuild();
    return fresh.where(ops.containsKey).length;
  }

  /// Replays every op in order. Every field is "last write wins", so only
  /// the newest op per field decides the result: older ones are dropped
  /// from [ops]. Doing that can never change the outcome on any device.
  void _rebuild() {
    members.clear();
    expenses.clear();
    settlements.clear();
    trash.clear();
    name = 'Untitled group';
    currency = 'USD';
    emoji = '';
    final keep = <String, Op>{}; // field key -> newest op that set it
    final unknown = <Op>[];
    final data = <String, (Op, Object)>{}; // item id -> newest version
    final dels = <String, Op>{}; // item id -> newest delete
    final sorted = ops.values.toList()..sort();
    for (final op in sorted) {
      clock = op.clock > clock ? op.clock : clock;
      lastChange = op.time > lastChange ? op.time : lastChange;
      final Object? p;
      try {
        p = parseOp(op);
      } catch (_) {
        continue; // never let one bad op break the whole group
      }
      final d = op.data;
      switch (op.type) {
        case OpType.group:
          for (final f in const ['name', 'currency', 'emoji']) {
            if (d[f] is String) keep['g.$f'] = op;
          }
          if (d['name'] is String) name = d['name'] as String;
          if (d['currency'] is String) currency = d['currency'] as String;
          if (d['emoji'] is String) emoji = d['emoji'] as String;
        case OpType.member:
          final id = d['id'] as String;
          final m = members.putIfAbsent(id, () => Member(id, (d['name'] as String?) ?? '?'));
          keep['m.$id'] = op; // newest op for this member keeps them existing
          if (d['name'] is String) {
            m.name = d['name'] as String;
            keep['m.$id.name'] = op;
          }
          if (d['archived'] is bool) {
            m.archived = d['archived'] as bool;
            keep['m.$id.archived'] = op;
          }
        case OpType.expense:
          data[(p as Expense).id] = (op, p);
        case OpType.settle:
          data[(p as Settlement).id] = (op, p);
        case OpType.delete:
          dels[p as String] = op;
        default:
          unknown.add(op);
      }
    }
    // An item exists unless its newest change is a delete. Restoring is just
    // saving it again, which is newer than the delete.
    for (final MapEntry(key: id, value: (op, item)) in data.entries) {
      keep['i.$id'] = op;
      final del = dels[id];
      if (del != null && del.compareTo(op) > 0) {
        keep['d.$id'] = del;
        trash[id] = Trashed(item, del.time, (del.data['_by'] as String?) ?? '');
      } else if (item is Expense) {
        expenses[id] = item;
      } else if (item is Settlement) {
        settlements[id] = item;
      }
    }
    // A delete for something we never saw: keep it so it applies if the item arrives later.
    for (final MapEntry(key: id, value: del) in dels.entries) {
      if (!data.containsKey(id)) keep['d.$id'] = del;
    }
    final live = {for (final o in keep.values) o.id, for (final o in unknown) o.id};
    ops.removeWhere((k, _) => !live.contains(k));
  }

  List<Member> get activeMembers =>
      members.values.where((m) => !m.archived).toList()..sort((a, b) => a.name.compareTo(b.name));

  String memberName(String id) => members[id]?.name ?? 'Someone';

  /// Newest first: expenses and settlements together.
  List<Object> get activity {
    final items = <Object>[...expenses.values, ...settlements.values];
    int dateOf(Object o) => o is Expense ? o.date : (o as Settlement).date;
    items.sort((a, b) => dateOf(b).compareTo(dateOf(a)));
    return items;
  }

  int get totalSpent => expenses.values.fold(0, (s, e) => s + e.amount);
}
