import 'video_preload.dart';
import 'composer_store.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart'
    show SecretKey, SecretBoxAuthenticationError;
import 'package:openmls/openmls.dart';

import 'account_data.dart';
import 'chat_transfer.dart';
import 'sticker_data.dart';
import 'friend_card.dart';
import 'archive_net.dart';
import 'localized_issue.dart';
import 'node_directory.dart';
import 'protocol.dart';

final suite = MlsCiphersuite.mls128DhkemX25519Aes128GcmSha256Ed25519;
final config = MlsGroupConfig.defaultConfig(ciphersuite: suite);
const chunkSize = 96 * 1024;
const maxMedia = 16 * 1024 * 1024;

class Messenger {
  final Account account;
  final MlsEngine engine;
  final Directory home;
  final SecretKey localKey;
  final Uint8List deviceSecret;
  final Json state;
  final ArchiveNet net;
  late final composer = ComposerStore(home, localKey, account.address);
  final _local = <String, Json>{}; // keyed by self envelope tx ID
  final _publishedIntents = <String>{};
  final failedIntents = <String>{};
  String? _promoting;
  late final videos = VideoPreload(media);
  void Function()? onSyncHeaders;
  Future<void>? _syncing;
  Future<void> Function()? onSyncSaved;
  List<Json> provisional = [];
  final _ids = Expando<String>();
  String txId(Tx tx) => _ids[tx] ??= id(tx);
  int get pendingCount =>
      composer.staged
          .where((e) => !_publishedIntents.contains(e["event"]))
          .length +
      out.where((t) => !net.heights.containsKey(txId(t))).length;
  Messenger._(
    this.account,
    this.engine,
    this.home,
    this.localKey,
    this.deviceSecret,
    this.state,
    this.net,
  );
  static Future<Messenger> load(
    String phrase,
    Directory home,
    Uint8List deviceSecret,
    List<String> defaults, {
    String localTheme = 'system',
    String localLanguage = 'en',
  }) async {
    await home.create(recursive: true);
    final account = await Account.restore(phrase);
    final localKey = SecretKey(deviceSecret);
    final file = File('${home.path}/client.box');
    Json state;
    if (await file.exists()) {
      state = jsonDecode(
        utf8.decode(
          await openBox(
            localKey,
            await file.readAsString(),
            'local/${account.address}',
          ),
        ),
      );
    } else {
      final pair = MlsSignatureKeyPair.generate(ciphersuite: suite);
      state = {
        'deviceSeed': base64Encode(pair.privateKey()),
        'device': hex(pair.publicKey()),
        'signer': base64Encode(
          serializeSigner(
            ciphersuite: suite,
            privateKey: pair.privateKey(),
            publicKey: pair.publicKey(),
          ),
        ),
        'out': [],
        'records': <String, dynamic>{},
        'processed': <String, dynamic>{},
        'peers': defaults,
        'tor': 0,
        'headers': [],
        'blocked': [],
      };
    }
    final engine = await MlsEngine.create(
      dbPath: '${home.path}/groups.db',
      encryptionKey: deviceSecret,
    );
    final net = ArchiveNet(
      List<String>.from(state['peers']),
      torPort: state['tor'],
    );
    final cached = state['directoryCache'];
    if (cached is Map && cached['time'] is int) {
      try {
        final directory = {
          'version': 1,
          'network': network,
          'nodes': cached['nodes'],
          'manualNodes': cached['manualNodes'],
        };
        final discovered = parseDirectory(directory);
        net.suggestedManual = manualDirectoryNodes(directory);
        net.discovered = discovered;
        net.lastUpdate = DateTime.fromMillisecondsSinceEpoch(cached['time']);
      } on FormatException {
        /* A fresh directory replaces invalid cache data. */
      }
    }
    net.headers = List<Tx>.from(state['headers']);
    net.heights = {for (final h in net.headers) h[3] as String: h[1] as int};
    final model = Messenger._(
      account,
      engine,
      home,
      localKey,
      deviceSecret,
      state,
      net,
    );
    await model.composer.load();
    // Rebuild from the existing signed outbox, including pre-preview messages.
    // Keep references to confirmed records for chain rollback without storing
    // an additional plaintext copy on disk.
    final topic = inbox(account.address);
    for (final tx in model.out) {
      if (tx[1] != 'put' || tx[4] != topic) continue;
      final k = id(tx);
      Json? e = model.records[k];
      if (e == null) {
        final wire = jsonDecode(utf8.decode(base64Decode(tx[5]))) as List;
        e = await account.recover(wire);
        e['from'] = account.address;
        if (!await model.verifyEvent(e)) continue;
      }
      if (e['event'] is String) {
        model._local[k] = e;
        model._publishedIntents.add(e['event']);
      }
    }
    model.initPreferences(localTheme, localLanguage);
    model.applyPreferences();
    if (state['profileRecords'] != null &&
        net.headers
            .where((h) => h[4] == profileTopic)
            .every((h) => (state['profileRecords'] as Map).containsKey(h[3]))) {
      await model.loadProfiles();
    }
    await model.save();
    return model;
  }

  /// Encrypts the local chat database with the account's recovery phrase so
  /// the same chats can be opened by a newer Aegis build on another device.
  Future<String> exportTransfer({Map<String, String> secrets = const {}}) async {
    final files = <String, Uint8List>{};
    for (final name in transferFiles) {
      final file = File('${home.path}/$name');
      if (await file.exists()) files[name] = await file.readAsBytes();
    }
    return encodeChatTransfer(
      account,
      deviceSecret,
      files,
      secrets: secrets,
    );
  }

  static Future<ChatTransfer> importTransfer(
    String phrase,
    Directory home,
    String wire,
  ) async {
    final account = await Account.restore(phrase);
    final transfer = await decodeChatTransfer(account, wire);
    await writeChatTransfer(home, transfer);
    return transfer;
  }

