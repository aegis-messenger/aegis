import 'dart:async';
import 'dart:typed_data';

import 'protocol.dart';

// Memory belongs to the current account and disappears when Android kills the
// process. Keep at most one speculative download and 32 MiB of verified video.
class VideoPreload {
  final Future<Uint8List> Function(Json) download;
  final _bytes = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List>>{};
  final _queue = <String, Json>{};
  final _retry = <String, DateTime>{};
  bool _working = false;
  int _size = 0;
  VideoPreload(this.download);
  static bool supports(Json e) => e['type'] == 'circle' || e['type'] == 'video';
  String _key(Json e) => id([e['chat'], e['from'], e['event'], e['digest']]);
  Future<Uint8List> read(Json e) {
    final key = _key(e);
    final hit = _bytes.remove(key);
    if (hit != null) {
      _bytes[key] = hit;
      return Future.value(hit);
    }
    return _pending.putIfAbsent(
      key,
      () => download(e)
          .then((bytes) {
            _bytes[key] = bytes;
            _size += bytes.length;
            while (_size > 32 * 1024 * 1024) {
              _size -= _bytes.remove(_bytes.keys.first)!.length;
            }
            return bytes;
          })
          .whenComplete(() {
            _pending.remove(key);
          }),
    );
  }

  void clearQueue() => _queue.clear();
  void visible(Json e) {
    if (!supports(e) || e['height'] == null) return;
    final k = _key(e);
    if (_bytes.containsKey(k) ||
        _pending.containsKey(k) ||
        (_retry[k]?.isAfter(DateTime.now()) ?? false)) {
      return;
    }
    if (_queue.length >= 4) _queue.remove(_queue.keys.first);
    _queue[k] = e;
    if (!_working) unawaited(_drain());
  }

  Future<void> _drain() async {
    _working = true;
    try {
      while (_queue.isNotEmpty) {
        final k = _queue.keys.first, e = _queue.remove(k)!;
        try {
          await read(e);
        } catch (_) {
          _retry.removeWhere((_, t) => t.isBefore(DateTime.now()));
          _retry[k] = DateTime.now().add(const Duration(minutes: 1));
        }
      }
    } finally {
      _working = false;
    }
  }
}
