/// Splitting money in integer minor units (cents), so nothing is lost to
/// floating point and every device computes exactly the same numbers.
library;

enum SplitMode { equal, exact, percent, shares }

/// Splits [amount] proportionally to [weights] using the largest-remainder
/// method. The parts always add up to [amount] exactly. Ties are broken by
/// key order, so the result is the same on every device.
Map<String, int> allocate(int amount, Map<String, int> weights) {
  final keys = weights.keys.where((k) => weights[k]! > 0).toList()..sort();
  if (keys.isEmpty) return {};
  final total = keys.fold<int>(0, (s, k) => s + weights[k]!);
  final out = <String, int>{};
  final rema = <String, int>{};
  var given = 0;
  for (final k in keys) {
    final exact = amount * weights[k]!; // part * total
    out[k] = exact ~/ total;
    rema[k] = exact % total;
    given += out[k]!;
  }
  var left = amount - given;
  final order = [...keys]
    ..sort((a, b) {
      final r = rema[b]!.compareTo(rema[a]!);
      return r != 0 ? r : a.compareTo(b);
    });
  for (var i = 0; left > 0; i = (i + 1) % order.length, left--) {
    out[order[i]] = out[order[i]]! + 1;
  }
  return out;
}

/// What each member owes for an expense of [amount].
/// [values] meaning depends on [mode]:
///  - equal:   members to include (value ignored, use 1)
///  - exact:   minor units per member (must sum to amount)
///  - percent: basis points per member (100% = 10000)
///  - shares:  integer weights per member
Map<String, int> owedShares(int amount, SplitMode mode, Map<String, int> values) {
  switch (mode) {
    case SplitMode.equal:
      return allocate(amount, {for (final k in values.keys) k: 1});
    case SplitMode.exact:
      return {
        for (final e in values.entries)
          if (e.value != 0) e.key: e.value,
      };
    case SplitMode.percent:
    case SplitMode.shares:
      return allocate(amount, values);
  }
}

/// Returns an error message when a split cannot be saved, or null when valid.
String? validateSplit(int amount, SplitMode mode, Map<String, int> values) {
  if (amount <= 0) return 'Enter an amount above zero';
  final picked = values.entries.where((e) => e.value > 0).toList();
  if (picked.isEmpty) return 'Choose who shares this expense';
  final sum = picked.fold<int>(0, (s, e) => s + e.value);
  switch (mode) {
    case SplitMode.equal:
    case SplitMode.shares:
      return null;
    case SplitMode.exact:
      return sum == amount ? null : 'Amounts must add up to the total';
    case SplitMode.percent:
      return sum == 10000 ? null : 'Percentages must add up to 100%';
  }
}