  Future<void> _saving = Future.value();
  Future<void> save() {
    final write = _saving.then((_) => _writeState());
    _saving = write.catchError((Object _) {});
    return write;
  }

  Future<void> _writeState() async {
    if (net.lastUpdate != null) {
      state['directoryCache'] = {
        'time': net.lastUpdate!.millisecondsSinceEpoch,
        'nodes': net.discovered,
        'manualNodes': net.suggestedManual,
      };
    }
    final path = '${home.path}/client.box';
    final file = File('$path.next');
    await file.writeAsString(
      await seal(
        localKey,
        utf8.encode(jsonEncode(state)),
        'local/${account.address}',
      ),
      flush: true,
    );
    await file.rename(path);
  }

  Uint8List get signer => base64Decode(state['signer']);
  Json get me => {
    'account': account.address,
    'archive': account.archiveKey,
    'device': state['device'],
  };
  List<Tx> get out => List<Tx>.from(state['out']);
  Json get records => state['records'] as Json;
  Object? _eventVersion;
  List<Json> _events = [];
  final _byChat = <String, List<Json>>{};
  final _groupIndex = <String, Json>{};
  final _folders = <String, String>{};
  final _pendingByChat = <String, List<Json>>{};
  void _index() {
    final version = (
      net.headers.length,
      net.headers.lastOrNull,
      records.length,
      jsonEncode(state['blocked']),
      _local.length,
    );
    if (version == _eventVersion) return;
    _eventVersion = version;
    _events = _readEvents();
    _byChat.clear();
    _groupIndex.clear();
    _folders.clear();
    for (final e in _events) {
      final chat = e['chat'];
      if (chat is! String) continue;
      (_byChat[chat] ??= []).add(e);
      if (e['type'] == 'group' &&
          e['from'] == e['owner'] &&
          chat == id([e['owner'], e['gid']])) {
        _groupIndex[chat] = e;
      }
      if (e['type'] == 'folder' && e['from'] == account.address) {
        _folders[chat] = e['name'];
      }
    }
    _pendingByChat.clear();
    for (final entry in _local.entries) {
      if (!net.heights.containsKey(entry.key) ||
          !records.containsKey(entry.key)) {
        (_pendingByChat[entry.value['chat']] ??= []).add(entry.value);
      }
    }
  }

  List<Json> get events {
    _index();
    return _events;
  }

  List<Json> _readEvents() {
    final ownTopic = inbox(account.address);
    return [
      for (final h in net.headers)
        if (h[4] == ownTopic &&
            records.containsKey(h[3]) &&
            !(state['blocked'] as List).contains(records[h[3]]['from']))
          {...records[h[3]] as Json, 'height': h[1], 'tx': h[3]},
    ];
  }

  static const devicePlatforms = {
    'linux',
    'macos',
    'windows',
    'ios',
    'android',
    'fuchsia',
  };
  List<Json> get sessions {
    final devices = <String, Json>{};
    for (final e in events) {
      if (e['from'] != account.address || e['issuer'] is! String) continue;
      final device = devices.putIfAbsent(
        e['issuer'],
        () => {'issuer': e['issuer']},
      );
      device['height'] = e['height'];
      if (devicePlatforms.contains(e['platform'])) {
        device['platform'] = e['platform'];
      }
    }
    final current =
        devices.remove(state['device']) ?? {'issuer': state['device']};
    current['platform'] = Platform.operatingSystem;
    final others = devices.values.toList()
      ..sort((a, b) => (b['height'] as int).compareTo(a['height']));
    return [current, ...others];
  }

  // An invitation defines the group creator. Only that account may revise the roster.
  Map<String, Json> get groups {
    _index();
    return Map.unmodifiable(_groupIndex);
  }

  List<Json> history(String chat) {
    _index();
    final seen = <(String, String)>{};
    bool fresh(Json e) => seen.add((e['from'] as String, e['event'] as String));
    final rows = <Json>[];
    Set<String> allowed = {};
    for (final e in _byChat[chat] ?? <Json>[]) {
      if (e['type'] == 'group' &&
          e['from'] == e['owner'] &&
          chat == id([e['owner'], e['gid']])) {
        allowed = {
          for (final m in e['members']) "${m['account']}/${m['device']}",
        };
      } else if (allowed.contains("${e['from']}/${e['issuer']}") &&
          [
            'text',
            'botText',
            'voice',
            'circle',
            'video',
            'gif',
            'sticker',
            'reaction',
          ].contains(e['type']) &&
          fresh(e)) {
        rows.add(e);
      }
    }
    for (final e in [
      ...?_pendingByChat[chat],
      ...composer.staged,
      ...provisional,
    ]) {
      if (e['chat'] == chat &&
          allowed.contains("${e['from']}/${e['issuer']}") &&
          [
            'text',
            'botText',
            'voice',
            'circle',
            'video',
            'gif',
            'sticker',
            'reaction',
          ].contains(e['type']) &&
          fresh(e)) {
        rows.add(e);
      }
    }
    return rows;
  }

  int unread(String chat) {
    final cursor = composer.cursor(chat);
    var count = 0;
    for (final e in history(chat).reversed) {
      if (e['tx'] == null) continue;
      if (e['tx'] == cursor) break;
      if (e['from'] != account.address && e['type'] != 'reaction') count++;
    }
    return count;
  }

  String folder(String chat) {
    _index();
    return _folders[chat] ?? '';
  }

  final profiles = <String, PublicProfile>{};
  String? addressFor(String username) {
    final handle = username.trim().toLowerCase().replaceFirst(
      RegExp(r'^@'),
      '',
    );
    if (handle.isEmpty) return null;
    return profiles.entries
        .where((e) => e.value.username == handle)
        .firstOrNull
        ?.key;
  }

  bool isBotChat(Json group) => group['bot'] == true;

