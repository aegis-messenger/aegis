import 'l10n.dart';
import 'recovery_page.dart';
import 'release_update.dart';
import 'app_lock.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:openmls/openmls.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'appearance.dart';
import 'account_pages.dart';
import 'live_emoji.dart';
import 'nodes_page.dart';
import 'node_directory.dart';
import 'archive_net.dart';
import 'account_data.dart';
import 'sections.dart';
import 'social_images.dart';
import 'friend_card.dart';
import 'stickers.dart';
import 'inbox.dart';
import 'input_page.dart';
import 'message_bubble.dart';
import 'circle_player.dart';
import 'bridge.dart';
import 'messenger.dart';
import 'protocol.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (managedDesktop) {
    try {
      final support = await getApplicationSupportDirectory();
      if (await launchInstalledUpdate(
        Directory('${support.path}/updates'),
        arguments,
      )) {
        exit(0);
      }
    } on Exception {
      // The bundled client can still run when user storage is unavailable.
    }
  }
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'OpenMLS',
    ], await rootBundle.loadString('assets/openmls-notices.txt'));
  });
  runApp(const AegisApp());
}

class AegisApp extends StatefulWidget {
  const AegisApp({super.key});
  @override
  State<AegisApp> createState() => _AegisApp();
}

class _AegisApp extends State<AegisApp> {
  final storage = const FlutterSecureStorage();
  ThemeMode mode = ThemeMode.system;
  String language = 'en', accent = 'Ocean';
  bool languageChanged = false;
  bool changed = false;
  Future<void> saving = Future<void>.value();
  @override
  void initState() {
    super.initState();
    unawaited(loadTheme());
    unawaited(loadLanguage());
  }

  Future<void> loadTheme() async {
    try {
      final saved = await storage.read(key: 'aegis.appearance');
      final stored = ThemeMode.values.where((v) => v.name == saved).firstOrNull;
      if (mounted && !changed && stored != null) setState(() => mode = stored);
    } on PlatformException {
      return;
    }
  }

  Future<void> loadLanguage() async {
    try {
      final stored = await storage.read(key: 'aegis.language');
      if (mounted && !languageChanged && stored == 'ru') {
        setState(() => language = 'ru');
      }
    } on PlatformException {
      return;
    }
  }

  void setLanguage(String value) {
    setState(() {
      languageChanged = true;
      language = value;
    });
    saving = saving.then((_) async {
      try {
        await storage.write(key: 'aegis.language', value: value);
      } on PlatformException {
        return;
      }
    });
  }

