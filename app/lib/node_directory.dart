import 'dart:io';

import 'protocol.dart';

const directoryUrl =
    'https://raw.githubusercontent.com/aegis-messenger/aegis-nodes/main/nodes.json';
const directoryInterval = Duration(minutes: 15);

List<String> parseDirectory(dynamic data) {
  if (data is! Map ||
      data['version'] != 1 ||
      data['network'] != network ||
      data['nodes'] is! List ||
      data['nodes'].length > 12) {
    throw const FormatException('Invalid node directory');
  }
  final nodes = <String>{};
  for (final raw in data['nodes']) {
    final uri = raw is String && raw.length <= 2048 ? Uri.tryParse(raw) : null;
    if (uri == null ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !['', '/'].contains(uri.path) ||
        uri.port < 1 ||
        uri.port > 65535) {
      throw const FormatException('Invalid node directory');
    }
    final host = uri.host;
    final onion = RegExp(r'^[a-z2-7]{56}\.onion$').hasMatch(host);
    final dns = RegExp(
      r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
    ).hasMatch(host);
    if (onion
        ? !['http', 'https'].contains(uri.scheme)
        : uri.scheme != 'https' ||
              !dns ||
              [
                'local',
                'localhost',
                'internal',
                'onion',
                'test',
                'invalid',
                'arpa',
              ].contains(host.split('.').last)) {
      throw const FormatException('Invalid node directory');
    }
    nodes.add(uri.origin);
  }
  return nodes.toList();
}

// These operators have no TLS endpoint. Show the address for an explicit
// manual route selection, but never connect to it during directory refresh.
List<String> manualDirectoryNodes(dynamic data) {
  final values = data['manualNodes'] ?? const [];
  if (values is! List || data['nodes'].length + values.length > 12) {
    throw const FormatException('Invalid node directory');
  }
  final nodes = <String>{};
  for (final value in values) {
    final uri = value is String && value.length <= 2048
        ? Uri.tryParse(value)
        : null;
    final ip = uri == null ? null : InternetAddress.tryParse(uri.host);
    if (uri == null ||
        uri.scheme != 'http' ||
        ip == null ||
        ip.type != InternetAddressType.IPv4 ||
        ip.address != uri.host ||
        !publicAddress(ip) ||
        uri.port < 1 ||
        uri.port > 65535 ||
        (value != uri.origin && value != '${uri.origin}/')) {
      throw const FormatException('Invalid manual node');
    }
    nodes.add(uri.origin);
  }
  return nodes.toList();
}

// Resolve public directory hosts before connecting and pin the resulting IP for this socket.
bool publicAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (b.length == 16) {
    return (b[0] & 0xe0) == 0x20 &&
        !(b[0] == 0x20 && b[1] == 1 && b[2] == 0x0d && b[3] == 0xb8);
  }
  return ![0, 10, 127].contains(b[0]) &&
      b[0] < 224 &&
      !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
      !(b[0] == 169 && b[1] == 254) &&
      !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
      !(b[0] == 192 && [0, 168].contains(b[1])) &&
      !(b[0] == 198 && [18, 19].contains(b[1]));
}
