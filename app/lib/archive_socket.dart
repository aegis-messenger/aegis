import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ArchiveSocket {
  final WebSocket socket;
  final HttpClient client;
  final void Function() disconnected;
  final void Function(String) changed;
  final pending = <int, Completer<dynamic>>{};
  int sequence = 0;
  bool closed = false;
  Timer? idle;
  final bool Function()? retain;
  ArchiveSocket(
    this.socket,
    this.client,
    this.disconnected,
    this.changed, {
    this.retain,
  }) {
    socket.listen(_receive, onDone: close, onError: (Object _) => close());
    _idle();
  }

  void _idle() {
    idle?.cancel();
    if (pending.isEmpty) {
      idle = Timer(const Duration(seconds: 20), () {
        if (retain?.call() == true) {
          _idle();
        } else {
          close();
        }
      });
    }
  }

  void _receive(dynamic frame) {
    try {
      if (frame is! String || frame.length > 300256) {
        throw const FormatException();
      }
      final response = jsonDecode(frame);
      if (response['event'] == 'tip' &&
          response['tip'] is String &&
          RegExp(r'^[a-f0-9]{64}$').hasMatch(response['tip'])) {
        changed(response['tip']);
        return;
      }
      final id = response['id'];
      final status = response['status'];
      if (id is! int || status is! int || !pending.containsKey(id)) {
        throw const FormatException();
      }
      final data = response['data'];
      final result = pending.remove(id)!;
      if (status == 200) {
        result.complete(data);
      } else {
        result.completeError(
          StateError(
            data is Map ? data['error'].toString() : 'Archive request failed',
          ),
        );
      }
      _idle();
    } catch (_) {
      close();
    }
  }

  Future<dynamic> request(String path, Object? body) async {
    if (closed) throw const SocketException('Archive connection closed');
    final id = ++sequence;
    final result = Completer<dynamic>();
    pending[id] = result;
    idle?.cancel();
    try {
      socket.add(jsonEncode({'id': id, 'path': path, 'body': ?body}));
      return await result.future.timeout(const Duration(seconds: 12));
    } finally {
      pending.remove(id);
      if (!closed) _idle();
    }
  }

  void close() {
    if (closed) return;
    closed = true;
    idle?.cancel();
    disconnected();
    for (final waiter in pending.values) {
      waiter.completeError(const SocketException('Archive connection closed'));
    }
    pending.clear();
    unawaited(socket.close());
    client.close(force: true);
  }
}
