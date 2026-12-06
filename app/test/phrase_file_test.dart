import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aegis/recovery_page.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _LocalPicker extends FilePicker {
  final Directory folder;
  _LocalPicker(this.folder);
  File get file => File('${folder.path}/aegis-recovery.txt');

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    await file.writeAsBytes(bytes!, flush: true);
    return file.path;
  }

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    PlatformFile(
      name: 'aegis-recovery.txt',
      path: file.path,
      size: await file.length(),
    ),
  ]);
}

void main() {
  testWidgets('Export a numbered file and restore it from the file button', (
    t,
  ) async {
    final folder = Directory.systemTemp.createTempSync('aegis-phrase-test-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final picker = _LocalPicker(folder);
    FilePicker.platform = picker;
    final phrase = [...List.filled(23, 'abandon'), 'art'].join(' ');
    await t.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(home: RecoveryPage(phrase)));
    await t.runAsync(() async {
      await t.tap(find.text('Save phrase file'));
      // Allow the native-dialog substitute to write before returning to fake time.
      for (
        var i = 0;
        i < 100 && (!picker.file.existsSync() || picker.file.lengthSync() == 0);
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    expect(picker.file.readAsStringSync(encoding: utf8), contains('24. art'));
    RestoreResult? restored;
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              restored = await Navigator.push<RestoreResult>(
                ctx,
                MaterialPageRoute(builder: (_) => const RestorePage()),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byKey(const ValueKey('archive-node')),
      'node.example:8787',
    );
    await t.runAsync(() async {
      await t.tap(find.text('Open phrase file'));
      for (var i = 0; i < 100 && restored == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    expect(restored?.words, phrase);
    expect(restored?.node, 'http://node.example:8787');
  });
}
