import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

int getScrambleNum(int scrambleId, int aid, String filename) {
  if (aid < scrambleId) return 0;
  if (aid < 268850) return 10;
  final x = aid < 421926 ? 10 : 8;
  final digest = md5.convert(utf8.encode('$aid$filename')).toString();
  final last = digest.codeUnitAt(digest.length - 1);
  return (last % x) * 2 + 2;
}

bool isWebpBytes(Uint8List bytes) {
  return bytes.length > 12 &&
      bytes[0] == 0x52 && bytes[1] == 0x49 &&
      bytes[2] == 0x46 && bytes[3] == 0x46 &&
      bytes[8] == 0x57 && bytes[9] == 0x45 &&
      bytes[10] == 0x42 && bytes[11] == 0x50;
}

