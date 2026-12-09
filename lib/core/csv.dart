/// Spreadsheet export of a group's expenses and payments.
library;

import 'group.dart';
import 'money.dart';

/// One row per expense or payment, plus a column per member showing how
/// that row changed their balance (positive: they get money back).
String groupToCsv(Group g) {
  final people = g.members.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  final rows = <List<String>>[
    ['Date', 'Type', 'Description', 'Category', 'Amount (${g.currency})', 'Paid by', for (final m in people) m.name],
  ];
  String d(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).toIso8601String().substring(0, 10);
  String m(int minor) => formatPlain(minor, g.currency);
  for (final item in g.activity.reversed) {
    if (item is Expense) {
      final owed = item.owed;
      rows.add([
        d(item.date),
        'Expense',
        item.title,
        item.category,
        m(item.amount),
        item.paidBy.keys.map(g.memberName).join(' + '),
        for (final p in people) m((item.paidBy[p.id] ?? 0) - (owed[p.id] ?? 0)),
      ]);
    } else if (item is Settlement) {
      rows.add([
        d(item.date),
        'Payment',
        '${g.memberName(item.from)} paid ${g.memberName(item.to)}',
        '',
        m(item.amount),
        g.memberName(item.from),
        for (final p in people) m(p.id == item.from ? item.amount : (p.id == item.to ? -item.amount : 0)),
      ]);
    }
  }
  return '${rows.map((r) => r.map(_cell).join(',')).join('\r\n')}\r\n';
}

/// Quotes a cell, and stops spreadsheet apps from running text that starts
/// like a formula (a friend could name an expense "=HYPERLINK(...)").
String _cell(String v) {
  if (v.isNotEmpty && '=+-@\t\r'.contains(v[0]) && double.tryParse(v) == null) v = "'$v";
  return '"${v.replaceAll('"', '""')}"';
}
