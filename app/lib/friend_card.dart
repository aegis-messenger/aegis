import 'dart:convert';
import 'dart:typed_data';

import 'protocol.dart';

// Fixed-width keys and signature keep a single-use MLS invitation small enough
// to photograph. Reconstruct the original signed data before verifying it.
const _prefix = 'aegis:friend:1:';
const _keyBytes = 32;
const _fixedBytes = 3 * _keyBytes + 64;

String friendCode(String invitation) {
  final fields = jsonDecode(utf8.decode(base64Url.decode(invitation))) as List;
  if (fields[0] != network) {
    throw const FormatException('Different Aegis network');
  }
  final data = BytesBuilder();
  for (final index in [1, 2, 3, 5]) {
    data.add(unhex(fields[index]));
  }
  data.add(base64Decode(fields[4]));
  final code = '$_prefix${base64UrlEncode(data.takeBytes())}';
  if (code.length > 2000) {
    throw const FormatException('Invitation is too large for a QR code');
  }
  return code;
}

String invitationFromCode(String raw) {
  final code = raw.trim();
  if (!code.startsWith(_prefix) || code.length > 2000) {
    throw const FormatException('Scan a friend QR code from Aegis');
  }
  final bytes = base64Url.decode(code.substring(_prefix.length));
  if (bytes.length <= _fixedBytes) {
    throw const FormatException('Incomplete QR code');
  }
  final fields = [
    network,
    for (var i = 0; i < 3; i++)
      hex(bytes.sublist(i * _keyBytes, (i + 1) * _keyBytes)),
    base64Encode(bytes.sublist(_fixedBytes)),
    hex(bytes.sublist(3 * _keyBytes, _fixedBytes)),
  ];
  return base64UrlEncode(utf8.encode(jsonEncode(fields)));
}
