import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import 'protocol.dart';

/// Only unfinished work. Writes are serialized and published after rename.
/// This file is local to one account/device and never included in preferences.
class ComposerStore {
  final File file;
  final SecretKey key;
  final String context;
  Json _value = {};
  Future<void> _tail = Future.value();
  ComposerStore(Directory home, this.key, String address)
    : file = File('${home.path}/composer.box'),
      context = 'composer/v1/$address';
  Future<void> load() async {
    if (await file.exists()) {
      _value = jsonDecode(
        utf8.decode(await openBox(key, await file.readAsString(), context)),
      );
    }
  }

  bool pinned(String chat) => _value['p:$chat'] == true;
  Future<void> pin(String chat, bool flag) =>
      _commit((v) => v['p:$chat'] = flag);
  String? cursor(String chat) => _value['r:$chat'];
  Future<void> markRead(String chat, String tx) =>
      _commit((v) => v['r:$chat'] = tx);
  Json? draft(String chat) => _value['d:$chat'];
  List<Json> get staged => [
    for (final e in _value.entries)
      if (e.key.startsWith('q:')) e.value as Json,
  ];
  Future<void> _commit(void Function(Json) change) {
    final write = _tail.then((_) async {
      final next = {..._value};
      change(next);
      final tmp = File('${file.path}.next');
      await tmp.writeAsString(
        await seal(key, utf8.encode(jsonEncode(next)), context),
        flush: true,
      );
      await tmp.rename(file.path);
      _value = next;
    });
    _tail = write.catchError((Object _) {});
    return write;
  }

  Future<void> putDraft(String chat, String text, String? reply) =>
      _commit((v) {
        if (text.isEmpty && reply == null) {
          v.remove('d:$chat');
        } else {
          v['d:$chat'] = {'text': text, 'reply': reply};
        }
      });
  Future<void> stage(Json e) => _commit((v) {
    v['q:${e['event']}'] = e;
    final d = v['d:${e['chat']}'];
    if (d != null && d['text'] == e['body'] && d['reply'] == e['target']) {
      v.remove('d:${e['chat']}');
    }
  });
  Future<void> remove(String event) => _commit((v) => v.remove('q:$event'));
}
