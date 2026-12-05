import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'messenger.dart';
import 'protocol.dart';

// Invitations and SDP expire in the node's relay. They never enter the ledger.
String callTopic(String address) => id([network, 'call-v1', address]);

class PeerCall {
  final String id, chat, peer, archive;
  final bool outgoing, video;
  String? device;
  String phase;
  bool muted = false, speaker = false, closed = false;
  RTCPeerConnection? connection;
  MediaStream? local, remote;
  Timer? deadline;
  PeerCall(
    this.id,
    this.chat,
    this.peer,
    this.archive,
    this.video,
    this.outgoing,
  ) : phase = outgoing ? 'Ringing' : 'Incoming call';
}

class Calls extends ChangeNotifier {
  final Messenger m;
  final bool Function() listening;
  final Future<void> Function(String?) notifyIncoming;
  final Future<void> Function(bool? video)? captureService;
  Timer? _timer;
  bool _polling = false;
  final _seen = <String, int>{}, _ended = <String, int>{};
  PeerCall? current;
  String? notice;
  Calls(this.m, this.listening, this.notifyIncoming, {this.captureService}) {
    _timer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(poll()),
    );
  }
  Iterable<Json> peers(Json group) {
    if (!m.deviceInChat(group) || m.net.torPort != 0) return [];
    final members = (group['members'] as List).cast<Json>();
    final accounts = members.map((v) => v['account']).toSet();
    if (accounts.length != 2 ||
        !accounts.remove(m.account.address) ||
        (m.state['blocked'] as List).contains(accounts.single)) {
      return [];
    }
    return members.where((v) => v['account'] == accounts.single);
  }

  int get _now => DateTime.now().millisecondsSinceEpoch;
  Iterable<String> get _routes =>
      m.net.routes.where(m.net.verified.contains).take(4);
  void _timeout(PeerCall c) {
    c.deadline?.cancel();
    c.deadline = Timer(
      const Duration(seconds: 55),
      () => unawaited(finish(c, reason: 'No answer')),
    );
  }

  Future<void> _send(PeerCall c, String action, [String? sdp]) async {
    final event = <String, dynamic>{
      'version': 1,
      'call': c.id,
      'chat': c.chat,
      'action': action,
      'time': _now,
      'video': c.video,
      'to': c.peer,
      'issuer': m.state['device'],
      if (action == 'picked')
        'selected': c.device
      else if (c.device != null)
        'target': c.device,
      'sdp': ?sdp,
    };
    event['proof'] = await signArchiveEvent(
      base64Decode(m.state['deviceSeed']),
      m.account.address,
      event,
    );
    final box = await m.account.archiveFor(c.archive, event);
    final tx = await m.account.put(
      callTopic(c.peer),
      utf8.encode(jsonEncode(box)),
    );
    final sent = await Future.wait(
      _routes.map((r) async {
        try {
          return (await m.net.request(r, '/relay', tx))['id'] == id(tx);
        } catch (_) {
          return false;
        }
      }),
    );
    if (!sent.contains(true)) throw StateError('Call relay unavailable');
  }

  Future<void> dial(Json group, bool video) async {
    final peer = peers(group).firstOrNull;
    if (peer == null || current != null) return;
    final c = PeerCall(
      hex(randomBytes(16)),
      group['chat'],
      peer['account'],
      peer['archive'],
      video,
      true,
    );
    current = c;
    notice = null;
    _timeout(c);
    notifyListeners();
    try {
      await _send(c, 'ring');
    } catch (_) {
      await finish(c, send: false, reason: 'Call relay unavailable');
    }
  }

  Future<void> poll() async {
    if (_polling || (!listening() && current == null)) return;
    if (m.net.torPort != 0 ||
        (current != null &&
            peers(m.groups[current!.chat] ?? {'members': []}).isEmpty)) {
      if (current != null) await finish(current!, send: false);
      return;
    }
    _polling = true;
    try {
      final topic = callTopic(m.account.address);
      _seen.removeWhere((_, v) => v < _now);
      _ended.removeWhere((_, v) => v < _now);
      final replies = await Future.wait(
        _routes.map((r) async {
          try {
            return (await m.net.request(r, '/relay/$topic')) as List;
          } catch (_) {
            return const [];
          }
        }),
      );
      for (final rows in replies) {
        for (final tx in rows) {
          try {
            if (tx is! List ||
                tx.length != 7 ||
                tx[0] != network ||
                tx[1] != 'put' ||
                tx[4] != topic) {
              continue;
            }
            final key = id(tx);
            if (_seen.containsKey(key)) continue;
            _seen[key] = _now + 120000;
            if (!await authentic(tx[2], tx.sublist(0, 6), tx[6])) continue;
            final e = await m.account.recover(
              jsonDecode(utf8.decode(base64Decode(tx[5]))),
            );
            e['from'] = tx[2];
            if (e['version'] != 1 ||
                e['time'] is! int ||
                (_now - (e['time'] as int)).abs() > 60000 ||
                e['to'] != m.account.address ||
                e['video'] is! bool ||
                e['call'] is! String ||
                !RegExp(r'^[0-9a-f]{32}$').hasMatch(e['call']) ||
                _ended.containsKey(e['call']) ||
                (e['target'] != null && e['target'] != m.state['device']) ||
                !await verifyArchiveEvent(e)) {
              continue;
            }
            final g = m.groups[e['chat']];
            if (g == null) continue;
            final peer = peers(g)
                .where(
                  (p) => p['account'] == tx[2] && p['device'] == e['issuer'],
                )
                .firstOrNull;
            if (peer != null) await _receive(e, peer);
          } catch (_) {
            continue;
          }
        }
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _receive(Json e, Json peer) async {
    final c = current, action = e['action'];
    if (action == 'ring') {
      if (c?.id == e['call']) return;
      final next = PeerCall(
        e['call'],
        e['chat'],
        peer['account'],
        peer['archive'],
        e['video'],
        false,
      )..device = e['issuer'];
      if (c != null) {
        await _send(next, 'busy');
        return;
      }
      current = next;
      notice = null;
      _timeout(next);
      notifyListeners();
      await notifyIncoming(next.chat);
      return;
    }
    if (c == null ||
        c.id != e['call'] ||
        c.chat != e['chat'] ||
        c.peer != e['from'] ||
        c.video != e['video'] ||
        (c.device != null && c.device != e['issuer'])) {
      return;
    }
    if (action == 'picked' &&
        !c.outgoing &&
        e['selected'] != m.state['device']) {
      await finish(c, send: false, reason: 'Answered on another device');
      return;
    }
    if (action == 'busy' &&
        c.outgoing &&
        c.device == null &&
        peers(m.groups[c.chat]!).map((p) => p['device']).toSet().length > 1) {
      return;
    }
    if (['end', 'busy'].contains(action)) {
      await finish(
        c,
        send: false,
        reason: action == 'busy' ? 'Line busy' : 'Call ended',
      );
      return;
    }
    try {
      if (action == 'accept' && c.outgoing && c.phase == 'Ringing') {
        c.device = e['issuer'];
        await _send(c, 'picked');
        c.phase = 'Connecting';
        notifyListeners();
        await _negotiate(c, null);
      } else if (action == 'offer' &&
          !c.outgoing &&
          c.phase == 'Connecting' &&
          c.connection == null) {
        await _negotiate(c, e['sdp'] as String);
      } else if (action == 'answer' &&
          c.outgoing &&
          c.phase == 'Connecting' &&
          c.connection != null) {
        await c.connection!.setRemoteDescription(
          RTCSessionDescription(e['sdp'], 'answer'),
        );
      }
    } catch (_) {
      await finish(c, reason: 'Could not connect call');
    }
  }

  Future<void> accept(PeerCall c) async {
    if (c != current || c.phase != 'Incoming call') return;
    c.phase = 'Connecting';
    _timeout(c);
    notifyListeners();
    try {
      await notifyIncoming(null);
      await _send(c, 'accept');
    } catch (_) {
      await finish(c, reason: 'Call relay unavailable');
    }
  }

  Future<void> _negotiate(PeerCall c, String? offer) async {
    const vault = FlutterSecureStorage();
    final turn = await vault.read(key: 'aegis.call.turn');
    final pc = await createPeerConnection({
      'sdpSemantics': 'unified-plan',
      'iceServers': [
        {'urls': 'stun:stun.l.google.com:19302'},
        if (turn != null) jsonDecode(turn),
      ],
    });
    if (c.closed) {
      await pc.close();
      await pc.dispose();
      return;
    }
    c.connection = pc;
    final gathered = Completer<void>();
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gathered.isCompleted) {
        gathered.complete();
      }
    };
    pc.onTrack = (e) {
      if (!c.closed && e.streams.isNotEmpty) {
        c.remote = e.streams.first;
        notifyListeners();
      }
    };
    pc.onConnectionState = (s) {
      if (c.closed) return;
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        c.deadline?.cancel();
        c.phase = 'In call';
        notifyListeners();
      } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(finish(c, reason: 'Could not connect call'));
      }
    };
    final media = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': c.video
          ? {'facingMode': 'user', 'width': 640, 'height': 480}
          : false,
    });
    if (c.closed) {
      for (final t in media.getTracks()) {
        await t.stop();
      }
      await media.dispose();
      return;
    }
    c.local = media;
    await captureService?.call(c.video);
    if (c.closed) return;
    c.speaker = c.video;
    notifyListeners();
    await Helper.setSpeakerphoneOn(c.speaker);
    for (final t in media.getTracks()) {
      await pc.addTrack(t, media);
    }
    if (offer != null) {
      await pc.setRemoteDescription(RTCSessionDescription(offer, 'offer'));
    }
    final desc = offer == null
        ? await pc.createOffer()
        : await pc.createAnswer();
    await pc.setLocalDescription(desc);
    await gathered.future.timeout(const Duration(seconds: 7), onTimeout: () {});
    if (c.closed) return;
    final sdp = (await pc.getLocalDescription())?.sdp;
    if (sdp == null || !sdp.contains('a=candidate:')) {
      throw StateError('No media route');
    }
    await _send(c, offer == null ? 'offer' : 'answer', sdp);
  }

  Future<void> finish(PeerCall c, {bool send = true, String? reason}) async {
    if (c.closed) return;
    c.closed = true;
    c.deadline?.cancel();
    _ended[c.id] = _now + 120000;
    if (send) unawaited(_send(c, 'end').catchError((Object _) {}));
    try {
      for (final track in c.local?.getTracks() ?? <MediaStreamTrack>[]) {
        await track.stop();
      }
      await c.connection?.close();
      await c.connection?.dispose();
      await c.local?.dispose();
      await c.remote?.dispose();
    } finally {
      if (current == c) {
        current = null;
        notice = reason;
        notifyListeners();
      }
      await captureService?.call(null);
      await notifyIncoming(null);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
