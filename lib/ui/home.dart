import 'package:flutter/material.dart';

import '../core/balances.dart';
import '../core/group.dart';
import '../core/money.dart';
import '../main.dart';
import 'create_group.dart';
import 'group_screen.dart';
import 'sync.dart';
import 'theme.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final groups = app.sortedGroups;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Evenly'),
        actions: [
          IconButton(
            tooltip: 'Import from a friend',
            icon: const Icon(Icons.download_rounded),
            onPressed: () => showImportSheet(context),
          ),
          IconButton(
            tooltip: 'How Evenly works',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () => _about(context),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: groups.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _create(context),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New group'),
            ),
      body: Narrow(
        child: groups.isEmpty
            ? const _Empty()
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                children: [
                  _Overview(groups: groups),
                  const SizedBox(height: 16),
                  for (final g in groups) ...[_GroupCard(group: g), const SizedBox(height: 10)],
                ],
              ),
      ),
    );
  }

  static void _create(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CreateGroupScreen()));

  void _about(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('No servers. No accounts. No limits.'),
      content: const Text(
        'Evenly keeps your groups only on your devices. To sync with friends, '
        'share an update through any chat app, a file or a QR code. Evenly merges '
        'everyone\'s changes safely, even when people edit offline at the same time.\n\n'
        'Free and open source.',
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Nice'))],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Image.asset(
                'assets/empty.png',
                width: 220,
                height: 220,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(Icons.groups_rounded, size: 96, color: t.colorScheme.primary),
              ),
            ),
            const SizedBox(height: 28),
            Text('Split costs with friends', style: t.textTheme.headlineSmall!.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Text(
              'Trips, rent, dinners. Free forever, works offline,\nand your data never leaves your devices.',
              textAlign: TextAlign.center,
              style: t.textTheme.bodyLarge!.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 32),
            SizedBox(
              width: 280,
              child: FilledButton.icon(
                onPressed: () => HomeScreen._create(context),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Create a group'),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: 280,
              child: OutlinedButton.icon(
                onPressed: () => showImportSheet(context),
                icon: const Icon(Icons.group_add_rounded),
                label: const Text('Join a friend\'s group'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Total across groups that share one currency.
class _Overview extends StatelessWidget {
  const _Overview({required this.groups});
  final List<Group> groups;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final byCurrency = <String, int>{};
    for (final g in groups) {
      final me = app.meIn(g);
      if (me == null) continue;
      byCurrency[g.currency] = (byCurrency[g.currency] ?? 0) + (netBalances(g)[me] ?? 0);
    }
    final t = Theme.of(context);
    final lines = byCurrency.entries.where((e) => e.value != 0).toList();
    return Card(
      color: t.colorScheme.primary,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Overall', style: TextStyle(color: t.colorScheme.onPrimary.withValues(alpha: 0.8))),
            const SizedBox(height: 6),
            if (lines.isEmpty)
              Text(
                'You\'re all square 🎉',
                style: t.textTheme.headlineSmall!.copyWith(color: t.colorScheme.onPrimary, fontWeight: FontWeight.w700),
              )
            else
              for (final e in lines)
                Text(
                  e.value > 0
                      ? 'You are owed ${formatMoney(e.value, e.key)}'
                      : 'You owe ${formatMoney(-e.value, e.key)}',
                  style: t.textTheme.titleLarge!.copyWith(color: t.colorScheme.onPrimary, fontWeight: FontWeight.w700),
                ),
          ],
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group});
  final Group group;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final t = Theme.of(context);
    final me = app.meIn(group);
    final mine = me == null ? 0 : (netBalances(group)[me] ?? 0);
    final unshared = app.unshared(group);
    final status = me == null
        ? ('Tap to choose who you are', t.colorScheme.onSurfaceVariant)
        : mine > 0
        ? ('you are owed ${formatMoney(mine, group.currency)}', owedColor)
        : mine < 0
        ? ('you owe ${formatMoney(-mine, group.currency)}', oweColor)
        : ('settled up', t.colorScheme.onSurfaceVariant);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupScreen(groupId: group.id))),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(group.emoji.isEmpty ? '💸' : group.emoji, style: const TextStyle(fontSize: 26)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(group.name, style: t.textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      status.$1,
                      style: TextStyle(color: status.$2, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
              if (unshared > 0)
                Tooltip(
                  message: '$unshared change${unshared == 1 ? '' : 's'} not shared yet',
                  child: Badge(
                    label: Text('$unshared'),
                    child: Icon(Icons.sync_rounded, color: t.colorScheme.onSurfaceVariant),
                  ),
                )
              else
                Icon(Icons.chevron_right_rounded, color: t.colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
