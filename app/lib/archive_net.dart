import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:socks5_proxy/socks_client.dart';

import 'archive_socket.dart';
import 'protocol.dart';
import 'node_directory.dart';
import 'localized_issue.dart';

class ArchiveUnavailable implements Exception {
  const ArchiveUnavailable();
  @override
  String toString() => 'No verified node is reachable';
}

class ArchiveNet {
  List<String> peers;
  int torPort;
  List<Tx> headers = [];
  Map<String, int> heights = {};
  String? primary;
  bool keepPushOpen = false;
  void Function()? onArchiveChanged;
  List<String> discovered = [];
  List<String> suggestedManual = [];
  Set<String> verified = {};
  bool directoryEnabled = true;
  DateTime? lastAttempt, lastUpdate;
  bool directoryFailed = false;
  Future<void>? _download;
  Iterable<String> get candidates => {
    ...peers,
    if (directoryEnabled)
      ...discovered.where(
        (p) => torPort != 0 || !Uri.parse(p).host.endsWith('.onion'),
      ),
  };

  Future<void> refreshDirectory({bool force = false}) {
    if (!directoryEnabled) return Future.value();
    if (_download != null) return _download!;
    final now = DateTime.now();
    if (!force &&
        lastAttempt != null &&
        now.difference(lastAttempt!) < directoryInterval) {
      return Future.value();
    }
    lastAttempt = now;
    return _download = _fetchDirectory().whenComplete(() => _download = null);
  }

  Future<void> _fetchDirectory() async {
    try {
      final uri = Uri.parse(directoryUrl);
      final data = await request(uri.origin, uri.path);
      final fresh = parseDirectory(data);
      suggestedManual = manualDirectoryNodes(data);
      discovered = fresh;
      lastUpdate = DateTime.now();
      directoryFailed = false;
    } catch (_) {
      directoryFailed = true;
    }
  }

  ArchiveNet(this.peers, {this.torPort = 0});

