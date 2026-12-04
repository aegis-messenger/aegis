import 'dart:io';

import 'package:aegis/release_update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only newer stable numeric releases qualify', () {
    expect(newerRelease('v0.10.0', '0.2.9'), isTrue);
    for (final tag in [
      'v0.1.1',
      'v0.0.9',
      'v0.2.0-rc.1',
      '../v2.0.0',
      'v01.0.0',
    ]) {
      expect(newerRelease(tag, '0.1.1'), isFalse);
    }
    final version = File('pubspec.yaml')
        .readAsLinesSync()
        .singleWhere((s) => s.startsWith('version:'));
    expect(version.split(' ').last.split('+').first, clientVersion);
  });

  test('incomplete desktop packages never become active', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    final bad = await File('${root.path}/bad').writeAsString('invalid archive');
    await expectLater(stageDesktop(bad, root, 'v1.0.0'), throwsFormatException);
    expect(await Directory('${root.path}/v1.0.0').exists(), isFalse);
  });
}
