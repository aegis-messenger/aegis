import 'package:aegis/history_search.dart';
import 'package:aegis/message_bubble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Search opens the selected older message in the right chat', (
    tester,
  ) async {
    HistoryHit? selected;
    final entries = [
      (
        chat: 'a',
        title: 'Family',
        message: <String, dynamic>{
          'event': 'old',
          'type': 'text',
          'body': 'Ёлка в субботу',
        },
      ),
      (
        chat: 'b',
        title: 'Work',
        message: <String, dynamic>{
          'event': 'new',
          'type': 'text',
          'body': 'Проверяем сборку',
        },
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await Navigator.push<HistoryHit>(
                  context,
                  MaterialPageRoute(builder: (_) => HistorySearch(entries)),
                );
              },
              child: const Text('Search'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'елка');
    await tester.pump();
    expect(find.text('Work'), findsNothing);
    await tester.tap(find.text('Ёлка в субботу'));
    await tester.pumpAndSettle();
    expect(selected?.chat, 'a');
    expect(selected?.message['event'], 'old');
  });
  testWidgets('Queued bubble shows its status and both reply actions work', (
    tester,
  ) async {
    bool jumped = false, replied = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageBubble(
            event: const {'type': 'text', 'body': 'OK'},
            own: true,
            reactions: const [],
            quoted: 'The original',
            jump: () => jumped = true,
            reply: () => replied = true,
          ),
        ),
      ),
    );
    expect(find.text('Awaiting confirmation'), findsOneWidget);
    await tester.tap(find.text('The original'));
    await tester.tap(find.byTooltip('Reply'));
    expect(jumped, isTrue);
    expect(replied, isTrue);
  });
}
