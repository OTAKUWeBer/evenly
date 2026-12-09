import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../core/group.dart';
import '../core/money.dart';
import '../core/split.dart';
import '../main.dart';
import 'group_screen.dart';
import 'theme.dart';

void openExpenseEditor(BuildContext context, Group g, {Expense? existing}) => Navigator.of(context).push(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => ExpenseEditor(group: g, existing: existing),
  ),
);

const _categories = ['food', 'transport', 'stay', 'groceries', 'fun', 'bills', 'rent', 'shopping', 'other'];

class ExpenseEditor extends StatefulWidget {
  const ExpenseEditor({super.key, required this.group, this.existing});
  final Group group;
  final Expense? existing;

  @override
  State<ExpenseEditor> createState() => _ExpenseEditorState();
}

class _ExpenseEditorState extends State<ExpenseEditor> {
  late final TextEditingController _title;
  late final TextEditingController _amount;
  late SplitMode _mode;
  late String _payer;
  late DateTime _date;
  late String _category;
  final _included = <String>{}; // equal mode
  final _fields = <String, TextEditingController>{}; // exact/percent/shares
  final _paid = <String, TextEditingController>{}; // when several people paid
  bool _multi = false;
  static const _several = '__several__';

  Group get g => widget.group;
  List<Member> get _members {
    final e = widget.existing;
    return g.members.values
        .where((m) => !m.archived || (e != null && (e.split.containsKey(m.id) || e.paidBy.containsKey(m.id))))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _title = TextEditingController(text: e?.title ?? '');
    _amount = TextEditingController(text: e == null ? '' : formatPlain(e.amount, g.currency));
    _mode = e?.mode ?? SplitMode.equal;
    _date = e == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(e.date);
    _category = e?.category.isNotEmpty == true ? e!.category : 'other';
    _payer = e?.paidBy.keys.first ?? '';
    _multi = (e?.paidBy.length ?? 0) > 1;
    for (final m in _members) {
      _fields[m.id] = TextEditingController();
      _paid[m.id] = TextEditingController(
        text: _multi && (e!.paidBy[m.id] ?? 0) > 0 ? formatPlain(e.paidBy[m.id]!, g.currency) : '',
      );
    }
    if (e == null) {
      _included.addAll(g.activeMembers.map((m) => m.id));
    } else {
      _included.addAll(e.split.keys);
      e.split.forEach((id, v) {
        _fields[id]?.text = switch (e.mode) {
          SplitMode.exact => formatPlain(v, g.currency),
          SplitMode.percent => formatPlain(v, 'USD'), // basis points -> "25.00"
          _ => '$v',
        };
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_payer.isEmpty) {
      final me = AppScope.of(context).meIn(g);
      _payer = me ?? (g.activeMembers.isNotEmpty ? g.activeMembers.first.id : g.members.keys.first);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    for (final c in [..._fields.values, ..._paid.values]) {
      c.dispose();
    }
    super.dispose();
  }

  int get _total => parseAmount(_amount.text, g.currency) ?? 0;

  Map<String, int> get _values {
    switch (_mode) {
      case SplitMode.equal:
        return {for (final id in _included) id: 1};
      case SplitMode.exact:
        return {for (final e in _fields.entries) e.key: parseMoney(e.value.text, g.currency) ?? 0};
      case SplitMode.percent:
        return {for (final e in _fields.entries) e.key: parseMoney(e.value.text, 'USD') ?? 0};
      case SplitMode.shares:
        return {for (final e in _fields.entries) e.key: int.tryParse(e.value.text.trim()) ?? 0};
    }
  }

  Map<String, int> get _payers => _multi
      ? {
          for (final e in _paid.entries)
            if ((parseMoney(e.value.text, g.currency) ?? 0) != 0) e.key: parseMoney(e.value.text, g.currency)!,
        }
      : {_payer: _total};

  String? get _error {
    if (_title.text.trim().isEmpty) return 'Add a description';
    if (_amount.text.trim().isNotEmpty && parseAmount(_amount.text, g.currency) == null) return 'Check the amount';
    if (_total > maxAmount) return 'That amount is too large';
    final v = _values;
    if (v.values.any((x) => x < 0) || _payers.values.any((x) => x < 0)) return "Amounts can't be negative";
    if (_mode == SplitMode.shares && v.values.any((x) => x > maxWeight)) return 'Use smaller share numbers';
    if (_multi) {
      final paid = _payers.values.fold<int>(0, (s, x) => s + x);
      if (_total > 0 && paid != _total) return 'Payments must add up to the total';
    }
    return validateSplit(_total, _mode, v);
  }

  Future<void> _save() async {
    final values = Map.fromEntries(_values.entries.where((e) => e.value > 0));
    await AppScope.of(context).saveExpense(g, {
      if (widget.existing != null) 'id': widget.existing!.id,
      'title': _title.text.trim(),
      'amount': _total,
      'paidBy': _payers,
      'mode': _mode.name,
      'split': values,
      'date': _date.millisecondsSinceEpoch,
      'category': _category,
    });
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      'Delete this expense?',
      'It will be removed for everyone after you share the group.',
    );
    if (!ok || !mounted) return;
    final app = AppScope.of(context);
    final id = widget.existing!.id;
    final messenger = ScaffoldMessenger.of(context);
    await app.deleteItem(g, id);
    if (mounted) Navigator.pop(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Expense deleted'),
        persist: false,
        action: SnackBarAction(label: 'Undo', onPressed: () => app.restoreItem(g, id)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final me = AppScope.of(context).meIn(g);
    final owed = validateSplit(_total, _mode, _values) == null ? owedShares(_total, _mode, _values) : <String, int>{};
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Add expense' : 'Edit expense'),
        actions: [
          if (widget.existing != null)
            IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
        ],
      ),
      body: Narrow(
        maxWidth: 600,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
          children: [
            if (widget.existing != null) _lastChanged(t),
            TextField(
              controller: _title,
              inputFormatters: [LengthLimitingTextInputFormatter(maxTitle)],
              autofocus: widget.existing == null,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Description',
                hintText: 'Dinner, taxi, hotel…',
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(categoryEmoji(_category), style: const TextStyle(fontSize: 20)),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              // "signed" keyboards include + and -, so a bill can be typed as 45+12.5
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              style: t.textTheme.headlineSmall!.copyWith(fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                labelText: 'Amount',
                suffixText: g.currency,
                helperText: isAmountMaths(_amount.text)
                    ? (_total > 0 ? '= ${formatMoney(_total, g.currency)}' : 'Check the sum')
                    : 'Tip: you can add up items, like 45+12.5',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final c in _categories)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text('${categoryEmoji(c)} ${c[0].toUpperCase()}${c.substring(1)}'),
                        selected: _category == c,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _category = c),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _multi ? _several : _payer,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Paid by'),
                    items: [
                      for (final m in _members)
                        DropdownMenuItem(value: m.id, child: Text(m.id == me ? '${m.name} (you)' : m.name)),
                      const DropdownMenuItem(value: _several, child: Text('Several people')),
                    ],
                    onChanged: (v) => setState(() {
                      if (v == _several) {
                        _multi = true;
                      } else if (v != null) {
                        _multi = false;
                        _payer = v;
                      }
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: _date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day, _date.hour, _date.minute));
                  },
                  icon: const Icon(Icons.event_rounded, size: 18),
                  label: Text(DateFormat.MMMd().format(_date)),
                ),
              ],
            ),
            if (_multi) ...[
              const SizedBox(height: 16),
              Text('Who paid how much', style: t.textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
              for (final m in _members) _paidRow(m, me),
              _paidSummary(),
            ],
            const SizedBox(height: 24),
            Text('Split', style: t.textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            SegmentedButton<SplitMode>(
              segments: const [
                ButtonSegment(value: SplitMode.equal, label: Text('Equally')),
                ButtonSegment(value: SplitMode.exact, label: Text('Amounts')),
                ButtonSegment(value: SplitMode.percent, label: Text('%')),
                ButtonSegment(value: SplitMode.shares, label: Text('Shares')),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 8),
            for (final m in _members) _row(m, owed[m.id] ?? 0, me),
            const SizedBox(height: 8),
            _summary(t),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Center(
            heightFactor: 1, // don't stretch the bar to the whole screen height
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: _error == null ? _save : null, child: Text(_error ?? 'Save')),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(Member m, int share, String? me) {
    final name = m.id == me ? '${m.name} (you)' : m.name;
    final shareText = Text(
      formatMoney(share, g.currency),
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
    if (_mode == SplitMode.equal) {
      return CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: _included.contains(m.id),
        onChanged: (v) => setState(() => v == true ? _included.add(m.id) : _included.remove(m.id)),
        secondary: Avatar(id: m.id, name: m.name),
        title: Text(name),
        subtitle: _included.contains(m.id) ? shareText : null,
        controlAffinity: ListTileControlAffinity.trailing,
      );
    }
    final suffix = switch (_mode) {
      SplitMode.percent => '%',
      SplitMode.shares => 'shares',
      _ => g.currency,
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Avatar(id: m.id, name: m.name),
      title: Text(name),
      subtitle: _mode == SplitMode.exact ? null : shareText,
      trailing: SizedBox(
        width: 130,
        child: TextField(
          controller: _fields[m.id],
          textAlign: TextAlign.end,
          keyboardType: TextInputType.numberWithOptions(decimal: _mode != SplitMode.shares),
          decoration: InputDecoration(isDense: true, hintText: '0', suffixText: suffix),
          onChanged: (_) => setState(() {}),
        ),
      ),
    );
  }

  Widget _lastChanged(ThemeData t) {
    final e = widget.existing!;
    final who = e.author.isEmpty ? 'someone' : g.memberName(e.author);
    final when = DateFormat.yMMMd().add_jm().format(DateTime.fromMillisecondsSinceEpoch(e.updatedAt));
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        'Last changed by $who · $when',
        style: t.textTheme.bodySmall!.copyWith(color: t.colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _paidRow(Member m, String? me) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Avatar(id: m.id, name: m.name),
    title: Text(m.id == me ? '${m.name} (you)' : m.name),
    trailing: SizedBox(
      width: 130,
      child: TextField(
        controller: _paid[m.id],
        textAlign: TextAlign.end,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(isDense: true, hintText: '0', suffixText: g.currency),
        onChanged: (_) => setState(() {}),
      ),
    ),
  );

  Widget _paidSummary() {
    final paid = _payers.values.fold<int>(0, (s, x) => s + x);
    final ok = paid == _total;
    return Text(
      ok
          ? 'Payments add up ✓'
          : '${formatMoney((_total - paid).abs(), g.currency)} ${paid < _total ? 'not paid yet' : 'too much'}',
      textAlign: TextAlign.end,
      style: TextStyle(color: ok ? owedColor : oweColor, fontWeight: FontWeight.w600),
    );
  }

  Widget _summary(ThemeData t) {
    final v = _values;
    final sum = v.values.fold<int>(0, (s, x) => s + x);
    final text = switch (_mode) {
      SplitMode.exact =>
        sum == _total
            ? 'Adds up ✓'
            : '${formatMoney((_total - sum).abs(), g.currency)} ${sum < _total ? 'left to assign' : 'too much'}',
      SplitMode.percent => sum == 10000 ? '100% ✓' : '${formatPlain(10000 - sum, 'USD')}% left',
      _ => '',
    };
    if (text.isEmpty) return const SizedBox.shrink();
    return Text(
      text,
      textAlign: TextAlign.end,
      style: TextStyle(color: text.contains('✓') ? owedColor : oweColor, fontWeight: FontWeight.w600),
    );
  }
}
