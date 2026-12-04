import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:socks5_proxy/socks_client.dart';

import 'archive_net.dart';

const clientVersion = '0.1.1';
const releaseRepository = 'aegis-messenger/aegis';

bool newerRelease(String tag, String current) {
  final pattern = RegExp(
    r'^v?(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})$',
  );
  final latest = pattern.firstMatch(tag);
  final installed = pattern.firstMatch(current);
  if (latest == null || installed == null) return false;
  for (var i = 1; i <= 3; i++) {
    final difference = int.parse(latest[i]!) - int.parse(installed[i]!);
    if (difference != 0) return difference > 0;
  }
  return false;
}

String? assetName(String version) => switch (Abi.current()) {
  Abi.androidArm64 => 'Aegis-$version-android-arm64-v8a.apk',
  Abi.androidX64 => 'Aegis-$version-android-x86_64.apk',
  Abi.linuxX64 => 'aegis-linux-x64.tar.gz',
  Abi.windowsX64 => 'aegis-windows-x64.zip',
  Abi.macosArm64 || Abi.macosX64 => 'aegis-macos.zip',
  _ => null,
};

class ReleaseUpdate {
  final String tag, name, digest;
  final int size;
  const ReleaseUpdate(this.tag, this.name, this.digest, this.size);

  static Future<ReleaseUpdate?> check(ArchiveNet net) async {
    final data = await net.request(
      'https://api.github.com',
      '/repos/$releaseRepository/releases/latest',
    );
    final tag = data['tag_name'] as String;
    if (data['draft'] != false ||
        data['prerelease'] != false ||
        !tag.startsWith('v') ||
        !newerRelease(tag, clientVersion)) {
      return null;
    }
    final name = assetName(tag.substring(1));
    final entries = (data['assets'] as List).where((e) => e['name'] == name);
    if (entries.length != 1) {
      throw const FormatException('Update package unavailable');
    }
    final asset = entries.single;
    final digest = asset['digest'];
    final size = asset['size'];
    if (digest is! String ||
        !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest) ||
        size is! int ||
        size <= 0 ||
        size > 512 * 1024 * 1024) {
      throw const FormatException('Invalid update metadata');
    }
    return ReleaseUpdate(tag, name!, digest.substring(7), size);
  }

  Future<File> download(Directory directory, int torPort) async {
    final target = File('${directory.path}/$name');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    if (torPort != 0) {
      SocksTCPClient.assignToHttpClient(client, [
        ProxySettings(InternetAddress.loopbackIPv4, torPort),
      ]);
    }
    try {
      var uri = Uri.https(
        'github.com',
        '/$releaseRepository/releases/download/$tag/$name',
      );
      for (var hop = 0; hop < 5; hop++) {
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 20));
        request.followRedirects = false;
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.isRedirect) {
          uri = uri.resolve(response.headers.value('location') ?? '');
          if (uri.scheme != 'https' ||
              uri.userInfo.isNotEmpty ||
              uri.port != 443 ||
              !(uri.host == 'github.com' ||
                  uri.host.endsWith('.githubusercontent.com'))) {
            throw const FormatException('Invalid update redirect');
          }
          continue;
        }
        if (response.statusCode != 200) {
          throw HttpException('Update download failed');
        }
        var received = 0;
        await response
            .timeout(const Duration(seconds: 30))
            .map((bytes) {
              received += bytes.length;
              if (received > size) {
                throw const FormatException('Invalid update size');
              }
              return bytes;
            })
            .pipe(target.openWrite());
        if (received != size ||
            (await sha256.bind(target.openRead()).first).toString() != digest) {
          throw const FormatException('Update verification failed');
        }
        return target;
      }
      throw const FormatException('Invalid update redirect');
    } finally {
      client.close(force: true);
    }
  }
}

bool get managedDesktop => Platform.isLinux || Platform.isWindows;

File desktopExecutable(Directory dir) =>
    File('${dir.path}/${Platform.isWindows ? "aegis.exe" : "aegis"}');

Future<void> stageDesktop(File archive, Directory root, String tag) async {
  final installed = Directory('${root.path}/$tag');
  if (await desktopExecutable(installed).exists()) return;
  await root.create(recursive: true);
  final staging = await root.createTemp('staging-');
  try {
    final result = await Process.run('tar', [
      '-xf',
      archive.path,
      '-C',
      staging.path,
    ]);
    if (result.exitCode != 0 || !await desktopExecutable(staging).exists()) {
      throw const FormatException('Update installation failed');
    }
    await staging.rename(installed.path);
  } finally {
    if (await staging.exists()) await staging.delete(recursive: true);
  }
}

Future<bool> launchInstalledUpdate(
  Directory root,
  List<String> arguments,
) async {
  if (!await root.exists()) return false;
  final candidates = <Directory>[];
  String tag(Directory dir) =>
      dir.uri.pathSegments.where((p) => p.isNotEmpty).last;
  await for (final item in root.list(followLinks: false)) {
    if (item is Directory && newerRelease(tag(item), clientVersion)) {
      candidates.add(item);
    }
  }
  candidates.sort((a, b) => newerRelease(tag(a), tag(b)) ? -1 : 1);
  for (final dir in candidates) {
    final binary = desktopExecutable(dir);
    if (!await binary.exists()) continue;
    try {
      await Process.start(
        binary.path,
        arguments,
        mode: ProcessStartMode.detached,
      );
      return true;
    } on ProcessException {
      continue;
    }
  }
  return false;
}
