import 'localized_issue.dart';

import 'dart:async';
import 'dart:io';

/// Optional desktop transport. A separately managed SOCKS listener is also supported.
class DesktopBridge {
  Process? _tor;
  Future<void> start(String line, int port, Directory home) async {
    stop();
    if (line.isEmpty) return;
    if (Platform.isAndroid || Platform.isIOS) {
      throw StateError('Configure the bridge in your local Tor app');
    }
    if (port < 1 ||
        port > 65535 ||
        line.contains(RegExp(r'[\r\n\x00]')) ||
        line.length > 1500) {
      throw const FormatException('Invalid bridge settings');
    }
    final fields = line.trim().split(RegExp(r'\s+'));
    if (fields.length < 3 || !{'obfs4', 'webtunnel'}.contains(fields.first)) {
      throw const FormatException(
        'Enter an obfs4 or webtunnel line without the Bridge prefix',
      );
    }
    final data = Directory('${home.path}/tor');
    await data.create(recursive: true);
    final proc = await Process.start('tor', [
      '-f',
      Platform.isWindows ? 'NUL' : '/dev/null',
      '--DataDirectory',
      data.path,
      '--SocksPort',
      '127.0.0.1:$port',
      '--UseBridges',
      '1',
      '--ClientTransportPlugin',
      '${fields.first} exec lyrebird',
      '--Bridge',
      line,
      '--Log',
      'notice stdout',
    ]);
    _tor = proc;
    unawaited(proc.stderr.drain<void>());
    unawaited(proc.stdout.drain<void>());
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final exit = await proc.exitCode.timeout(
      const Duration(milliseconds: 50),
      onTimeout: () => -1,
    );
    if (exit != -1) {
      throw LocalizedIssue(
        'Tor exited with code {code}. Check the bridge, lyrebird and port.',
        arguments: {'code': exit},
      );
    }
  }

  void stop() {
    _tor?.kill();
    _tor = null;
  }
}
