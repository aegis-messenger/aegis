import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'l10n.dart';
import 'protocol.dart';

class EmailRegistration {
  final String origin;
  const EmailRegistration(this.origin);
  factory EmailRegistration.configured() => EmailRegistration(
    Platform.environment['AEGIS_REGISTRATION_URL'] ??
        const String.fromEnvironment('AEGIS_REGISTRATION_URL'),
  );

  Future<Json> _post(String path, Json payload) async {
    final base = Uri.tryParse(origin);
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const FormatException(
        'Registration will open soon. Please try again later.',
      );
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(base.resolve('/email/$path'));
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      final bodyBytes = utf8.encode(jsonEncode(payload));
      req.contentLength = bodyBytes.length;
      req.add(bodyBytes);
      final response = await req.close().timeout(const Duration(seconds: 18));
      if (response.statusCode == 429) {
        throw const FormatException(
          'Too many requests. Please try again later.',
        );
      }
      if (response.statusCode == 403) {
        throw const FormatException('Check the code or request a new one.');
      }
      if (response.statusCode != 200) throw const HttpException('Unavailable');
      final body = jsonDecode(
        await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 8)),
      );
      if (body is! Json) throw const HttpException('Invalid response');
      return body;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> start(String email, String account, String language) async {
    final data = await _post('start', {
      'email': email,
      'account': account,
      'language': language,
    });
    final id = data['challenge'];
    if (id is! String || !RegExp(r'^[a-f0-9]{48}$').hasMatch(id)) {
      throw const HttpException('Invalid response');
    }
    return id;
  }

  Future<void> verify(String id, String code, Account account) async {
    final signature = await account.authenticate(['aegis-email-v1', id, code]);
    final data = await _post('verify', {
      'challenge': id,
      'code': code,
      'signature': signature,
    });
    if (data['verified'] != true) throw const HttpException('Invalid response');
  }
}

class EmailRegistrationPage extends StatefulWidget {
  final Account account;
  final EmailRegistration service;
  const EmailRegistrationPage(this.account, this.service, {super.key});
  @override
  State<EmailRegistrationPage> createState() => _EmailRegistrationPage();
}

class _EmailRegistrationPage extends State<EmailRegistrationPage> {
  final email = TextEditingController(), code = TextEditingController();
  final server = TextEditingController();
  EmailRegistration? deliveryService;
  String? challenge, error;
  bool busy = false;
  final focus = FocusNode();
  Timer? timer;
  int seconds = 0;

  @override
  void dispose() {
    timer?.cancel();
    focus.dispose();
    server.dispose();
    email.dispose();
    code.dispose();
    super.dispose();
  }

  void startCooldown() {
    timer?.cancel();
    seconds = 60;
    timer = Timer.periodic(const Duration(seconds: 1), (tick) {
      setState(() => seconds--);
      if (seconds == 0) tick.cancel();
    });
  }

  Future<void> submit({bool resend = false}) async {
    if (busy) return;
    final address = email.text.trim();
    final checking = challenge != null && !resend;
    if (!checking &&
        (!RegExp(r'^[^\s@,;<>:]+@[^\s@,;<>:]+\.[^\s@,;<>:]+$')
                .hasMatch(address) ||
            address.length > 254)) {
      setState(() => error = 'Enter your email address.');
      return;
    }
    if (checking && code.text.length != 6) {
      setState(() => error = 'Enter all six digits.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (checking) {
        await deliveryService!.verify(challenge!, code.text, widget.account);
        if (mounted) Navigator.of(context).pop(true);
      } else {
        final service = widget.service.origin.trim().isEmpty
            ? EmailRegistration(server.text.trim())
            : widget.service;
        final next = await service.start(
          address,
          widget.account.address,
          Localizations.localeOf(context).languageCode,
        );
        if (!mounted) return;
        setState(() {
          deliveryService = service;
          challenge = next;
          code.clear();
          startCooldown();
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) focus.requestFocus();
        });
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not connect. Please try again.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final checking = challenge != null;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 384),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: CircleAvatar(
                      radius: 42,
                      backgroundColor: colors.primaryContainer,
                      child: Icon(
                        checking
                            ? Icons.mark_email_unread_outlined
                            : Icons.mail_outline_rounded,
                        size: 42,
                        color: colors.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    context.tr(checking ? 'Check your email' : 'Your email'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.tr(
                      checking
                          ? 'Enter the code we sent to {email}.'
                          : 'We will send you a code to confirm your address.',
                      {'email': email.text.trim()},
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 26),
                  if (!checking && widget.service.origin.trim().isEmpty) ...[
                    TextField(
                      controller: server,
                      enabled: !busy,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: context.tr('Registration server'),
                        helperText: context.tr(
                          'HTTPS address from your Aegis operator',
                        ),
                        prefixIcon: const Icon(Icons.dns_outlined),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (checking)
                    _CodeInput(
                      controller: code,
                      focus: focus,
                      enabled: !busy,
                      onSubmit: () => submit(),
                    )
                  else
                    TextField(
                      controller: email,
                      enabled: !busy,
                      autofillHints: const [AutofillHints.email],
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      onSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        labelText: context.tr('Email address'),
                        prefixIcon: const Icon(Icons.mail_outline),
                        filled: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          context.tr(error!),
                          style: TextStyle(color: colors.error),
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: busy ? null : () => submit(),
                    child: Text(
                      context.tr(
                        busy
                            ? 'One moment…'
                            : checking
                            ? 'Confirm'
                            : 'Get code',
                      ),
                    ),
                  ),
                  if (checking) ...[
                    TextButton(
                      onPressed: busy || seconds > 0
                          ? null
                          : () => submit(resend: true),
                      child: Text(
                        seconds > 0
                            ? context.tr('Send again in {n}s', {'n': seconds})
                            : context.tr('Send another code'),
                      ),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              timer?.cancel();
                              seconds = 0;
                              challenge = null;
                              code.clear();
                              error = null;
                            }),
                      child: Text(context.tr('Change email address')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CodeInput extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focus;
  final bool enabled;
  final VoidCallback onSubmit;
  const _CodeInput({
    required this.controller,
    required this.focus,
    required this.enabled,
    required this.onSubmit,
  });
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.center,
      children: [
        TextField(
          controller: controller,
          focusNode: focus,
          enabled: enabled,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          autocorrect: false,
          showCursor: false,
          style: const TextStyle(color: Colors.transparent),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          decoration: InputDecoration(
            labelText: context.tr('Six-digit code'),
            floatingLabelBehavior: FloatingLabelBehavior.never,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 20),
          ),
          onSubmitted: (_) => onSubmit(),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: ListenableBuilder(
                listenable: Listenable.merge([controller, focus]),
                builder: (context, _) {
                  final digits = controller.text;
                  return Row(
                    children: [
                      for (var i = 0; i < 6; i++) ...[
                        if (i > 0) const SizedBox(width: 5),
                        Expanded(
                          child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                width: focus.hasFocus && i == digits.length
                                    ? 2
                                    : 1,
                                color: focus.hasFocus && i == digits.length
                                    ? colors.primary
                                    : colors.outlineVariant,
                              ),
                            ),
                            child: Text(
                              i < digits.length ? digits[i] : '',
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
