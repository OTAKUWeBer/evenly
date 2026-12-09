import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/group.dart';
import '../core/money.dart';
import '../main.dart';
import 'group_screen.dart';
import 'theme.dart';

const groupEmojis = ['✈️', '🏠', '🍕', '🎉', '🏖️', '🚗', '🎮', '💼', '🛒', '⛺', '🎓', '❤️'];

class CreateGroupScreen extends StatefulWidget {
  const CreateGroupScreen({super.key});

  @override
  State<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends State<CreateGroupScreen> {
  final _name = TextEditingController();
  final _me = TextEditingController();
  final _friend = TextEditingController();
  final _friendFocus = FocusNode();
  final _friends = <String>[];
  String _emoji = groupEmojis.first;
  String _currency = 'USD';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _me.text = AppScope.of(context).myName);
  }

  @override
  void dispose() {
    _name.dispose();
    _me.dispose();
    _friend.dispose();
    _friendFocus.dispose();
    super.dispose();
  }

  void _addFriend() {
    final n = _friend.text.trim();
    if (n.isEmpty) return;
    setState(() => _friends.add(n));
    _friend.clear();
  }

  bool get _valid => _name.text.trim().isNotEmpty && _me.text.trim().isNotEmpty;

  Future<void> _save() async {
    _addFriend();
    setState(() => _saving = true);
    final g = await AppScope.of(context).createGroup(
      name: _name.text.trim(),
      currency: _currency,
      emoji: _emoji,
      myName: _me.text.trim(),
      others: _friends,
    );
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => GroupScreen(groupId: g.id)));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('New group')),
      body: Narrow(
        maxWidth: 560,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in groupEmojis)
                  ChoiceChip(
                    label: Text(e, style: const TextStyle(fontSize: 20)),
                    selected: _emoji == e,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _emoji = e),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _name,
              autofocus: true,
              inputFormatters: [LengthLimitingTextInputFormatter(maxTitle)],
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Group name', hintText: 'Bali trip, Flat 4B…'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _currency,
              decoration: const InputDecoration(labelText: 'Currency'),
              items: [for (final c in currencies) DropdownMenuItem(value: c, child: Text(c))],
              onChanged: (v) => setState(() => _currency = v ?? _currency),
            ),
            const SizedBox(height: 28),
            Text('People', style: t.textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            TextField(
              controller: _me,
              inputFormatters: [LengthLimitingTextInputFormatter(maxName)],
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Your name', prefixIcon: Icon(Icons.person_rounded)),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _friend,
              focusNode: _friendFocus,
              inputFormatters: [LengthLimitingTextInputFormatter(maxName)],
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Add a friend',
                prefixIcon: const Icon(Icons.person_add_alt_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Add friend',
                  icon: const Icon(Icons.add_rounded),
                  onPressed: _addFriend,
                ),
              ),
              onSubmitted: (_) {
                _addFriend();
                _friendFocus.requestFocus(); // keep typing the next name
              },
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < _friends.length; i++)
                  InputChip(
                    avatar: Avatar(id: 'f$i', name: _friends[i], size: 24),
                    label: Text(_friends[i]),
                    onDeleted: () => setState(() => _friends.removeAt(i)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Friends can join later by importing the group from a link you send them.',
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 28),
            FilledButton(onPressed: _valid && !_saving ? _save : null, child: const Text('Create group')),
          ],
        ),
      ),
    );
  }
}
