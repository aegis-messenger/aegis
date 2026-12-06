import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'protocol.dart';

const _version = 1;
const _maxFile = 256 * 1024 * 1024;
const _maxSecret = 1024;
final _botSecret = RegExp(r'^aegis\.bot\.[a-f0-9]{64}$');
const transferFiles = {
  'client.box',
  'composer.box',
  'groups.db',
  'groups.db-wal',
  'groups.db-shm',
};

String transferContext(String address) => '$network/transfer/$address';

class ChatTransfer {
  final String account;
  final Uint8List deviceSecret;
  final Map<String, Uint8List> files;
  final Map<String, String> secrets;
  const ChatTransfer(this.account, this.deviceSecret, this.files, this.secrets);
}

/// A portable, phrase-encrypted copy of one account's local chat state.
/// The token file itself never leaves the device in plaintext.
Future<String> encodeChatTransfer(
  Account account,
  Uint8List deviceSecret,
  Map<String, Uint8List> files, {
  Map<String, String> secrets = const {},
}) async {
  if (deviceSecret.length != 32) {
    throw const FormatException('Invalid chat file');
  }
  final encoded = <String, String>{};
  for (final entry in files.entries) {
    if (!transferFiles.contains(entry.key) || entry.value.length > _maxFile) {
      throw const FormatException('Invalid chat file');
    }
    encoded[entry.key] = base64Encode(entry.value);
  }
  if (!encoded.containsKey('client.box') || !encoded.containsKey('groups.db')) {
    throw const FormatException('Invalid chat file');
  }
  final portableSecrets = <String, String>{};
  for (final entry in secrets.entries) {
    if (!_botSecret.hasMatch(entry.key) || entry.value.length > _maxSecret) {
      throw const FormatException('Invalid chat file');
    }
    portableSecrets[entry.key] = entry.value;
  }
  final payload = {
    'version': _version,
    'account': account.address,
    'deviceSecret': base64Encode(deviceSecret),
    'files': encoded,
    'secrets': portableSecrets,
  };
  return seal(
    account.backupKey,
    utf8.encode(jsonEncode(payload)),
    transferContext(account.address),
  );
}

Future<ChatTransfer> decodeChatTransfer(Account account, String wire) async {
  if (wire.length > _maxFile * 2) {
    throw const FormatException('Invalid chat file');
  }
  Object? data;
  try {
    data = jsonDecode(
      utf8.decode(
        await openBox(
          account.backupKey,
          wire.trim(),
          transferContext(account.address),
        ),
      ),
    );
  } catch (_) {
    throw const FormatException('Could not read the chat file');
  }
  if (data is! Map ||
      data['version'] != _version ||
      data['account'] != account.address ||
      data['deviceSecret'] is! String ||
      data['files'] is! Map) {
    throw const FormatException('This chat file belongs to another account');
  }
  final secret = base64Decode(data['deviceSecret'] as String);
  if (secret.length != 32) throw const FormatException('Invalid chat file');
  final files = <String, Uint8List>{};
  for (final entry in (data['files'] as Map).entries) {
    final name = entry.key;
    final value = entry.value;
    if (name is! String || !transferFiles.contains(name) || value is! String) {
      throw const FormatException('Invalid chat file');
    }
    final bytes = base64Decode(value);
    if (bytes.length > _maxFile) {
      throw const FormatException('Invalid chat file');
    }
    files[name] = bytes;
  }
  if (!files.containsKey('client.box') || !files.containsKey('groups.db')) {
    throw const FormatException('Invalid chat file');
  }
  final secrets = <String, String>{};
  final rawSecrets = data['secrets'];
  if (rawSecrets != null) {
    if (rawSecrets is! Map) throw const FormatException('Invalid chat file');
    for (final entry in rawSecrets.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String ||
          !_botSecret.hasMatch(key) ||
          value is! String ||
          value.length > _maxSecret) {
        throw const FormatException('Invalid chat file');
      }
      secrets[key] = value;
    }
  }
  return ChatTransfer(
    account.address,
    Uint8List.fromList(secret),
    files,
    secrets,
  );
}

/// Replaces the local account directory with the imported state.
Future<void> writeChatTransfer(Directory home, ChatTransfer transfer) async {
  await home.create(recursive: true);
  for (final entry in transfer.files.entries) {
    final file = File('${home.path}/${entry.key}');
    final next = File('${file.path}.import');
    await next.writeAsBytes(entry.value, flush: true);
    await next.rename(file.path);
  }
  for (final name in transferFiles) {
    if (transfer.files.containsKey(name)) continue;
    final stale = File('${home.path}/$name');
    if (await stale.exists()) await stale.delete();
  }
}
