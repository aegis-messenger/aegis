// Test peer for a disposable two-device Android acceptance run.
import 'dart:io';
import 'dart:convert';

import 'package:aegis/messenger.dart';
import 'package:aegis/protocol.dart';
import 'package:openmls/openmls.dart';

Future<void> main(List<String> args) async {
  final dir = Directory(args[0]);
  final command = args[1];
  final file = File('${dir.path}/fixture.json');
  final data = await file.exists()
      ? jsonDecode(await file.readAsString()) as Json
      : <String, dynamic>{};
  final url = 'http://127.0.0.1:8787';
  await Openmls.init();
  Future<Messenger> device(String name) async {
    data.putIfAbsent(name, () => newPhrase());
    data.putIfAbsent('$name-key', () => base64Encode(randomBytes(32)));
    await file.writeAsString(jsonEncode(data), flush: true);
    final m = await Messenger.load(
      data[name],
      Directory('${dir.path}/$name'),
      base64Decode(data['$name-key']),
      [url],
    );
    m.net.directoryEnabled = false;
    return m;
  }

  final a = await device('sender');
  try {
    if (command == 'prepare') {
      final b = await device('receiver');
      try {
        await b.updatePreferences({
          'directoryEnabled': false,
          'route': {
            'peers': ['http://10.0.2.2:8787'],
            'tor': 0,
            'bridge': '',
          },
          'theme': 'dark',
        });
        b.net.peers = [url];
        await b.sync();
        final chat = await a.createChat('Delivery QA', [await b.invite()]);
        await a.sync();
        await a.send(a.groups[chat]!, 'text', 'First confirmed message');
        await a.sync();
        data['chat'] = chat;
        await file.writeAsString(jsonEncode(data), flush: true);
      } finally {
        await b.engine.close();
      }
    } else {
      await a.sync();
      final group = a.groups[data['chat']]!;
      if (command == 'add-device') {
        await a.membership(
          group,
          addCard: await File('${dir.path}/device-invitation').readAsString(),
        );
      } else if (command == 'media') {
        final photo = await File('${dir.path}/test-photo.png').readAsBytes();
        final thumb = await File('${dir.path}/thumb.png').readAsBytes();
        await a.send(
          group,
          'gif',
          'test-photo.png',
          bytes: photo,
          photo: 'png/${hash(thumb)}',
          caption: 'Фото к сообщению',
          stickerPng: base64Encode(thumb),
        );
        final voice = await File('${dir.path}/sample.m4a').readAsBytes();
        await a.send(
          group,
          'voice',
          'sample.m4a',
          bytes: voice,
          durationMs: 6000,
          levels: [10, 45, 27, 84, 66, 34, 72, 48, 90, 52, 30, 68, 31],
        );
      } else {
        await a.send(group, 'text', command);
      }
      await a.sync();
    }
  } finally {
    await a.engine.close();
  }
  exit(0);
}
