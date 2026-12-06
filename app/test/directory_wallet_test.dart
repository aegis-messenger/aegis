import 'package:aegis/account_pages.dart';
import 'package:aegis/archive_net.dart';
import 'package:aegis/node_directory.dart';
import 'package:aegis/live_emoji.dart';
import 'package:aegis/nodes_page.dart';
import 'package:aegis/account_data.dart';
import 'package:aegis/protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class DirectoryFixture extends ArchiveNet {
  DirectoryFixture() : super(['http://127.0.0.1:8787']);
  int reads = 0;
  dynamic reply = {
    'network': network,
    'version': 1,
    'nodes': ['https://node.aegis.example/', 'https://node.aegis.example'],
  };
  @override
  Future<dynamic> request(String base, String path, [Object? post]) async {
    reads++;
    expect('$base$path', directoryUrl);
    return reply;
  }
}

void main() {
  testWidgets(
    'Node editor keeps draft after an invalid port and commits both peers',
    (tester) async {
      Json? saved;
      final net = DirectoryFixture();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = await Navigator.push<Json>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => NodesPage(
                        net,
                        desktop: false,
                        bootstrap: false,
                        bridge: '',
                        refresh: () async {},
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add node'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).at(1),
        'http://second.example:8787',
      );
      await tester.enterText(find.byType(TextField).at(2), 'bad');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid port'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(2), '0');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saved?['route']['peers'], [
        ...net.peers,
        'http://second.example:8787',
      ]);
    },
  );
  testWidgets('Appearance saves only changed choices', (tester) async {
    Json? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await Navigator.push<Json>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => StylePage({
                      ...customizationDefaults,
                      'theme': 'system',
                    }),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Violet'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('20'));
    await tester.tap(find.text('20'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Save'),170);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, {'accent': 'Violet', 'messageSize': 20});
  });
  test('Manual public HTTP entries stay out of automatic routes', () async {
    final net = DirectoryFixture();
    net.reply = {'network':network,'version':1,'nodes':[], 'manualNodes':['http://203.18.98.57:8787']};
    await net.refreshDirectory(force:true);
    expect(net.suggestedManual,['http://203.18.98.57:8787']);
    expect(net.candidates,net.peers);
    for(final address in ['http://127.0.0.1','http://192.168.3.1','http://10.1.1.1','http://user@203.18.98.57:8787','http://203.18.98.57/path']) {
      expect(()=>manualDirectoryNodes({'nodes':[], 'manualNodes':[address]}),throwsFormatException);
    }
  });
  test('Directory coalesces, retries on schedule, caches success and preserves manual peers', () async {
    final net = DirectoryFixture();
    await Future.wait([net.refreshDirectory(), net.refreshDirectory()]);
    expect(net.reads, 1);
    expect(net.candidates, [...net.peers, 'https://node.aegis.example']);
    await net.refreshDirectory();
    expect(net.reads, 1);
    final last = net.lastUpdate;
    net.reply = {'network': 'wrong', 'version': 1, 'nodes': []};
    net.lastAttempt = DateTime.now().subtract(directoryInterval);
    await net.refreshDirectory();
    expect(net.directoryFailed, isTrue);
    expect(net.lastUpdate, last);
    expect(net.discovered.length, 1);
    net.directoryEnabled = false;
    await net.refreshDirectory(force: true);
    expect(net.reads, 2);
    expect(net.candidates, net.peers);
    for (final invalid in [
      'https://localhost',
      'https://127.0.0.1',
      'http://clear.example',
      'https://example.com/a',
      'https://user@nodes.example',
    ]) {
      expect(
        () => parseDirectory({
          'network': network,
          'version': 1,
          'nodes': [invalid],
        }),
        throwsFormatException,
      );
    }
    net.directoryEnabled = true;
    net.reply = {'network': network, 'version': 1, 'nodes': []};
    await net.refreshDirectory(force: true);
    expect(net.discovered, isEmpty);
  });
  testWidgets(
    'Wallet handles an offline node and updates balance after retry',
    (tester) async {
      var offline = true;
      await tester.pumpWidget(
        MaterialApp(
          home: WalletPage('ab' * 32, () async {
            if (offline) throw StateError('offline');
            return 42;
          }),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Balance unavailable'), findsOneWidget);
      offline = false;
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('42 coins'), findsOneWidget);
    },
  );
  testWidgets('Live emoji remains static with reduced motion', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: LiveEmoji('👋', motion: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<GestureDetector>(
            find.descendant(
              of: find.byType(LiveEmoji),
              matching: find.byType(GestureDetector),
            ),
          )
          .onTap,
      isNull,
    );
  });
}
