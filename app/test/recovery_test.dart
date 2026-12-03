import 'package:aegis/main.dart';
import 'package:aegis/recovery_data.dart';
import 'package:aegis/recovery_page.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Public BIP39 zero-entropy vector, never an actual user's phrase.
final words = [...List.filled(23, 'abandon'), 'art'];
final phrase = words.join(' ');

void main() {
  test(
    'Numbered columns round-trip and reject duplicate or missing numbers',
    () {
      final file = recoveryFile(phrase);
      final rows = file.trim().split('\n');
      expect(rows.length, 12);
      expect(rows.first, contains('13. abandon'));
      expect(rows.last, contains('24. art'));
      expect(parseRecoveryWords(file), phrase);
      expect(parseRecoveryWords(phrase), phrase);
      expect(
        () => parseRecoveryWords(file.replaceFirst('13.', '12.')),
        throwsFormatException,
      );
      expect(
        () => parseRecoveryWords(file.replaceFirst('24. art', '')),
        throwsFormatException,
      );
    },
  );

  testWidgets('Fresh install opens in English and remembers Russian', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    await t.pumpWidget(const AegisApp());
    await t.pumpAndSettle();
    expect(find.text('Create account'), findsOneWidget);
    await t.tap(find.byTooltip('Language'));
    await t.pumpAndSettle();
    await t.tap(find.text('Русский'));
    await t.pumpAndSettle();
    expect(find.text('Создать аккаунт'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const AegisApp());
    await t.pumpAndSettle();
    expect(find.text('Восстановить по фразе'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Registration requires both numbered words', (t) async {
    bool? result;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RecoveryPage(phrase, registration: true),
                  ),
                );
              },
              child: const Text('Start'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Start'));
    await t.pumpAndSettle();
    expect(find.text('1.  abandon'), findsOneWidget);
    expect(find.text('13.  abandon'), findsOneWidget);
    await t.drag(find.byType(ListView), const Offset(0, -400));
    await t.pumpAndSettle();
    await t.tap(find.text('I saved my words'));
    await t.pumpAndSettle();
    await t.tap(find.text('Create account'));
    await t.pumpAndSettle();
    expect(find.text('Check both words and try again.'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      final field = find.byType(TextField).at(i);
      final label = t.widget<TextField>(field).decoration!.labelText!;
      final index = int.parse(label.split(' ').last);
      await t.enterText(field, words[index - 1]);
    }
    await t.tap(find.text('Create account'));
    await t.pumpAndSettle();
    expect(result, isTrue);
  });
}