  /// A bot is an ordinary account that publishes a bot profile. Its operator
  /// receives a token and runs the public Bot API on their own server.
  Future<String> startBot(String address) async {
    final profile = profiles[address];
    if (profile == null || !profile.bot) {
      throw const FormatException('This account is not a bot');
    }
    if (profile.archive.length != 64) {
      throw const FormatException('This bot has no archive key');
    }
    for (final group in groups.values) {
      if (directPeer(group) == address && deviceInChat(group)) {
        return group['chat'];
      }
    }
    final gid = hex(randomBytes(32));
    final chat = id([account.address, gid]);
    final members = [
      me,
      {'account': address, 'archive': profile.archive, 'device': address},
    ];
    final txs = await envelopes({
      'type': 'group',
      'bot': true,
      'direct': true,
      'name': profile.label,
      'owner': account.address,
      'gid': gid,
      'chat': chat,
      'members': members,
    }, members);
    await enqueue(txs);
    return chat;
  }

  String _contactTopic(String address) => id([network, 'contact-key', address]);

  Future<(String, String)?> _contactKey(String address) async {
    final topic = _contactTopic(address);
    for (final header in net.headers.reversed.where((h) => h[4] == topic)) {
      final tx = await net.read(header[3]);
      if (tx[2] == address &&
          tx[5] is String &&
          (tx[5] as String).length == 44) {
        final bytes = base64Decode(tx[5]);
        if (bytes.length == 32) return (hex(bytes), header[3] as String);
      }
    }
    return null;
  }

  Future<void> _ensureContactKey() async {
    final username = profiles[account.address]?.username;
    if (username == null ||
        username.isEmpty ||
        net.heights.containsKey(state['contactKeyId'])) {
      return;
    }
    final existing = await _contactKey(account.address);
    if (existing?.$1 == account.archiveKey) {
      state['contactKeyId'] = existing!.$2;
      return;
    }
    final tx = await account.put(
      _contactTopic(account.address),
      unhex(account.archiveKey),
    );
    await net.publish(tx);
    state['contactKeyId'] = id(tx);
    await net.refresh();
    state['headers'] = net.headers;
  }

  Iterable<Json> _requests({required bool incoming}) {
    final peers = groups.values.where(deviceInChat).map(directPeer).toSet();
    final confirmed = events;
    final declined = {
      for (final e in confirmed.where((e) => e['type'] == 'contactDeclined'))
        (e['chat'], e['from'], e['request']),
    };
    return confirmed.where((e) {
      if (e['type'] != 'contactRequest') return false;
      final peer = incoming ? e['from'] : e['chat'];
      final principal = incoming ? e['chat'] : e['from'];
      return principal == account.address &&
          peer != account.address &&
          !peers.contains(peer) &&
          !declined.contains((e['from'], e['chat'], id([e['code']])));
    });
  }

  Iterable<Json> get contactRequests => _requests(incoming: true);
  Iterable<Json> get sentRequests => _requests(incoming: false);

  Future<void> declineContact(Json request) async {
    final sender = await inspectFriend(request['code']);
    if (sender['account'] != request['from'] ||
        request['chat'] != account.address) {
      throw const FormatException('Invalid invitation signature');
    }
    await enqueue(
      await envelopes(
        {
          'type': 'contactDeclined',
          'chat': sender['account'],
          'request': id([request['code']]),
        },
        [me, sender],
      ),
    );
    await sync();
  }

  Future<String?> requestContact(
    String username,
    String expectedAddress,
  ) async {
    await sync();
    final peer = addressFor(username);
    if (peer == null || peer != expectedAddress) {
      throw const FormatException('Username changed');
    }
    if (peer == account.address) {
      throw const FormatException('This is your own account');
    }
    if ((state['blocked'] as List).contains(peer)) {
      throw const FormatException('This account is blocked');
    }
    if (profiles[peer]?.bot == true) return startBot(peer);
    for (final group in groups.values) {
      if (directPeer(group) == peer && deviceInChat(group)) {
        return group['chat'];
      }
    }
    for (final request in contactRequests) {
      if (request['from'] == peer) return acceptContact(request);
    }
    if (sentRequests.any(
      (e) => e['issuer'] == state['device'] && e['chat'] == peer,
    )) {
      return null;
    }
    final key = await _contactKey(peer);
    if (key == null) {
      throw const FormatException(
        'This contact needs to open Aegis 0.2.1 or later',
      );
    }
    final code = friendCode(await invite());
    await enqueue(
      await envelopes(
        {'type': 'contactRequest', 'chat': peer, 'code': code},
        [
          me,
          {'account': peer, 'archive': key.$1},
        ],
      ),
    );
    await sync();
    return null;
  }

  Future<String> acceptContact(Json request) async {
    final code = request['code'] as String;
    if ((await inspectFriend(code))['account'] != request['from'] ||
        request['chat'] != account.address) {
      throw const FormatException('Invalid invitation signature');
    }
    final chat = await addFriend(code);
    await sync();
    return chat;
  }

  bool _awaitingPeer(String peer) => sentRequests.any(
    (e) => e['issuer'] == state['device'] && e['chat'] == peer,
  );

  bool _autoAccepting = false;
  /// Direct user chats need no visible invitation or confirmation step. When
  /// both sides write at once, the lexicographically smaller address creates
  /// the group, so only one chat is produced.
  Future<void> _autoAcceptContacts() async {
    if (_autoAccepting) return;
    _autoAccepting = true;
    try {
      for (final request in contactRequests.toList()) {
        final peer = request['from'] as String;
        if (groups.values.any(
          (g) => directPeer(g) == peer && deviceInChat(g),
        )) {
          continue;
        }
        if (_awaitingPeer(peer) && account.address.compareTo(peer) > 0) {
          continue;
        }
        try {
          await addFriend(request['code'] as String);
        } catch (_) {
          // Keep the request for the next sync instead of losing it.
        }
      }
    } finally {
      _autoAccepting = false;
    }
  }

