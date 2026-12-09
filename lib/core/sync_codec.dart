/// Turns a group's ops into short text that can travel through any chat app,
/// a file or a QR code, and back. This is the whole "network" of Evenly.
library;

import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:archive/archive.dart' show GZipEncoder;

import 'ops.dart';

const syncPrefix = 'EVENLY1:';

/// Limits that stop a hostile code from eating all memory. A real group of
/// thousands of expenses is a few MB at most.
const maxCodeChars = 8 * 1024 * 1024;
const maxUnpackedBytes = 32 * 1024 * 1024;

class SyncBundle {
  const SyncBundle(this.groupId, this.groupName, this.ops);
  final String groupId;
  final String groupName;
  final List<Op> ops;
}

String encodeBundle(SyncBundle b) {
  final json = jsonEncode({
    'v': 1,
    'g': b.groupId,
    'n': b.groupName,
    'o': [for (final op in b.ops) op.toJson()],
  });
  final packed = const GZipEncoder().encode(utf8.encode(json));
  return syncPrefix + base64Url.encode(packed).replaceAll('=', '');
}

/// Finds and decodes the first Evenly code inside any text (a pasted chat
/// message, a file's contents, a scanned QR). Returns null if there is none.
SyncBundle? decodeBundle(String text) {
  final start = text.indexOf(syncPrefix);
  if (start < 0) return null;
  final match = RegExp(r'[A-Za-z0-9_-]+').matchAsPrefix(text, start + syncPrefix.length);
  if (match == null) return null;
  var b64 = match.group(0)!;
  if (b64.length > maxCodeChars) return null;
  b64 = b64.padRight(b64.length + (4 - b64.length % 4) % 4, '=');
  try {
    final raw = _gunzipCapped(base64Url.decode(b64), maxUnpackedBytes);
    if (raw == null) return null;
    final j = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
    if (j['v'] != 1) return null;
    final ops = <Op>[];
    for (final o in j['o'] as List) {
      try {
        ops.add(Op.fromJson(Map<String, dynamic>.from(o as Map)));
      } catch (_) {
        // skip a malformed op, keep the rest
      }
    }
    return SyncBundle(j['g'] as String, (j['n'] as String?) ?? 'Group', ops);
  } catch (_) {
    return null;
  }
}

/// Unzips [data], giving up (null) as soon as the output passes [limit]
/// bytes, instead of first inflating a "zip bomb" into memory.
List<int>? _gunzipCapped(List<int> data, int limit) {
  final out = BytesBuilder(copy: false);
  var tooBig = false;
  final inner = _CappedSink(out, limit, () => tooBig = true);
  final decoder = gzip.decoder.startChunkedConversion(inner);
  const step = 16 * 1024;
  for (var i = 0; i < data.length && !tooBig; i += step) {
    decoder.add(data.sublist(i, i + step > data.length ? data.length : i + step));
  }
  if (tooBig) return null;
  decoder.close();
  return tooBig ? null : out.takeBytes();
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this.out, this.limit, this.onTooBig);
  final BytesBuilder out;
  final int limit;
  final void Function() onTooBig;
  bool _over = false;

  @override
  void add(List<int> chunk) {
    if (_over) return;
    if (out.length + chunk.length > limit) {
      _over = true;
      onTooBig();
      return;
    }
    out.add(chunk);
  }

  @override
  void close() {}
}