  void setTheme(ThemeMode value) {
    setState(() {
      changed = true;
      mode = value;
    });
    saving = saving.then((_) async {
      try {
        await storage.write(key: 'aegis.appearance', value: value.name);
      } on PlatformException {
        return;
      }
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Aegis',
    locale: Locale(language),
    supportedLocales: const [Locale('en'), Locale('ru')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    debugShowCheckedModeBanner: false,
    theme: aegisTheme(Brightness.light, accent),
    darkTheme: aegisTheme(Brightness.dark, accent),
    themeMode: mode,
    builder: (_, child) => AppLock(child: child!),
    home: Shell(
      accent: accent,
      onAccent: (v) => setState(() => accent = v),
      mode: mode,
      onTheme: setTheme,
      language: language,
      onLanguage: setLanguage,
    ),
  );
}

class Shell extends StatefulWidget {
  final String accent;
  final ValueChanged<String> onAccent;
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onTheme;
  final String language;
  final ValueChanged<String> onLanguage;
  const Shell({
    super.key,
    required this.accent,
    required this.onAccent,
    required this.mode,
    required this.onTheme,
    required this.language,
    required this.onLanguage,
  });
  @override
  State<Shell> createState() => _Shell();
}

class _Shell extends State<Shell> {
  final vault = const FlutterSecureStorage();
  final draft = TextEditingController();
  AudioRecorder? _recorder;
  final bridge = DesktopBridge();
  Messenger? model;
  Timer? timer, directoryTimer;
  bool busy = true, recording = false;
  String? _selected;
  String? get selected => _selected;
  final drafts = <String, TextEditingValue>{};

  set selected(String? chat) {
    if (chat == _selected) return;
    if (_selected != null && draft.text.isNotEmpty) {
      drafts[_selected!] = draft.value;
    }
    _selected = chat;
    draft.value = drafts.remove(chat) ?? TextEditingValue.empty;
  }

  Object? error;
  Section section = Section.chats;
  String? stickerChat;
  StickerChoice? previewSticker;

  void closeStickers() {
    stickerChat = null;
    previewSticker = null;
  }

  bool offline = false;
  String? bridgeConfig;
  Future<void> applyAppearanceAndRoute() async {
    final m = model;
    if (m == null) return;
    if (mounted && widget.accent != m.state['accent']) {
      widget.onAccent(m.state['accent']);
    }
    final lang = m.state['language'];
    if (mounted && (lang == 'ru' || lang == 'en') && widget.language != lang) {
      widget.onLanguage(lang);
    }
    final mode = ThemeMode.values
        .where((v) => v.name == m.state['theme'])
        .firstOrNull;
    if (mounted && mode != null && widget.mode != mode) widget.onTheme(mode);
    final line = (Platform.isAndroid || Platform.isIOS)
        ? ''
        : (m.state['bridge'] ?? '') as String;
    final config = jsonEncode([line, m.net.torPort]);
    if (config != bridgeConfig) {
      await bridge.start(line, m.net.torPort, m.home);
      bridgeConfig = config;
    }
  }

  StreamSubscription<Amplitude>? sampling;
  final meter = <int>[];
  final elapsed = Stopwatch();

  @override
  void initState() {
    super.initState();
    unawaited(_startup());
  }

  Future<void> _startup() async {
    try {
      final phrase = await vault.read(key: 'aegis.phrase');
      if (phrase != null) await _login(phrase);
    } catch (e) {
      error = e;
    }
    if (mounted) setState(() => busy = false);
    timer = Timer.periodic(const Duration(seconds: 8), (_) => syncWhenIdle());
  }

  void syncWhenIdle() {
    final active = model;
    if (mounted &&
        active != null &&
        !busy &&
        ModalRoute.of(context)?.isCurrent == true) {
      unawaited(
        run(() async {
          await applyAppearanceAndRoute();
          await active.sync();
          await active.archiveMissingPreferences();
        }),
      );
    }
  }

  Future<void> _login(String words) async {
    await Openmls.init();
    final a = await Account.restore(words);
    final keyName = 'device.${a.address}';
    var secret = await vault.read(key: keyName);
    if (secret == null) {
      secret = base64Encode(randomBytes(32));
      await vault.write(key: keyName, value: secret);
    }
    final home = await getApplicationSupportDirectory();
    model = await Messenger.load(
      words,
      Directory('${home.path}/${a.address}'),
      base64Decode(secret),
      [
        Platform.environment['AEGIS_NODE_URL'] ??
            (Platform.isAndroid
                ? 'http://10.0.2.2:8787'
                : 'http://127.0.0.1:8787'),
      ],
      localLanguage: await vault.read(key: 'aegis.language') ?? widget.language,
      localTheme: await vault.read(key: 'aegis.appearance') ?? widget.mode.name,
    );
    await vault.write(key: 'aegis.phrase', value: words);
    await applyAppearanceAndRoute();
    directoryTimer?.cancel();
    final active = model!;
    active.net.onArchiveChanged = syncWhenIdle;
    unawaited(updateDirectory(active));
    if (assetName(clientVersion) != null) {
      unawaited(checkUpdate(active, automatic: true));
    }
    directoryTimer = Timer.periodic(directoryInterval, (_) {
      unawaited(updateDirectory(active, force: true));
      if (assetName(clientVersion) != null) {
        unawaited(checkUpdate(active, automatic: true));
      }
    });
  }

  Future<void> updateDirectory(Messenger m, {bool force = false}) async {
    if (!m.net.directoryEnabled) return;
    await m.net.refreshDirectory(force: force);
    if (!mounted || model != m) return;
    try {
      await m.save();
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
    if (mounted) setState(() {});
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
      await applyAppearanceAndRoute();
      if (model?.net.primary != null) offline = false;
    } on ArchiveUnavailable {
      offline = true;
    } catch (e) {
      error = e;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    directoryTimer?.cancel();
    bridge.stop();
    draft.dispose();
    unawaited(sampling?.cancel());
    unawaited(_recorder?.dispose());
    super.dispose();
  }

  Future<T?> openPage<T>(WidgetBuilder builder) =>
      Navigator.of(context).push(MaterialPageRoute<T>(builder: builder));

  Future<List<String>?> inputPage(
    String title,
    List<InputField> fields, {
    String submit = 'Done',
  }) => Navigator.of(context).push(
    MaterialPageRoute<List<String>>(
      builder: (_) => InputPage(title, fields, submit: submit),
    ),
  );

  Future<String?> ask(
    String title, {
    String value = '',
    int lines = 1,
    String hint = '',
    bool secret = false,
  }) async {
    return (await inputPage(title, [
      InputField(
        title,
        initial: value,
        lines: lines,
        hint: hint,
        secret: secret,
      ),
    ]))?.single;
  }

  Future<void> display(String title, String value, {bool copy = true}) async {
    await openPage<void>(
      (ctx) => DetailPage(
        title: Text(title),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(child: SelectableText(value)),
        ),
        actions: [
          if (copy)
            TextButton.icon(
              onPressed: () => Clipboard.setData(ClipboardData(text: value)),
              icon: const Icon(Icons.copy),
              label: Text(context.tr('Copy')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.tr('Done')),
          ),
        ],
      ),
    );
  }

  Future<void> enter(bool create) async {
    if (create) {
      final words = newPhrase();
      final confirmed = await openPage<bool>(
        (_) => RecoveryPage(words, registration: true),
      );
      if (confirmed == true) await _login(words);
    } else {
      final words = await openPage<String>((_) => const RestorePage());
      if (words != null) await _login(words);
    }
  }

  Future<void> newChat() async {
    final fields = await inputPage(context.tr('New chat'), [
      InputField(context.tr('Chat name')),
      InputField(
        context.tr('Device invitations'),
        lines: 4,
        hint: context.tr(
          'Paste invitations from your contacts. Leave blank for personal notes.',
        ),
      ),
    ], submit: context.tr('Create chat'));
    if (fields == null || fields.first.isEmpty) return;
    closeStickers();
    selected = await model!.createChat(
      fields.first,
      fields.last.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList(),
    );
    await model!.sync();
  }

  Future<void> networkSettings({bool bootstrap = false}) async {
    final m = model!;
    final desktop = !Platform.isAndroid && !Platform.isIOS;
    final settings = await openPage<Json>(
      (_) => NodesPage(
        m.net,
        desktop: desktop,
        bootstrap: bootstrap,
        bridge: m.state['bridge'] ?? '',
        refresh: () => updateDirectory(m, force: true),
      ),
    );
    if (settings == null) return;
    final route = settings['route'] as Json;
    final peers = List<String>.from(route['peers']);
    final n = route['tor'] as int;
    final line = route['bridge'] as String;
    if (bootstrap) {
      // Use this route only to find the account archive, then honour the saved route.
      m.net.directoryEnabled = false;
      m.net.peers = peers;
      m.net.primary = null;
      m.net.torPort = n;
      bridgeConfig = null;
      try {
        await bridge.start(line, n, m.home);
        await m.sync();
      } finally {
        m.net.directoryEnabled = m.state['directoryEnabled'] != false;
        final restored = m.route;
        m.net.peers = List<String>.from(restored['peers']);
        m.net.primary = null;
        m.net.torPort = restored['tor'];
        await applyAppearanceAndRoute();
      }
      return;
    }
    final wasEnabled = m.net.directoryEnabled;
    await m.updatePreferences(settings);
    await applyAppearanceAndRoute();
    if (!wasEnabled && m.net.directoryEnabled) {
      await updateDirectory(m, force: true);
    }
    await m.sync();
  }

  Future<Uint8List?> pickSocialImage({
    bool camera = false,
    bool sticker = false,
  }) async {
    XFile? file;
    if (camera) {
      file = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1920,
        maxHeight: 1920,
      );
    } else {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: sticker
            ? ['png', 'webp']
            : ['png', 'jpg', 'jpeg', 'webp'],
      );
      file = result?.xFiles.single;
    }
    if (file == null) return null;
    if (await file.length() > imageFileLimit) {
      throw const FormatException('Choose an image up to 12 MiB');
    }
    return file.readAsBytes();
  }

  Future<void> myQr() async {
    final code = friendCode(await model!.invite());
    final png = await renderFriendQr(code);
    if (!mounted) return;
    final action = await openPage<String>(
      (ctx) => DetailPage(
        title: Text(context.tr('My QR code')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Image.memory(
                  png,
                  filterQuality: FilterQuality.none,
                  semanticLabel: context.tr('Invitation QR code'),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                context.tr(
                  'Show this code to one friend. Open a new code for the next friend.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'copy'),
            child: Text(context.tr('Copy code')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: Text(context.tr('Save PNG')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.tr('Done')),
          ),
        ],
      ),
    );
    if (action == 'copy') await Clipboard.setData(ClipboardData(text: code));
    if (action == 'save') {
      await FilePicker.platform.saveFile(
        fileName: 'aegis-friend.png',
        type: FileType.custom,
        allowedExtensions: ['png'],
        bytes: png,
      );
    }
  }

  Future<void> scanFriend({String? expectedPeer}) async {
    final m = model!;
    final source = await openPage<String>(
      (ctx) => DetailPage(
        title: Text(context.tr('Add friend by QR')),
        content: Column(
          children: [
            if (Platform.isAndroid || Platform.isIOS)
              ListTile(
                onTap: () => Navigator.pop(ctx, 'camera'),
                title: Text(context.tr('Take a photo of a QR code')),
              ),
            ListTile(
              onTap: () => Navigator.pop(ctx, 'file'),
              title: Text(context.tr('Open an image')),
            ),
            ListTile(
              onTap: () => Navigator.pop(ctx, 'paste'),
              title: Text(context.tr('Paste copied code')),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    String code;
    if (source == 'paste') {
      code = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } else {
      final bytes = await pickSocialImage(camera: source == 'camera');
      if (bytes == null) return;
      code = await scanFriendQr(bytes);
    }
    final address = (await m.inspectFriend(code))['account'] as String;
    if (expectedPeer != null && address != expectedPeer) {
      throw const FormatException('The QR code belongs to a different contact');
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('Add this friend?')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (m.profiles[address] case final profile?) Text(profile.label),
            SelectableText(address),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('Open direct chat')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    selected = await m.addFriend(code);
    section = Section.chats;
    await m.sync();
  }

  List<StickerChoice> savedStickers(Messenger m) {
    final saved = <String, StickerChoice>{};
    for (final g in m.groups.values) {
      for (final e in m.history(g['chat'])) {
        if (e['type'] == 'sticker' &&
            e['from'] == m.account.address &&
            e['art'] is String) {
          saved[e['body']] = (
            key: e['body'] as String,
            art: e['art'] as String,
          );
        }
      }
    }
    return saved.values.toList();
  }

  Future<void> importSticker(String chat) async {
    final input = await pickSocialImage(sticker: true);
    if (input == null) return;
    final png = await stickerImage(input);
    if (!mounted || stickerChat != chat) return;
    setState(
      () => previewSticker = (key: 'png/${hash(png)}', art: base64Encode(png)),
    );
  }

  Future<void> sendSticker(Json group, StickerChoice sticker) async {
    final m = model!;
    await m.send(group, 'sticker', sticker.key, stickerPng: sticker.art);
    if (mounted && stickerChat == group['chat']) setState(closeStickers);
    await m.sync();
  }

  Future<void> chooseLanguage() async {
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(ctx.tr('Language')),
        children: [
          for (final (code, name) in [('en', 'English'), ('ru', 'Русский')])
            ListTile(
              title: Text(name),
              trailing: code == widget.language
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.pop(ctx, code),
            ),
        ],
      ),
    );
    if (value == null || value == widget.language) return;
    if (model != null) await model!.updatePreferences({'language': value});
    widget.onLanguage(value);
  }

  DateTime? lastUpdateCheck;
  bool checkingUpdate = false;
  Future<void> checkUpdate(Messenger active, {bool automatic = false}) async {
    if (checkingUpdate || !identical(active, model)) return;
    checkingUpdate = true;
    Directory? temporary;
    try {
      if (automatic) {
        if (await vault.read(key: 'aegis.autoUpdates') != 'on') return;
        if (lastUpdateCheck != null &&
            DateTime.now().difference(lastUpdateCheck!) <
                const Duration(hours: 24)) {
          return;
        }
        lastUpdateCheck = DateTime.now();
      }
      final update = await ReleaseUpdate.check(active.net);
      if (!mounted || !identical(active, model)) return;
      if (update == null) {
        if (!automatic) {
          await display(
            context.tr('Updates'),
            context.tr('This version is up to date'),
            copy: false,
          );
        }
        return;
      }
      final support = await getApplicationSupportDirectory();
      final root = Directory('${support.path}/updates');
      final installed = desktopExecutable(
        Directory('${root.path}/${update.tag}'),
      );
      if (!managedDesktop || !await installed.exists()) {
        temporary = await (await getTemporaryDirectory()).createTemp(
          'aegis-update-',
        );
        final file = await update.download(temporary, active.net.torPort);
        if (!mounted || !identical(active, model)) return;
        if (managedDesktop) {
          await stageDesktop(file, root, update.tag);
        } else {
          // Keep the verified file available while the system installer reads it.
          final cache = Directory(
            '${(await getTemporaryDirectory()).path}/aegis-releases/${update.tag}',
          );
          await cache.create(recursive: true);
          final saved = await file.rename('${cache.path}/${update.name}');
          if (!mounted) return;
          final install = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('Aegis ${update.tag}'),
              content: Text(ctx.tr('Update downloaded and verified')),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(ctx.tr('Later')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(ctx.tr('Open update')),
                ),
              ],
            ),
          );
          if (install == true) {
            final opened = await OpenFilex.open(saved.path);
            if (opened.type != ResultType.done) {
              throw StateError(opened.message);
            }
          }
          return;
        }
      }
      if (mounted) {
        await display(
          'Aegis ${update.tag}',
          context.tr('Restart Aegis to use the update'),
          copy: false,
        );
      }
    } catch (e) {
      if (!automatic && mounted) {
        await display(
          context.tr('Updates'),
          context.describeError(e),
          copy: false,
        );
      }
    } finally {
      checkingUpdate = false;
      if (temporary != null && await temporary.exists()) {
        await temporary.delete(recursive: true);
      }
    }
  }

  Future<void> accountMenu(String action) async {
    final m = model!;
    if (action.startsWith('accept:') || action.startsWith('decline:')) {
      final tx = action.split(':').last;
      final request = m.contactRequests.where((e) => e['tx'] == tx).firstOrNull;
      if (request == null) return;
      if (action.startsWith('accept:')) {
        selected = await m.acceptContact(request);
        section = Section.chats;
      } else {
        await m.declineContact(request);
      }
      return;
    }
    switch (action) {
      case 'rename':
        final old = m.profiles[m.account.address];
        final profile = await openPage<PublicProfile>(
          (_) => EditProfilePage(
            name: old?.name ?? m.state['displayName'] ?? '',
            username: old?.username ?? '',
          ),
        );
        if (profile != null) {
          await m.publishProfile(profile.name, profile.username);
        }
      case 'myQr':
        await myQr();
      case 'scanFriend':
        await scanFriend();
      case 'lookup':
        final query = await ask(
          context.tr('Find by @username'),
          hint: '@username',
        );
        if (query == null || query.isEmpty) return;
        await m.sync();
        final found = m.addressFor(query);
        if (found == null) throw const FormatException('Username not found');
        if (!mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(m.profiles[found]!.label),
            content: SelectableText(found),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(ctx.tr('Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(ctx.tr('Add contact')),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        final chat = await m.requestContact(query, found);
        if (chat != null) {
          selected = chat;
          section = Section.chats;
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.tr('Contact request sent'))),
          );
        }
      case 'bootstrap':
        await networkSettings(bootstrap: true);
      case 'language':
        await chooseLanguage();
      case 'theme':
        final initial = <String, dynamic>{
          for (final k in [
            'theme',
            'accent',
            'messageSize',
            'compact',
            'motion',
          ])
            k: m.state[k],
        };
        final patch = await openPage<Json>((_) => StylePage(initial));
        if (patch != null && patch.isNotEmpty) {
          await m.updatePreferences(patch);
          await applyAppearanceAndRoute();
        }
      case 'sessions':
        await openPage<void>((_) => SessionsPage(m.sessions));
      case 'recovery':
        final phrase = await vault.read(key: 'aegis.phrase');
        if (phrase != null) {
          await openPage<void>((_) => RecoveryPage(phrase));
        }
      case 'invite':
        final invite = await m.invite();
        if (!mounted) return;
        await display(context.tr('Single-use device invitation'), invite);
      case 'wallet':
        final transfer = await openPage<bool>(
          (_) => WalletPage(m.account.address, () async {
            final reader = ArchiveNet([...m.net.peers], torPort: m.net.torPort)
              ..discovered = [...m.net.discovered]
              ..directoryEnabled = m.net.directoryEnabled
              ..headers = m.net.headers;
            await reader.refresh();
            final result = await reader.request(
              reader.primary!,
              '/balance/${m.account.address}',
            );
            if (result is! int || result < 0) {
              throw const FormatException('Balance unavailable');
            }
            return result;
          }),
        );
        if (transfer == true && mounted) await accountMenu('transfer');
      case 'transfer':
        final who = await ask(context.tr('Recipient address'));
        if (who == null) return;
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(who)) {
          throw const FormatException('Check the wallet address');
        }
        if (!mounted) return;
        final amount = await ask(context.tr('Amount in test coins'));
        if (amount == null) return;
        if (!RegExp(r'^[1-9][0-9]{0,14}$').hasMatch(amount)) {
          throw const FormatException('Enter a positive whole number');
        }
        final transfer = await m.account.sign('pay', who, amount);
        await m.enqueue([transfer]);
        await m.sync(reportTransfer: id(transfer));
      case 'nodes':
        await networkSettings();
      case 'appLock':
        await openPage<void>((_) => const LockSettings());
      case 'updates':
        final enabled = await vault.read(key: 'aegis.autoUpdates') == 'on';
        if (!mounted) return;
        final action = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text('${ctx.tr('Updates')} · $clientVersion'),
            children: [
              SwitchListTile(
                value: enabled,
                title: Text(ctx.tr('Automatically download updates')),
                onChanged: (_) => Navigator.pop(ctx, 'toggle'),
              ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, 'check'),
                child: Text(ctx.tr('Check for updates')),
              ),
            ],
          ),
        );
        if (action == 'toggle') {
          await vault.write(
            key: 'aegis.autoUpdates',
            value: enabled ? 'off' : 'on',
          );
        }
        if (action == 'check' || (action == 'toggle' && !enabled)) {
          await checkUpdate(m);
        }
      case 'licenses':
        showLicensePage(context: context, applicationName: 'Aegis');
      case 'block':
        final who = await ask(
          context.tr('Block an account'),
          hint: context.tr('Contact’s public address'),
        );
        if (who != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(who)) {
          await m.updatePreferences({'block': who});
          await m.sync();
        }
    }
  }

