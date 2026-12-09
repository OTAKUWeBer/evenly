import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/balances.dart';
import '../core/csv.dart';
import '../core/group.dart';
import '../core/money.dart';
import '../main.dart';
import 'contacts.dart';
import 'expense_editor.dart';
import 'sync.dart';
import 'theme.dart';
import 'trash.dart';

class GroupScreen extends StatelessWidget {
  const GroupScreen({super.key, required this.groupId});
  final String groupId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final g = app.groups[groupId];
    if (g == null) return const Scaffold(body: Center(child: Text('This group was removed.')));
    final me = app.meIn(g);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${g.emoji} ${g.name}'.trim()),
          actions: [
            IconButton(
              tooltip: 'Share & sync',
              icon: Badge(
                isLabelVisible: app.unshared(g) > 0,
                label: Text('${app.unshared(g)}'),
                child: const Icon(Icons.ios_share_rounded),
              ),
              onPressed: () => showShareSheet(context, g),
            ),
            PopupMenuButton<String>(
              onSelected: (v) => _menu(context, g, v),
              tooltip: 'More options',
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('Rename group')),
                const PopupMenuItem(value: 'currency', child: Text('Change currency')),
                PopupMenuItem(
                  value: 'trash',
                  child: Text(g.trash.isEmpty ? 'Recently deleted' : 'Recently deleted (${g.trash.length})'),
                ),
                const PopupMenuItem(value: 'csv', child: Text('Export to spreadsheet (CSV)')),
                const PopupMenuItem(value: 'remove', child: Text('Remove from this device')),
              ],
            ),
          ],
        ),
        floatingActionButton: g.members.isEmpty
            ? null
            : FloatingActionButton.extended(
                onPressed: () => openExpenseEditor(context, g),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add expense'),
              ),
        body: Narrow(
          child: Column(
            children: [
              if (me == null) _WhoAreYou(group: g) else _Header(group: g, me: me),
              const TabBar(
                tabs: [
                  Tab(text: 'Activity'),
                  Tab(text: 'Balances'),
                  Tab(text: 'People'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _Activity(group: g, me: me),
                    _Balances(group: g, me: me),
                    _People(group: g, me: me),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, Group g, String v) async {
    final app = AppScope.of(context);
    switch (v) {
      case 'rename':
        final name = await askText(context, 'Rename group', initial: g.name, maxLength: maxTitle);
        if (name != null && name.isNotEmpty) await app.updateGroup(g, name: name);
      case 'currency':
        final c = await showDialog<String>(
          context: context,
          builder: (_) => SimpleDialog(
            title: const Text('Currency'),
            children: [
              if (g.expenses.isNotEmpty || g.settlements.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text('Only currencies with the same decimals are shown, so existing amounts stay correct.'),
                ),
              for (final c in app.allowedCurrencies(g))
                SimpleDialogOption(onPressed: () => Navigator.pop(context, c), child: Text(c)),
            ],
          ),
        );
        if (c != null) await app.updateGroup(g, currency: c);
      case 'trash':
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TrashScreen(groupId: g.id)));
      case 'csv':
        final safe = g.name.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
        final uri = await FilePicker.saveFile(
          fileName: '${safe.isEmpty ? 'group' : safe}.csv',
          bytes: Uint8List.fromList(utf8.encode('\uFEFF${groupToCsv(g)}')), // BOM so Excel reads UTF-8
          mimeType: 'text/csv',
        );
        if (uri != null && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Exported')));
        }
      case 'remove':
        final ok = await confirm(
          context,
          'Remove "${g.name}" from this device?',
          'Your friends keep their copy. You can get it back if someone shares it with you again.',
        );
        if (ok && context.mounted) {
          ScaffoldMessenger.of(context).clearSnackBars(); // no Undo for a group that's gone
          Navigator.pop(context);
          await app.removeGroup(g);
        }
    }
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.group, required this.me});
  final Group group;
  final String me;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final mine = netBalances(group)[me] ?? 0;
    final color = mine > 0
        ? owedColor
        : mine < 0
        ? oweColor
        : t.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mine > 0
                          ? 'You are owed'
                          : mine < 0
                          ? 'You owe'
                          : 'You are',
                      style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                    ),
                    Text(
                      mine == 0 ? 'all square' : formatMoney(mine.abs(), group.currency),
                      style: t.textTheme.headlineMedium!.copyWith(color: color, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      'Group spent ${formatMoney(group.totalSpent, group.currency)}',
                      style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 13),
                    ),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: group.members.length < 2 ? null : () => showSettleSheet(context, group),
                icon: const Icon(Icons.handshake_rounded),
                label: const Text('Settle up'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown after joining a group: which member is the person on this device?
class _WhoAreYou extends StatelessWidget {
  const _WhoAreYou({required this.group});
  final Group group;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Card(
        color: t.colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Which one is you?', style: t.textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in group.activeMembers)
                    ActionChip(
                      avatar: Avatar(id: m.id, name: m.name, size: 24),
                      label: Text(m.name),
                      onPressed: () => app.setMe(group, m.id),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('I\'m not listed'),
                    onPressed: () async {
                      final name = await askText(context, 'Your name', initial: app.myName);
                      if (name == null || name.isEmpty) return;
                      app.myName = name;
                      final id = await app.addMember(group, name);
                      app.setMe(group, id);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Activity extends StatelessWidget {
  const _Activity({required this.group, required this.me});
  final Group group;
  final String? me;

  @override
  Widget build(BuildContext context) {
    final items = group.activity;
    final t = Theme.of(context);
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            'No expenses yet.\nTap "Add expense" to start.',
            textAlign: TextAlign.center,
            style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 16),
          ),
        ),
      );
    }
    final day = DateFormat.yMMMMd();
    String? lastDay;
    final children = <Widget>[];
    for (final it in items) {
      final date = DateTime.fromMillisecondsSinceEpoch(it is Expense ? it.date : (it as Settlement).date);
      final d = day.format(date);
      if (d != lastDay) {
        lastDay = d;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
            child: Text(
              d,
              style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600),
            ),
          ),
        );
      }
      children.add(
        it is Expense ? _ExpenseTile(group: group, e: it, me: me) : _SettleTile(group: group, s: it as Settlement),
      );
    }
    return ListView(padding: const EdgeInsets.only(bottom: 96), children: children);
  }
}

