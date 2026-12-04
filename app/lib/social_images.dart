import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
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

Future<Uint8List> renderFriendQr(String code) async {
  final matrix = Encoder.encode(code, ErrorCorrectionLevel.m).matrix!;
  const scale = 8, margin = 4;
  final side = (matrix.width + 2 * margin) * scale;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  final ink = ui.Paint()
    ..color = const ui.Color(0xff000000)
    ..isAntiAlias = false;
  for (var y = 0; y < matrix.height; y++) {
    for (var x = 0; x < matrix.width; x++) {
      if (matrix.get(x, y) != 0) {
        canvas.drawRect(
          ui.Rect.fromLTWH(
            ((x + margin) * scale).toDouble(),
            ((y + margin) * scale).toDouble(),
            scale.toDouble(),
            scale.toDouble(),
          ),
          ink,
        );
      }
    }
  }
  final picture = recorder.endRecording();
  try {
    return await _imageBytes(
      await picture.toImage(side, side),
      ui.ImageByteFormat.png,
    );
  } finally {
    picture.dispose();
  }
}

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
