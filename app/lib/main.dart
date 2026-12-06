import 'inline_video.dart';
import 'call_screen.dart';
import 'video_preload.dart';

import 'package:video_player/video_player.dart';

import 'android_delivery.dart';
import 'history_search.dart';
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
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'appearance.dart';
import 'account_pages.dart';
import 'live_emoji.dart';
import 'nodes_page.dart';
import 'node_directory.dart';
import 'archive_net.dart';
import 'localized_issue.dart';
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
  if (Platform.isAndroid) await delivery.start();
}

class AegisApp extends StatefulWidget {
  const AegisApp({super.key});
  @override
  State<AegisApp> createState() => _AegisApp();
}

class _AegisApp extends State<AegisApp> {
  final storage = const FlutterSecureStorage();
  ThemeMode mode = Platform.isAndroid ? ThemeMode.dark : ThemeMode.system;
  String language =
          WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'ru'
          ? 'ru'
          : 'en',
      accent = 'Jade';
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
      if (mounted && !languageChanged && (stored == 'ru' || stored == 'en')) {
        setState(() => language = stored!);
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
  VideoPlayerController? voicePlayer;
  String? voiceId;
  File? playingFile;
  Future<void> stopVoice() async {
    final old = voicePlayer;
    final file = playingFile;
    voicePlayer = null;
    playingFile = null;
    voiceId = null;
    await old?.dispose();
    if (file != null && await file.exists()) await file.delete();
  }

  final bridge = DesktopBridge();
  final nodeInput = TextEditingController();
  Messenger? model;
  Timer? timer, directoryTimer;
  bool busy = true, recording = false;
  String? _selected;
  String? get selected => _selected;
  final drafts = <String, TextEditingValue>{};
  final replies = <String, String?>{};
  final focus = FocusNode();
  String? anchor, anchorAuthor;
  int limit = 50, jumpVersion = 0;
  bool staging = false, needsSync = false, switching = false;
  String? get reply => replies[selected];

  void jump([Json? e]) {
    anchor = e?['event'];
    anchorAuthor = e?['from'];
    limit = 50;
    jumpVersion++;
  }

  set selected(String? chat) {
    if (chat == _selected) return;
    unawaited(stopVoice());
    model?.videos.clearQueue();
    _selected = chat;
    jump();
    switching = true;
    final saved = chat == null ? null : model?.composer.draft(chat);
    final text = saved?['text'] as String? ?? '';
    draft.value =
        drafts[chat] ??
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
    if (chat != null) replies.putIfAbsent(chat, () => saved?['reply']);
    switching = false;
  }

  void saveDraft({bool force = false}) {
    final chat = selected;
    if (switching || chat == null || model == null) return;
    final prev = drafts[chat];
    drafts[chat] = draft.value;
    if (!force && prev?.text == draft.text) return;
    unawaited(
      model!.composer.putDraft(chat, draft.text, reply).catchError((Object e) {
        if (mounted) setState(() => error = e);
      }),
    );
  }

  void setReply(String? id) {
    setState(() => replies[selected!] = id);
    saveDraft(force: true);
    focus.requestFocus();
  }

  Future<void> post(Messenger m, Json g, String text) async {
    if (staging) return;
    final chat = g['chat'] as String;
    final target = replies[chat];
    setState(() => staging = true);
    try {
      await m.queueText(g, text, reply: target);
      if (!mounted) return;
      if (selected == chat) {
        if (draft.text == text && reply == target) {
          replies[chat] = null;
          draft.clear();
        }
        jump();
      } else if (drafts[chat]?.text == text && replies[chat] == target) {
        drafts[chat] = TextEditingValue.empty;
        replies[chat] = null;
      }
      needsSync = true;
      syncWhenIdle();
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => staging = false);
    }
  }