  HttpClient _client(String base) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    client.findProxy = (_) => 'DIRECT';
    if (torPort == 0 && discovered.contains(base) && !peers.contains(base)) {
      client.connectionFactory = (uri, _, _) async {
        final addresses = await InternetAddress.lookup(uri.host);
        final task = await Socket.startConnect(
          addresses.firstWhere(publicAddress),
          uri.port,
        );
        final tls = task.socket.then(
          (socket) => SecureSocket.secure(socket, host: uri.host),
        );
        return ConnectionTask.fromSocket(tls, () {
          task.cancel();
          tls.then((socket) => socket.destroy(), onError: (Object _) {});
        });
      };
    }
    if (torPort != 0) {
      SocksTCPClient.assignToHttpClient(client, [
        ProxySettings(InternetAddress.loopbackIPv4, torPort),
      ]);
    }
    return client;
  }

  final _sockets = <(String, int, bool), Future<ArchiveSocket>>{};

  Future<dynamic> request(String base, String path, [Object? post]) async {
    final url = Uri.parse(base).resolve(path);
    if (url.toString() == directoryUrl ||
        (base == 'https://api.github.com' &&
            path == '/repos/aegis-messenger/aegis/releases/latest')) {
      return _externalJson(base, url);
    }
    if (!['http', 'https', 'ws', 'wss'].contains(url.scheme) ||
        url.host.isEmpty) {
      throw const FormatException('Invalid node address');
    }
    final key = (
      base,
      torPort,
      discovered.contains(base) && !peers.contains(base),
    );
    final connection = _sockets.putIfAbsent(key, () async {
      final client = _client(base);
      try {
        final uri = url.replace(
          scheme: ['https', 'wss'].contains(url.scheme) ? 'wss' : 'ws',
          path: '/ws',
        );
        final ws = await WebSocket.connect(
          uri.toString(),
          customClient: client,
          compression: CompressionOptions.compressionOff,
        ).timeout(const Duration(seconds: 8));
        return ArchiveSocket(
          ws,
          client,
          () => _sockets.remove(key),
          (tip) {
            if (torPort == key.$2 &&
                primary == base &&
                candidates.contains(base) &&
                (headers.isEmpty || id(headers.last) != tip)) {
              onArchiveChanged?.call();
            }
          },
          retain: () =>
              keepPushOpen &&
              primary == base &&
              torPort == key.$2 &&
              candidates.contains(base),
        );
      } catch (_) {
        client.close(force: true);
        _sockets.remove(key);
        rethrow;
      }
    });
    final socket = await connection;
    return socket.request(path, post);
  }

  Future<dynamic> _externalJson(String base, Uri uri) async {
    final client = _client(base);
    try {
      if (!['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
        throw const FormatException('Invalid node address');
      }
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 12));
      final bytes = <int>[];
      await for (final part in res.timeout(const Duration(seconds: 8))) {
        bytes.addAll(part);
        if (bytes.length > (uri.toString() == directoryUrl ? 32768 : 300000)) {
          throw const FormatException('Response is too large');
        }
      }
      final data = jsonDecode(utf8.decode(bytes));
      if (res.statusCode != 200) throw StateError(data['error'].toString());
      return data;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> refresh() async {
    var sawLegacyNode = false;
    final replies = await Future.wait(
      candidates.map((peer) async {
        try {
          final info = await request(peer, '/info');
          if (info['network'] != network) return null;
          if (info['blockVersion'] != 2) {
            sawLegacyNode = true;
            return null;
          }
          final n = info['height'] as int;
          if (n < headers.length || n > 1000000) return null;
          if (n == headers.length &&
              info['tip'] ==
                  (n == 0 ? hash(utf8.encode(network)) : id(headers.last))) {
            return (peer, headers);
          }
          List<Tx> next = [];
          if (headers.isNotEmpty) {
            final overlap =
                await request(peer, '/headers/${headers.length}') as List;
            if (overlap.isNotEmpty && id(overlap.first) == id(headers.last)) {
              next = [...headers];
            }
          }
          var parent = next.isEmpty
              ? hash(utf8.encode(network))
              : id(next.last);
          while (next.length < n) {
            final page =
                await request(peer, '/headers/${next.length + 1}') as List;
            if (page.isEmpty) throw const FormatException('Incomplete chain');
            for (final raw in page) {
              if (next.length == n) break;
              final h = raw as Tx;
              final blockId = id(h);
              final legacy = h.length == 7;
              if ((!legacy && (h.length != 8 || h[7] is! int || h[7] != 2)) ||
                  (legacy && next.isNotEmpty && next.last.length == 8) ||
                  h[0] != network ||
                  h[1] != next.length + 1 ||
                  h[2] != parent ||
                  h[3] is! String ||
                  !RegExp(r'^[0-9a-f]{64}$').hasMatch(h[3]) ||
                  (h[4] != '' && !RegExp(r'^[0-9a-f]{64}$').hasMatch(h[4])) ||
                  !RegExp(r'^[0-9a-f]{64}$').hasMatch(h[5]) ||
                  h[6] is! int ||
                  h[6] < 0 ||
                  h[6] >= 9007199254740992 ||
                  !blockId.startsWith('00')) {
                throw const FormatException('Invalid work');
              }
              parent = blockId;
              next.add(h);
            }
          }
          if (parent != info['tip'] ||
              (next.length == headers.length &&
                  headers.isNotEmpty &&
                  parent != id(headers.last))) {
            return null;
          }
          return (peer, next);
        } catch (_) {
          return null;
        }
      }),
    );
    final valid = replies.nonNulls.toList()
      ..sort((a, b) => b.$2.length.compareTo(a.$2.length));
    verified = {for (final entry in valid) entry.$1};
    if (valid.isEmpty) {
      primary = null;
      if (sawLegacyNode) {
        throw LocalizedIssue(
          'Update your archive node to enable free publishing',
        );
      }
      throw const ArchiveUnavailable();
    }
    primary = valid.first.$1;
    headers = valid.first.$2;
    heights = {for (final h in headers) h[3] as String: h[1] as int};
  }

  Iterable<String> get routes => {
    if (primary != null && candidates.contains(primary)) primary!,
    ...candidates,
  };
  Future<Tx> read(String txid, {bool profileTopicRead = false}) async {
    final height = heights[txid];
    if (height == null) throw StateError('Record is awaiting confirmation');
    final expected = headers[height - 1];
    for (final peer in routes) {
      try {
        final block = await request(peer, '/block/$height') as List;
        final tx = block[1] as Tx;
        if (id(block[0]) != id(expected) ||
            id(tx) != txid ||
            tx.length != 7 ||
            tx[0] != network ||
            (tx[1] != 'put' && !(profileTopicRead && tx[1] == 'profile')) ||
            tx[4] != expected[4] ||
            !await authentic(tx[2], tx.sublist(0, 6), tx[6])) {
          continue;
        }
        return tx;
      } catch (_) {
        continue;
      }
    }
    throw LocalizedIssue(
      'No authentic record at block {height}',
      arguments: {'height': height},
    );
  }

  Future<void> publish(Tx tx) async {
    Object? last;
    for (final peer in routes.where(verified.contains)) {
      try {
        final result = await request(peer, '/submit', tx);
        if (result['id'] == id(tx)) return;
      } catch (e) {
        last = e;
      }
    }
    throw LocalizedIssue(
      'Publication deferred',
      cause: last ?? 'No nodes available',
    );
  }
}
