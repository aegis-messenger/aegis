import 'package:aegis/account_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('manual node input is normalized to an origin', () {
    expect(normalizeNode(''), isNull);
    expect(normalizeNode('  '), isNull);
    expect(normalizeNode('203.18.98.57:8787'), 'http://203.18.98.57:8787');
    expect(normalizeNode('https://node.example/'), 'https://node.example');
    expect(normalizeNode('ws://node.example:8787/'), 'ws://node.example:8787');
    expect(normalizeNode('[2001:db8::1]:8787'), 'http://[2001:db8::1]:8787');
  });

  test('manual node input rejects paths and unsafe URLs', () {
    for (final value in [
      'https://node.example/aegis',
      'ftp://node.example',
      'https://user@node.example',
      'https://node.example?x=1',
      'https://node.example#fragment',
    ]) {
      expect(() => normalizeNode(value), throwsFormatException, reason: value);
    }
  });
}
