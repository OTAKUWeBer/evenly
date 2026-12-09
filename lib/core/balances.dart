import 'group.dart';

/// Net balance per member in minor units: positive = is owed money,
/// negative = owes money. Always sums to zero.
Map<String, int> netBalances(Group g) {
  final net = <String, int>{for (final id in g.members.keys) id: 0};
  void add(String id, int v) => net[id] = (net[id] ?? 0) + v;
  for (final e in g.expenses.values) {
    e.paidBy.forEach((id, v) => add(id, v));
    e.owed.forEach((id, v) => add(id, -v));
  }
  for (final s in g.settlements.values) {
    add(s.from, s.amount); // paying back reduces what you owe
    add(s.to, -s.amount);
  }
  return net;
}

class Transfer {
  const Transfer(this.from, this.to, this.amount);
  final String from;
  final String to;
  final int amount;

  @override
  bool operator ==(Object other) => other is Transfer && other.from == from && other.to == to && other.amount == amount;
  @override
  int get hashCode => Object.hash(from, to, amount);
  @override
  String toString() => '$from -> $to: $amount';
}

/// Few payments that settle everyone: repeatedly match the biggest debtor
/// with the biggest creditor. Uses at most (people - 1) payments.
List<Transfer> simplifyDebts(Map<String, int> net) {
  final debtors = [
    for (final e in net.entries)
      if (e.value < 0) MapEntry(e.key, -e.value),
  ];
  final creditors = [
    for (final e in net.entries)
      if (e.value > 0) MapEntry(e.key, e.value),
  ];
  int byAmount(MapEntry<String, int> a, MapEntry<String, int> b) {
    final c = b.value.compareTo(a.value);
    return c != 0 ? c : a.key.compareTo(b.key);
  }

  final out = <Transfer>[];
  while (debtors.isNotEmpty && creditors.isNotEmpty) {
    debtors.sort(byAmount);
    creditors.sort(byAmount);
    final d = debtors.first, c = creditors.first;
    final pay = d.value < c.value ? d.value : c.value;
    out.add(Transfer(d.key, c.key, pay));
    debtors[0] = MapEntry(d.key, d.value - pay);
    creditors[0] = MapEntry(c.key, c.value - pay);
    debtors.removeWhere((e) => e.value == 0);
    creditors.removeWhere((e) => e.value == 0);
  }
  return out;
}
