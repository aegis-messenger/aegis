import 'messenger.dart';
import 'archive_net.dart';

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'input_page.dart';
import 'l10n.dart';
import 'account_data.dart';
import 'recovery_data.dart';

class RecoveryPage extends StatefulWidget {
  final String phrase;
  final bool registration;
  const RecoveryPage(this.phrase, {super.key, this.registration = false});
  @override
  State<RecoveryPage> createState() => _RecoveryPage();
}

class _RecoveryPage extends State<RecoveryPage> {
  late final words = widget.phrase.split(' ');
  late final positions = (List.generate(
    24,
    (i) => i,
  )..shuffle(Random.secure())).take(2).toList()..sort();
  final answers = ['', ''];
  bool checking = false, writing = false;
  String? notice;

  Future<void> save() async {
    setState(() {
      writing = true;
      notice = null;
    });
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: context.tr('Save phrase file'),
        fileName: 'aegis-recovery.txt',
        type: FileType.custom,
        allowedExtensions: ['txt'],
        bytes: Uint8List.fromList(utf8.encode(recoveryFile(widget.phrase))),
      );
      if (mounted && path != null) setState(() => notice = 'File saved');
    } catch (_) {
      if (mounted) {
        setState(
          () => notice = 'Could not save the file. Try another location.',
        );
      }
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  void check() {
    if (positions.indexed.every(
      (p) => answers[p.$1].trim().toLowerCase() == words[p.$2],
    )) {
      Navigator.pop(context, true);
    } else {
      setState(() => notice = 'Check both words and try again.');
    }
  }

  @override
  Widget build(BuildContext context) => DetailPage(
    title: Text(
      context.tr(checking ? 'Confirm your recovery words' : 'Recovery phrase'),
    ),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!checking) ...[
          Text(
            context.tr(
              'Save these 24 words somewhere private. They open your chats and wallet on another device. Only you should have a copy.',
            ),
          ),
          const SizedBox(height: 16),
          for (var row = 0; row < 12; row++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  for (final i in [row, row + 12])
                    Expanded(
                      child: Text(
                        '${i + 1}.  ${words[i]}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                ],
              ),
            ),
        ] else
          for (final (j, i) in positions.indexed)
            TextField(
              key: ValueKey(i),
              autofocus: j == 0,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: context.tr('Word {n}', {'n': i + 1}),
              ),
              onChanged: (v) => answers[j] = v,
            ),
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(context.tr(notice!)),
          ),
      ],
    ),
    actions: [
      if (!checking)
        TextButton.icon(
          onPressed: writing ? null : save,
          icon: const Icon(Icons.download),
          label: Text(context.tr('Save phrase file')),
        ),
      if (checking)
        TextButton(
          onPressed: () => setState(() {
            checking = false;
            notice = null;
            answers.fillRange(0, 2, '');
          }),
          child: Text(context.tr('Show words again')),
        ),
      FilledButton(
        onPressed: writing
            ? null
            : () {
                if (!widget.registration) {
                  Navigator.pop(context);
                } else if (checking) {
                  check();
                } else {
                  setState(() {
                    checking = true;
                    notice = null;
                  });
                }
              },
        child: Text(
          context.tr(
            !widget.registration
                ? 'Done'
                : checking
                ? 'Create account'
                : 'I saved my words',
          ),
        ),
      ),
    ],
  );
}

class RestoreResult {
  final String words;
  final String? node;
  const RestoreResult(this.words, this.node);
}

class RestorePage extends StatefulWidget {
  final String initialNode;
  const RestorePage({super.key, this.initialNode = ''});
  @override
  State<RestorePage> createState() => _RestorePage();
}

class _RestorePage extends State<RestorePage> {
  String input = '';
  String? error;
  bool reading = false;
  late final node = TextEditingController(text: widget.initialNode);

  @override
  void dispose() {
    node.dispose();
    super.dispose();
  }

