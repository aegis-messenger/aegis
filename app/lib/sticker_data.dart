import 'dart:convert';
import 'dart:typed_data';

import 'protocol.dart';

const stickerPack = {
  'miso/wave': 'Hello!',
  'miso/love': 'Love it',
  'miso/cool': 'Cool',
  'miso/sleep': 'Good night',
  'miso/wow': 'Wow!',
  'miso/tea': 'Tea break',
};
const stickerLimit = 14 * 1024;
const stickerSide = 160;

bool validSticker(String key, dynamic art) {
  if (art == null) return stickerPack.containsKey(key);
  if (art is! String || art.length > ((stickerLimit + 2) ~/ 3) * 4) {
    return false;
  }
  try {
    final bytes = base64Decode(art);
    if (bytes.length < 33 || bytes.length > stickerLimit) return false;
    final header = ByteData.sublistView(bytes);
    return header.getUint32(0) == 0x89504e47 &&
        header.getUint32(4) == 0x0d0a1a0a &&
        header.getUint32(8) == 13 &&
        header.getUint32(12) == 0x49484452 &&
        header.getUint32(16) > 0 &&
        header.getUint32(16) <= stickerSide &&
        header.getUint32(20) > 0 &&
        header.getUint32(20) <= stickerSide &&
        key == 'png/${hash(bytes)}';
  } on FormatException {
    return false;
  }
}
