import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:zxing2/qrcode.dart';

import 'sticker_data.dart';

const imageFileLimit = 12 * 1024 * 1024;

Future<ui.Image> _thumbnail(Uint8List bytes, int side) async {
  if (bytes.isEmpty || bytes.length > imageFileLimit) {
    throw const FormatException('Choose an image up to 12 MiB');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width * descriptor.height > 48000000) {
        throw const FormatException('Image resolution is too high');
      }
      final scale = math.min(
        1.0,
        side / math.max(descriptor.width, descriptor.height),
      );
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<Uint8List> _imageBytes(ui.Image image, ui.ImageByteFormat format) async {
  try {
    final data = (await image.toByteData(format: format))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Future<Uint8List> stickerImage(Uint8List bytes) async {
  for (final side in [stickerSide, 120, 88, 52]) {
    final png = await _imageBytes(
      await _thumbnail(bytes, side),
      ui.ImageByteFormat.png,
    );
    if (png.length <= stickerLimit) return png;
  }
  throw const FormatException('Could not resize the sticker');
}

/// A QR matrix that can be painted directly or exported as a PNG.
///
/// The on-screen code must not depend on a texture captured with
/// `Picture.toImage`: on some Android GPUs that path returns bands of earlier
/// framebuffer content instead of the recorded picture. Painting the modules
/// keeps the invitation readable, while the PNG writer below produces the same
/// matrix without touching the GPU.
class FriendQr {
  final int width, height;
  final Uint8List modules;

  const FriendQr._(this.width, this.height, this.modules);

  factory FriendQr.encode(String code) {
    final matrix = Encoder.encode(code, ErrorCorrectionLevel.m).matrix!;
    final modules = Uint8List(matrix.width * matrix.height);
    for (var y = 0; y < matrix.height; y++) {
      for (var x = 0; x < matrix.width; x++) {
        if (matrix.get(x, y) != 0) modules[y * matrix.width + x] = 1;
      }
    }
    return FriendQr._(matrix.width, matrix.height, modules);
  }

  bool dark(int x, int y) => modules[y * width + x] != 0;
}

class FriendQrView extends StatelessWidget {
  final FriendQr qr;
  final double maxWidth;
  final String? semanticLabel;
  const FriendQrView(
    this.qr, {
    super.key,
    this.maxWidth = 420,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? math.min(constraints.maxWidth, maxWidth)
            : maxWidth;
        final total = qr.width + 8;
        // Keep every module on whole physical pixels. This avoids uneven
        // stripes when the logical width is not a multiple of the QR size.
        final modulePixels = math.max(1, (available * ratio / total).floor());
        final side = modulePixels * total / ratio;
        return Semantics(
          image: true,
          label: semanticLabel,
          child: Center(
            child: SizedBox.square(
              dimension: side,
              child: CustomPaint(
                painter: _FriendQrPainter(qr, modulePixels / ratio),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FriendQrPainter extends CustomPainter {
  final FriendQr qr;
  final double module;
  const _FriendQrPainter(this.qr, this.module);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xffffffff),
    );
    final ink = Paint()
      ..color = const Color(0xff000000)
      ..isAntiAlias = false;
    for (var y = 0; y < qr.height; y++) {
      for (var x = 0; x < qr.width; x++) {
        if (!qr.dark(x, y)) continue;
        canvas.drawRect(
          Rect.fromLTWH((x + 4) * module, (y + 4) * module, module, module),
          ink,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_FriendQrPainter old) =>
      old.qr != qr || old.module != module;
}

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc32(List<int> type, List<int> data) {
  var crc = 0xffffffff;
  for (final b in type) {
    crc = _crcTable[(crc ^ b) & 0xff] ^ (crc >> 8);
  }
  for (final b in data) {
    crc = _crcTable[(crc ^ b) & 0xff] ^ (crc >> 8);
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

void _chunk(BytesBuilder out, String type, List<int> data) {
  final tag = type.codeUnits;
  final length = Uint8List(4);
  ByteData.sublistView(length).setUint32(0, data.length);
  final crc = Uint8List(4);
  ByteData.sublistView(crc).setUint32(0, _crc32(tag, data));
  out
    ..add(length)
    ..add(tag)
    ..add(data)
    ..add(crc);
}

Uint8List _qrPng(FriendQr qr) {
  const margin = 4;
  final width = qr.width + 2 * margin;
  final height = qr.height + 2 * margin;
  final raw = Uint8List(height * (width + 1));
  var pos = 0;
  for (var y = 0; y < height; y++) {
    raw[pos++] = 0;
    final row = y - margin;
    for (var x = 0; x < width; x++) {
      final column = x - margin;
      final dark =
          row >= 0 &&
          row < qr.height &&
          column >= 0 &&
          column < qr.width &&
          qr.dark(column, row);
      raw[pos++] = dark ? 0 : 255;
    }
  }
  final header = Uint8List(13);
  ByteData.sublistView(header)
    ..setUint32(0, width)
    ..setUint32(4, height);
  header[8] = 8; // bit depth

  final png = BytesBuilder(copy: false)
    ..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  _chunk(png, 'IHDR', header);
  _chunk(png, 'IDAT', ZLibEncoder(level: 9).convert(raw));
  _chunk(png, 'IEND', const []);
  return png.takeBytes();
}

Future<Uint8List> renderFriendQr(String code) async =>
    _qrPng(FriendQr.encode(code));

String _readQr((int, int, Uint8List) image) {
  final (width, height, rgba) = image;
  final pixels = Int32List(width * height);
  for (var i = 0; i < pixels.length; i++) {
    final pos = 4 * i;
    pixels[i] = (rgba[pos] << 16) | (rgba[pos + 1] << 8) | rgba[pos + 2];
  }
  final source = RGBLuminanceSource(width, height, pixels);
  final bitmap = BinaryBitmap(HybridBinarizer(source));
  final reader = QRCodeReader();
  try {
    return reader.decode(bitmap).text;
  } on ReaderException {
    // Exported PNGs have a square grid and an intact quiet zone.
    // Sample that grid directly when photographic detection misses a finder.
    try {
      return reader
          .decode(bitmap, hints: DecodeHints()..put(DecodeHintType.pureBarcode))
          .text;
    } on ReaderException {
      throw const FormatException(
        'QR code unreadable. Include the whole square in the photo or open the original PNG.',
      );
    }
  }
}

Future<String> scanFriendQr(Uint8List bytes) async {
  final image = await _thumbnail(bytes, 1920);
  final width = image.width, height = image.height;
  final rgba = await _imageBytes(image, ui.ImageByteFormat.rawRgba);
  return compute(_readQr, (width, height, rgba));
}
