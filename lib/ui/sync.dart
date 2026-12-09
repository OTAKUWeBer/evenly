import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../core/group.dart';
import '../core/sync_codec.dart';
import '../main.dart';
import 'group_screen.dart';

const _qrLimit = 2200; // characters that still scan reliably from a phone screen
const _chatLimit = 60000; // chat apps cut longer messages (WhatsApp: 65,536)
const _maxFileBytes = 16 * 1024 * 1024;

bool get _hasCamera => Platform.isAndroid || Platform.isIOS;

// ------------------------------------------------------------------ share

Future<void> showShareSheet(BuildContext context, Group g) {
  final app = AppScope.of(context);
  final message = app.shareMessage(g);
  final code = message.substring(message.indexOf(syncPrefix));
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final t = Theme.of(ctx);
      void done(String text) {
        Navigator.pop(ctx);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
      }

      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Share & sync', style: t.textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                'Evenly has no servers. Send this group to your friends; they tap Import in Evenly. '
                'Do it again whenever something changes. Everyone\'s edits are merged.',
                style: TextStyle(color: t.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                icon: const Icon(Icons.send_rounded),
                label: const Text('Send via WhatsApp, Telegram…'),
                onPressed: () async {
                  final safe = g.name.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
                  // Too long for one chat message: send it as a file instead.
                  final params = message.length <= _chatLimit
                      ? ShareParams(text: message, subject: 'Evenly: ${g.name}')
                      : ShareParams(
                          text: 'Evenly: ${g.name}. Open this file in Evenly (Import, then Open file).',
                          files: [
                            XFile.fromData(
                              Uint8List.fromList(utf8.encode(message)),
                              mimeType: 'text/plain',
                              name: '${safe.isEmpty ? 'group' : safe}.evenly.txt',
                            ),
                          ],
                          fileNameOverrides: ['${safe.isEmpty ? 'group' : safe}.evenly.txt'],
                        );
                  final r = await SharePlus.instance.share(params);
                  if (r.status != ShareResultStatus.dismissed) app.markShared(g);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.copy_rounded),
                      label: const Text('Copy'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: message));
                        app.markShared(g);
                        done('Copied. Paste it into your group chat.');
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.save_alt_rounded),
                      label: const Text('Save file'),
                      onPressed: () async {
                        final safe = g.name.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
                        final uri = await FilePicker.saveFile(
                          fileName: '${safe.isEmpty ? 'group' : safe}.evenly.txt',
                          bytes: Uint8List.fromList(utf8.encode(message)),
                          mimeType: 'text/plain',
                        );
                        if (uri == null) return;
                        app.markShared(g);
                        done('Saved. Send the file to your friends.');
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (code.length <= _qrLimit) ...[
                Text(
                  'Or let a friend scan this',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                    child: QrImageView(data: code, size: 240, errorCorrectionLevel: QrErrorCorrectLevel.L),
                  ),
                ),
              ] else
                Text(
                  'This group is too big for a QR code; use Send or Save file.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      );
    },
  );
}

// ------------------------------------------------------------------ import

