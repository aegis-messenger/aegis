import 'package:aegis/main.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('A fresh profile can open and cancel phrase recovery', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(const AegisApp());
    await tester.pumpAndSettle();
    final restore = find.widgetWithText(TextButton, 'Restore with words');
    expect(tester.widget<TextButton>(restore).onPressed, isNotNull);
    expect(find.text('Create account'), findsOneWidget);
    await tester.tap(find.text('Restore with words'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recovery-phrase')), findsOneWidget);
    expect(find.byKey(const ValueKey('archive-node')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Create account'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
