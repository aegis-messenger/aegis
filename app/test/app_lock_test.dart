import 'dart:convert';

import 'package:aegis/app_lock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'PIN gate protects launch and resume, with optional biometric unlock',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'aegis.appLock.v1': jsonEncode({
          'salt': 'AAAAAAAAAAAAAAAAAAAAAA==',
          'hash': 'S2dxIA/ox3qWtlqOSkXqo2CW7NYDGtMh8F9/LDzUYuA=',
          'biometric': true,
          'attempts': 0,
          'retry': 0,
        }),
      });
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => AppLock(child: child!),
          home: const Scaffold(body: Text('Private inbox')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Private inbox'), findsNothing);
      final lock = tester.state<AppLockState>(find.byType(AppLock));
      await tester.runAsync(() async {
        await expectLater(
          lock.unlock('111111', biometric: false, reason: 'test'),
          throwsFormatException,
        );
        expect(lock.record!['attempts'], 1);
        await lock.unlock('123456', biometric: false, reason: 'test');
      });
      await tester.pumpAndSettle();
      expect(find.text('Private inbox'), findsOneWidget);
      lock.didChangeAppLifecycleState(AppLifecycleState.paused);
      lock.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Private inbox'), findsNothing);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('org.aegischat.aegis/biometrics'),
        (_) async => true,
      );
      await lock.unlock('', biometric: true, reason: 'test');
      await tester.pumpAndSettle();
      expect(find.text('Private inbox'), findsOneWidget);
    },
  );
}
