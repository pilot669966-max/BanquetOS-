import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Декодирование текста прайсов TXT/CSV: UTF-8, при неудаче — Windows-1251
/// (частая кодировка выгрузок 1С и белорусских прайсов).
String decodeTextBytes(Uint8List bytes) {
  try {
    final text = utf8.decode(bytes);
    return text.startsWith('\uFEFF') ? text.substring(1) : text;
  } on FormatException catch (e, st) {
    // Не проглатываем ошибку молча: файл мог быть повреждён или не в CP1251.
    debugPrint(
      '[text_encoding] Ошибка декодирования UTF-8, fallback на Windows-1251: $e\n$st',
    );
    return _decodeCp1251(bytes);
  }
}

/// Windows-1251: ASCII + кириллица и спецсимволы в старшем диапазоне.
String _decodeCp1251(Uint8List bytes) {
  const high = <int, String>{
    0x80: 'Ђ', 0x81: 'Ѓ', 0x82: '‚', 0x83: 'ѓ', 0x84: '„', 0x85: '…',
    0x86: '†', 0x87: '‡', 0x88: '€', 0x89: '‰', 0x8A: 'Љ', 0x8B: '‹',
    0x8C: 'Њ', 0x8D: 'Ќ', 0x8E: 'Ћ', 0x8F: 'Џ',
    0x90: 'ђ', 0x91: '‘', 0x92: '’', 0x93: '“', 0x94: '”', 0x95: '•',
    0x96: '–', 0x97: '—', 0x99: '™', 0x9A: 'љ', 0x9B: '›', 0x9C: 'њ',
    0x9D: 'ќ', 0x9E: 'ћ', 0x9F: 'џ',
    0xA0: ' ', 0xA1: 'Ў', 0xA2: 'ў', 0xA3: 'Ј', 0xA4: '¤', 0xA5: 'Ґ',
    0xA6: '¦', 0xA7: '§', 0xA8: 'Ё', 0xA9: '©', 0xAA: 'Є', 0xAB: '«',
    0xAC: '¬', 0xAD: '­', 0xAE: '®', 0xAF: 'Ї',
    0xB0: '°', 0xB1: '±', 0xB2: 'І', 0xB3: 'і', 0xB4: 'ґ', 0xB5: 'µ',
    0xB6: '¶', 0xB7: '·', 0xB8: 'ё', 0xB9: '№', 0xBA: 'є', 0xBB: '»',
    0xBC: 'ј', 0xBD: 'Ѕ', 0xBE: 'ѕ', 0xBF: 'ї',
  };
  final buffer = StringBuffer();
  for (final byte in bytes) {
    if (byte < 0x80) {
      buffer.writeCharCode(byte);
    } else if (byte >= 0xC0) {
      // А-Я (0xC0-0xDF) и а-я (0xE0-0xFF).
      buffer.writeCharCode(0x410 + (byte - 0xC0));
    } else {
      buffer.write(high[byte] ?? ' ');
    }
  }
  return buffer.toString();
}