  Future<void> publishProfile(String name, String username) async {
    final profile = PublicProfile.create(username, name);
    await net.refresh();
    await loadProfiles();
    final owner = addressFor(profile.username);
    if (owner != null && owner != account.address) {
      throw const FormatException('This username is already taken');
    }
    final old = profiles[account.address];
    if (old?.name == profile.name && old?.username == profile.username) return;
    final tx = await account.sign('profile', profileTopic, profile.encode());
    await net.publish(tx);
    await net.refresh();
    await loadProfiles();
    state['headers'] = net.headers;
    await save();
    await _ensureContactKey();
    if (!net.heights.containsKey(txId(tx))) {
      throw StateError('The node has not confirmed the profile yet');
    }
  }

  Future<void> loadProfiles() async {
    final cache =
        state.putIfAbsent('profileRecords', () => <String, dynamic>{}) as Map;
    final next = <String, PublicProfile>{};
    final handles = <String, String>{};
    for (final h in net.headers.where((h) => h[4] == profileTopic)) {
      final key = h[3] as String;
      if (!cache.containsKey(key)) {
        final tx = await net.read(key, profileTopicRead: true);
        cache[key] = tx[1] == 'profile' ? [tx[2], tx[5]] : null;
      }
      final row = cache[key];
      if (row is! List) continue;
      final address = row[0] as String;
      final PublicProfile p;
      try {
        p = PublicProfile.decode(row[1]);
      } on FormatException {
        continue;
      }
      final owner = handles[p.username];
      if (owner != null && owner != address) continue;
      handles.remove(next[address]?.username);
      if (p.username.isNotEmpty) handles[p.username] = address;
      next[address] = p;
    }
    profiles
      ..clear()
      ..addAll(next);
  }

  Json get route => {
    'peers': state['peers'],
    'tor': state['tor'],
    'bridge': state['bridge'] ?? '',
  };

  // Baseline for legacy installations and for rollback of the first preference record.
  void initPreferences(String localTheme, [String localLanguage = 'en']) {
    state.putIfAbsent(
      'prefsBase',
      () => <String, dynamic>{
        'theme': localTheme,
        'route': route,
        'blocked': List.of(state['blocked']),
      },
    );
    (state['prefsBase'] as Map).putIfAbsent(
      'language',
      () => localLanguage == 'ru' ? 'ru' : 'en',
    );
  }

  Future<void> updatePreferences(Json patch) async {
    if (!validPreferences(patch)) {
      throw const FormatException('Invalid settings');
    }
    initPreferences(state['theme'] ?? 'system');
    final txs = await envelopes(
      {'type': 'preferences', 'chat': account.address, 'settings': patch},
      [me],
    );
    (state['preferenceEdits'] ??= <String, dynamic>{})[id(txs.single)] = patch;
    (state['out'] as List).addAll(txs);
    applyPreferences();
    await save();
  }

  void applyPreferences() {
    final base = state['prefsBase'];
    if (base == null) return;
    final prefs = {
      ...customizationDefaults,
      ...Map<String, dynamic>.from(base),
    };
    final blocked = Set<String>.from(prefs['blocked']);
    void apply(Map patch) {
      if (patch.containsKey('blocked')) {
        blocked
          ..clear()
          ..addAll(List<String>.from(patch['blocked']));
      }
      if (patch['block'] != null) blocked.add(patch['block']);
      for (final k in customizationDefaults.keys) {
        if (patch.containsKey(k)) prefs[k] = patch[k];
      }
      if (patch['language'] != null) prefs['language'] = patch['language'];
      if (patch['theme'] != null) prefs['theme'] = patch['theme'];
      if (patch['route'] != null) prefs['route'] = patch['route'];
    }

    for (final h in net.headers) {
      final e = records[h[3]];
      if (e?['type'] == 'preferences' && e['from'] == account.address) {
        apply(e['settings']);
      }
    }
    final edits = state['preferenceEdits'] as Map?;
    if (edits != null) {
      for (final entry in edits.entries) {
        if (!net.heights.containsKey(entry.key)) apply(entry.value);
      }
    }
    for (final k in customizationDefaults.keys) {
      state[k] = prefs[k];
    }
    net.directoryEnabled = prefs['directoryEnabled'];
    if (!net.candidates.contains(net.primary)) net.primary = null;
    state['language'] = prefs['language'];
    state['theme'] = prefs['theme'];
    state['blocked'] = blocked.toList();
    final updated = prefs['route'] as Map;
    if (jsonEncode(updated) != jsonEncode(route)) {
      state.addAll(Map<String, dynamic>.from(updated));
      net.peers = List<String>.from(updated['peers']);
      net.torPort = updated['tor'];
      net.primary = null;
    }
  }

  Future<void> archiveMissingPreferences() async {
    final keys = <String>{};
    bool introduced = false;
    for (final h in net.headers) {
      final e = records[h[3]];
      if (e?['from'] == account.address &&
          e?['issuer'] == state['device'] &&
          devicePlatforms.contains(e?['platform'])) {
        introduced = true;
      }
      if (e?['type'] == 'preferences' && e['from'] == account.address) {
        keys.addAll((e['settings'] as Map).keys.cast<String>());
      }
    }
    final missing = <String, dynamic>{
      for (final k in customizationDefaults.keys)
        if (!keys.contains(k)) k: state[k] ?? customizationDefaults[k],
      if (!keys.contains('language')) 'language': state['language'] ?? 'en',
      if (!keys.contains('theme')) 'theme': state['theme'] ?? 'system',
      if (!keys.contains('route') && validRoute(route)) 'route': route,
      if (!keys.contains('blocked')) 'blocked': state['blocked'],
    };
    if ((missing.isEmpty && introduced) ||
        net.primary == null ||
        out.any((tx) => tx[1] != 'pay' && !net.heights.containsKey(txId(tx)))) {
      return;
    }
    if (missing.isNotEmpty) {
      await updatePreferences(missing);
    } else {
      await enqueue(
        await envelopes({'type': 'session', 'chat': account.address}, [me]),
      );
    }
  }

