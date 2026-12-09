import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math';

import 'package:evenly/core/balances.dart';
import 'package:evenly/core/csv.dart';
import 'package:evenly/core/group.dart';
import 'package:evenly/core/money.dart';
import 'package:evenly/core/ops.dart';
import 'package:evenly/core/split.dart';
import 'package:evenly/core/sync_codec.dart';
import 'package:flutter_test/flutter_test.dart';

int _n = 0;
Op op(String device, int clock, String type, Map<String, dynamic> data) =>
    Op(id: 'op${_n++}', group: 'g', device: device, clock: clock, time: 1000 + clock, type: type, data: data);

Op expense(String device, int clock, String id, int amount, String payer, List<String> among, {String title = 'x'}) =>
    op(device, clock, OpType.expense, {
      'id': id,
      'title': title,
      'amount': amount,
      'paidBy': {payer: amount},
      'mode': 'equal',
      'split': {for (final m in among) m: 1},
      'date': clock,
    });

List<Op> baseGroup() => [
  op('A', 1, OpType.group, {'name': 'Trip', 'currency': 'USD'}),
  op('A', 2, OpType.member, {'id': 'ana', 'name': 'Ana'}),
  op('A', 3, OpType.member, {'id': 'ben', 'name': 'Ben'}),
  op('A', 4, OpType.member, {'id': 'cy', 'name': 'Cy'}),
];

