import 'package:aegis/main.dart';
import 'package:aegis/recovery_page.dart';
import 'package:aegis/recovery_data.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Create account opens a valid local recovery phrase before saving an account',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      await tester.pumpWidget(const AegisApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      final page = tester.widget<RecoveryPage>(find.byType(RecoveryPage));
      expect(page.registration, isTrue);
      expect(parseRecoveryWords(page.phrase), page.phrase);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Restore with words'), findsOneWidget);
      expect(
        await const FlutterSecureStorage().read(key: 'aegis.phrase'),
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