  Future<String> invite() async {
    final kp = await engine.createKeyPackage(
      ciphersuite: suite,
      signerBytes: signer,
      credentialIdentity: utf8.encode(account.address),
      signerPublicKey: unhex(state['device']),
    );
    final card = [
      network,
      account.address,
      account.archiveKey,
      state['device'],
      base64Encode(kp.keyPackageBytes),
    ];
    return base64UrlEncode(
      utf8.encode(jsonEncode([...card, await account.authenticate(card)])),
    );
  }

  Future<Json> contact(String invitation) async {
    final c =
        jsonDecode(utf8.decode(base64Url.decode(invitation.trim()))) as List;
    if (c.length != 6 ||
        c[0] != network ||
        !await authentic(c[1], c.sublist(0, 5), c[5])) {
      throw const FormatException('Invalid invitation signature');
    }
    return {'account': c[1], 'archive': c[2], 'device': c[3], 'kp': c[4]};
  }

  Future<Json> inspectFriend(String code) async {
    final friend = await contact(invitationFromCode(code));
    if (friend['account'] == account.address) {
      throw const FormatException('This is your own account’s QR code');
    }
    if ((state['blocked'] as List).contains(friend['account'])) {
      throw const FormatException('This account is blocked');
    }
    return friend;
  }

  String? directPeer(Json g) {
    if (g['direct'] != true) return null;
    final members = (g['members'] as List).map((m) => m['account']).toSet();
    if (members.length != 2 || !members.remove(account.address)) return null;
    return members.single as String;
  }

  String chatTitle(Json g, {String contactLabel = 'Contact'}) {
    final peer = directPeer(g);
    if (peer == null) return g['name'];
    return profiles[peer]?.label ?? '$contactLabel ${peer.substring(0, 10)}';
  }

  bool deviceInChat(Json group) =>
      (group['members'] as List).any(
        (member) => member['device'] == state['device'],
      ) &&
      state['rejoin']?[group['gid']] != true;

  Future<String> addFriend(String code) async {
    final peer = (await inspectFriend(code))['account'] as String;
    for (final group in groups.values) {
      if (directPeer(group) == peer && deviceInChat(group)) {
        return group['chat'];
      }
    }
    final pending = state['pendingFriends']?[peer];
    if (pending != null && !groups.containsKey(pending)) return pending;
    return _createChat('Direct chat', [invitationFromCode(code)], friend: peer);
  }

  Future<List<Tx>> envelopes(Json payload, List members) async {
    final event = {
      ...payload,
      'issuer': state['device'],
      if (payload['chat'] == account.address)
        'platform': Platform.operatingSystem,
    };
    event['proof'] = await signArchiveEvent(
      base64Decode(state['deviceSeed']),
      account.address,
      event,
    );
    final txs = <Tx>[];
    final seen = <String>{};
    for (final m in members) {
      if (!seen.add(m['account'])) continue;
      final wire = await account.archiveFor(m['archive'], event);
      final tx = await account.put(
        inbox(m['account']),
        utf8.encode(jsonEncode(wire)),
      );
      (state['relayIds'] ??= <String, dynamic>{})[id(tx)] = true;
      txs.add(tx);
    }
    return txs;
  }

  Future<void> enqueue(List<Tx> txs) async {
    (state['out'] as List).addAll(txs);
    await save();
  }

  Future<String> createChat(String name, List<String> invitations) =>
      _createChat(name, invitations);

  Future<String> _createChat(
    String name,
    List<String> invitations, {
    String? friend,
  }) async {
    if (name.trim().isEmpty || name.length > 120 || invitations.length > 16) {
      throw const FormatException('Enter a chat name and up to 16 invitations');
    }
    final peers = await Future.wait(invitations.map(contact));
    if ({state['device'], ...peers.map((p) => p['device'])}.length !=
        peers.length + 1) {
      throw const FormatException('Device already added');
    }
    final gid = (await engine.createGroup(
      config: config,
      signerBytes: signer,
      credentialIdentity: utf8.encode(account.address),
      signerPublicKey: unhex(state['device']),
    )).groupId;
    final add = peers.isEmpty
        ? null
        : await engine.addMembers(
            groupIdBytes: gid,
            signerBytes: signer,
            keyPackagesBytes: peers.map((p) => base64Decode(p['kp'])).toList(),
          );
    final members = [me, ...peers.map((p) => Map.of(p)..remove('kp'))];
    final chat = id([account.address, hex(gid)]);
    final txs = await envelopes({
      'type': 'group',
      if (friend != null) ...{
        'direct': true,
        'friendCode': friendCode(invitations.single),
      },
      'name': name,
      'owner': account.address,
      'gid': hex(gid),
      'chat': chat,
      'members': members,
      if (add != null) 'welcome': base64Encode(add.welcome),
    }, members);
    if (friend != null) {
      (state['pendingFriends'] ??= <String, dynamic>{})[friend] = chat;
    }
    await enqueue(txs);
    return chat;
  }

