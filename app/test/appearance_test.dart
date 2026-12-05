import 'package:aegis/appearance.dart';
import 'package:aegis/inbox.dart';
import 'package:aegis/main.dart';
import 'package:aegis/message_bubble.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Theme selection survives reopening the client', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(const AegisApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<ThemeMode>, 'Dark'),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const AegisApp());
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final (width, brightness) in [
    (320.0, Brightness.light),
    (1080.0, Brightness.dark),
  ]) {
    testWidgets('Search, folder selection and bubbles at width $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? opened;
      final rows = <InboxRow>[
        (
          id: 'a',
          name: 'Поход выходного дня',
          folder: 'Личные',
          last: {'type': 'text', 'body': 'Встречаемся у станции?'},
        ),
        (id: 'b', name: 'Студия', folder: 'Работа', last: {'type': 'voice'}),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: aegisTheme(brightness),
          home: Scaffold(
            body: Inbox(
              rows: rows,
              selected: 'a',
              compose: () {},
              open: (id) => opened = id,
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Работа'));
      await tester.tap(find.text('Работа'));
      await tester.pumpAndSettle();
      expect(find.text('Поход выходного дня'), findsNothing);
      await tester.tap(find.text('Студия'));
      expect(opened, 'b');
      await tester.ensureVisible(find.text('All chats'));
      await tester.tap(find.text('All chats'));
      await tester.enterText(find.byType(TextField), 'СТАНЦИИ');
      await tester.pumpAndSettle();
      expect(find.text('Студия'), findsNothing);
      expect(find.text('Поход выходного дня'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Студия'), findsOneWidget);
      await tester.pumpWidget(
        MaterialApp(
          theme: aegisTheme(brightness),
          home: Scaffold(
            body: ChatBackdrop(
              child: MessageBubble(
                event: {
                  'type': 'text',
                  'from': '0123456789abcdef',
                  'body': 'Длинное сообщение ' * 10,
                },
                own: false,
                reactions: const ['👍'],
                react: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Длинное сообщение ' * 10), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
