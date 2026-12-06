import 'dart:convert';

import 'protocol.dart';

final profileTopic = id(['profiles', network]);
final _handle = RegExp(r'^[a-z][a-z0-9_]{2,31}$');
final _address = RegExp(r'^[a-f0-9]{64}$');
final _invalidName = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]');

class PublicProfile {
  final String username, name;
  final bool bot;
  final String archive;
  const PublicProfile(
    this.username,
    this.name, {
    this.bot = false,
    this.archive = '',
  });
  factory PublicProfile.create(
    String username,
    String name, {
    bool bot = false,
    String archive = '',
  }) {
    final handle = username
        .trim()
        .replaceFirst(RegExp(r'^@'), '')
        .toLowerCase();
    final display = name.trim();
    if (handle.isNotEmpty && !_handle.hasMatch(handle)) {
      throw const FormatException(
        'Use 3–32 letters (a–z), digits or underscores. Start with a letter.',
      );
    }
    if (display.isEmpty ||
        display.runes.length > 80 ||
        _invalidName.hasMatch(display)) {
      throw const FormatException(
        'Enter a name of 1–80 characters without control characters.',
      );
    }
    final key = archive.trim().toLowerCase();
    if (bot && !_address.hasMatch(key)) {
      throw const FormatException('Invalid bot archive key');
    }
    return PublicProfile(handle, display, bot: bot, archive: key);
  }
  String encode() => base64Encode(
    utf8.encode(
      jsonEncode(bot ? [username, name, true, archive] : [username, name]),
    ),
  );
  factory PublicProfile.decode(String data) {
    if (data.length > 2048) {
      throw const FormatException('Profile is too large');
    }
    final pair = jsonDecode(utf8.decode(base64Decode(data)));
    if (pair is! List ||
        (pair.length != 2 && pair.length != 4) ||
        pair[0] is! String ||
        pair[1] is! String ||
        (pair.length == 4 && pair[2] is! bool) ||
        (pair.length == 4 && pair[3] is! String)) {
      throw const FormatException('Invalid profile record');
    }
    final profile = PublicProfile.create(
      pair[0],
      pair[1],
      bot: pair.length == 4 ? pair[2] as bool : false,
      archive: pair.length == 4 ? pair[3] as String : '',
    );
    if (pair[0] != profile.username ||
        pair[1] != profile.name ||
        (pair.length == 4 && pair[3] != profile.archive)) {
      throw const FormatException('Invalid profile record');
    }
    return profile;
  }
  String get label => username.isEmpty ? name : '$name · @$username';
}

bool validRoute(dynamic value) {
  if (value is! Map || value.length != 3) return false;
  final peers = value['peers'], port = value['tor'], bridge = value['bridge'];
  if (peers is! List ||
      peers.isEmpty ||
      peers.length > 12 ||
      port is! int ||
      port < 0 ||
      port > 65535 ||
      bridge is! String ||
      bridge.length > 1500 ||
      bridge.contains(RegExp(r'[\r\n\x00]'))) {
    return false;
  }
  if (bridge.isNotEmpty &&
      (port == 0 ||
          !RegExp(r'^(obfs4|webtunnel)\s+\S+\s+\S+').hasMatch(bridge))) {
    return false;
  }
  return peers.every((s) {
    if (s is! String || s.length > 2048) return false;
    final u = Uri.tryParse(s);
    return u != null &&
        ['http', 'https', 'ws', 'wss'].contains(u.scheme) &&
        u.host.isNotEmpty &&
        u.userInfo.isEmpty;
  });
}

/// Normalizes a manually entered archive node and rejects non-origin URLs.
String? normalizeNode(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final candidate = value.contains('://') ? value : 'http://$value';
  final uri = Uri.tryParse(candidate);
  if (uri == null ||
      !['http', 'https', 'ws', 'wss'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !['', '/'].contains(uri.path) ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
    throw const FormatException('Check the node address');
  }
  final node = Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
  ).toString();
  if (!validRoute({
    'peers': [node],
    'tor': 0,
    'bridge': '',
  })) {
    throw const FormatException('Check the node address');
  }
  return node;
}

const customizationDefaults = <String, dynamic>{
  'accent': 'Jade',
  'messageSize': 16,
  'compact': false,
  'motion': true,
  'directoryEnabled': true,
};

bool validPreferences(dynamic patch) {
  if (patch is! Map || patch.isEmpty) return false;
  return patch.entries.every(
    (e) => switch (e.key) {
      'accent' => [
        'Jade',
        'Olive',
        'Ocean',
        'Violet',
        'Rose',
      ].contains(e.value),
      'messageSize' => [14, 16, 18, 20].contains(e.value) && e.value is int,
      'compact' || 'motion' || 'directoryEnabled' => e.value is bool,
      'language' => ['en', 'ru'].contains(e.value),
      'theme' => ['system', 'light', 'dark'].contains(e.value),
      'route' => validRoute(e.value),
      'blocked' =>
        e.value is List &&
            (e.value as List).every((a) => a is String && _address.hasMatch(a)),
      'block' => e.value is String && _address.hasMatch(e.value),
      _ => false,
    },
  );
}