  Future<void> membership(
    Json group, {
    String? addCard,
    String? removeDevice,
  }) async {
    if (group['owner'] != account.address) {
      throw StateError('The chat creator’s device is required');
    }
    final gid = unhex(group['gid']);
    final old = List<Json>.from(group['members']);
    List<Json> next = [...old];
    String? welcome;
    late Uint8List commit;
    if (addCard != null) {
      final member = await contact(addCard);
      if (group['direct'] == true) {
        final friend = await contact(invitationFromCode(group['friendCode']));
        if (member['account'] != group['owner'] &&
            member['account'] != friend['account']) {
          throw const FormatException(
            'Create a group chat to add a third participant',
          );
        }
      }
      if (next.any((m) => m['device'] == member['device'])) {
        throw StateError('Device is already in this chat');
      }
      final add = await engine.addMembers(
        groupIdBytes: gid,
        signerBytes: signer,
        keyPackagesBytes: [base64Decode(member['kp'])],
      );
      welcome = base64Encode(add.welcome);
      commit = add.commit;
      next.add(Map.of(member)..remove('kp'));
    } else {
      if (removeDevice == state['device']) {
        throw StateError('You cannot revoke the creator’s current device');
      }
      final members = await engine.groupMembers(groupIdBytes: gid);
      final victim = members.singleWhere(
        (m) => hex(m.signatureKey) == removeDevice,
      );
      commit = (await engine.removeMembers(
        groupIdBytes: gid,
        signerBytes: signer,
        memberIndices: [victim.index],
      )).commit;
      next.removeWhere((m) => m['device'] == removeDevice);
    }
    final event = {
      'type': 'group',
      'name': group['name'],
      if (group['direct'] == true) ...{
        'direct': true,
        'friendCode': group['friendCode'],
      },
      'owner': group['owner'],
      'chat': group['chat'],
      'gid': group['gid'],
      'members': next,
      'commit': base64Encode(commit),
      'welcome': ?welcome,
    };
    await enqueue(await envelopes(event, [...old, ...next]));
  }

  Future<void> setFolder(String chat, String name) async => enqueue(
    await envelopes({'type': 'folder', 'chat': chat, 'name': name}, [me]),
  );

  Future<String> queueText(Json group, String text, {String? reply}) async {
    if (text.trim().isEmpty || utf8.encode(text).length > 4096) {
      throw const FormatException('Text is limited to 4096 bytes');
    }
    if (!deviceInChat(group)) throw StateError('Device is not in this chat');
    final event = hex(randomBytes(16));
    await composer.stage({
      'event': event,
      'from': account.address,
      'issuer': state['device'],
      'chat': group['chat'],
      'type': 'text',
      'body': text,
      'target': ?reply,
      'sentAt': DateTime.now().millisecondsSinceEpoch,
      'roster': id(group['members']),
    });
    return event;
  }

  Future<bool> discardFailed(String event) async {
    if (!failedIntents.contains(event) ||
        _promoting == event ||
        _publishedIntents.contains(event)) {
      return false;
    }
    await composer.remove(event);
    failedIntents.remove(event);
    return true;
  }

  Future<void> _promote() async {
    final held = <String>{};
    for (final intent in composer.staged) {
      final event = intent['event'] as String;
      final chat = intent['chat'] as String;
      if (held.contains(chat)) continue;
      if (!_publishedIntents.contains(event)) {
        if (failedIntents.contains(event)) {
          held.add(chat);
          continue;
        }
        final group = groups[chat];
        _promoting = event;
        try {
          if (group == null || id(group['members']) != intent['roster']) {
            throw StateError('Chat membership changed');
          }
          await send(
            group,
            'text',
            intent['body'],
            target: intent['target'],
            intent: intent,
          );
        } catch (_) {
          failedIntents.add(event);
          held.add(chat);
          continue;
        } finally {
          _promoting = null;
        }
      }
      await composer.remove(event);
    }
  }

  Future<void> send(
    Json group,
    String kind,
    String body, {
    Uint8List? bytes,
    String? target,
    Json? intent,
    String? stickerPng,
    String? photo,
    String? caption,
    int? durationMs,
    List<int>? levels,
  }) async {
    if (kind == 'sticker' &&
        (bytes != null || !validSticker(body, stickerPng))) {
      throw const FormatException('Invalid sticker');
    }
    if (bytes == null &&
        (body.trim().isEmpty || utf8.encode(body).length > 4096)) {
      throw const FormatException('Text is limited to 4096 bytes');
    }
    if (bytes != null && (bytes.isEmpty || bytes.length > maxMedia)) {
      throw const FormatException('Choose a file between 1 byte and 16 MiB');
    }
    if (group['bot'] == true) {
      if (kind != 'text' || bytes != null) {
        throw const FormatException('Bots accept text messages only');
      }
      final event = intent?['event'] ?? hex(randomBytes(16));
      final content = <String, dynamic>{
        'chat': group['chat'],
        'gid': group['gid'],
        'type': 'botText',
        'bot': true,
        'body': body,
        'event': event,
        'device': state['device'],
        'target': ?target,
        'sentAt':
            intent?['sentAt'] ?? DateTime.now().toUtc().millisecondsSinceEpoch,
      };
      final txs = await envelopes(content, group['members']);
      await enqueue(txs);
      final own = txs.firstWhere((tx) => tx[4] == inbox(account.address));
      _local[id(own)] = {
        ...content,
        'issuer': state['device'],
        'from': account.address,
      };
      _publishedIntents.add(event);
      return;
    }
    final gid = unhex(group['gid']);
    if ((state['rejoin'] as Map?)?.containsKey(group['gid']) == true) {
      throw StateError('Create a new invitation after the membership rollback');
    }
    final actual = await engine.groupMembers(groupIdBytes: gid);
    final roster = List<Json>.from(group['members']);
    if (!roster.any((m) => m['device'] == state['device']) ||
        actual.length != roster.length ||
        !actual.every(
          (m) => roster.any((r) => r['device'] == hex(m.signatureKey)),
        )) {
      throw StateError(
        'MLS membership changed. Refresh the chat or add this device.',
      );
    }
    final txs = <Tx>[];
    final event = <String, dynamic>{
      'chat': group['chat'],
      'gid': group['gid'],
      'type': kind,
      'body': body,
      'art': ?stickerPng,
      'photo': ?photo,
      'caption': ?caption,
      'event': intent?['event'] ?? hex(randomBytes(16)),
      'device': state['device'],
      'target': ?target,
      'sentAt':
          intent?['sentAt'] ?? DateTime.now().toUtc().millisecondsSinceEpoch,
      'durationMs': ?durationMs,
      'levels': ?levels,
    };
    if (bytes != null) {
      final key = randomBytes(32);
      final chunks = <String>[];
      for (int start = 0; start < bytes.length; start += chunkSize) {
        final context = '${event['event']}/${chunks.length}';
        final cipher = await seal(
          SecretKey(key),
          bytes.sublist(start, min(start + chunkSize, bytes.length)),
          context,
        );
        final tx = await account.put(
          hex(randomBytes(32)),
          base64Decode(cipher),
        );
        txs.add(tx);
        chunks.add(id(tx));
      }
      event.addAll({
        'chunks': chunks,
        'key': base64Encode(key),
        'size': bytes.length,
        'digest': hash(bytes),
      });
    }
    final live = await engine.createMessage(
      groupIdBytes: gid,
      signerBytes: signer,
      message: utf8.encode(jsonEncode(event)),
    );
    txs.addAll(
      await envelopes({...event, 'mls': base64Encode(live.ciphertext)}, roster),
    );
    final own = txs.firstWhere((tx) => tx[4] == inbox(account.address));
    try {
      await enqueue(txs);
    } catch (_) {
      (state['out'] as List).removeWhere(txs.contains);
      rethrow;
    }
    _local[id(own)] = {
      ...event,
      'issuer': state['device'],
      'from': account.address,
    };
    _publishedIntents.add(event['event']);
  }

