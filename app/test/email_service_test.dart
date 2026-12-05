import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:aegis/email_registration.dart';
import 'package:aegis/protocol.dart';

void main() {
  test(
    'Flutter and the registration service confirm the same account over HTTPS',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'aegis-email-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final server = await Process.start('python3', [
        'tool/registration_fixture.py',
        directory.path,
      ]);
      addTearDown(() async {
        server.kill();
        await server.exitCode;
      });
      server.stderr.transform(utf8.decoder).listen(stderr.write);
      final port = await server.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 10));
      SecurityContext.defaultContext.setTrustedCertificates(
        '${directory.path}/cert.pem',
      );
      final api = EmailRegistration('https://127.0.0.1:$port');
      final account = await Account.restore(newPhrase());
      final challenge = await api.start(
        'fixture@example.com',
        account.address,
        'ru',
      );
      final code = await File('${directory.path}/received.txt').readAsString();
      await api.verify(challenge, code, account);
      await expectLater(
        api.verify(challenge, code, account),
        throwsFormatException,
      );
    },
  );
}