  Future<void> attach(Json g, String kind) async {
    String? path;
    String? label;
    if (kind == 'circle' && (Platform.isAndroid || Platform.isIOS)) {
      final picked = await ImagePicker().pickVideo(
        source: ImageSource.camera,
        maxDuration: const Duration(seconds: 60),
      );
      path = picked?.path;
      label = picked?.name;
    } else {
      final allowed = switch (kind) {
        'circle' => ['mp4', 'mov'],
        'voice' => ['m4a', 'aac', 'wav', 'ogg'],
        _ => ['gif'],
      };
      final pick = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: allowed,
      );
      path = pick?.files.single.path;
      label = pick?.files.single.name;
    }
    if (path == null) return;
    await sendFile(g, kind, File(path), label ?? kind);
  }

  Future<void> sendFile(
    Json g,
    String kind,
    File file,
    String name, {
    int? durationMs,
    List<int>? levels,
  }) async {
    if (await file.length() > maxMedia) {
      throw const FormatException('Maximum size is 16 MiB');
    }
    await model!.send(
      g,
      kind,
      name,
      bytes: await file.readAsBytes(),
      durationMs: durationMs,
      levels: levels,
    );
    await model!.sync();
  }

  Future<void> voice(Json g) async {
    final recorder = _recorder ??= AudioRecorder();
    if (recording) {
      final path = await recorder.stop();
      elapsed.stop();
      await sampling?.cancel();
      final bars = [
        for (int i = 0; i < meter.length && i < 32; i++)
          meter[i * meter.length ~/ (meter.length < 32 ? meter.length : 32)],
      ];
      recording = false;
      if (path != null) {
        final file = File(path);
        try {
          await sendFile(
            g,
            'voice',
            file,
            'voice.m4a',
            durationMs: elapsed.elapsedMilliseconds,
            levels: bars,
          );
        } finally {
          if (await file.exists()) await file.delete();
        }
      }
    } else {
      if (!await recorder.hasPermission()) {
        throw StateError('Allow microphone access');
      }
      final tmp = await getTemporaryDirectory();
      await recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: '${tmp.path}/${hex(randomBytes(12))}.m4a',
      );
      elapsed
        ..reset()
        ..start();
      meter.clear();
      sampling = recorder
          .onAmplitudeChanged(const Duration(milliseconds: 150))
          .listen((a) {
            if (a.current.isFinite) {
              meter.add(((a.current + 60) * 100 / 60).clamp(0, 100).round());
            }
          }, onError: (Object _) {});
      recording = true;
    }
  }

  Future<void> play(Json e) async {
    final bytes = await model!.media(e);
    final tmp = await getTemporaryDirectory();
    final ext = (e['body'] as String).split('.').last.toLowerCase();
    final allowed = {'gif', 'm4a', 'aac', 'ogg', 'wav', 'mp4', 'mov'};
    if (!allowed.contains(ext)) {
      throw const FormatException('Unknown media format');
    }
    if (e['type'] == 'gif') {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: Image.memory(bytes),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.tr('Close')),
            ),
          ],
        ),
      );
    } else {
      final file = File('${tmp.path}/${hash(bytes)}.$ext');
      await file.writeAsBytes(bytes);
      if (e['type'] == 'circle' &&
          (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (_) => CirclePlayer(file),
        );
        await file.delete();
      } else {
        final opened = await OpenFilex.open(file.path);
        if (opened.type != ResultType.done) throw StateError(opened.message);
      }
    }
    await model!.sync();
  }

  Future<void> chatAction(Json g, String action) async {
    final m = model!;
    if (action == 'folder') {
      final name = await ask(
        context.tr('Chat folder'),
        value: m.folder(g['chat']),
      );
      if (name == null) return;
      await m.setFolder(g['chat'], name);
    } else if (action == 'add') {
      final card = await ask(context.tr('New device invitation'), lines: 3);
      if (card == null) return;
      await m.membership(g, addCard: card);
    } else {
      final devices = List<Json>.from(g['members'])
          .where((r) => r['device'] != m.state['device']);
      final device = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(context.tr('Revoke device')),
          children: [
            for (final d in devices)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, d['device']),
                child: Text(
                  '${m.profiles[d['account']]?.label ?? d['account'].substring(0, 12)} · ${d['device'].substring(0, 12)}',
                ),
              ),
          ],
        ),
      );
      if (device == null) return;
      await m.membership(g, removeDevice: device);
    }
    await m.sync();
  }

  Widget welcome() => ChatBackdrop(
    child: SizedBox.expand(
      child: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AegisMark(size: 80),
                  const SizedBox(height: 24),
                  Text(
                    'Aegis',
                    style: Theme.of(context).textTheme.displayMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.tr(
                      'Private chats on the test network. Your 24 recovery words give you access on another device.',
                    ),
                  ),
                  const SizedBox(height: 26),
                  FilledButton(
                    onPressed: busy ? null : () => run(() => enter(true)),
                    child: Text(context.tr('Create account')),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => run(() => enter(false)),
                    child: Text(context.tr('Restore with words')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  Widget chatList(Messenger m) {
    final rows = <InboxRow>[
      for (final g in m.groups.values)
        (
          id: g['chat'] as String,
          name: m.chatTitle(g, contactLabel: context.tr('Contact')),
          folder: m.folder(g['chat']),
          last: m
              .history(g['chat'])
              .where((e) => e['type'] != 'reaction')
              .lastOrNull,
        ),
    ];
    int stamp(InboxRow r) => r.last?['sentAt'] is int ? r.last!['sentAt'] : 0;
    rows.sort((a, b) => stamp(b).compareTo(stamp(a)));
    return Inbox(
      compact: m.state['compact'] == true,
      rows: rows,
      selected: selected,
      compose: busy || recording ? null : () => run(newChat),
      open: recording
          ? null
          : (id) => setState(() {
              closeStickers();
              selected = id;
            }),
    );
  }

  Widget conversation(Messenger m, Json g, bool wide) {
    final history = m.history(g['chat']);
    final writable = m.deviceInChat(g);
    final messages = history.where((e) => e['type'] != 'reaction').toList();
    return Column(
      children: [
        ListTile(
          leading: wide
              ? ChatAvatar(
                  m.chatTitle(g, contactLabel: context.tr('Contact')),
                  g['chat'],
                )
              : IconButton(
                  onPressed: recording
                      ? null
                      : () => setState(() {
                          closeStickers();
                          selected = null;
                        }),
                  icon: const Icon(Icons.arrow_back),
                ),
          title: Text(
            m.chatTitle(g, contactLabel: context.tr('Contact')),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            context.tr('{members} members · Backed up to block {height}', {
              'members': (g['members'] as List)
                  .map((v) => v['account'])
                  .toSet()
                  .length,
              'height':
                  history
                      .where((e) => e['height'] != null)
                      .lastOrNull?['height'] ??
                  g['height'],
            }),
          ),
          trailing: PopupMenuButton<String>(
            enabled: !busy,
            onSelected: (v) => run(() => chatAction(g, v)),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'folder',
                child: Text(context.tr('Move to folder')),
              ),
              if (writable && g['owner'] == m.account.address) ...[
                PopupMenuItem(
                  value: 'add',
                  child: Text(context.tr('Add device')),
                ),
                PopupMenuItem(
                  value: 'remove',
                  child: Text(context.tr('Revoke device')),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (_, bounds) => Column(
              children: [
                Expanded(
                  child: ChatBackdrop(
                    child: ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.all(16),
                      itemCount: messages.length,
                      itemBuilder: (context, i) {
                        final e = messages[messages.length - i - 1];
                        final own = e['from'] == m.account.address;
                        final reactions = history
                            .where(
                              (r) =>
                                  r['type'] == 'reaction' &&
                                  r['target'] == e['event'],
                            )
                            .map((r) => r['body'] as String)
                            .toList();
                        final bubble = MessageBubble(
                          motion: m.state['motion'] != false,
                          compact: m.state['compact'] == true,
                          messageSize: (m.state['messageSize'] as int? ?? 16)
                              .toDouble(),
                          event: e,
                          senderName: m.profiles[e['from']]?.label,
                          own: own,
                          reactions: reactions,
                          play: busy || e['height'] == null
                              ? null
                              : () => run(() => play(e)),
                          react: busy || !writable
                              ? null
                              : () => run(() async {
                                  final r = await ask(
                                    context.tr('Reaction'),
                                    value: '👍',
                                  );
                                  if (r != null && r.isNotEmpty) {
                                    await m.send(
                                      g,
                                      'reaction',
                                      r,
                                      target: e['event'],
                                    );
                                    await m.sync();
                                  }
                                }),
                        );
                        final previous = messages.length - i - 2;
                        final day = messageDay(e);
                        return Column(
                          key: ValueKey(e['event']),
                          children: [
                            if (day != null &&
                                (previous < 0 ||
                                    day != messageDay(messages[previous])))
                              ChatDay(day),
                            bubble,
                          ],
                        );
                      },
                    ),
                  ),
                ),
                if (stickerChat == g['chat'])
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: bounds.maxHeight * .55,
                    ),
                    child: StickerPicker(
                      savedStickers(m),
                      preview: previewSticker,
                      select: busy
                          ? null
                          : (item) => run(() => sendSticker(g, item)),
                      onImport: busy
                          ? null
                          : () => run(() => importSticker(g['chat'])),
                      close: () => setState(closeStickers),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        if (!writable)
          ListTile(
            title: Text(context.tr('Recovered history')),
            subtitle: Text(
              context.tr(
                'The creator can invite this device. To continue in a new chat, use a fresh invitation.',
              ),
            ),
            trailing: TextButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final peer = m.directPeer(g);
                      if (peer == null) {
                        await newChat();
                      } else {
                        await scanFriend(expectedPeer: peer);
                      }
                    }),
              child: Text(context.tr('New chat')),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(26),
                    ),
                    child: Row(
                      children: [
                        PopupMenuButton<String>(
                          enabled: !busy && !recording,
                          tooltip: context.tr('Attachment'),
                          icon: const Icon(Icons.attach_file),
                          onSelected: (k) => run(() => attach(g, k)),
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'circle',
                              child: Text(context.tr('Video note')),
                            ),
                            PopupMenuItem(value: 'gif', child: Text('GIF')),
                            PopupMenuItem(
                              value: 'voice',
                              child: Text(context.tr('Audio file')),
                            ),
                          ],
                        ),
                        IconButton(
                          tooltip: context.tr('Stickers'),
                          icon: const Icon(Icons.sticky_note_2_outlined),
                          onPressed: busy || recording
                              ? null
                              : () {
                                  FocusScope.of(context).unfocus();
                                  setState(() {
                                    final opened = stickerChat == g['chat'];
                                    closeStickers();
                                    if (!opened) stickerChat = g['chat'];
                                  });
                                },
                        ),
                        Expanded(
                          child: TextField(
                            controller: draft,
                            onTap: () {
                              if (stickerChat != null) setState(closeStickers);
                            },
                            readOnly: recording,
                            minLines: 1,
                            maxLines: 4,
                            decoration: InputDecoration(
                              hintText: recording
                                  ? context.tr('Recording…')
                                  : context.tr('Message'),
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: context.tr('Emoji'),
                          enabled: !recording,
                          icon: const Icon(Icons.sentiment_satisfied_alt),
                          onSelected: (emoji) {
                            final selection = draft.selection;
                            final start = selection.isValid
                                ? selection.start
                                : draft.text.length;
                            final end = selection.isValid
                                ? selection.end
                                : start;
                            draft.value = TextEditingValue(
                              text: draft.text.replaceRange(start, end, emoji),
                              selection: TextSelection.collapsed(
                                offset: start + emoji.length,
                              ),
                            );
                          },
                          itemBuilder: (_) => [
                            for (final emoji in liveEmoji)
                              PopupMenuItem(value: emoji, child: Text(emoji)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: draft,
                  builder: (_, v, _) {
                    final send = !recording && v.text.trim().isNotEmpty;
                    return IconButton.filled(
                      tooltip: send
                          ? context.tr('Send')
                          : recording
                          ? context.tr('Send recording')
                          : context.tr('Record voice message'),
                      onPressed: busy
                          ? null
                          : () => run(() async {
                              if (!send) {
                                await voice(g);
                                return;
                              }
                              await m.send(g, 'text', v.text);
                              if (selected == g['chat'] &&
                                  draft.text == v.text) {
                                draft.clear();
                              } else if (drafts[g['chat']]?.text == v.text) {
                                drafts.remove(g['chat']);
                              }
                              await m.sync();
                            }),
                      icon: Icon(
                        send
                            ? Icons.send_rounded
                            : recording
                            ? Icons.stop
                            : Icons.mic_none,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = model;
    final group = m?.groups[selected];
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final queued =
        m?.out.where((t) => !m.net.heights.containsKey(id(t))).length ?? 0;
    final mobileChat = !wide && section == Section.chats && group != null;
    final stickersOpen =
        group != null &&
        stickerChat == group['chat'] &&
        section == Section.chats;
    return PopScope(
      canPop: !stickersOpen && !mobileChat,
      onPopInvokedWithResult: (popped, _) {
        if (popped || recording) return;
        setState(() {
          if (stickersOpen) {
            closeStickers();
          } else if (mobileChat) {
            selected = null;
          }
        });
      },
      child: Scaffold(
        appBar: mobileChat
            ? null
            : AppBar(
                leading: const Padding(
                  padding: EdgeInsets.all(10),
                  child: AegisMark(),
                ),
                centerTitle: false,
                titleSpacing: 0,
                title: Text(
                  m == null || section == Section.chats
                      ? 'Aegis'
                      : context.tr(section.label),
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                actions: [
                  if (m == null)
                    IconButton(
                      icon: const Icon(Icons.language),
                      tooltip: context.tr('Language'),
                      onPressed: busy ? null : chooseLanguage,
                    ),
                  if (m == null)
                    PopupMenuButton<ThemeMode>(
                      tooltip: context.tr('Appearance'),
                      initialValue: widget.mode,
                      onSelected: widget.onTheme,
                      icon: const Icon(Icons.contrast),
                      itemBuilder: (_) => [
                        for (final item in const {
                          ThemeMode.system: 'System default',
                          ThemeMode.light: 'Light',
                          ThemeMode.dark: 'Dark',
                        }.entries)
                          CheckedPopupMenuItem(
                            value: item.key,
                            checked: widget.mode == item.key,
                            child: Text(context.tr(item.value)),
                          ),
                      ],
                    ),
                  if (m != null) ...[
                    if (queued > 0)
                      Tooltip(
                        message: context.tr('Queued: {n}', {'n': queued}),
                        child: Center(child: Text('↑ $queued')),
                      ),
                    IconButton(
                      tooltip: context.tr('Sync'),
                      onPressed: busy ? null : () => run(() => m.sync()),
                      icon: const Icon(Icons.sync),
                    ),
                  ],
                ],
              ),
        bottomNavigationBar:
            m == null || (!wide && section == Section.chats && group != null)
            ? null
            : SectionDock(
                active: section,
                change: recording
                    ? null
                    : (s) => setState(() {
                        closeStickers();
                        section = s;
                      }),
              ),
        body: SafeArea(
          child: Column(
            children: [
              if (busy) const LinearProgressIndicator(minHeight: 2),
              if (offline && m != null)
                Material(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.cloud_off_outlined),
                    title: Text(context.tr('Node offline')),
                    trailing: TextButton(
                      onPressed: busy ? null : () => run(networkSettings),
                      child: Text(context.tr('Connect')),
                    ),
                  ),
                ),
              if (error != null)
                Container(
                  width: double.infinity,
                  color: Theme.of(context).colorScheme.errorContainer,
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    context.describeError(error!),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              Expanded(
                child: m == null
                    ? welcome()
                    : section != Section.chats
                    ? AccountSection(
                        section: section,
                        messenger: m,
                        action: busy
                            ? null
                            : (key) => run(() => accountMenu(key)),
                        openChat: (id) => setState(() {
                          closeStickers();
                          section = Section.chats;
                          selected = id;
                        }),
                      )
                    : wide
                    ? Row(
                        children: [
                          SizedBox(
                            width: (MediaQuery.sizeOf(context).width * .32)
                                .clamp(280, 390),
                            child: chatList(m),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(
                            child: group == null
                                ? ChatBackdrop(
                                    child: Center(
                                      child: Text(context.tr('Select a chat')),
                                    ),
                                  )
                                : conversation(m, group, true),
                          ),
                        ],
                      )
                    : group == null
                    ? chatList(m)
                    : conversation(m, group, false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