class _ExpenseTile extends StatelessWidget {
  const _ExpenseTile({required this.group, required this.e, required this.me});
  final Group group;
  final Expense e;
  final String? me;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final payers = e.paidBy.keys.toList();
    final who = payers.length == 1
        ? (payers.first == me ? 'You' : group.memberName(payers.first))
        : '${payers.length} people';
    final effect = me == null ? 0 : (e.paidBy[me] ?? 0) - (e.owed[me] ?? 0);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      leading: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: t.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(categoryEmoji(e.category), style: const TextStyle(fontSize: 22)),
      ),
      title: Text(e.title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text('$who paid ${formatMoney(e.amount, group.currency)}'),
      trailing: effect == 0
          ? Text('not involved', style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 12))
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  effect > 0 ? 'you lent' : 'you borrowed',
                  style: TextStyle(fontSize: 12, color: effect > 0 ? owedColor : oweColor),
                ),
                Text(
                  formatMoney(effect.abs(), group.currency),
                  style: TextStyle(fontWeight: FontWeight.w700, color: effect > 0 ? owedColor : oweColor),
                ),
              ],
            ),
      onTap: () => openExpenseEditor(context, group, existing: e),
    );
  }
}

class _SettleTile extends StatelessWidget {
  const _SettleTile({required this.group, required this.s});
  final Group group;
  final Settlement s;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      leading: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: owedColor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
        child: const Icon(Icons.handshake_rounded, color: owedColor),
      ),
      title: Text(
        '${group.memberName(s.from)} paid ${group.memberName(s.to)}',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: const Text('Payment'),
      trailing: Text(formatMoney(s.amount, group.currency), style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
      onLongPress: () => _delete(context),
      onTap: () => _delete(context),
    );
  }

  Future<void> _delete(BuildContext context) async {
    final ok = await confirm(
      context,
      'Delete this payment?',
      'Balances will be recalculated for everyone after you share.',
    );
    if (!ok || !context.mounted) return;
    final app = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await app.deleteItem(group, s.id);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Payment deleted'),
        persist: false,
        action: SnackBarAction(label: 'Undo', onPressed: () => app.restoreItem(group, s.id)),
      ),
    );
  }
}

