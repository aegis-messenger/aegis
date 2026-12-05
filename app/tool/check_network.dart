// Integration check against two real archive processes and two OpenMLS databases.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aegis/messenger.dart';
import 'package:aegis/friend_card.dart';
import 'package:aegis/archive_net.dart';
import 'package:aegis/protocol.dart';
import 'package:aegis/recovery_data.dart';
import 'package:openmls/openmls.dart';

void check(bool value, String detail) {
  if (!value) throw StateError(detail);
}

class TamperedArchive extends ArchiveNet {
  TamperedArchive(super.peers);
  @override
  Future<dynamic> request(String base, String path, [Object? post]) async {
    final result = await super.request(base, path, post);
    if (path.startsWith('/block/')) result[1][5] = base64Encode([0, 1, 2, 3]);
    return result;
  }
}

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('aegis-check-');
  final processes = <Process>[];
  final devices = <Messenger>[];
  Future<Messenger> device(String words, String name) async {
    final dev = await Messenger.load(
      words,
      Directory('${dir.path}/$name'),
      randomBytes(32),
      [],
    );
    devices.add(dev);
    return dev;
  }

  Future<(Process, String)> node(String name, List<String> args) async {
    final p = await Process.start('python3', [
      '-m',
      'node',
      '--data',
      '${dir.path}/$name',
      '--port',
      '0',
      ...args,
    ], workingDirectory: '..');
    processes.add(p);
    p.stderr.transform(utf8.decoder).listen(stderr.write);
    final start = await p.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 10));
    final port = RegExp(r", (\d+)\)").firstMatch(start)!.group(1);
    return (p, 'http://127.0.0.1:$port');
  }

  try {
    await Openmls.init();
    final aliceWords = newPhrase();
    final alice = await device(aliceWords, 'alice');
    final bobWords = newPhrase();
    final bob = await device(bobWords, 'bob');
    final (first, url) = await node('first', []);
    final (_, mirror) = await node('mirror', ['--peer', url]);
    alice.net.peers = [url];
    bob.net.peers = [url];
    Future<int> balanceOf(Messenger m, String peer) async =>
        await m.net.request(peer, '/balance/${m.account.address}') as int;
    check(
      await balanceOf(alice, url) == 0 && await balanceOf(bob, url) == 0,
      'expected unfunded chat participants',
    );
    await alice.sync();
    final watching = ArchiveNet([url.replaceFirst('http:', 'ws:')]);
    await watching.refresh();
    final blockNotice = Completer<void>();
    watching.onArchiveChanged = () {
      if (!blockNotice.isCompleted) blockNotice.complete();
    };
    final firstMessageTimer = Stopwatch()..start();
    final qr = friendCode(await bob.invite());
    check(
      (await alice.inspectFriend(qr))['account'] == bob.account.address,
      'signed QR identity',
    );
    final changedQr = qr.replaceRange(20, 21, qr[20] == 'A' ? 'B' : 'A');
    for (final (client, value) in [
      (alice, changedQr),
      (bob, qr),
      (alice, 'https://example.com'),
    ]) {
      var rejected = false;
      try {
        await client.inspectFriend(value);
      } on FormatException {
        rejected = true;
      }
      check(rejected, 'accepted invalid/self QR');
    }
    final chat = await alice.addFriend(qr);
    check(await alice.addFriend(qr) == chat, 'duplicate pending friend');
    await alice.sync();
    await alice.send(
      alice.groups[chat]!,
      'text',
      'Привет с другого устройства 👋',
    );
    await blockNotice.future.timeout(const Duration(seconds: 5));
    final preview = await device(bobWords, 'relay-preview');
    preview.net.peers = [url];
    final envelope = alice.out.lastWhere(
      (tx) => tx[4] == inbox(bob.account.address),
    );
    await alice.net.request(url, '/relay', envelope);
    await preview.sync();
    check(
      preview.history(chat).single['height'] == null,
      'provisional delivery',
    );
    firstMessageTimer.stop();
    final file = File('${dir.path}/clip.mp4');
    final clip = await Process.run('ffmpeg', [
      '-hide_banner',
      '-loglevel',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=480x480:rate=25',
      '-t',
      '5',
      '-c:v',
      'mpeg4',
      '-q:v',
      '3',
      file.path,
    ]);
    check(clip.exitCode == 0, 'video fixture: ${clip.stderr}');
    final sound = File('${dir.path}/audio.m4a');
    final audio = await Process.run('ffmpeg', [
      '-hide_banner',
      '-loglevel',
      'error',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:duration=1',
      '-c:a',
      'aac',
      sound.path,
    ]);
    check(audio.exitCode == 0, 'audio fixture');
    final bytes = await file.readAsBytes();
    await alice.sync();
    final disk = File('${dir.path}/first/chain.sqlite');
    final beforeDisk = await disk.length();
    final beforeVideo = await balanceOf(alice, url);
    await alice.send(alice.groups[chat]!, 'circle', 'clip.mp4', bytes: bytes);
    await alice.sync();
    final publication = beforeVideo - await balanceOf(alice, url);
    check(publication == 0, 'media publication charged');
    final diskDelta = await disk.length() - beforeDisk;
    await alice.send(
      alice.groups[chat]!,
      'voice',
      'audio.m4a',
      bytes: await sound.readAsBytes(),
    );
    await alice.sync();
    final count = alice.net.headers.length;
    bool caughtUp = false;
    for (int i = 0; i < 60; i++) {
      if ((await alice.net.request(mirror, '/info'))['height'] == count) {
        caughtUp = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    check(caughtUp, 'replication timeout');
    first.kill();
    await first.exitCode;
    bob.net.peers = [mirror];
    await bob.sync();
    check(bob.history(chat).length == 3, 'offline delivery');
    check(
      bob.directPeer(bob.groups[chat]!) == alice.account.address,
      'missing QR friend',
    );
    await bob.send(bob.groups[chat]!, 'sticker', 'miso/love');
    final tiny = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aOJUAAAAASUVORK5CYII=',
    );
    await bob.send(
      bob.groups[chat]!,
      'sticker',
      'png/${hash(tiny)}',
      stickerPng: base64Encode(tiny),
    );
    await bob.send(
      bob.groups[chat]!,
      'reaction',
      '👍',
      target: bob.history(chat).first['event'],
    );
    await bob.setFolder(chat, 'Избранное');
    await bob.sync();
    final restored = await device(bobWords, 'clean');
    restored.net.peers = [mirror];
    final timer = Stopwatch()..start();
    await restored.sync();
    timer.stop();
    final history = restored.history(chat);
    check(
      history.length == 6 &&
          restored.folder(chat) == 'Избранное' &&
          restored.directPeer(restored.groups[chat]!) ==
              alice.account.address &&
          history.any(
            (e) => e['type'] == 'sticker' && e['body'] == 'miso/love',
          ) &&
          history.any(
            (e) => e['type'] == 'sticker' && e['art'] == base64Encode(tiny),
          ),
      'fresh device recovery',
    );
    final video = history.singleWhere((r) => r['type'] == 'circle');
    final beforeRead = await balanceOf(restored, mirror);
    final mediaTimer = Stopwatch()..start();
    final recovered = await restored.media(video);
    mediaTimer.stop();
    check(hash(recovered) == hash(bytes), 'video integrity');
    check(
      hash(
            await restored.media(
              history.singleWhere((r) => r['type'] == 'voice'),
            ),
          ) ==
          hash(await sound.readAsBytes()),
      'audio integrity',
    );
    final tampered = TamperedArchive([mirror]);
    await tampered.refresh();
    bool refused = false;
    try {
      await tampered.read(video['chunks'].first);
    } on StateError {
      refused = true;
    }
    check(refused, 'altered block accepted');
    check(
      restored.out.every((tx) => tx[1] != 'pay'),
      'download enqueued a payment',
    );
    await restored.sync();
    final retrieval = beforeRead - await balanceOf(restored, mirror);
    check(beforeRead == 0 && retrieval == 0, 'media download charged');
    await File('${dir.path}/restored.mp4').writeAsBytes(recovered);
    final decode = await Process.run('ffmpeg', [
      '-v',
      'error',
      '-i',
      '${dir.path}/restored.mp4',
      '-f',
      'null',
      '-',
    ]);
    check(decode.exitCode == 0, 'recovered video playback');
    alice.net.peers = [mirror];
    await alice.sync();
    await alice.membership(
      alice.groups[chat]!,
      addCard: await restored.invite(),
    );
    await alice.sync();
    await restored.sync();
    await bob.sync();
    await restored.send(restored.groups[chat]!, 'text', 'Новое устройство');
    await restored.sync();
    await alice.sync();
    check(
      alice
          .history(chat)
          .any((e) => e['body'] == 'Новое устройство' && e['height'] != null),
      'restored message missing at recipient',
    );
    await bob.sync();
    await alice.membership(
      alice.groups[chat]!,
      removeDevice: bob.state['device'],
    );
    await alice.sync();
    await restored.sync();
    await bob.sync();
    bool revoked = false;
    try {
      await bob.send(bob.groups[chat]!, 'text', 'revoked');
    } catch (_) {
      revoked = true;
    }
    check(revoked, 'revoked device could send');
    final original = restored.history(chat).first['event'] as String;
    const queuedBody = 'После отзыва';
    await restored.composer.putDraft(chat, queuedBody, original);
    final queuedId = await restored.queueText(
      restored.groups[chat]!,
      queuedBody,
      reply: original,
    );
    check(restored.composer.draft(chat) == null, 'sent draft retained');
    check(
      restored
              .history(chat)
              .where((e) => e['event'] == queuedId)
              .single['height'] ==
          null,
      'queued text missing before synchronization',
    );
    await restored.composer.putDraft(chat, 'Незаконченный текст', queuedId);
    await restored.composer.pin(chat, true);
    final stagedBeforePromotion = restored.composer.staged.single;
    // Simulate isolation, close and reopen the same device, then replay its queue.
    restored.net.peers = ['http://127.0.0.1:1'];
    restored.net.primary = null;
    try {
      await restored.sync();
    } catch (_) {}
    check(restored.pendingCount > 0, 'missing offline outbox');
    // Crash window: the signed outbox was flushed but the staged entry still exists.
    await restored.composer.stage(stagedBeforePromotion);
    final secondId = await restored.queueText(
      restored.groups[chat]!,
      'Второе сообщение',
      reply: queuedId,
    );
    final signedBeforeRestart = restored.out.length;
    final savedSecret = await restored.localKey.extractBytes();
    await restored.engine.close();
    devices.remove(restored);
    final reopened = await Messenger.load(
      bobWords,
      restored.home,
      Uint8List.fromList(savedSecret),
      [],
    );
    devices.add(reopened);
    final offlineText = reopened
        .history(chat)
        .where((e) => e['event'] == queuedId)
        .single;
    check(
      offlineText['height'] == null && offlineText['target'] == original,
      'offline text or reply missing after restart',
    );
    check(
      reopened.composer.pinned(chat) &&
          reopened.composer.draft(chat)?['reply'] == queuedId &&
          reopened.composer.draft(chat)?['text'] == 'Незаконченный текст',
      'draft or pin lost on restart',
    );
    check(
      reopened
              .history(chat)
              .where((e) => e['event'] == secondId)
              .single['height'] ==
          null,
      'staged text before first network sync lost on restart',
    );
    reopened.net.peers = [mirror];
    await reopened.sync();
    check(
      reopened.composer.staged.isEmpty &&
          reopened.out.length == signedBeforeRestart + 2,
      'replayed a previously signed text or omitted new envelopes',
    );
    await reopened.sync();
    check(
      reopened
              .history(chat)
              .where((e) => e['event'] == queuedId)
              .single['height']
          is int,
      'archive acknowledgement duplicated or lost',
    );
    await alice.sync();
    check(
      alice.history(chat).last['event'] == secondId &&
          alice
                  .history(chat)
                  .where((e) => e['event'] == secondId)
                  .single['target'] ==
              queuedId &&
          alice
                  .history(chat)
                  .where((e) => e['event'] == queuedId)
                  .single['target'] ==
              original,
      'offline outbox lost on restart',
    );
    final proxy = await Process.start('python3', [
      'tool/socks_fixture.py',
      Uri.parse(mirror).port.toString(),
    ]);
    processes.add(proxy);
    final port = int.parse(
      await proxy.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first,
    );
    final routed = ArchiveNet(['http://archive.test:8080'], torPort: port);
    await routed.refresh();
    check(
      id(await routed.read(video['tx'])) == video['tx'],
      'SOCKS route did not recover archive',
    );
    await reopened.publishProfile('Первое имя', 'initial_name');
    await reopened.publishProfile('Дмитрий', '@AeGiS_Test');
    await alice.sync();
    check(
      alice.profiles[reopened.account.address]?.name == 'Дмитрий' &&
          alice.addressFor('@AEGIS_TEST') == reopened.account.address &&
          alice.addressFor('initial_name') == null &&
          await balanceOf(reopened, mirror) == 0,
      'public profile lookup',
    );
    final contactSender = await device(newPhrase(), 'username-sender');
    contactSender.net.peers = [mirror];
    await contactSender.requestContact('@AEGIS_TEST', reopened.account.address);
    await reopened.sync();
    final firstRequest = reopened.contactRequests.singleWhere(
      (e) => e['from'] == contactSender.account.address,
    );
    await reopened.declineContact(firstRequest);
    await contactSender.sync();
    check(
      contactSender.sentRequests.isEmpty && reopened.contactRequests.isEmpty,
      'contact decline missing',
    );
    await contactSender.requestContact('@AEGIS_TEST', reopened.account.address);
    await reopened.sync();
    final pending = reopened.contactRequests.singleWhere(
      (e) => e['from'] == contactSender.account.address,
    );
    final direct = await reopened.acceptContact(pending);
    await contactSender.sync();
    await contactSender.send(
      contactSender.groups[direct]!,
      'text',
      'Added by username',
    );
    await contactSender.sync();
    await reopened.sync();
    check(
      reopened.history(direct).last['body'] == 'Added by username' &&
          reopened.contactRequests.isEmpty,
      'username contact handshake failed',
    );
    bool taken = false;
    try {
      await alice.publishProfile('Другой участник', 'aegis_test');
    } on FormatException {
      taken = true;
    }
    check(taken, 'claimed handle accepted');
    final privateAddress = 'ab' * 32;
    const savedBridge = 'obfs4 192.0.2.1:12345 fixture';
    const privatePeer = 'http://archive.test:8080';
    await reopened.updatePreferences({
      'accent': 'Ocean',
      'motion': false,
      'compact': true,
      'messageSize': 20,
      'directoryEnabled': false,
      'theme': 'dark',
      'language': 'ru',
      'route': {
        'peers': [privatePeer],
        'tor': port,
        'bridge': savedBridge,
      },
      'block': privateAddress,
    });
    final wireText = utf8.decode(base64Decode(reopened.out.last[5]));
    check(
      !wireText.contains('dark') &&
          !wireText.contains(privateAddress) &&
          !wireText.contains(privatePeer) &&
          !wireText.contains(savedBridge),
      'plaintext preferences',
    );
    await reopened.sync();
    final recoveredWords = parseRecoveryWords(recoveryFile(bobWords));
    final fresh = await device(recoveredWords, 'profile-recovery');
    fresh.net.peers = [mirror];
    await fresh.sync();
    check(
      fresh.profiles[fresh.account.address]?.username == 'aegis_test' &&
          fresh.state['theme'] == 'dark' &&
          fresh.state['language'] == 'ru' &&
          fresh.state['accent'] == 'Ocean' &&
          fresh.state['motion'] == false &&
          fresh.state['compact'] == true &&
          fresh.state['messageSize'] == 20 &&
          !fresh.net.directoryEnabled &&
          fresh.sessions.first['issuer'] == fresh.state['device'] &&
          fresh.sessions.any(
            (s) =>
                s['issuer'] == reopened.state['device'] && s['height'] != null,
          ) &&
          !fresh.sessions.any((s) => s['issuer'] == alice.state['device']) &&
          fresh.state['blocked'].contains(privateAddress) &&
          fresh.net.peers.single == privatePeer &&
          fresh.net.torPort == port &&
          fresh.route['bridge'] == savedBridge,
      'settings or public profile recovery',
    );
    // Reconnect through the newly restored route before archiving the device.
    await fresh.sync();
    await fresh.archiveMissingPreferences();
    await fresh.sync();
    await reopened.sync();
    check(
      reopened.sessions.any(
        (s) =>
            s['issuer'] == fresh.state['device'] &&
            s['platform'] == Platform.operatingSystem &&
            s['height'] != null,
      ),
      'new session missing from existing device',
    );
    final introductions = fresh.out.length;
    await fresh.archiveMissingPreferences();
    check(fresh.out.length == introductions, 'session registration repeated');
    await fresh.updatePreferences({'theme': 'light'});
    await fresh.sync();
    await reopened.sync();
    check(
      reopened.state['theme'] == 'light' &&
          reopened.state['blocked'].contains(privateAddress),
      'cross-device preference edit',
    );
    // Older installs can have an unfunded retrieval debit ahead of a message.
    final pendingDebit = await alice.account.sign(
      'pay',
      bob.account.address,
      '1',
    );
    await alice.enqueue([pendingDebit]);
    await alice.send(
      alice.groups[chat]!,
      'text',
      'Free with a pending transfer',
    );
    await alice.sync();
    await reopened.sync();
    check(
      reopened.history(chat).last['body'] == 'Free with a pending transfer' &&
          !alice.net.heights.containsKey(id(pendingDebit)),
      'pending wallet debit blocked free chat',
    );
    final freshOwner = await device(aliceWords, 'fresh-owner');
    freshOwner.net.peers = [mirror];
    await freshOwner.sync();
    check(
      !freshOwner.deviceInChat(freshOwner.groups[chat]!),
      'fresh owner inherited MLS membership',
    );
    final replacement = await freshOwner.addFriend(
      friendCode(await reopened.invite()),
    );
    check(replacement != chat, 'replacement reused read-only chat');
    await freshOwner.sync();
    await reopened.sync();
    await freshOwner.send(
      freshOwner.groups[replacement]!,
      'text',
      'Continued after recovery',
    );
    await freshOwner.sync();
    await reopened.sync();
    check(
      reopened.history(replacement).last['body'] ==
              'Continued after recovery' &&
          freshOwner.history(chat).isNotEmpty,
      'replacement chat delivery and history',
    );
    final (_, fork) = await node('fork', [
      '--mine',
      (reopened.net.headers.length + 2).toString(),
    ]);
    preview.net.peers = [mirror];
    await preview.sync();
    check(preview.history(chat).isNotEmpty, 'missing confirmed history');
    proxy.kill();
    await proxy.exitCode;
    bool proxyClosed = false;
    try {
      await routed.refresh();
    } catch (_) {
      proxyClosed = true;
    }
    check(proxyClosed, 'proxy setting fell back to direct network');
    preview.net.torPort = 0;
    preview.net.peers = [fork];
    await preview.sync();
    check(
      preview.groups.isEmpty && preview.history(chat).isEmpty,
      'orphan remained confirmed',
    );
    check(
      preview.addressFor('aegis_test') == null &&
          preview.state['theme'] == 'system',
      'orphaned identity or preference',
    );
    final chunks = List<String>.from(video['chunks']);
    stdout.writeln(
      jsonEncode({
        'verified': 'offline MLS, archive failover, seed recovery, media decode, corrupt block rejection, zero-balance profile and messaging, device add/revoke, outbox restart, unconfirmed relay, QR friendship, stickers, SOCKS routing, public username ownership, numbered phrase recovery, archived language, recovered appearance and discovery preferences, signed device sessions, encrypted account settings recovery, client reorg',
        'qrToFirstRelayMessageMs': firstMessageTimer.elapsedMilliseconds,
        'videoBytes': bytes.length,
        'chunks': chunks.length,
        'retrievalFee': retrieval,
        'totalVideoPublicationFee': publication,
        'archiveGrowthForVideoBytes': diskDelta,
        'projectedDailyArchiveGrowthAt10000VideosBytes': diskDelta * 10000,
        'physicalArchiveBytes': await File('${dir.path}/mirror/chain.sqlite')
            .length(),
        'textRecoveryMs': timer.elapsedMilliseconds,
        'mediaRecoveryMs': mediaTimer.elapsedMilliseconds,
      }),
    );
  } finally {
    for (final p in processes) {
      p.kill();
      await p.exitCode;
    }
    for (final d in devices) {
      await d.engine.close();
    }
    Openmls.cleanup();
    await dir.delete(recursive: true);
  }
}
