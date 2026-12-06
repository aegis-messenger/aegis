import 'dart:convert';
import 'dart:math';

import 'package:aegis/friend_card.dart';
import 'package:aegis/protocol.dart';
import 'package:aegis/social_images.dart';
import 'package:aegis/sticker_data.dart';
import 'package:aegis/stickers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('A dense friend QR survives PNG export and scanning', (
    tester,
  ) async {
    await tester.runAsync(() async {
      // This invitation misses the photographic detector on an unrotated PNG.
      final random = Random(27);
      final card = [
        network,
        '1a' * 32,
        '2b' * 32,
        '3c' * 32,
        base64Encode(List.generate(540, (_) => random.nextInt(256))),
        '4d' * 64,
      ];
      final invite = base64UrlEncode(utf8.encode(jsonEncode(card)));
      final code = friendCode(invite);
      final qr = FriendQr.encode(code);
      expect(qr.width, qr.height);
      final png = await renderFriendQr(code);
      expect(png.take(8).toList(), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(invitationFromCode(await scanFriendQr(png)), invite);
      final asset = await rootBundle.load('assets/stickers/love.png');
      final art = await stickerImage(Uint8List.sublistView(asset));
      expect(validSticker('png/${hash(art)}', base64Encode(art)), isTrue);
      expect(validSticker('miso/love', base64Encode(art)), isFalse);
    });
  });
  testWidgets('Sticker pack selects the tapped artwork', (tester) async {
    StickerChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StickerPicker(
            const [],
            select: (item) => choice = item,
            onImport: () {},
            close: () {},
          ),
        ),
      ),
    );
    expect(find.text('Miso the cat'), findsOneWidget);
    await tester.tap(find.byTooltip('Hello!'));
    await tester.pumpAndSettle();
    expect(choice?.key, 'miso/wave');
  });
}
