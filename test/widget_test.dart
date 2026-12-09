import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:evenly/core/balances.dart';
import 'package:evenly/data/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// Two "phones" (separate data folders) edit the same group offline and sync
/// by passing the share message, like friends would through a chat app.
void main() {
  test('two devices stay in sync by exchanging messages', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final ana = AppState();
    final ben = AppState();
    await ana.load(dir: Directory('${tmp.path}/ana'));
    await ben.load(dir: Directory('${tmp.path}/ben'));

    final g = await ana.createGroup(name: 'Trip', currency: 'USD', emoji: '✈️', myName: 'Ana', others: ['Ben']);
    final anaId = ana.meIn(g)!;
    final benId = g.members.keys.firstWhere((id) => id != anaId);

    // Ben joins from Ana's message and says which member he is.
    final joined = await ben.importText(ana.shareMessage(g));
    expect(joined!.isNew, isTrue);
    final gb = ben.groups[g.id]!;
    ben.setMe(gb, benId);

    // Both add expenses while offline.
    await ana.saveExpense(g, {
      'title': 'Hotel',
      'amount': 20000,
      'paidBy': {anaId: 20000},
      'mode': 'equal',
      'split': {anaId: 1, benId: 1},
      'date': 1,
    });
    await ben.saveExpense(gb, {
      'title': 'Taxi',
      'amount': 3000,
      'paidBy': {benId: 3000},
      'mode': 'equal',
      'split': {anaId: 1, benId: 1},
      'date': 2,
    });
    expect(ana.unshared(g), greaterThan(0));

    // They swap messages in both directions.
    await ben.importText(ana.shareMessage(g));
    await ana.importText(ben.shareMessage(gb));

    expect(netBalances(ana.groups[g.id]!), netBalances(ben.groups[g.id]!));
    expect(netBalances(ana.groups[g.id]!)[anaId], 8500); // 100 - 15 = 85.00
    expect(ana.groups[g.id]!.expenses.length, 2);

    // Data survives an app restart.
    await ana.flush();
    final anaAgain = AppState();
    await anaAgain.load(dir: Directory('${tmp.path}/ana'));
    expect(netBalances(anaAgain.groups[g.id]!)[anaId], 8500);
    expect(anaAgain.meIn(anaAgain.groups[g.id]!), anaId);
  });

  test('many quick saves at once never collide or lose data', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final app = AppState();
    await app.load(dir: tmp);
    final g = await app.createGroup(name: 'Flat', currency: 'EUR', emoji: '', myName: 'Ana', others: ['Ben']);
    final me = app.meIn(g)!;
    // Fire 40 changes without waiting, like fast taps; each saves both files.
    await Future.wait([
      for (var i = 0; i < 40; i++) ...[
        app.saveExpense(g, {
          'id': 'e$i',
          'title': 'Item $i',
          'amount': 100,
          'paidBy': {me: 100},
          'mode': 'equal',
          'split': {me: 1},
          'date': i,
        }),
        Future(() => app.myName = 'Ana $i'),
      ],
    ]);
    await app.flush();
    final again = AppState();
    await again.load(dir: tmp);
    expect(again.groups[g.id]!.expenses.length, 40);
    expect(again.myName, 'Ana 39');
  });

  test('currency cannot change in a way that corrupts amounts', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final app = AppState();
    await app.load(dir: tmp);
    final g = await app.createGroup(name: 'Trip', currency: 'USD', emoji: '', myName: 'Ana', others: []);
    expect(app.allowedCurrencies(g), contains('JPY')); // no expenses yet: anything goes
    final me = app.meIn(g)!;
    await app.saveExpense(g, {
      'title': 'Hotel',
      'amount': 9000,
      'paidBy': {me: 9000},
      'mode': 'equal',
      'split': {me: 1},
      'date': 1,
    });
    expect(app.allowedCurrencies(g), isNot(contains('JPY'))); // 0 decimals
    expect(app.allowedCurrencies(g), isNot(contains('KWD'))); // 3 decimals
    expect(app.allowedCurrencies(g), contains('EUR'));
    expect(() => app.updateGroup(g, currency: 'JPY'), throwsArgumentError);
    await app.updateGroup(g, currency: 'EUR');
    expect(g.currency, 'EUR');
  });

  test('a group file with a broken entry still loads', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final app = AppState();
    await app.load(dir: tmp);
    final g = await app.createGroup(name: 'Trip', currency: 'USD', emoji: '', myName: 'Ana', others: ['Ben']);
    await app.flush();
    final f = File('${tmp.path}/groups/${g.id}.json');
    final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    (j['ops'] as List)
      ..add({'i': 'junk'})
      ..add({
        'i': 'x',
        'g': g.id,
        'd': 'evil',
        'c': 99,
        't': 0,
        'k': 'settle',
        'x': {'id': 's'},
      });
    await f.writeAsString(jsonEncode(j));
    final again = AppState();
    await again.load(dir: tmp);
    expect(again.groups[g.id]!.name, 'Trip');
    expect(again.groups[g.id]!.members.length, 2);
  });

  test('undo, authorship, previews and unshared counts', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final ana = AppState();
    final ben = AppState();
    await ana.load(dir: Directory('${tmp.path}/a'));
    await ben.load(dir: Directory('${tmp.path}/b'));
    final g = await ana.createGroup(name: 'Flat', currency: 'EUR', emoji: '', myName: 'Ana', others: ['Ben']);
    final anaId = ana.meIn(g)!;
    expect(g.members[anaId]!.name, 'Ana');
    await ana.saveExpense(g, {
      'id': 'rent',
      'title': 'Rent',
      'amount': 80000,
      'paidBy': {anaId: 80000},
      'mode': 'equal',
      'split': {for (final id in g.members.keys) id: 1},
      'date': 1,
    });
    expect(g.expenses['rent']!.author, anaId);

    // Ana has not shared yet; after sharing nothing is pending.
    expect(ana.unshared(g), greaterThan(0));
    final msg = ana.shareMessage(g);
    ana.markShared(g);
    expect(ana.unshared(g), 0);

    // Previewing doesn't import.
    expect(ben.previewImport(msg), greaterThan(0));
    expect(ben.groups, isEmpty);
    expect(ben.previewImport('nothing here'), isNull);

    // Delete, then undo.
    await ana.deleteItem(g, 'rent');
    expect(g.trash['rent']!.deletedBy, anaId);
    await ana.restoreItem(g, 'rent');
    expect(g.expenses.containsKey('rent'), isTrue);
    expect(ana.unshared(g), greaterThan(0));

    // An invalid change is refused instead of silently vanishing.
    expect(
      () => ana.saveExpense(g, {
        'title': 'Bad',
        'amount': -5,
        'paidBy': {anaId: -5},
        'mode': 'equal',
        'split': {anaId: 1},
      }),
      throwsArgumentError,
    );
  });

  test('a damaged settings file does not stop the app from opening', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final app = AppState();
    await app.load(dir: tmp);
    final g = await app.createGroup(name: 'Trip', currency: 'USD', emoji: '', myName: 'Ana', others: []);
    await app.flush();
    await File('${tmp.path}/settings.json').writeAsString('{not json');
    final again = AppState();
    await again.load(dir: tmp);
    expect(again.groups[g.id]!.name, 'Trip');
    expect(File('${tmp.path}/settings.json.broken').existsSync(), isTrue);
  });

  test('Undo after removing a group does not bring it back', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final app = AppState();
    await app.load(dir: tmp);
    final g = await app.createGroup(name: 'Trip', currency: 'USD', emoji: '', myName: 'Ana', others: []);
    final me = app.meIn(g)!;
    await app.saveExpense(g, {
      'id': 'x',
      'title': 'Taxi',
      'amount': 500,
      'paidBy': {me: 500},
      'mode': 'equal',
      'split': {me: 1},
    });
    await app.deleteItem(g, 'x');
    await app.removeGroup(g);
    await app.restoreItem(g, 'x'); // the old Undo button
    await app.flush();
    expect(app.groups, isEmpty);
    expect(File('${tmp.path}/groups/${g.id}.json').existsSync(), isFalse);
  });

  test('contact photos stay on this device and leave with the group', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final ana = AppState();
    await ana.load(dir: tmp);
    final photo = Uint8List.fromList(List.generate(500, (i) => i % 256));
    final g = await ana.createGroup(
      name: 'Trip',
      currency: 'USD',
      emoji: '',
      myName: 'Ana',
      others: ['Ben', 'Cy'],
      otherPhotos: [photo, null],
    );
    final ben = g.members.values.firstWhere((m) => m.name == 'Ben').id;
    final cy = g.members.values.firstWhere((m) => m.name == 'Cy').id;
    expect(ana.photoOf(ben), photo);
    expect(ana.photoOf(cy), isNull);

    // Never sent to friends: the share code doesn't carry it.
    final code = ana.shareMessage(g);
    final friend = AppState();
    await friend.load(dir: Directory('${tmp.path}/friend'));
    await friend.importText(code);
    expect(friend.photoOf(ben), isNull);

    // Survives a restart.
    await ana.flush();
    final again = AppState();
    await again.load(dir: tmp);
    expect(again.photoOf(ben), photo);

    // Oversized or hostile ids are refused.
    await again.setPhoto(cy, Uint8List(AppState.maxPhotoBytes + 1));
    await again.setPhoto('../evil', photo);
    expect(again.photoOf(cy), isNull);
    expect(File('${tmp.path}/evil.img').existsSync(), isFalse);

    // Removing the group deletes its photos.
    await again.removeGroup(again.groups[g.id]!);
    await again.flush();
    expect(again.photoOf(ben), isNull);
    expect(Directory('${tmp.path}/photos').listSync(), isEmpty);
  });

  test('people from other groups are suggested once, without you', () async {
    final tmp = await Directory.systemTemp.createTemp('evenly-test-');
    addTearDown(() => tmp.delete(recursive: true));
    final app = AppState();
    await app.load(dir: tmp);
    await app.createGroup(name: 'Flat', currency: 'USD', emoji: '', myName: 'Ana', others: ['Ben', 'Cy']);
    await app.createGroup(name: 'Trip', currency: 'USD', emoji: '', myName: 'Ana', others: ['ben', 'Dee']);
    final names = app.knownPeople().map((p) => p.name.toLowerCase()).toList();
    expect(names..sort(), ['ben', 'cy', 'dee']); // no duplicates, no "Ana"
    expect(app.knownPeople(except: ['Cy', 'DEE']).map((p) => p.name.toLowerCase()), ['ben']);
    await app.flush();
  });
}
