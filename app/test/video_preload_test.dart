import 'dart:async';
import 'dart:typed_data';

import 'package:aegis/video_preload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'A tap joins the visible download and reuses the verified result',
    () async {
      final transfer = Completer<Uint8List>();
      var reads = 0;
      final cache = VideoPreload((_) {
        reads++;
        return transfer.future;
      });
      final event = {
        'chat': 'a',
        'from': 'b',
        'event': 'c',
        'digest': 'd',
        'type': 'circle',
        'height': 2,
      };
      cache.visible({...event, 'height': null});
      expect(reads, 0);
      cache.visible(event);
      final playing = cache.read(event);
      cache.visible(event);
      expect(reads, 1);
      transfer.complete(Uint8List.fromList([1, 2]));
      expect(await playing, [1, 2]);
      expect(await cache.read(event), [1, 2]);
      expect(reads, 1);
    },
  );
  test('Failed speculative download can be retried by tapping', () async {
    var reads = 0;
    final cache = VideoPreload((_) async {
      if (++reads == 1) throw StateError('offline');
      return Uint8List(1);
    });
    final event = {
      'chat': 'a',
      'from': 'b',
      'event': 'v',
      'digest': 'd',
      'type': 'video',
      'height': 1,
    };
    cache.visible(event);
    await Future<void>.delayed(Duration.zero);
    cache.visible(event);
    expect(reads, 1);
    expect((await cache.read(event)).length, 1);
    expect(reads, 2);
  });
}