void main() {
  group('allocate', () {
    test('parts always add up to the amount', () {
      final r = Random(7);
      for (var i = 0; i < 2000; i++) {
        final amount = r.nextInt(1000000);
        final w = {for (var k = 0; k < 1 + r.nextInt(8); k++) 'm$k': 1 + r.nextInt(50)};
        final parts = allocate(amount, w);
        expect(parts.values.fold<int>(0, (s, v) => s + v), amount);
      }
    });

    test('equal split gives the extra cent deterministically', () {
      expect(owedShares(100, SplitMode.equal, {'c': 1, 'a': 1, 'b': 1}), {'a': 34, 'b': 33, 'c': 33});
    });

    test('percent split', () {
      expect(owedShares(1000, SplitMode.percent, {'a': 2500, 'b': 7500}), {'a': 250, 'b': 750});
      expect(validateSplit(1000, SplitMode.percent, {'a': 2500, 'b': 7000}), isNotNull);
    });
  });

  group('balances', () {
    test('net balances and simplified payments', () {
      final g = Group('g')..merge(baseGroup());
      g.merge([
        expense('A', 5, 'e1', 9000, 'ana', ['ana', 'ben', 'cy']), // each 30.00
        expense('A', 6, 'e2', 3000, 'ben', ['ben', 'cy']), // each 15.00
      ]);
      final net = netBalances(g);
      expect(net, {'ana': 6000, 'ben': -1500, 'cy': -4500});
      expect(net.values.reduce((a, b) => a + b), 0);
      expect(simplifyDebts(net), [const Transfer('cy', 'ana', 4500), const Transfer('ben', 'ana', 1500)]);
    });

    test('a settlement pays a debt back', () {
      final g = Group('g')..merge(baseGroup());
      g.merge([
        expense('A', 5, 'e1', 2000, 'ana', ['ana', 'ben']),
        op('B', 6, OpType.settle, {'id': 's1', 'from': 'ben', 'to': 'ana', 'amount': 1000, 'date': 6}),
      ]);
      expect(netBalances(g).values.every((v) => v == 0), isTrue);
    });
  });

  group('sync without a server', () {
    test('devices converge whatever order ops arrive in', () {
      final shared = baseGroup();
      // Offline, both phones edit the same expense and add their own.
      final fromA = [
        expense('A', 5, 'e1', 3000, 'ana', ['ana', 'ben', 'cy'], title: 'Dinner'),
        expense('A', 7, 'e1', 3300, 'ana', ['ana', 'ben', 'cy'], title: 'Dinner + tip'),
      ];
      final fromB = [
        expense('B', 6, 'e2', 1200, 'ben', ['ben', 'cy'], title: 'Taxi'),
        op('B', 7, OpType.member, {'id': 'cy', 'name': 'Cyrus'}),
        op('B', 8, OpType.delete, {'id': 'e2'}),
      ];
      final all = [...shared, ...fromA, ...fromB];
      final r = Random(1);
      String fingerprint(Group g) => [
        g.name,
        for (final m in g.members.values) '${m.id}=${m.name}',
        for (final e in g.expenses.values) '${e.id}:${e.title}:${e.amount}',
        'trash:${(g.trash.keys.toList()..sort()).join(',')}',
        'ops:${(g.ops.keys.toList()..sort()).join(',')}',
        netBalances(g).toString(),
      ].join('|');

      final reference = fingerprint(Group('g')..merge(all));
      for (var i = 0; i < 200; i++) {
        final shuffled = [...all]..shuffle(r);
        final g = Group('g');
        // Ops arrive in random batches, some twice.
        var k = 0;
        while (k < shuffled.length) {
          final n = 1 + r.nextInt(3);
          g.merge(shuffled.sublist(k, min(k + n, shuffled.length)));
          g.merge(shuffled.sublist(0, k)); // duplicates are ignored
          k += n;
        }
        expect(fingerprint(g), reference);
      }
      final g = Group('g')..merge(all);
      expect(g.expenses['e1']!.title, 'Dinner + tip'); // later edit wins
      expect(g.expenses.containsKey('e2'), isFalse); // the newer delete wins
      expect(g.trash.containsKey('e2'), isTrue); // ...but it can be restored
      expect(g.members['cy']!.name, 'Cyrus');
    });

    test('share code round-trips through text', () {
      final ops = [
        ...baseGroup(),
        expense('A', 5, 'e1', 999, 'ana', ['ana', 'ben'], title: 'Café ☕'),
      ];
      final code = encodeBundle(SyncBundle('g', 'Trip', ops));
      final message = 'Evenly update for Trip:\n$code\nOpen Evenly and tap Import.';
      final back = decodeBundle(message)!;
      expect(back.groupId, 'g');
      expect(back.ops.length, ops.length);
      expect((Group('g')..merge(back.ops)).expenses['e1']!.title, 'Café ☕');
      expect(decodeBundle('hello'), isNull);
      expect(decodeBundle('${syncPrefix}broken!!'), isNull);
    });
  });

  group('money', () {
    test('parse and format', () {
      expect(parseMoney('12.5', 'USD'), 1250);
      expect(parseMoney('12,50', 'EUR'), 1250);
      expect(parseMoney('1,234.56', 'USD'), 123456);
      expect(parseMoney('1.234,56', 'EUR'), 123456);
      expect(parseMoney('1,000', 'USD'), 100000);
      expect(parseMoney('500', 'JPY'), 500);
      expect(parseMoney('abc', 'USD'), isNull);
      expect(parseMoney('1.234', 'USD'), 123400); // 3 digits after one separator = thousands
      expect(parseMoney('1.2.3', 'USD'), 12300); // repeated separators = thousands groups
      expect(parseMoney('12.345', 'KWD'), 12345); // 3-decimal currency
      expect(formatPlain(123456, 'USD'), '1234.56');
      expect(formatMoney(-1250, 'USD'), '-\$12.50');
    });
  });

  group('bad data never breaks a group', () {
    test('malformed ops are dropped, good ones still apply', () {
      final g = Group('g')..merge(baseGroup());
      final bad = [
        op('X', 5, OpType.expense, {
          'id': 'e1',
          'amount': 'lots',
          'paidBy': {'ana': 1},
          'split': {'ana': 1},
        }),
        op('X', 6, OpType.expense, {'title': 'no id', 'amount': 100}),
        op('X', 7, OpType.expense, {
          'id': 'e2', 'amount': 100, 'paidBy': {'ana': 50}, 'mode': 'equal', 'split': {'ana': 1}, // payers != amount
        }),
        op('X', 8, OpType.expense, {
          'id': 'e3',
          'amount': 100,
          'paidBy': {'ana': 100},
          'mode': 'exact',
          'split': {'ana': 300, 'ben': -200},
        }),
        op('X', 9, OpType.expense, {
          'id': 'e4',
          'amount': 9000000000000000000,
          'paidBy': {'ana': 9000000000000000000},
          'mode': 'equal',
          'split': {'ana': 1},
        }),
        op('X', 10, OpType.settle, {'id': 's1', 'from': 'ana', 'to': 'ana', 'amount': 5}),
        op('X', 11, OpType.settle, {'id': 's2', 'from': 'ana', 'to': 'ben', 'amount': -5}),
        op('X', 12, OpType.delete, {'id': 42}),
        op('X', 13, OpType.member, {'name': 'no id'}),
        op('X', 14, OpType.group, {'currency': 'not a currency'}),
      ];
      expect(g.merge(bad), 0);
      expect(
        g.merge([
          expense('A', 20, 'ok', 3000, 'ana', ['ana', 'ben', 'cy']),
        ]),
        1,
      );
      expect(netBalances(g)['ana'], 2000);
      expect(g.currency, 'USD');
    });

    test('a bad op already stored is skipped on replay', () {
      final g = Group('g')..merge(baseGroup());
      g.ops['evil'] = op('X', 5, OpType.settle, {'id': 's', 'from': 'ana'}); // bypasses merge
      expect(
        g.merge([
          expense('A', 6, 'ok', 300, 'ana', ['ana', 'ben', 'cy']),
        ]),
        1,
      );
      expect(g.expenses.length, 1);
      expect(g.settlements, isEmpty);
    });

    test('unknown op types from newer versions are kept but ignored', () {
      final g = Group('g')..merge(baseGroup());
      expect(
        g.merge([
          op('A', 9, 'receipt', {'id': 'r'}),
        ]),
        1,
      );
      expect(g.expenses, isEmpty);
    });

    test('a zip bomb is refused without inflating it', () {
      final huge = gzip.encode(utf8.encode('{"v":1,"g":"g","o":[],"pad":"${'a' * (64 * 1024 * 1024)}"}'));
      final code = syncPrefix + base64Url.encode(huge).replaceAll('=', '');
      expect(code.length, lessThan(1024 * 1024)); // small to send...
      expect(decodeBundle(code), isNull); // ...but refused when opened
    });

    test('one malformed op in a share code does not reject the rest', () {
      final good = baseGroup();
      final json = jsonEncode({
        'v': 1,
        'g': 'g',
        'n': 'Trip',
        'o': [
          for (final o in good) o.toJson(),
          {'i': 'broken'},
        ],
      });
      final code = syncPrefix + base64Url.encode(gzip.encode(utf8.encode(json))).replaceAll('=', '');
      expect(decodeBundle(code)!.ops.length, good.length);
    });
  });

  group('history, undo and size', () {
    test('restoring is just saving again; everyone converges', () {
      final ops = [
        ...baseGroup(),
        expense('A', 5, 'e1', 900, 'ana', ['ana', 'ben', 'cy']),
        op('B', 6, OpType.delete, {'id': 'e1', '_by': 'ben'}),
        expense('A', 7, 'e1', 900, 'ana', ['ana', 'ben', 'cy']), // Ana restores it
      ];
      final ref = Group('g')..merge(ops);
      expect(ref.expenses.containsKey('e1'), isTrue);
      expect(ref.trash, isEmpty);
      final r = Random(7);
      for (var i = 0; i < 100; i++) {
        final g = Group('g');
        for (final o in [...ops]..shuffle(r)) {
          g.merge([o]);
        }
        expect(g.expenses.keys, ref.expenses.keys);
        expect(g.ops.keys.toSet(), ref.ops.keys.toSet());
      }
      final deleted = Group('g')..merge(ops.sublist(0, ops.length - 1));
      expect(deleted.trash['e1']!.deletedBy, 'ben');
    });

    test('old versions are forgotten, so share codes stay small', () {
      final g = Group('g')..merge(baseGroup());
      for (var i = 0; i < 500; i++) {
        g.merge([
          expense('A', 10 + i, 'e1', 100 + i, 'ana', ['ana', 'ben']),
        ]);
        g.merge([
          op('A', 1000 + i, OpType.group, {'name': 'Trip $i'}),
        ]);
      }
      // first group op (still sets the currency), 3 members, newest rename, newest expense
      expect(g.ops.length, baseGroup().length + 2);
      expect(g.expenses['e1']!.amount, 599);
      expect(g.name, 'Trip 499');
      // An outdated op arriving again changes nothing and isn't counted.
      expect(
        g.merge([
          expense('Z', 11, 'e1', 1, 'ana', ['ana']),
        ]),
        0,
      );
      expect(g.expenses['e1']!.amount, 599);
      expect(encodeBundle(SyncBundle('g', 'Trip', g.ops.values.toList())).length, lessThan(800));
    });

    test('a thousand-expense group still fits in one chat message', () {
      final r = Random(3);
      final ops = [
        ...baseGroup(),
        for (var i = 0; i < 1000; i++)
          expense('A', 10 + i, 'e$i', 100 + r.nextInt(100000), ['ana', 'ben', 'cy'][i % 3], [
            'ana',
            'ben',
            'cy',
          ], title: 'Expense number $i'),
      ];
      final code = encodeBundle(SyncBundle('g', 'Trip', ops));
      expect(code.length, lessThan(60000));
    });

    test('several people can pay for one expense', () {
      final g = Group('g')..merge(baseGroup());
      g.merge([
        op('A', 5, OpType.expense, {
          'id': 'e',
          'title': 'Hotel',
          'amount': 30000,
          'paidBy': {'ana': 20000, 'ben': 10000},
          'mode': 'equal',
          'split': {'ana': 1, 'ben': 1, 'cy': 1},
        }),
      ]);
      expect(netBalances(g), {'ana': 10000, 'ben': 0, 'cy': -10000});
    });

    test('CSV export is safe to open in a spreadsheet', () {
      final g = Group('g')..merge(baseGroup());
      g.merge([
        op('A', 5, OpType.expense, {
          'id': 'e',
          'title': '=HYPERLINK("http://evil")',
          'amount': 1000,
          'paidBy': {'ana': 1000},
          'mode': 'equal',
          'split': {'ana': 1, 'ben': 1},
        }),
        op('A', 6, OpType.settle, {'id': 's', 'from': 'ben', 'to': 'ana', 'amount': 500, 'date': 9}),
      ]);
      final csv = groupToCsv(g);
      expect(csv, contains('"\'=HYPERLINK(""http://evil"")"'));
      expect(csv, contains('"-5.00"')); // negative numbers stay numbers
      expect(csv.trim().split('\r\n').length, 3);
    });
  });

  group('amount maths', () {
    test('adds, subtracts, multiplies and divides', () {
      expect(parseAmount('45+12.5+8', 'USD'), 6550);
      expect(parseAmount('120/4', 'USD'), 3000);
      expect(parseAmount('3*15', 'USD'), 4500);
      expect(parseAmount('3 × 15', 'USD'), 4500);
      expect(parseAmount('100-20*2', 'USD'), 6000); // * before -
      expect(parseAmount('10/3', 'USD'), 333); // rounded to the cent
      expect(parseAmount('12,50+1,50', 'EUR'), 1400);
      expect(parseAmount('1000+500', 'JPY'), 1500);
      expect(parseAmount('12.5', 'USD'), 1250); // plain numbers still work
    });

    test('rejects nonsense and non-positive results', () {
      for (final bad in ['', '5+', '+5', '5++5', '5/0', '5-10', 'abc', '5+x', '(5)', '-5']) {
        expect(parseAmount(bad, 'USD'), isNull, reason: bad);
      }
      expect(parseAmount('9' * 200, 'USD'), isNull);
    });
  });
}
