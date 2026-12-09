import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/group.dart';
import '../core/money.dart';
import '../main.dart';
import 'theme.dart';

/// Deleted expenses and payments, with a way to bring them back.
class TrashScreen extends StatelessWidget {
  const TrashScreen({super.key, required this.groupId});
  final String groupId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final g = app.groups[groupId];
    final t = Theme.of(context);
    final items = g == null ? <MapEntry<String, Trashed>>[] : g.trash.entries.toList()
      ..sort((a, b) => b.value.deletedAt.compareTo(a.value.deletedAt));
    return Scaffold(
      appBar: AppBar(title: const Text('Recently deleted')),
      body: Narrow(
        child: items.isEmpty
            ? Center(
                child: Text('Nothing deleted.', style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
              )
            : ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  for (final e in items)
                    ListTile(
                      title: Text(_title(g!, e.value.item)),
                      subtitle: Text(
                        'Deleted by ${e.value.deletedBy.isEmpty ? 'someone' : g.memberName(e.value.deletedBy)}'
                        ' · ${DateFormat.yMMMd().format(DateTime.fromMillisecondsSinceEpoch(e.value.deletedAt))}',
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          await app.restoreItem(g, e.key);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context)
                              ..clearSnackBars()
                              ..showSnackBar(
                                const SnackBar(content: Text('Restored. Share the group to restore it for everyone.')),
                              );
                          }
                        },
                        child: const Text('Restore'),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  String _title(Group g, Object item) => switch (item) {
    Expense e => '${e.title} · ${formatMoney(e.amount, g.currency)}',
    Settlement s => '${g.memberName(s.from)} paid ${g.memberName(s.to)} · ${formatMoney(s.amount, g.currency)}',
    _ => 'Item',
  };
}
