import 'dart:convert';
import 'dart:math' as math;

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'l10n.dart';
import 'protocol.dart';

const _storage = FlutterSecureStorage();
const _key = 'aegis.appLock.v1';
const _biometrics = MethodChannel('org.aegischat.aegis/biometrics');

Future<String> _derive((String, String) input) async {
  final key =
      await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 120000,
        bits: 256,
      ).deriveKey(
        secretKey: SecretKey(utf8.encode(input.$1)),
        nonce: base64Decode(input.$2),
      );
  return base64Encode(await key.extractBytes());
}

Future<bool> _biometric(String method, [String? reason]) async {
  try {
    return await _biometrics.invokeMethod<bool>(method, reason) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

class AppLock extends StatefulWidget {
  final Widget child;
  const AppLock({super.key, required this.child});
  static AppLockState of(BuildContext context) =>
      context.findAncestorStateOfType<AppLockState>()!;
  @override
  State<AppLock> createState() => AppLockState();
}

class AppLockState extends State<AppLock> with WidgetsBindingObserver {
  Json? record;
  bool ready = false, unlocked = false, opened = false, readFailed = false;
  int generation = 0;
  bool background = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  Future<void> load() async {
    try {
      final raw = await _storage.read(key: _key);
      if (!mounted) return;
      final data = raw == null ? null : jsonDecode(raw) as Json;
      if (data != null &&
          (data['salt'] is! String || data['hash'] is! String)) {
        throw const FormatException();
      }
      setState(() {
        record = data;
        ready = true;
        readFailed = false;
        unlocked = data == null;
        opened = unlocked;
      });
    } catch (_) {
      if (mounted) setState(() => readFailed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      background = true;
      generation++;
      if (mounted && unlocked && record != null) {
        setState(() => unlocked = false);
      }
    } else if (state == AppLifecycleState.resumed) {
      background = false;
    }
  }

  Future<void> store(Json? value) async {
    if (value == null) {
      await _storage.delete(key: _key);
    } else {
      await _storage.write(key: _key, value: jsonEncode(value));
    }
    if (mounted) setState(() => record = value);
  }

  Future<void> verify(String pin) async {
    final current = record!;
    final now = DateTime.now().millisecondsSinceEpoch;
    if ((current['retry'] as int? ?? 0) > now) {
      throw const FormatException('Too many attempts. Try again later.');
    }
    final derived = await compute(_derive, (pin, current['salt'] as String));
    final actual = base64Decode(derived),
        expected = base64Decode(current['hash']);
    var difference = actual.length ^ expected.length;
    for (var i = 0; i < math.min(actual.length, expected.length); i++) {
      difference |= actual[i] ^ expected[i];
    }
    if (difference != 0) {
      final attempts = (current['attempts'] as int? ?? 0) + 1;
      final seconds = attempts < 5
          ? 0
          : math.min(900, 30 << math.min(5, attempts - 5));
      await store({
        ...current,
        'attempts': attempts,
        'retry': now + seconds * 1000,
      });
      throw const FormatException('Incorrect PIN');
    }
    if (current['attempts'] != 0) {
      await store({...current, 'attempts': 0, 'retry': 0});
    }
  }

  Future<void> unlock(
    String pin, {
    required bool biometric,
    required String reason,
  }) async {
    final epoch = generation;
    if (biometric) {
      if (record?['biometric'] != true ||
          !await _biometric('authenticate', reason)) {
        throw const FormatException(
          'Biometric authentication was not completed',
        );
      }
    } else {
      await verify(pin);
    }
    if (mounted && !background && generation == epoch) {
      setState(() {
        unlocked = true;
        opened = true;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      if (opened)
        Offstage(
          offstage: !unlocked,
          child: ExcludeFocus(
            excluding: !unlocked,
            child: TickerMode(enabled: unlocked, child: widget.child),
          ),
        ),
      if (!unlocked)
        Positioned.fill(
          child: HeroControllerScope.none(
            child: Navigator(
              pages: [
                MaterialPage<void>(
                  child: ready
                      ? _Unlock(this)
                      : Scaffold(
                          body: Center(
                            child: readFailed
                                ? TextButton(
                                    onPressed: load,
                                    child: Text(context.tr('Retry')),
                                  )
                                : const CircularProgressIndicator(),
                          ),
                        ),
                ),
              ],
              onDidRemovePage: (_) {},
            ),
          ),
        ),
    ],
  );
}

class _Unlock extends StatefulWidget {
  final AppLockState lock;
  const _Unlock(this.lock);
  @override
  State<_Unlock> createState() => _UnlockState();
}

class _UnlockState extends State<_Unlock> {
  final input = TextEditingController();
  bool busy = false;
  String? message;
  Future<void> submit(bool biometric) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await widget.lock.unlock(
        input.text,
        biometric: biometric,
        reason: context.tr('Unlock Aegis'),
      );
    } catch (e) {
      input.clear();
      if (mounted) setState(() => message = context.describeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              children: [
                Text(
                  context.tr('Unlock Aegis'),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                _PinField(input, 'PIN'),
                if (message != null) Text(message!),
                FilledButton(
                  onPressed: busy ? null : () => submit(false),
                  child: Text(context.tr('Unlock')),
                ),
                if (widget.lock.record?['biometric'] == true)
                  TextButton(
                    onPressed: busy ? null : () => submit(true),
                    child: Text(context.tr('Use biometrics')),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _PinField extends StatelessWidget {
  final TextEditingController input;
  final String label;
  const _PinField(this.input, this.label);
  @override
  Widget build(BuildContext context) => TextField(
    controller: input,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(12),
    ],
    decoration: InputDecoration(labelText: context.tr(label)),
  );
}

class LockSettings extends StatefulWidget {
  const LockSettings({super.key});
  @override
  State<LockSettings> createState() => _LockSettingsState();
}

class _LockSettingsState extends State<LockSettings> {
  final current = TextEditingController(),
      next = TextEditingController(),
      repeat = TextEditingController();
  late final lock = AppLock.of(context);
  bool busy = false;
  late bool biometric = lock.record?['biometric'] == true;
  late final supported = _biometric('available');
  String? message;
  Future<void> save(bool disable) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final old = lock.record;
      if (old != null) await lock.verify(current.text);
      if (disable) {
        await lock.store(null);
      } else {
        var config = Map<String, dynamic>.from(lock.record ?? {});
        if (next.text.isNotEmpty || repeat.text.isNotEmpty || old == null) {
          if (!RegExp(r'^\d{6,12}$').hasMatch(next.text) ||
              next.text != repeat.text) {
            throw const FormatException('Enter the same 6–12 digit PIN twice');
          }
          final salt = base64Encode(randomBytes(16));
          config = {
            'salt': salt,
            'hash': await compute(_derive, (next.text, salt)),
            'attempts': 0,
            'retry': 0,
          };
        }
        if (biometric && old?['biometric'] != true) {
          if (!mounted) return;
          if (!await _biometric(
            'authenticate',
            context.tr('Enable biometric unlock'),
          )) {
            throw const FormatException(
              'Biometric authentication was not completed',
            );
          }
        }
        await lock.store({...config, 'biometric': biometric});
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => message = context.describeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    current.dispose();
    next.dispose();
    repeat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('App lock'))),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (lock.record != null) _PinField(current, 'Current PIN'),
        _PinField(next, 'New PIN (6–12 digits)'),
        _PinField(repeat, 'Confirm PIN'),
        FutureBuilder<bool>(
          future: supported,
          builder: (_, result) => result.data == true || biometric
              ? SwitchListTile(
                  title: Text(context.tr('Use biometrics')),
                  value: biometric,
                  onChanged: busy ? null : (v) => setState(() => biometric = v),
                )
              : const SizedBox.shrink(),
        ),
        if (message != null) Text(message!),
        FilledButton(
          onPressed: busy ? null : () => save(false),
          child: Text(context.tr('Save')),
        ),
        if (lock.record != null)
          TextButton(
            onPressed: busy ? null : () => save(true),
            child: Text(context.tr('Disable app lock')),
          ),
      ],
    ),
  );
}