class _Balances extends StatelessWidget {
  const _Balances({required this.group, required this.me});
  final Group group;
  final String? me;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final net = netBalances(group);
    final plan = simplifyDebts(net);
    final members = group.members.values.toList()..sort((a, b) => (net[b.id] ?? 0).compareTo(net[a.id] ?? 0));
    String name(String id) => id == me ? 'You' : group.memberName(id);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        for (final m in members)
          if (!m.archived || (net[m.id] ?? 0) != 0)
            ListTile(
              leading: Avatar(id: m.id, name: m.name),
              title: Text(name(m.id), style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: Text(
                (net[m.id] ?? 0) == 0
                    ? 'settled'
                    : '${(net[m.id] ?? 0) > 0 ? 'gets back' : 'owes'} ${formatMoney((net[m.id] ?? 0).abs(), group.currency)}',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: (net[m.id] ?? 0) > 0
                      ? owedColor
                      : (net[m.id] ?? 0) < 0
                      ? oweColor
                      : t.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            plan.isEmpty ? 'Everyone is settled up 🎉' : 'Fewest payments to settle everyone',
            style: t.textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 8),
        for (final p in plan)
          Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: Avatar(id: p.from, name: group.memberName(p.from)),
              title: Text('${name(p.from)} → ${name(p.to)}'),
              subtitle: Text(
                formatMoney(p.amount, group.currency),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              trailing: TextButton(
                onPressed: () => showSettleSheet(context, group, suggestion: p),
                child: const Text('Record'),
              ),
            ),
          ),
      ],
    );
  }
}

class _People extends StatelessWidget {
  const _People({required this.group, required this.me});
  final Group group;
  final String? me;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        for (final m in group.activeMembers)
          ListTile(
            leading: Avatar(id: m.id, name: m.name),
            title: Text(m.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: m.id == me ? Text('You', style: TextStyle(color: t.colorScheme.primary)) : null,
            trailing: PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'rename') {
                  final n = await askText(context, 'Rename', initial: m.name);
                  if (n != null && n.isNotEmpty) await app.updateMember(group, m.id, name: n);
                } else if (v == 'photo') {
                  final p = await pickContact(context);
                  if (p == null || !context.mounted) return;
                  if (p.photo == null) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text("${p.name}'s contact has no photo this phone can share.")));
                    return;
                  }
                  await app.setPhoto(m.id, p.photo);
                } else if (v == 'nophoto') {
                  await app.setPhoto(m.id, null);
                } else if (v == 'me') {
                  app.setMe(group, m.id);
                } else if (v == 'remove') {
                  final owes = netBalances(group)[m.id] ?? 0;
                  if (owes != 0 && context.mounted) {
                    await confirm(
                      context,
                      'Settle ${m.name} first',
                      '${m.name} still has an open balance.',
                      okOnly: true,
                    );
                    return;
                  }
                  await app.updateMember(group, m.id, archived: true);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('Rename')),
                if (canPickContacts) const PopupMenuItem(value: 'photo', child: Text('Photo from contacts')),
                if (app.photoOf(m.id) != null) const PopupMenuItem(value: 'nophoto', child: Text('Remove photo')),
                if (m.id != me) const PopupMenuItem(value: 'me', child: Text('This is me')),
                const PopupMenuItem(value: 'remove', child: Text('Remove from group')),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                final n = await askText(context, 'Add person');
                if (n != null && n.isNotEmpty) await app.addMember(group, n);
              },
              icon: const Icon(Icons.person_add_alt_rounded),
              label: const Text('Add person'),
            ),
            if (canPickContacts)
              OutlinedButton.icon(
                onPressed: () async {
                  final p = await pickContact(context);
                  if (p != null) await app.addMember(group, p.name, photo: p.photo);
                },
                icon: const Icon(Icons.contacts_rounded),
                label: const Text('From contacts'),
              ),
          ],
        ),
        ...() {
          final known = app.knownPeople(except: [for (final m in group.members.values) m.name]);
          if (known.isEmpty) return const <Widget>[];
          return [
            const SizedBox(height: 14),
            Text('From your other groups', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final k in known)
                  ActionChip(
                    avatar: Avatar(id: k.id, name: k.name, size: 24),
                    label: Text(k.name),
                    tooltip: 'Add ${k.name}',
                    onPressed: () => app.addMember(group, k.name, photo: app.photoOf(k.id)),
                  ),
              ],
            ),
          ];
        }(),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => showShareSheet(context, group),
          icon: const Icon(Icons.ios_share_rounded),
          label: const Text('Invite friends: share the group with them'),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ settle