Future<void> showImportSheet(BuildContext context) async {
  final clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
  if (!context.mounted) return;
  final input = TextEditingController(text: clip.contains(syncPrefix) ? clip : '');
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final t = Theme.of(ctx);
        final found = input.text.contains(syncPrefix);
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Import from a friend', style: t.textTheme.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(
                  'Paste the message your friend sent from Evenly. It joins the group, or updates it if you already have it.',
                  style: TextStyle(color: t.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: input,
                  minLines: 3,
                  maxLines: 6,
                  decoration: InputDecoration(
                    hintText: 'Paste here…',
                    suffixIcon: IconButton(
                      tooltip: 'Paste',
                      icon: const Icon(Icons.content_paste_rounded),
                      onPressed: () async {
                        input.text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
                        setState(() {});
                      },
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                if (clip.contains(syncPrefix)) ...[
                  const SizedBox(height: 6),
                  Text('Found an Evenly code in your clipboard.', style: TextStyle(color: t.colorScheme.primary)),
                ],
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: found ? () => _import(ctx, context, input.text) : null,
                  child: const Text('Import'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.file_open_rounded),
                        label: const Text('Open file'),
                        onPressed: () async {
                          final files = await FilePicker.pickFiles();
                          if (files.isEmpty) return;
                          if (await files.first.xFile.length() > _maxFileBytes) {
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('That file is too big to be an Evenly group.')),
                              );
                            }
                            return;
                          }
                          final String text;
                          try {
                            text = await files.first.xFile.readAsString();
                          } catch (_) {
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(const SnackBar(content: Text("Couldn't read that file.")));
                            }
                            return;
                          }
                          if (ctx.mounted) await _import(ctx, context, text);
                        },
                      ),
                    ),
                    if (_hasCamera) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          label: const Text('Scan QR'),
                          onPressed: () async {
                            final text = await Navigator.of(
                              ctx,
                            ).push<String>(MaterialPageRoute(builder: (_) => const _ScanScreen()));
                            if (text != null && ctx.mounted) await _import(ctx, context, text);
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<void> _import(BuildContext sheet, BuildContext page, String text) async {
  final r = await AppScope.of(page).importText(text);
  if (!sheet.mounted) return;
  Navigator.pop(sheet);
  if (!page.mounted) return;
  final messenger = ScaffoldMessenger.of(page);
  if (r == null) {
    messenger.showSnackBar(
      const SnackBar(content: Text('That doesn\'t look like an Evenly code. Copy the whole message.')),
    );
    return;
  }
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        r.isNew
            ? 'Joined "${r.group.name}"'
            : r.added == 0
            ? '"${r.group.name}" is already up to date'
            : 'Synced ${r.added} new change${r.added == 1 ? '' : 's'} into "${r.group.name}"',
      ),
    ),
  );
  Navigator.of(page).push(MaterialPageRoute(builder: (_) => GroupScreen(groupId: r.group.id)));
}

class _ScanScreen extends StatefulWidget {
  const _ScanScreen();

  @override
  State<_ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<_ScanScreen> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan a friend\'s code')),
      body: MobileScanner(
        onDetect: (capture) {
          final value = capture.barcodes
              .map((b) => b.rawValue)
              .whereType<String>()
              .firstWhere((v) => v.contains(syncPrefix), orElse: () => '');
          if (value.isEmpty || _done) return;
          _done = true;
          Navigator.pop(context, value);
        },
      ),
    );
  }
}

// ------------------------------------------------------------ clipboard

/// On computers, notices an Evenly code you just copied (say from WhatsApp
/// Web) and offers to import it. Phones skip this: they show a privacy
/// notice whenever an app reads the clipboard, so there it only happens
/// when you open Import yourself.
class ClipboardWatcher extends StatefulWidget {
  const ClipboardWatcher({super.key, required this.child});
  final Widget child;

  @override
  State<ClipboardWatcher> createState() => _ClipboardWatcherState();
}

class _ClipboardWatcherState extends State<ClipboardWatcher> with WidgetsBindingObserver {
  String _lastOffered = '';

  bool get _enabled => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  void initState() {
    super.initState();
    if (!_enabled) return;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted || !text.contains(syncPrefix) || text == _lastOffered || text.length > maxCodeChars) return;
    _lastOffered = text;
    final app = AppScope.of(context);
    final n = app.previewImport(text);
    if (n == null || n == 0) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 10),
        persist: false,
        content: Text('You copied an Evenly update with $n new change${n == 1 ? '' : 's'}.'),
        action: SnackBarAction(
          label: 'Import',
          onPressed: () async {
            final r = await app.importText(text);
            if (r != null && mounted) {
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GroupScreen(groupId: r.group.id)));
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
