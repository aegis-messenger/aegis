import 'dart:typed_data';

import 'package:aegis/account_data.dart';
import 'package:aegis/chat_transfer.dart';
import 'package:aegis/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

// Public BIP39 zero-entropy vector, never an actual user's phrase.
final phrase = [...List.filled(23, 'abandon'), 'art'].join(' ');

void main() {
  test('bot profiles keep their archive key and survive decoding', () {
    final profile = PublicProfile.create(
      '@demo_bot',
      'Demo bot',
      bot: true,
      archive: 'a' * 64,
    );
    final decoded = PublicProfile.decode(profile.encode());
    expect(decoded.username, 'demo_bot');
    expect(decoded.bot, isTrue);
    expect(decoded.archive, 'a' * 64);
    expect(
      PublicProfile.decode(PublicProfile.create('dima', 'Дмитрий').encode())
          .bot,
      isFalse,
    );
  });

  test('chat transfer is encrypted for the recovery phrase', () async {
    final account = await Account.restore(phrase);
    final wire = await encodeChatTransfer(
      account,
      Uint8List(32),
      {
        'client.box': Uint8List.fromList([1, 2, 3]),
        'groups.db': Uint8List.fromList([4, 5, 6]),
      },
      secrets: {'aegis.bot.${'a' * 64}': 'words words words'},
    );
    final decoded = await decodeChatTransfer(account, wire);
    expect(decoded.account, account.address);
    expect(decoded.files['groups.db'], [4, 5, 6]);
    expect(decoded.secrets['aegis.bot.${'a' * 64}'], 'words words words');

    final other = await Account.restore(newPhrase());
    await expectLater(decodeChatTransfer(other, wire), throwsFormatException);
  });

  test('bot tokens are derived from the phrase entropy', () {
    final token = botToken(phrase);
    expect(token, startsWith('aegis_'));
    expect(botToken(phrase), token);
  });
}