  Future<void> _processLive(Json event) async {
    if (event['type'] == 'botText' ||
        (event['type'] == 'group' && event['bot'] == true)) {
      return;
    }
    final gid = unhex(event['gid']);
    final present = (await engine.groupIds()).any(
      (g) => hex(g) == event['gid'],
    );
    if (event['type'] == 'group') {
      if (event['from'] != event['owner'] ||
          event['chat'] != id([event['owner'], event['gid']])) {
        return;
      }
      if (present &&
          event['commit'] != null &&
          event['from'] != account.address) {
        await engine.processMessage(
          groupIdBytes: gid,
          messageBytes: base64Decode(event['commit']),
        );
      } else if (!present &&
          event['welcome'] != null &&
          (event['members'] as List).any(
            (m) => m['device'] == state['device'],
          )) {
        final joined = await engine.joinGroupFromWelcome(
          config: config,
          welcomeBytes: base64Decode(event['welcome']),
          signerBytes: signer,
        );
        if (hex(joined.groupId) != event['gid']) {
          throw const FormatException(
            'The Welcome message belongs to a different group',
          );
        }
      }
    } else if (present &&
        event['mls'] != null &&
        event['device'] != state['device']) {
      final verified = await engine.processMessage(
        groupIdBytes: gid,
        messageBytes: base64Decode(event['mls']),
      );
      final copy = Map.of(event)
        ..remove('from')
        ..remove('mls')
        ..remove('proof')
        ..remove('issuer');
      if (utf8.decode(verified.applicationMessage!) != jsonEncode(copy)) {
        throw const FormatException('Archive and MLS messages differ');
      }
    }
  }

  Future<bool> verifyEvent(Json event) async {
    if (!validEvent(event) || !await verifyArchiveEvent(event)) return false;
    if (event['type'] == 'contactRequest') {
      final card = await contact(invitationFromCode(event['code']));
      return card['account'] == event['from'] &&
          card['device'] == event['issuer'];
    }
    if (event['type'] != 'group' || event['direct'] != true) return true;
    if (event['bot'] == true) return true;
    final code = event['friendCode'];
    if (code is! String) return false;
    final guest = (await contact(invitationFromCode(code)))['account'];
    final pair = {event['owner'], guest};
    return pair.length == 2 &&
        pair.contains(account.address) &&
        (event['members'] as List).every((m) => pair.contains(m['account']));
  }

  bool validEvent(Json e) {
    bool key(dynamic v) => v is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(v);
    if (!key(e['chat']) || !key(e['issuer'])) return false;
    if (e['type'] == 'contactDeclined') {
      return (e['chat'] == account.address || e['from'] == account.address) &&
          key(e['request']);
    }
    if (e['type'] == 'contactRequest') {
      return (e['chat'] == account.address || e['from'] == account.address) &&
          e['code'] is String &&
          e['code'].length <= 2000;
    }
    if (e['type'] == 'session') {
      return e['from'] == account.address &&
          e['chat'] == account.address &&
          devicePlatforms.contains(e['platform']);
    }
    if (e['type'] == 'preferences') {
      return e['from'] == account.address &&
          e['chat'] == account.address &&
          validPreferences(e['settings']);
    }
    if (e['type'] == 'folder') {
      return e['name'] is String &&
          e['name'].length <= 120 &&
          e['from'] == account.address;
    }
    if (e['gid'] is! String ||
        !RegExp(r'^(?:[0-9a-f]{2}){1,128}$').hasMatch(e['gid'])) {
      return false;
    }
    if (e['type'] == 'group') {
      final members = e['members'];
      return (e['bot'] == null || e['bot'] is bool) &&
          e['from'] == e['owner'] &&
          e['chat'] == id([e['owner'], e['gid']]) &&
          e['name'] is String &&
          e['name'].length <= 120 &&
          members is List &&
          members.isNotEmpty &&
          members.length <= 32 &&
          members.every(
            (m) =>
                m is Map &&
                key(m['account']) &&
                key(m['archive']) &&
                key(m['device']),
          );
    }
    if (e['type'] == 'botText') {
      return e['bot'] == true &&
          e['device'] == e['issuer'] &&
          e['event'] is String &&
          e['event'].length <= 128 &&
          e['body'] is String &&
          e['body'].length <= 4096 &&
          (e['target'] == null || e['target'] is String) &&
          (e['sentAt'] == null || e['sentAt'] is int);
    }
    if (![
          'text',
          'voice',
          'circle',
          'video',
          'gif',
          'sticker',
          'reaction',
        ].contains(e['type']) ||
        e['device'] != e['issuer'] ||
        e['event'] is! String ||
        e['body'] is! String ||
        e['body'].length > 4096 ||
        e['mls'] is! String) {
      return false;
    }
    if (e['type'] == 'sticker') return validSticker(e['body'], e['art']);
    if (e.containsKey('photo') &&
        (e['type'] != 'gif' ||
            e['photo'] is! String ||
            e['art'] is! String ||
            !validSticker(e['photo'], e['art']) ||
            e['caption'] is! String ||
            (e['caption'] as String).length > 1024)) {
      return false;
    }
    if (['voice', 'circle', 'video', 'gif'].contains(e['type'])) {
      return e['size'] is int &&
          e['size'] > 0 &&
          e['size'] <= maxMedia &&
          e['chunks'] is List &&
          e['chunks'].length == (e['size'] / chunkSize).ceil() &&
          (e['chunks'] as List).every(key) &&
          key(e['digest']) &&
          e['key'] is String &&
          base64Decode(e['key']).length == 32;
    }
    return true;
  }

