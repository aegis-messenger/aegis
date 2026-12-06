import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:bip39/bip39.dart' as bip39;
import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

const network = 'aegis-lab-1';
typedef Json = Map<String, dynamic>;
typedef Tx = List<dynamic>;
final _random = Random.secure();
final _ed = Ed25519();
final _dh = X25519();
final _aes = AesGcm.with256bits();
final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
Uint8List randomBytes(int n) =>
    Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));
String hex(List<int> b) =>
    b.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
Uint8List unhex(String s) {
  if (s.length.isOdd || !RegExp(r'^[0-9a-f]+$').hasMatch(s)) {
    throw const FormatException('Invalid hex');
  }
  return Uint8List.fromList([
    for (int i = 0; i < s.length; i += 2)
      int.parse(s.substring(i, i + 2), radix: 16),
  ]);
}

String hash(List<int> bytes) => hashes.sha256.convert(bytes).toString();
String id(Object obj) => hash(utf8.encode(jsonEncode(obj)));
String inbox(String account) => id(['inbox', network, account]);
String newPhrase() => bip39.entropyToMnemonic(hex(randomBytes(32)));
String botToken(String phrase) =>
    'aegis_${base64UrlEncode(unhex(bip39.mnemonicToEntropy(phrase))).replaceAll('=', '')}';

Future<String> seal(SecretKey key, List<int> bytes, String context) async =>
    base64Encode(
      (await _aes.encrypt(
        bytes,
        secretKey: key,
        aad: utf8.encode(context),
      )).concatenation(),
    );
Future<Uint8List> openBox(SecretKey key, String wire, String context) async =>
    Uint8List.fromList(
      await _aes.decrypt(
        SecretBox.fromConcatenation(
          base64Decode(wire),
          nonceLength: 12,
          macLength: 16,
        ),
        secretKey: key,
        aad: utf8.encode(context),
      ),
    );

class Account {
  final SimpleKeyPair wallet, recovery;
  final SecretKey backupKey;
  final String address, archiveKey;
  Account._(this.wallet, this.recovery, this.backupKey, this.address, this.archiveKey);
  static Future<Account> restore(String words) async {
    if (!bip39.validateMnemonic(words) || words.split(' ').length != 24) {
      throw const FormatException(
        'Enter 24 valid recovery words in the correct order',
      );
    }
    final root = SecretKey(unhex(bip39.mnemonicToEntropy(words)));
    Future<List<int>> key(String label) async => (await _hkdf.deriveKey(
      secretKey: root,
      info: utf8.encode('$network/$label'),
    )).extractBytes();
    final wallet = await _ed.newKeyPairFromSeed(await key('payments'));
    final recovery = await _dh.newKeyPairFromSeed(await key('history'));
    final backup = SecretKey(await key('backup'));
    return Account._(
      wallet,
      recovery,
      backup,
      hex((await wallet.extractPublicKey()).bytes),
      hex((await recovery.extractPublicKey()).bytes),
    );
  }

  Future<Tx> sign(String kind, String topic, String data) async {
    final parts = [network, kind, address, hex(randomBytes(16)), topic, data];
    return [
      ...parts,
      hex(
        (await _ed.sign(utf8.encode(jsonEncode(parts)), keyPair: wallet)).bytes,
      ),
    ];
  }

  Future<Tx> put(String topic, List<int> bytes) =>
      sign('put', topic, base64Encode(bytes));
  Future<String> authenticate(List<dynamic> list) async => hex(
    (await _ed.sign(utf8.encode(jsonEncode(list)), keyPair: wallet)).bytes,
  );

  // Independent recovery envelope. Each account gets its own ephemeral key.
  Future<List<String>> archiveFor(String recipientKey, Json event) async {
    final ephemeral = await _dh.newKeyPair();
    final remote = SimplePublicKey(
      unhex(recipientKey),
      type: KeyPairType.x25519,
    );
    final public = hex((await ephemeral.extractPublicKey()).bytes);
    final context = '$network/archive/$public/$recipientKey';
    final shared = await _dh.sharedSecretKey(
      keyPair: ephemeral,
      remotePublicKey: remote,
    );
    final key = await _hkdf.deriveKey(
      secretKey: shared,
      info: utf8.encode(context),
    );
    return [public, await seal(key, utf8.encode(jsonEncode(event)), context)];
  }

  Future<Json> recover(List<dynamic> envelope) async {
    final public = envelope[0] as String;
    final context = '$network/archive/$public/$archiveKey';
    final shared = await _dh.sharedSecretKey(
      keyPair: recovery,
      remotePublicKey: SimplePublicKey(unhex(public), type: KeyPairType.x25519),
    );
    final key = await _hkdf.deriveKey(
      secretKey: shared,
      info: utf8.encode(context),
    );
    return jsonDecode(utf8.decode(await openBox(key, envelope[1], context)))
        as Json;
  }
}

Future<bool> authentic(String address, List<dynamic> fields, String sig) =>
    _ed.verify(
      utf8.encode(jsonEncode(fields)),
      signature: Signature(
        unhex(sig),
        publicKey: SimplePublicKey(unhex(address), type: KeyPairType.ed25519),
      ),
    );

Future<String> signArchiveEvent(
  List<int> seed,
  String address,
  Json event,
) async {
  final key = await _ed.newKeyPairFromSeed(seed);
  return hex(
    (await _ed.sign(
      utf8.encode(jsonEncode([network, 'archive-event', address, event])),
      keyPair: key,
    )).bytes,
  );
}

Future<bool> verifyArchiveEvent(Json event) async {
  final content = Map.of(event);
  final signature = content.remove('proof');
  final author = content.remove('from');
  if (signature is! String ||
      content['issuer'] is! String ||
      author is! String) {
    return false;
  }
  return authentic(content['issuer'], [
    network,
    'archive-event',
    author,
    content,
  ], signature);
}