Future<void> showSettleSheet(BuildContext context, Group g, {Transfer? suggestion}) async {
  final app = AppScope.of(context);
  final me = app.meIn(g);
  final net = netBalances(g);
  final plan = simplifyDebts(net);
  final first =
      suggestion ??
      plan.cast<Transfer?>().firstWhere(
        (p) => p!.from == me || p.to == me,
        orElse: () => plan.isEmpty ? null : plan.first,
      );
  var from = first?.from ?? me ?? g.activeMembers.first.id;
  var to = first?.to ?? g.activeMembers.firstWhere((m) => m.id != from, orElse: () => g.activeMembers.first).id;
  final amount = TextEditingController(text: first == null ? '' : formatPlain(first.amount, g.currency));
  final members = g.members.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final value = parseAmount(amount.text, g.currency);
        DropdownButtonFormField<String> pick(String label, String v, void Function(String) on) =>
            DropdownButtonFormField<String>(
              initialValue: v,
              decoration: InputDecoration(labelText: label),
              items: [
                for (final m in members)
                  DropdownMenuItem(value: m.id, child: Text(m.id == me ? '${m.name} (you)' : m.name)),
              ],
              onChanged: (x) => setState(() => on(x!)),
            );
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Record a payment',
                style: Theme.of(ctx).textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              pick('Who paid', from, (x) => from = x),
              const SizedBox(height: 10),
              pick('To', to, (x) => to = x),
              const SizedBox(height: 10),
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: 'Amount', suffixText: g.currency),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: value == null || value <= 0 || from == to
                    ? null
                    : () async {
                        await app.settle(g, from, to, value);
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                child: const Text('Save payment'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

// ------------------------------------------------------------------ small dialogs

String categoryEmoji(String c) => switch (c) {
  'food' => '🍽️',
  'transport' => '🚕',
  'stay' => '🏨',
  'groceries' => '🛒',
  'fun' => '🎟️',
  'bills' => '💡',
  'rent' => '🏠',
  'shopping' => '🛍️',
  _ => '🧾',
};

Future<String?> askText(BuildContext context, String title, {String initial = '', int maxLength = maxName}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        maxLength: maxLength,
        textCapitalization: TextCapitalization.words,
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String body, {bool okOnly = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        if (!okOnly) TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(okOnly ? 'OK' : 'Yes')),
      ],
    ),
  );
  return r ?? false;
}
