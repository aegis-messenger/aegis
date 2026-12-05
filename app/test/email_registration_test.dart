import 'package:aegis/email_registration.dart';
import 'package:aegis/main.dart';
import 'package:aegis/protocol.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Account extends Fake implements Account {
  @override
  String get address => 'local';
}

class _Mail extends Fake implements EmailRegistration {
  @override
  String get origin => 'https://test.invalid';
  final addresses = <String>[];
  @override
  Future<String> start(String email, String account, String language) async {
    addresses.add(email);
    return 'test-challenge';
  }

  @override
  Future<void> verify(String id, String code, Account account) async {
    if (code != '012345') {
      throw const FormatException('Check the code or request a new one.');
    }
  }
}

void main() {
  testWidgets('Only a confirmed email advances registration', (t) async {
    final service = _Mail();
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
                    builder: (_) => EmailRegistrationPage(_Account(), service),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await t.tap(find.text('Get code'));
    await t.pump();
    expect(find.text('Enter your email address.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'anya@example.com');
    await t.tap(find.text('Get code'));
    await t.pumpAndSettle();
    expect(service.addresses, ['anya@example.com']);
    await t.enterText(find.byType(TextField), '111111');
    await t.tap(find.text('Confirm'));
    await t.pumpAndSettle();
    expect(result, isNull);
    expect(find.text('Check the code or request a new one.'), findsOneWidget);
    await t.ensureVisible(find.text('Change email address'));
    await t.tap(find.text('Change email address'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'misha@example.com');
    await t.tap(find.text('Get code'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '012345');
    await t.tap(find.text('Confirm'));
    await t.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('Create account opens email confirmation before recovery words', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    await t.pumpWidget(const AegisApp());
    await t.pumpAndSettle();
    await t.tap(find.text('Create account'));
    await t.pumpAndSettle();
    expect(find.byType(EmailRegistrationPage), findsOneWidget);
    expect(find.text('Registration server'), findsOneWidget);
    expect(find.text('I saved my words'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('Restore with words'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
