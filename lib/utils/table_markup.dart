import 'dart:typed_data';

import 'text_encoding.dart';

/// Пытается извлечь таблицу из HTML или SpreadsheetML (Excel 2003 XML).
///
/// Такие файлы часто приходят с расширением .xls (выгрузки 1С, банков, CRM),
/// хотя на самом деле это текст/разметка, а не бинарный BIFF.
/// Возвращает null, если содержимое не похоже на табличную разметку.
String? tryExtractTableMarkup(Uint8List bytes) {
  final text = _decodeMarkupText(bytes);
  if (text == null) return null;
  return tryExtractTableMarkupFromText(text);
}

/// То же, что [tryExtractTableMarkup], но для уже декодированного текста.
/// Нужен как fallback, когда бинарный парсер .xls/.xlsx не смог прочитать файл.
String? tryExtractTableMarkupFromText(String text) {
  final trimmed = text.trimLeft();
  if (trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  final hasTags = trimmed.startsWith('<') ||
      lower.contains('<?xml') ||
      lower.contains('<html') ||
      lower.contains('<table');
  if (!hasTags) return null;
  final looksSpreadsheetMl =
      lower.contains('<workbook') || lower.contains('urn:schemas-microsoft-com:office:spreadsheet');
  if (looksSpreadsheetMl) {
    final result = _parseSpreadsheetMl(trimmed);
    if (result.trim().isNotEmpty) return result;
  }
  final looksHtml =
      lower.startsWith('<!doctype html') ||
      lower.startsWith('<html') ||
      lower.contains('<table') ||
      lower.contains('<?xml');
  if (looksHtml) {
    final result = _parseHtmlTables(trimmed);
    if (result.trim().isNotEmpty) return result;
  }
  // Произвольная HTML/XML-разметка: убираем теги, сохраняя строки и ячейки.
  final plain = cleanMarkupToText(trimmed);
  return plain.trim().isEmpty ? null : plain;
}

/// Очищает HTML/XML-разметку до текста таблицы:
/// `</tr>` -> перенос строки, `</td>`/`</th>` -> разделитель ячеек ` | `.
String cleanMarkupToText(String markup) {
  var text = markup.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
  text = text.replaceAll(
    RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1\s*>', caseSensitive: false),
    ' ',
  );
  text = text.replaceAll(RegExp(r'</tr\s*>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'</t[dh]\s*>', caseSensitive: false), ' | ');
  text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ');
  text = text.replaceAll(RegExp(r'</(?:p|div|li|row|worksheet)\s*>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'<[^>]*>'), '');
  text = _decodeEntities(text);
  final lines = <String>[];
  for (final line in text.split(RegExp(r'\r?\n'))) {
    final cleaned = line.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    if (cleaned.isEmpty) continue;
    // Убираем пустые ячейки-разделители по краям строки.
    final cells = cleaned.split('|').map((c) => c.trim()).toList();
    while (cells.isNotEmpty && cells.last.isEmpty) {
      cells.removeLast();
    }
    while (cells.isNotEmpty && cells.first.isEmpty) {
      cells.removeAt(0);
    }
    if (cells.every((c) => c.isEmpty)) continue;
    lines.add(cells.join(' | '));
  }
  return lines.join('\n');
}

String? _decodeMarkupText(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _decodeUtf16(bytes, offset: 2, little: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _decodeUtf16(bytes, offset: 2, little: false);
  }
  if (bytes.length >= 4 && bytes[0] == 0x3C && bytes[1] == 0x00 && bytes[3] == 0x00) {
    return _decodeUtf16(bytes, offset: 0, little: true);
  }
  if (bytes.length >= 4 && bytes[0] == 0x00 && bytes[1] == 0x3C && bytes[2] == 0x00) {
    return _decodeUtf16(bytes, offset: 0, little: false);
  }
  try {
    return decodeTextBytes(bytes);
  } catch (_) {
    return null;
  }
}

String _decodeUtf16(Uint8List bytes, {required int offset, required bool little}) {
  final codes = <int>[];
  for (var i = offset; i + 1 < bytes.length; i += 2) {
    final unit = little ? (bytes[i] | (bytes[i + 1] << 8)) : ((bytes[i] << 8) | bytes[i + 1]);
    if (unit == 0) continue;
    codes.add(unit);
  }
  return String.fromCharCodes(codes);
}

String _parseHtmlTables(String html) {
  var text = html.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
  text = text.replaceAll(
    RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1\s*>', caseSensitive: false),
    ' ',
  );
  final buffer = StringBuffer();
  final rowRe = RegExp(r'<tr\b[^>]*>([\s\S]*?)</tr\s*>', caseSensitive: false);
  final cellRe = RegExp(r'<t[dh]\b[^>]*>([\s\S]*?)</t[dh]\s*>', caseSensitive: false);
  for (final row in rowRe.allMatches(text)) {
    final cells = <String>[];
    for (final cell in cellRe.allMatches(row.group(1) ?? '')) {
      cells.add(_htmlCellText(cell.group(1) ?? ''));
    }
    if (cells.any((c) => c.isNotEmpty)) {
      buffer.writeln(cells.join(' | '));
    }
  }
  return buffer.toString();
}

String _htmlCellText(String html) {
  var text = html.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ');
  text = text.replaceAll(RegExp(r'<[^>]*>'), ' ');
  text = _decodeEntities(text);
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _parseSpreadsheetMl(String xml) {
  final buffer = StringBuffer();
  final wsRe = RegExp(r'<Worksheet\b([^>]*)>([\s\S]*?)</Worksheet\s*>', caseSensitive: false);
  final rowRe = RegExp(r'<Row\b[^>]*?(?:/>|>([\s\S]*?)</Row\s*>)', caseSensitive: false);
  final cellRe = RegExp(r'<Cell\b([^>]*?)(?:/>|>([\s\S]*?)</Cell\s*>)', caseSensitive: false);
  final dataRe = RegExp(r'<Data\b[^>]*>([\s\S]*?)</Data\s*>', caseSensitive: false);
  final nameRe = RegExp(r'(?:ss:)?Name="([^"]*)"', caseSensitive: false);
  final indexRe = RegExp(r'(?:ss:)?Index="(\d+)"', caseSensitive: false);
  final mergeRe = RegExp(r'(?:ss:)?MergeAcross="(\d+)"', caseSensitive: false);

  var sheetNo = 0;
  for (final ws in wsRe.allMatches(xml)) {
    sheetNo++;
    final attrs = ws.group(1) ?? '';
    final name = _decodeEntities(nameRe.firstMatch(attrs)?.group(1) ?? '').trim();
    buffer.writeln('Лист: ${name.isNotEmpty ? name : 'Лист $sheetNo'}');
    final body = ws.group(2) ?? '';
    for (final row in rowRe.allMatches(body)) {
      final rowBody = row.group(1) ?? '';
      final cells = <String>[];
      var col = 0;
      for (final cell in cellRe.allMatches(rowBody)) {
        final cellAttrs = cell.group(1) ?? '';
        final cellBody = cell.group(2) ?? '';
        final explicitIndex = int.tryParse(indexRe.firstMatch(cellAttrs)?.group(1) ?? '');
        if (explicitIndex != null && explicitIndex > 0) col = explicitIndex - 1;
        final data = dataRe.firstMatch(cellBody);
        var value = data?.group(1) ?? cellBody;
        value = value.replaceAll(RegExp(r'<[^>]*>'), ' ');
        value = _decodeEntities(value).replaceAll(RegExp(r'\s+'), ' ').trim();
        while (cells.length <= col) {
          cells.add('');
        }
        cells[col] = value;
        final merge = int.tryParse(mergeRe.firstMatch(cellAttrs)?.group(1) ?? '') ?? 0;
        col += 1 + merge;
      }
      while (cells.isNotEmpty && cells.last.trim().isEmpty) {
        cells.removeLast();
      }
      if (cells.any((c) => c.isNotEmpty)) buffer.writeln(cells.join(' | '));
    }
  }
  return buffer.toString();
}

String _decodeEntities(String text) {
  if (!text.contains('&')) return text;
  return text.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);'), (m) {
    final entity = m.group(1)!;
    if (entity.startsWith('#x') || entity.startsWith('#X')) {
      final code = int.tryParse(entity.substring(2), radix: 16);
      return code != null ? String.fromCharCodes(<int>[code]) : m.group(0)!;
    }
    if (entity.startsWith('#')) {
      final code = int.tryParse(entity.substring(1));
      return code != null ? String.fromCharCodes(<int>[code]) : m.group(0)!;
    }
    switch (entity.toLowerCase()) {
      case 'nbsp':
        return ' ';
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
      default:
        return m.group(0)!;
    }
  });
}