  Future<void> findMessage(Messenger m, [String? scope]) async {
    final entries = <HistoryHit>[];
    for (final g in m.groups.values) {
      if (scope != null && scope != g['chat']) continue;
      final title = m.chatTitle(g, contactLabel: context.tr('Contact'));
      for (final e in m.history(g['chat']).reversed) {
        if (e['type'] == 'text' || e['type'] == 'botText') {
          entries.add((chat: g['chat'] as String, title: title, message: e));
        }
      }
    }
    final hit = await openPage<HistoryHit>((_) => HistorySearch(entries));
    if (hit != null && mounted) {
      setState(() {
        closeStickers();
        selected = hit.chat;
        jump(hit.message);
      });
    }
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
    draft.addListener(saveDraft);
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

  bool openingNotification = false;
  Future<void> openNotification() async {
    final m = model;
    if (m == null || !mounted || !delivery.visible || openingNotification) {
      return;
    }
    openingNotification = true;
    try {
      final chat = await AndroidDelivery.channel.invokeMethod<String>(
        'destination',
      );
      if (chat == null || !mounted) return;
      if (!m.groups.containsKey(chat)) {
        try {
          await m.sync();
        } catch (_) {}
      }
      if (!mounted || !m.groups.containsKey(chat)) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() {
        section = Section.chats;
        selected = chat;
        closeStickers();
      });
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && selected == chat) {
        await AndroidDelivery.channel.invokeMethod('opened', chat);
      }
    } finally {
      openingNotification = false;
    }
  }

  void syncWhenIdle() {
    if (Platform.isAndroid && !delivery.visible) return;
    final active = model;
    if (mounted &&
        active != null &&
        !busy &&
        ModalRoute.of(context)?.isCurrent == true) {
      needsSync = false;
      unawaited(
        run(() async {
          await applyAppearanceAndRoute();
          await active.sync();
          await active.archiveMissingPreferences();
        }),
      );
    }
  }

  Future<void> _login(String words, {String? node}) async {
    model = await DeliverySession.open(
      words,
      language: widget.language,
      theme: widget.mode.name,
      node: node,
    );
    await vault.write(key: 'aegis.phrase', value: words);
    if (node != null) await _applyNode(model!, node);
    await applyAppearanceAndRoute();
    directoryTimer?.cancel();
    final active = model!;
    if (Platform.isAndroid) {
      delivery.calls?.removeListener(callChanged);
      delivery.calls?.addListener(callChanged);
      delivery.foregroundTip = syncWhenIdle;
      delivery.onChange = () {
        if (mounted) setState(() {});
      };
      delivery.onNavigate = () => unawaited(openNotification());
      await delivery.refresh();
    } else {
      active.net.onArchiveChanged = syncWhenIdle;
    }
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

  Future<void> _applyNode(Messenger m, String node) async {
    final route = <String, dynamic>{
      'peers': [node],
      'tor': m.net.torPort,
      'bridge': m.state['bridge'] is String ? m.state['bridge'] : '',
    };
    if (!validRoute(route)) {
      throw const FormatException('Check the node address');
    }
    m.net.primary = null;
    if (jsonEncode(route) == jsonEncode(m.route)) return;
    m.net.peers = [node];
    await m.updatePreferences({'route': route});
  }

  void callChanged() {
    if (!mounted) return;
    setState(() {});
    final calls = delivery.calls;
    if (calls?.current?.phase == 'Incoming call' && delivery.visible) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    if (calls?.notice != null && delivery.visible) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr(calls!.notice!))));
      calls.notice = null;
    }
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
      if (mounted && needsSync) scheduleMicrotask(syncWhenIdle);
    }
  }

  @override
  void dispose() {
    delivery.calls?.removeListener(callChanged);
    timer?.cancel();
    directoryTimer?.cancel();
    bridge.stop();
    unawaited(stopVoice());
    focus.dispose();
    draft.dispose();
    nodeInput.dispose();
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
      final node = normalizeNode(nodeInput.text);
      final words = newPhrase();
      final confirmed = await openPage<bool>(
        (_) => RecoveryPage(words, registration: true),
      );
      if (confirmed == true) await _login(words, node: node);
    } else {
      final result = await openPage<RestoreResult>(
        (_) => RestorePage(initialNode: nodeInput.text),
      );
      if (result != null) {
        await _login(result.words, node: result.node);
        if (mounted) {
          await openPage<void>(
            (_) => ArchiveRestorePage(
              model!,
              () => networkSettings(bootstrap: true),
            ),
          );
        }
      }
    }
  }

  Future<void> newChat() async {
    final fields = await inputPage(context.tr('New chat'), [
      InputField(context.tr('Name or @username')),
      InputField(
        context.tr('Invitations for a group'),
        lines: 4,
        hint: context.tr(
          'A direct chat only needs an @username. Paste invitations to create a group, or leave both fields empty for personal notes.',
        ),
      ),
    ], submit: context.tr('Create chat'));
    if (fields == null || fields.first.isEmpty) return;
    closeStickers();
    final invites = fields.last
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final first = fields.first.trim();
    if (invites.isEmpty && first.startsWith('@')) {
      await model!.sync();
      final found = model!.addressFor(first);
      if (found == null) throw const FormatException('Username not found');
      selected = await model!.requestContact(first, found);
      section = Section.chats;
      await model!.sync();
      if (selected == null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('Contact request sent'))),
        );
      }
      return;
    }
    selected = await model!.createChat(first, invites);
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
    final qr = FriendQr.encode(code);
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
                child: FriendQrView(
                  qr,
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
      final png = await renderFriendQr(code);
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

  Future<void> manageBots() async {
    final m = model!;
    await m.sync();
    await m.loadProfiles();
    while (mounted) {
      final bots = (m.state['bots'] as List? ?? const []).cast<String>();
      final action = await openPage<String>(
        (ctx) => DetailPage(
          title: Text(context.tr('Bots')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr(
                  'Create a bot, copy its token, and run the Aegis Bot library on your own server. Bots chat without invitations.',
                ),
              ),
              const SizedBox(height: 12),
              for (final address in bots)
                ListTile(
                  title: Text(m.profiles[address]?.label ?? address),
                  subtitle: Text(address),
                  onTap: () => Navigator.pop(ctx, 'open:$address'),
                  trailing: IconButton(
                    tooltip: context.tr('Bot token'),
                    icon: const Icon(Icons.key_outlined),
                    onPressed: () => Navigator.pop(ctx, 'token:$address'),
                  ),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'create'),
                icon: const Icon(Icons.add),
                label: Text(context.tr('Create bot')),
              ),
            ],
          ),
        ),
      );
      if (action == null || !mounted) return;
      if (action == 'create') {
        await createBot();
        continue;
      }
      final address = action.split(':').last;
      if (action.startsWith('open:')) {
        selected = await m.startBot(address);
        section = Section.chats;
        return;
      }
      if (action.startsWith('token:')) {
        final phrase = await vault.read(key: 'aegis.bot.$address');
        if (phrase != null) {
          if (!mounted) return;
          await display(
            context.tr('Bot token'),
            '${botToken(phrase)}\n\n${context.tr('Anyone with this token can run the bot. Keep it private.')}',
          );
        }
      }
    }
  }

  Future<void> createBot() async {
    final m = model!;
    final fields = await inputPage(context.tr('Create bot'), [
      InputField(context.tr('Bot name')),
      InputField(context.tr('Username'), hint: '@name_bot'),
    ], submit: context.tr('Create bot'));
    if (fields == null) return;
    final profile = PublicProfile.create(fields[1], fields[0]);
    if (profile.username.isEmpty) {
      throw const FormatException('Choose a username for the bot');
    }
    try {
      await m.sync();
    } on LocalizedIssue catch (e) {
      if (e.message != 'Publication deferred') rethrow;
    }
    await m.loadProfiles();
    if (m.addressFor(profile.username) != null) {
      throw const FormatException('This username is already taken');
    }
    final phrase = newPhrase();
    final bot = await Account.restore(phrase);
    final record = PublicProfile.create(
      profile.username,
      profile.name,
      bot: true,
      archive: bot.archiveKey,
    );
    final tx = await bot.sign('profile', profileTopic, record.encode());
    // Keep the token before touching the network. A node outage must not make
    // the freshly generated bot unrecoverable.
    await vault.write(key: 'aegis.bot.${bot.address}', value: phrase);
    final bots = List<String>.from(m.state['bots'] as List? ?? const []);
    if (!bots.contains(bot.address)) bots.add(bot.address);
    m.state['bots'] = bots;
    // The signed profile stays in the durable outbox. sync() retries it after
    // the connection returns instead of losing it with the error dialog.
    await m.enqueue([tx]);
    var deferred = false;
    try {
      await m.net.publish(tx);
    } on LocalizedIssue catch (e) {
      if (e.message != 'Publication deferred') rethrow;
      deferred = true;
    }
    await m.net.refresh();
    await m.loadProfiles();
    if (!mounted) return;
    final warning = deferred || !m.net.heights.containsKey(id(tx))
        ? '\n\n${context.tr('The bot profile will be published when a node is available.')}'
        : '';
    await display(
      context.tr('Bot token'),
      '${botToken(phrase)}\n\n${context.tr('Anyone with this token can run the bot. Keep it private.')}$warning',
    );
  }

  Future<void> exportChats() async {
    final m = model!;
    await m.sync();
    final secrets = <String, String>{};
    for (final address
        in (m.state['bots'] as List? ?? const []).cast<String>()) {
      final token = await vault.read(key: 'aegis.bot.$address');
      if (token != null) secrets['aegis.bot.$address'] = token;
    }
    final wire = await m.exportTransfer(secrets: secrets);
    if (!mounted) return;
    final path = await FilePicker.platform.saveFile(
      dialogTitle: context.tr('Export chats'),
      fileName: 'aegis-chats.aegis',
      type: FileType.custom,
      allowedExtensions: ['aegis'],
      bytes: Uint8List.fromList(utf8.encode(wire)),
    );
    if (path != null && mounted) {
      await display(
        context.tr('Chats exported'),
        context.tr('Open this file on the new Aegis build with Import chats.'),
        copy: false,
      );
    }
  }

  Future<void> importChats() async {
    final result = await openPage<RestoreResult>(
      (_) => RestorePage(initialNode: nodeInput.text),
    );
    if (result == null) return;
    final words = result.words;
    final file = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['aegis'],
      withData: true,
    );
    if (file == null) return;
    final path = file.files.single.path;
    final bytes =
        file.files.single.bytes ??
        (path == null ? null : await File(path).readAsBytes());
    if (bytes == null) {
      throw const FormatException('Could not read the chat file');
    }
    final account = await Account.restore(words);
    final support = await getApplicationSupportDirectory();
    final transfer = await Messenger.importTransfer(
      words,
      Directory('${support.path}/${account.address}'),
      utf8.decode(bytes),
    );
    await vault.write(
      key: 'device.${account.address}',
      value: base64Encode(transfer.deviceSecret),
    );
    for (final entry in transfer.secrets.entries) {
      await vault.write(key: entry.key, value: entry.value);
    }
    await _login(words, node: result.node);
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
      case 'delivery':
        final ok = await delivery.toggle(m);
        if (!ok && mounted) {
          final open = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(ctx.tr('Allow message notifications')),
              content: Text(
                ctx.tr('Enable notifications for Aegis in Android settings.'),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(ctx.tr('Cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(ctx.tr('Settings')),
                ),
              ],
            ),
          );
          if (open == true) {
            await AndroidDelivery.channel.invokeMethod('settings');
          }
        }
        return;
      case 'localPortrait':
        final bytes = await pickSocialImage();
        if (bytes != null) {
          m.state['localPortrait'] = base64Encode(await stickerImage(bytes));
          await m.save();
        }
        return;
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
        final profile = m.profiles[found]!;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(profile.label),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (profile.bot) Text(ctx.tr('Bot')),
                SelectableText(found),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(ctx.tr('Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  ctx.tr(profile.bot ? 'Open bot chat' : 'Add contact'),
                ),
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
      case 'preloadVideos':
        m.state['preloadVideos'] = m.state['preloadVideos'] == false;
        m.videos.clearQueue();
        await m.save();
      case 'turn':
        final saved = await vault.read(key: 'aegis.call.turn');
        if (!mounted) return;
        final previous = saved == null
            ? <String, dynamic>{}
            : jsonDecode(saved) as Json;
        final fields = await inputPage(context.tr('Call relay (TURN)'), [
          InputField(
            'TURN URL',
            initial: previous['urls'] ?? '',
            hint: 'turns:turn.example.org:5349',
          ),
          InputField(
            context.tr('Username'),
            initial: previous['username'] ?? '',
          ),
          InputField(
            context.tr('Password'),
            secret: true,
            initial: previous['credential'] ?? '',
          ),
        ]);
        if (fields == null) return;
        final url = fields[0].trim();
        if (url.isEmpty) {
          await vault.delete(key: 'aegis.call.turn');
          return;
        }
        if (!RegExp(
          r'^turns?:[a-zA-Z0-9.\-\[\]:]+(:[0-9]+)?(\?transport=(tcp|udp))?$',
        ).hasMatch(url)) {
          throw const FormatException('Invalid TURN URL');
        }
        await vault.write(
          key: 'aegis.call.turn',
          value: jsonEncode({
            'urls': url,
            'username': fields[1],
            'credential': fields[2],
          }),
        );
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
      case 'bots':
        await manageBots();
      case 'exportChats':
        await exportChats();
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
    if (kind == 'photo') {
      final photo = await pickSocialImage();
      if (photo == null || !mounted) return;
      final thumbnail = await stickerImage(photo);
      if (!mounted) return;
      final caption = await ask(
        context.tr('Photo caption'),
        hint: context.tr('Optional'),
      );
      if (caption == null) return;
      if (caption.length > 1024) {
        throw const FormatException('Caption exceeds 1024 characters');
      }
      final m = model!;
      await m.send(
        g,
        'gif',
        photo[0] == 0x89
            ? 'photo.png'
            : photo[0] == 0x52
            ? 'photo.webp'
            : 'photo.jpg',
        bytes: photo,
        photo: 'png/${hash(thumbnail)}',
        stickerPng: base64Encode(thumbnail),
        caption: caption,
      );
      await m.sync();
      return;
    }
    String? path;
    String? label;
    if ((kind == 'circle' || kind == 'video') &&
        (Platform.isAndroid || Platform.isIOS)) {
      final picked = await ImagePicker().pickVideo(
        source: kind == 'video' ? ImageSource.gallery : ImageSource.camera,
        maxDuration: const Duration(seconds: 60),
      );
      path = picked?.path;
      label = picked?.name;
    } else {
      final allowed = switch (kind) {
        'circle' || 'video' => ['mp4', 'mov'],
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
    if (Platform.isAndroid &&
        e['type'] == 'voice' &&
        voiceId == e['event'] &&
        voicePlayer != null) {
      final player = voicePlayer!;
      if (player.value.isPlaying) {
        await player.pause();
      } else {
        if (player.value.isCompleted) await player.seekTo(Duration.zero);
        await player.play();
      }
      return;
    }
    final bytes = await (VideoPreload.supports(e)
        ? model!.videos.read(e)
        : model!.media(e));
    final tmp = await getTemporaryDirectory();
    final ext = (e['body'] as String).split('.').last.toLowerCase();
    final allowed = {'gif', 'jpg', 'm4a', 'aac', 'ogg', 'wav', 'mp4', 'mov'};
    if (!allowed.contains(ext) &&
        !(e['type'] == 'gif' &&
            e['photo'] != null &&
            {'png', 'jpeg', 'webp'}.contains(ext))) {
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
      if (Platform.isAndroid && e['type'] == 'voice') {
        await stopVoice();
        await file.writeAsBytes(bytes);
        final player = VideoPlayerController.file(file);
        voicePlayer = player;
        voiceId = e['event'];
        playingFile = file;
        try {
          await player.initialize();
          var playing = false;
          player.addListener(() {
            if (mounted && playing != player.value.isPlaying) {
              playing = player.value.isPlaying;
              setState(() {});
            }
          });
          await player.play();
        } catch (_) {
          await stopVoice();
          rethrow;
        }
        return;
      }
      if (VideoPreload.supports(e) &&
          (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
        try {
          if (!mounted) return;
          await showDialog<void>(
            context: context,
            builder: (_) => CirclePlayer(file, circle: e['type'] == 'circle'),
          );
        } finally {
          if (await file.exists()) await file.delete();
        }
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AegisMark(size: 80),
                  const SizedBox(height: 24),
                  Text(
                    'Aegis',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.displayMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.tr(
                      'Message friends, share photos and send voice notes.',
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    key: const ValueKey('welcome-archive-node'),
                    controller: nodeInput,
                    keyboardType: TextInputType.url,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: context.tr('Archive node (optional)'),
                      hintText: 'http://127.0.0.1:8787',
                      helperText: context.tr(
                        'Leave empty to use the default node.',
                      ),
                      prefixIcon: const Icon(Icons.dns_outlined),
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: busy ? null : () => run(() => enter(true)),
                    child: Text(context.tr('Create account')),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => run(() => enter(false)),
                    child: Text(context.tr('Restore with words')),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => run(importChats),
                    child: Text(context.tr('Import chats')),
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
    final pins = {
      for (final row in rows)
        if (m.composer.pinned(row.id)) row.id,
    };
    rows.sort(
      (a, b) => pins.contains(a.id) == pins.contains(b.id)
          ? stamp(b).compareTo(stamp(a))
          : pins.contains(a.id)
          ? -1
          : 1,
    );
    return Inbox(
      markRead: (chats) => run(() async {
        for (final chat in chats) {
          final latest = m
              .history(chat)
              .where(
                (e) =>
                    e['tx'] != null &&
                    e['from'] != m.account.address &&
                    e['type'] != 'reaction',
              )
              .lastOrNull;
          if (latest != null) await m.composer.markRead(chat, latest['tx']);
        }
      }),
      pins: pins,
      counts: {for (final r in rows) r.id: m.unread(r.id)},
      drafts: {
        for (final r in rows)
          r.id: drafts[r.id]?.text ?? m.composer.draft(r.id)?["text"] ?? "",
      },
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

  final marking = <String>{};
  void markVisible(Messenger m, String chat, String tx) {
    if (m.composer.cursor(chat) == tx || !marking.add(chat)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted ||
            selected != chat ||
            anchor != null ||
            ModalRoute.of(context)?.isCurrent != true ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          return;
        }
        await m.composer.markRead(chat, tx);
        if (mounted) setState(() {});
      } catch (e) {
        if (mounted) {
          setState(() => error = e);
          return;
        }
      } finally {
        marking.remove(chat);
      }
    });
  }

  Widget conversation(Messenger m, Json g, bool wide) {
    final history = m.history(g['chat']);
    final bot = m.isBotChat(g);
    final writable = m.deviceInChat(g);
    final memberCount = (g['members'] as List)
        .map((v) => v['account'])
        .toSet()
        .length;
    final all = history.where((e) => e['type'] != 'reaction').toList();
    final latestIncoming = all
        .where((e) => e["from"] != m.account.address && e["tx"] != null)
        .lastOrNull;
    final byId = <String, Json?>{};
    final reactionIndex = <String, List<String>>{};
    for (final e in all) {
      final id = e['event'] as String;
      byId[id] = byId.containsKey(id) ? null : e;
    }
    for (final e in history) {
      if (e['type'] == 'reaction' && e['target'] is String) {
        (reactionIndex[e['target']] ??= []).add(e['body']);
      }
    }
    String quote(Object? key) => byId[key] == null
        ? context.tr('Original unavailable')
        : messagePreview(context, byId[key]);
    final pos = anchor == null
        ? -1
        : all.indexWhere(
            (e) => e['event'] == anchor && e['from'] == anchorAuthor,
          );
    final end = pos < 0 ? all.length : pos + 1;
    final start = end > limit ? end - limit : 0;
    final messages = all.sublist(start, end);
    return Column(
      children: [
        ListTile(
          minLeadingWidth: wide ? null : 84,
          leading: wide
              ? ChatAvatar(
                  m.chatTitle(g, contactLabel: context.tr('Contact')),
                  g['chat'],
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: recording
                          ? null
                          : () => setState(() {
                              closeStickers();
                              selected = null;
                            }),
                      tooltip: MaterialLocalizations.of(context)
                          .backButtonTooltip,
                      icon: const Icon(Icons.arrow_back),
                    ),
                    ChatAvatar(
                      m.chatTitle(g, contactLabel: context.tr("Contact")),
                      g["chat"],
                      radius: 18,
                    ),
                  ],
                ),
          title: Text(
            m.chatTitle(g, contactLabel: context.tr('Contact')),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            bot
                ? context.tr('Bot')
                : memberCount == 2
                ? context.tr('Personal chat')
                : memberCount == 1
                ? context.tr('Personal notes')
                : context.tr('Members: {members}', {'members': memberCount}),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!bot && delivery.calls?.peers(g).isNotEmpty == true)
                PopupMenuButton<bool>(
                  tooltip: context.tr('Call'),
                  icon: const Icon(Icons.call_outlined),
                  enabled: !recording && delivery.calls!.current == null,
                  onSelected: (video) => delivery.calls!.dial(g, video),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: false,
                      child: Text(context.tr('Voice call')),
                    ),
                    PopupMenuItem(
                      value: true,
                      child: Text(context.tr('Video call')),
                    ),
                  ],
                ),
              IconButton(
                tooltip: context.tr('Search messages'),
                icon: const Icon(Icons.search),
                onPressed: recording ? null : () => findMessage(m, g['chat']),
              ),
              PopupMenuButton<String>(
                enabled: !busy,
                onSelected: (v) => run(
                  () => v == "pin"
                      ? m.composer.pin(g["chat"], !m.composer.pinned(g["chat"]))
                      : chatAction(g, v),
                ),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'pin',
                    child: Text(
                      context.tr(
                        m.composer.pinned(g['chat'])
                            ? 'Unpin chat'
                            : 'Pin chat',
                      ),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'folder',
                    child: Text(context.tr('Move to folder')),
                  ),
                  if (!bot && writable && g['owner'] == m.account.address) ...[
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
                      key: ValueKey((g['chat'], jumpVersion)),
                      reverse: true,
                      padding: const EdgeInsets.all(16),
                      itemCount: messages.length + (start > 0 ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i == messages.length) {
                          return TextButton(
                            onPressed: () => setState(() => limit += 50),
                            child: Text(context.tr('Earlier messages')),
                          );
                        }
                        final e = messages[messages.length - i - 1];
                        if (m.state['preloadVideos'] != false &&
                            !offline &&
                            m.net.torPort == 0) {
                          m.videos.visible(e);
                        }
                        if (anchor == null &&
                            identical(e, latestIncoming) &&
                            error == null) {
                          markVisible(m, g['chat'], e['tx']);
                        }
                        final own = e['from'] == m.account.address;
                        final reactions = reactionIndex[e['event']] ?? [];
                        final original = byId[e['target']];
                        final failed =
                            own && m.failedIntents.contains(e['event']);
                        final bubble = MessageBubble(
                          video:
                              Platform.isAndroid &&
                                  VideoPreload.supports(e) &&
                                  e['height'] != null
                              ? InlineVideo(
                                  key: ValueKey(e['event']),
                                  circle: e['type'] == 'circle',
                                  read: () => m.videos.read(e),
                                )
                              : null,
                          offline: offline,
                          failed: failed,
                          retry: failed && !busy
                              ? () => run(() async {
                                  m.failedIntents.remove(e['event']);
                                  await m.sync();
                                })
                              : null,
                          discard: failed && !busy
                              ? () => run(() async {
                                  await m.discardFailed(e['event']);
                                })
                              : null,
                          quoted:
                              (e['type'] == 'text' || e['type'] == 'botText') &&
                                  e['target'] is String
                              ? quote(e['target'])
                              : null,
                          jump: original == null
                              ? null
                              : () => setState(() => jump(original)),
                          reply: writable && byId[e['event']] != null
                              ? () => setReply(e['event'])
                              : null,
                          motion: m.state['motion'] != false,
                          compact: m.state['compact'] == true,
                          messageSize: (m.state['messageSize'] as int? ?? 16)
                              .toDouble(),
                          event: e,
                          playing:
                              voiceId == e['event'] &&
                              voicePlayer?.value.isPlaying == true,
                          senderName: memberCount > 2
                              ? m.profiles[e['from']]?.label ??
                                    context.tr('Contact')
                              : null,
                          own: own,
                          reactions: reactions,
                          play: busy || e['height'] == null
                              ? null
                              : () => run(() => play(e)),
                          react: busy || !writable || bot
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
                          key: ValueKey((e['from'], e['event'])),
                          children: [
                            if (day != null &&
                                (previous < 0 ||
                                    day != messageDay(messages[previous])))
                              ChatDay(day),
                            if (pos >= 0 && i == 0)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                    width: 2,
                                  ),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: bubble,
                              )
                            else
                              bubble,
                          ],
                        );
                      },
                    ),
                  ),
                ),
                if (anchor != null)
                  TextButton.icon(
                    onPressed: () => setState(() => jump()),
                    icon: const Icon(Icons.arrow_downward),
                    label: Text(context.tr('Latest messages')),
                  ),
                if (reply != null)
                  Row(
                    children: [
                      const SizedBox(width: 16),
                      Expanded(child: QuotePanel(quote(reply))),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: context.tr('Cancel reply'),
                        onPressed: () => setReply(null),
                      ),
                    ],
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
                'Read-only history. Send this device invitation to the chat creator and ask them to choose Add device.',
              ),
            ),
            trailing: TextButton(
              onPressed: busy ? null : () => run(() => accountMenu('invite')),
              child: Text(context.tr('Device invitation')),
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
                          enabled: !bot && !busy && !recording,
                          tooltip: context.tr('Attachment'),
                          icon: const Icon(Icons.attach_file),
                          onSelected: (k) => run(() => attach(g, k)),
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'video',
                              child: Text(context.tr('Video')),
                            ),
                            PopupMenuItem(
                              value: 'circle',
                              child: Text(context.tr('Video note')),
                            ),
                            PopupMenuItem(
                              value: 'photo',
                              child: Text(context.tr('Photo')),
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
                          onPressed: busy || recording || bot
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
                            focusNode: focus,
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
                      onPressed: send
                          ? (staging ? null : () => post(m, g, v.text))
                          : (busy || bot ? null : () => run(() => voice(g))),
                      icon: Icon(
                        send
                            ? Icons.arrow_upward_rounded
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
    final queued = m?.pendingCount ?? 0;
    final mobileChat = !wide && section == Section.chats && group != null;
    final stickersOpen =
        group != null &&
        stickerChat == group['chat'] &&
        section == Section.chats;
    return PopScope(
      canPop: !stickersOpen && !mobileChat,
      onPopInvokedWithResult: (popped, _) {
        if (popped || recording) return;
        if (MediaQuery.viewInsetsOf(context).bottom > 0) {
          FocusManager.instance.primaryFocus?.unfocus();
          return;
        }
        setState(() {
          if (stickersOpen) {
            closeStickers();
          } else if (mobileChat) {
            selected = null;
          }
        });
      },
      child: Scaffold(
        appBar:
            mobileChat ||
                (Platform.isAndroid && m != null && section != Section.chats) ||
                (Platform.isAndroid && delivery.calls?.current != null)
            ? null
            : Platform.isAndroid && m != null
            ? AppBar(
                toolbarHeight: 48,
                centerTitle: true,
                title: const Text(
                  'Aegis',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                leading: IconButton(
                  tooltip: context.tr('Sync'),
                  onPressed: busy ? null : () => run(() => m.sync()),
                  icon: const Icon(Icons.sync, size: 20),
                ),
                actions: [
                  if (section == Section.chats) ...[
                    IconButton(
                      tooltip: context.tr('Search messages'),
                      onPressed: recording ? null : () => findMessage(m),
                      icon: const Icon(Icons.search),
                    ),
                    IconButton(
                      tooltip: context.tr('New chat'),
                      onPressed: busy || recording ? null : () => run(newChat),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  ],
                ],
              )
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
                    if (section == Section.chats)
                      IconButton(
                        tooltip: context.tr('Search messages'),
                        icon: const Icon(Icons.search),
                        onPressed: recording ? null : () => findMessage(m),
                      ),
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
            m == null ||
                delivery.calls?.current != null ||
                (!wide && section == Section.chats && group != null)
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
          child: Platform.isAndroid && delivery.calls?.current != null
              ? CallScreen(
                  delivery.calls!,
                  delivery.calls!.current!,
                  key: ValueKey(delivery.calls!.current!.id),
                )
              : Column(
                  children: [
                    if (busy) const LinearProgressIndicator(minHeight: 2),
                    if (offline && m != null)
                      Material(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHigh,
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.cloud_off_outlined),
                          title: Text(context.tr('Waiting for a connection')),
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
                                  width:
                                      (MediaQuery.sizeOf(context).width * .32)
                                          .clamp(280, 390),
                                  child: chatList(m),
                                ),
                                const VerticalDivider(width: 1),
                                Expanded(
                                  child: group == null
                                      ? ChatBackdrop(
                                          child: Center(
                                            child: Text(
                                              context.tr('Select a chat'),
                                            ),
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