  Future<void> _relay() async {
    final topic = inbox(account.address);
    final found = <String, Json>{};
    for (final peer in net.routes) {
      try {
        for (final tx in await net.request(peer, '/relay/$topic') as List) {
          if (tx is! List ||
              tx.length != 7 ||
              tx[0] != network ||
              tx[1] != 'put' ||
              tx[4] != topic ||
              (state['blocked'] as List).contains(tx[2]) ||
              net.heights.containsKey(txId(tx)) ||
              !await authentic(tx[2], tx.sublist(0, 6), tx[6])) {
            continue;
          }
          final wire = jsonDecode(utf8.decode(base64Decode(tx[5]))) as List;
          final event = await account.recover(wire);
          event['from'] = tx[2];
          if (await verifyEvent(event)) {
            found[id(tx)] = {...event, 'height': null};
          }
        }
      } catch (_) {
        continue;
      }
    }
    provisional = found.values.toList();
  }

  Future<void> sync({String? reportTransfer}) {
    final running = _syncing;
    if (running != null) {
      return running.then((_) => sync(reportTransfer: reportTransfer));
    }
    return _syncing = _sync(reportTransfer: reportTransfer).whenComplete(() {
      _syncing = null;
    });
  }

  Future<void> _sync({String? reportTransfer}) async {
    await _promote();
    final old = List<Tx>.of(net.headers);
    await net.refresh();
    onSyncHeaders?.call();
    if (old.isNotEmpty && id(old.last) != id(net.headers[old.length - 1])) {
      for (final h in old.where((h) => !net.heights.containsKey(h[3]))) {
        final e = records[h[3]];
        if (e?['type'] == 'group') {
          (state['rejoin'] ??= <String, dynamic>{})[e['gid']] = true;
        }
      }
    }
    await _relay();
    for (final tx in out.where(
      (tx) =>
          !net.heights.containsKey(txId(tx)) &&
          state['relayIds']?[id(tx)] == true,
    )) {
      try {
        await net.request(net.primary!, '/relay', tx);
      } catch (_) {
        /* durable outbox retries the block submission */
      }
    }
    // Replay signed transactions by ID after disconnect or chain reorganisation.
    Object? publishError;
    bool changed = false;
    for (final tx in out) {
      if (net.heights.containsKey(txId(tx))) continue;
      try {
        await net.publish(tx);
        changed = true;
      } catch (e) {
        final cause = e is LocalizedIssue ? e.cause : null;
        if (tx[1] == 'pay' &&
            id(tx) != reportTransfer &&
            cause is StateError &&
            cause.message == 'insufficient test coins') {
          // A queued wallet debit must not hold up free account or chat records.
          continue;
        }
        publishError ??= e;
        if (tx[1] != 'pay') break;
      }
    }
    if (changed) await net.refresh();
    state['headers'] = net.headers;
    await loadProfiles();
    for (final h in net.headers) {
      if (h[4] != inbox(account.address) ||
          records.containsKey(h[3]) ||
          state['processed'][h[3]] == 'invalid') {
        continue;
      }
      final tx = await net.read(h[3]);
      try {
        final wire = jsonDecode(utf8.decode(base64Decode(tx[5]))) as List;
        final event = await account.recover(wire);
        event['from'] = tx[2];
        if (!await verifyEvent(event)) {
          throw const FormatException('Invalid event');
        }
        if (!(state['blocked'] as List).contains(tx[2]) &&
            event['gid'] != null) {
          try {
            await _processLive(event);
          } catch (_) {
            // A malformed or obsolete MLS frame must never stop unrelated mail.
            if (event['type'] != 'group') {
              throw const FormatException('MLS verification failed');
            }
            (state['rejoin'] ??= <String, dynamic>{})[event['gid']] = true;
          }
        }
        records[h[3]] = event;
      } on FormatException {
        state['processed'][h[3]] = 'invalid';
      } on RangeError {
        state['processed'][h[3]] = 'invalid';
      } on TypeError {
        state['processed'][h[3]] = 'invalid';
      } on SecretBoxAuthenticationError {
        state['processed'][h[3]] = 'invalid';
      }
    }
    applyPreferences();
    await _autoAcceptContacts();
    await _ensureContactKey();
    await save();
    await onSyncSaved?.call();
    if (publishError != null) throw publishError;
  }

  Future<Uint8List> media(Json e) async {
    final builder = BytesBuilder(copy: false);
    final key = SecretKey(base64Decode(e['key']));
    final chunks = List<String>.from(e['chunks']);
    if (chunks.length > (maxMedia / chunkSize).ceil()) {
      throw const FormatException('Too many chunks');
    }
    for (var i = 0; i < chunks.length; i++) {
      final result = await net.read(chunks[i]);
      if (result[2] != e['from']) {
        throw const FormatException('Attachment author does not match');
      }
      builder.add(await openBox(key, result[5], "${e['event']}/$i"));
      if (builder.length > maxMedia) {
        throw const FormatException('File size limit exceeded');
      }
    }
    final bytes = builder.takeBytes();
    if (bytes.length != e['size'] || hash(bytes) != e['digest']) {
      throw const FormatException('Attachment is damaged');
    }
    return bytes;
  }
}