  void restore(String value) {
    try {
      final words = parseRecoveryWords(value);
      Navigator.pop(context, RestoreResult(words, normalizeNode(node.text)));
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> pick() async {
    setState(() {
      reading = true;
      error = null;
    });
    try {
      final chosen = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt'],
      );
      if (chosen == null) return;
      final file = chosen.xFiles.single;
      if (await file.length() > 4096) {
        throw const FormatException('Invalid recovery file');
      }
      final value = utf8.decode(await file.readAsBytes());
      if (mounted) restore(value);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not read the phrase file.');
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  @override
  Widget build(BuildContext context) => DetailPage(
    title: Text(context.tr('Restore account')),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr('Enter the words in order or open your saved text file.'),
        ),
        TextField(
          key: const ValueKey('recovery-phrase'),
          maxLines: 5,
          enableSuggestions: false,
          autocorrect: false,
          onChanged: (v) => input = v,
          decoration: InputDecoration(labelText: context.tr('Recovery phrase')),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('archive-node'),
          controller: node,
          keyboardType: TextInputType.url,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: context.tr('Archive node (optional)'),
            hintText: 'http://127.0.0.1:8787',
            helperText: context.tr('Leave empty to use the default node.'),
            prefixIcon: const Icon(Icons.dns_outlined),
          ),
        ),
        if (error != null) Text(context.tr(error!)),
      ],
    ),
    actions: [
      TextButton(
        onPressed: reading ? null : pick,
        child: Text(context.tr('Open phrase file')),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Cancel')),
      ),
      FilledButton(
        onPressed: reading ? null : () => restore(input),
        child: Text(context.tr('Restore account')),
      ),
    ],
  );
}

class ArchiveRestorePage extends StatefulWidget {
  final Messenger model;
  final Future<void> Function() connection;
  const ArchiveRestorePage(this.model, this.connection, {super.key});
  @override
  State<ArchiveRestorePage> createState() => _ArchiveRestoreState();
}

class _ArchiveRestoreState extends State<ArchiveRestorePage> {
  String phase = 'Finding your archive';
  bool running = true, done = false;
  Object? error;
  @override
  void initState() {
    super.initState();
    restore();
  }

  Future<void> restore({bool configure = false}) async {
    setState(() {
      running = true;
      error = null;
      phase = 'Finding your archive';
    });
    final m = widget.model;
    void headers() {
      if (mounted) setState(() => phase = 'Restoring message history');
    }

    m.onSyncHeaders = headers;
    try {
      if (configure) {
        await widget.connection();
      } else {
        await m.net.refreshDirectory();
        await m.sync();
      }
      if (!mounted) return;
      setState(
        () => done = m.net.headers.isNotEmpty || m.net.verified.isNotEmpty,
      );
      if (!done) throw const ArchiveUnavailable();
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (m.onSyncHeaders == headers) m.onSyncHeaders = null;
      if (mounted) setState(() => running = false);
    }
  }

  @override
  Widget build(BuildContext context) => DetailPage(
    title: Text(context.tr('Restore account')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          leading: const Icon(Icons.key),
          title: Text(context.tr('Recovery phrase verified')),
        ),
        if (running) const LinearProgressIndicator(),
        ListTile(
          leading: Icon(
            done ? Icons.inventory_2_outlined : Icons.cloud_outlined,
          ),
          title: Text(
            context.tr(
              running
                  ? phase
                  : done
                  ? 'History restored'
                  : 'Archive unavailable',
            ),
          ),
          subtitle: done
              ? Text(
                  context.tr('Chats found: {n}', {
                    'n': widget.model.groups.length,
                  }),
                )
              : error == null
              ? null
              : Text(context.describeError(error!)),
        ),
        if (done &&
            widget.model.groups.values.any(
              (g) => !widget.model.deviceInChat(g),
            ))
          Text(
            context.tr(
              'Read-only history. Send this device invitation to the chat creator and ask them to choose Add device.',
            ),
          ),
      ],
    ),
    actions: [
      if (!running && !done)
        TextButton(
          onPressed: () => restore(configure: true),
          child: Text(context.tr('Recovery connection')),
        ),
      if (!running && !done)
        TextButton(onPressed: restore, child: Text(context.tr('Try again'))),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Open chats')),
      ),
    ],
  );
}
