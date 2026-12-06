import 'calls.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:openmls/openmls.dart';
import 'package:path_provider/path_provider.dart';

import 'messenger.dart';
import 'protocol.dart';

// The Activity and foreground service share one engine and one MLS database.
// A service restarted by Android can restore this session without a widget tree.
class DeliverySession {
  static const vault = FlutterSecureStorage();
  static Future<Messenger>? _loading;
  static String? _identity;
  static Future<Messenger> open(
    String phrase, {
    String language = 'en',
    String theme = 'system',
    String? node,
  }) {
    if (_identity == phrase && _loading != null) return _loading!;
    _identity = phrase;
    return _loading = _load(phrase, language, theme, node).onError((
      Object error,
      StackTrace stack,
    ) {
      _loading = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  static Future<Messenger> _load(
    String phrase,
    String language,
    String theme,
    String? node,
  ) async {
    await Openmls.init();
    final account = await Account.restore(phrase);
    final key = 'device.${account.address}';
    var secret = await vault.read(key: key);
    if (secret == null) {
      secret = base64Encode(randomBytes(32));
      await vault.write(key: key, value: secret);
    }
    final home = await getApplicationSupportDirectory();
    final defaultNode =
        node ??
        Platform.environment['AEGIS_NODE_URL'] ??
        (Platform.isAndroid ? 'http://10.0.2.2:8787' : 'http://127.0.0.1:8787');
    final m = await Messenger.load(
      phrase,
      Directory('${home.path}/${account.address}'),
      base64Decode(secret),
      [defaultNode],
      localLanguage: await vault.read(key: 'aegis.language') ?? language,
      localTheme: await vault.read(key: 'aegis.appearance') ?? theme,
    );
    if (Platform.isAndroid) delivery.attach(m);
    return m;
  }
}

final delivery = AndroidDelivery();

class AndroidDelivery {
  static const channel = MethodChannel('org.aegischat.aegis/delivery');
  Messenger? _model;
  Calls? calls;
  bool enabled = false, visible = true, _running = false, _again = false;
  bool permitted = true;
  Timer? _timer;
  Duration _retry = const Duration(seconds: 3);
  void Function()? foregroundTip, onChange, onNavigate;
  Future<void> start() async {
    if (!Platform.isAndroid) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') await refresh();
      if (call.method == 'navigate') onNavigate?.call();
    });
    await refresh();
  }

  Future<void> refresh() async {
    final s = await channel.invokeMapMethod<String, dynamic>('state');
    if (s == null) return;
    enabled = s['enabled'] == true;
    visible = s['visible'] == true;
    permitted = s['permitted'] == true;
    if (enabled && !permitted && visible) {
      await channel.invokeMethod('disable');
      return;
    }
    if (enabled && _model == null) {
      final phrase = await DeliverySession.vault.read(key: 'aegis.phrase');
      if (phrase != null) await DeliverySession.open(phrase);
    }
    _model?.net.keepPushOpen = enabled;
    _timer?.cancel();
    if (enabled && !visible) _schedule(Duration.zero);
    onChange?.call();
    if (visible) onNavigate?.call();
  }

  void attach(Messenger m) {
    if (_model != m) {
      calls?.dispose();
      calls = Calls(
        m,
        () => visible || enabled,
        (chat) async {
          await channel.invokeMethod('callNotification', chat);
        },
        captureService: (video) =>
            channel.invokeMethod<void>('callCapture', video),
      );
    }
    _model = m;
    m.net.keepPushOpen = enabled;
    m.net.onArchiveChanged = () {
      if (enabled && !visible) {
        _schedule(Duration.zero);
      } else {
        foregroundTip?.call();
      }
    };
    m.onSyncSaved = () => checkpoint(m);
  }

  void _schedule(Duration delay) {
    if (!enabled || visible) return;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(_work()));
  }

  Future<void> _work() async {
    if (_running) {
      _again = true;
      return;
    }
    final m = _model;
    if (!enabled || visible || m == null) return;
    _running = true;
    Duration next = const Duration(seconds: 28);
    try {
      // The tip event wakes this loop immediately. The timer also detects a
      // dropped socket, a changed route or a notification missed in Doze.
      unawaited(m.net.refreshDirectory().catchError((Object _) {}));
      final primary = m.net.primary;
      if (primary == null ||
          m.pendingCount > 0 ||
          m.net.headers.isEmpty ||
          (await m.net.request(primary, '/info'))['tip'] !=
              id(m.net.headers.last)) {
        await m.sync();
      } else {
        await checkpoint(m);
      }
      _retry = const Duration(seconds: 3);
    } catch (_) {
      m.net.primary = null;
      next = _retry;
      _retry = Duration(seconds: (_retry.inSeconds * 2).clamp(3, 120));
    } finally {
      _running = false;
      _schedule(_again ? Duration.zero : next);
      _again = false;
    }
  }

  Future<void> checkpoint(Messenger m) async {
    if (!enabled || m.net.headers.isEmpty) return;
    final state = await channel.invokeMapMethod<String, dynamic>('state');
    if (state == null ||
        state['account'] != m.account.address ||
        state['enabled'] != true) {
      return;
    }
    final headers = m.net.headers;
    final old = state['height'] as int;
    final confirmed =
        old == 0 ||
        old <= headers.length && id(headers[old - 1]) == state['tip'];
    final start = confirmed ? old : (old - 256).clamp(0, headers.length);
    final tip = id(headers.last);
    if (start == headers.length && tip == state['tip']) return;
    final candidates = <String, Set<String>>{};
    final topic = inbox(m.account.address);
    for (final h in headers.skip(start)) {
      if (h[4] != topic) continue;
      final e = m.records[h[3]];
      if (e != null &&
          e['from'] != m.account.address &&
          e['event'] is String &&
          e['chat'] is String) {
        (candidates[e['chat']] ??= {}).add(h[3]);
      }
    }
    final messages = <Map<String, String>>[];
    for (final entry in candidates.entries) {
      for (final e in m.history(entry.key)) {
        if (entry.value.contains(e['tx']) && e['type'] != 'reaction') {
          messages.add({
            'chat': entry.key,
            'key': id([e['from'], e['event']]),
          });
        }
      }
    }
    await channel.invokeMethod('checkpoint', {
      'account': m.account.address,
      'height': headers.length,
      'tip': tip,
      'messages': messages,
    });
  }

  Future<bool> toggle(Messenger m) async {
    if (enabled && permitted) {
      await channel.invokeMethod('disable');
    } else {
      final headers = m.net.headers;
      final result = await channel.invokeMethod<bool>('enable', {
        'account': m.account.address,
        'height': headers.length,
        'tip': headers.isEmpty ? '' : id(headers.last),
      });
      if (result != true) {
        await refresh();
        return false;
      }
    }
    await refresh();
    return true;
  }
}
