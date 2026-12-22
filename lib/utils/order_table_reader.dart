import 'dart:isolate';
import 'dart:typed_data';

import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';

import 'text_encoding.dart';

/// Максимум непустых строк, читаемых из таблицы.
const int _maxTableRows = 500;

/// Результат локального чтения таблицы: TSV-текст (ячейки через `\t`,
/// строки через `\n`) для передачи в `parseOrderText`.
class OrderTableData {
  final String text;

  const OrderTableData({required this.text});
}

/// Читает `.xlsx`/`.csv` локально и возвращает TSV-текст.
///
/// `.xls` не поддерживается локально — бросает [UnsupportedError].
/// Пустой или нечитаемый файл — [FormatException].
Future<OrderTableData> readOrderTable(Uint8List bytes, String fileName) async {
  final ext = _extensionOf(fileName);
  if (ext == 'xls') {
    throw UnsupportedError(
      'Формат .xls не поддерживается локально: используйте распознавание через ИИ.',
    );
  }
  if (bytes.isEmpty) {
    throw FormatException('Файл «$fileName» пуст.');
  }

  List<List<String>> rows;
  switch (ext) {
    case 'xlsx':
      rows = await _runXlsxRowsInIsolate(bytes);
      break;
    case 'csv':
      rows = _parseCsvRows(decodeTextBytes(bytes));
      break;
    default:
      throw FormatException(
        'Неподдерживаемый формат файла «$fileName». Ожидается .xlsx или .csv.',
      );
  }

  if (rows.isEmpty) {
    throw FormatException('Файл «$fileName» не содержит данных.');
  }
  return OrderTableData(
    text: rows.map((row) => row.join('\t')).join('\n'),
  );
}

String _extensionOf(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot == fileName.length - 1) return '';
  return fileName.substring(dot + 1).toLowerCase();
}

Future<List<List<String>>> _runXlsxRowsInIsolate(Uint8List bytes) =>
    Isolate.run(() => _readXlsxRows(bytes));

/// Чтение `.xlsx` через [SpreadsheetDecoder]: первый непустой лист,
/// до [_maxTableRows] непустых строк.
List<List<String>> _readXlsxRows(Uint8List bytes) {
  try {
    final decoder = SpreadsheetDecoder.decodeBytes(bytes);
    for (final table in decoder.tables.values) {
      final rows = _cleanRows(
        table.rows.map(
          (row) => row.map((cell) => cell?.toString() ?? '').toList(),
        ),
      );
      if (rows.isNotEmpty) return rows;
    }
    return const [];
  } on FormatException {
    rethrow;
  } catch (e) {
    throw FormatException('Не удалось прочитать файл Excel: $e');
  }
}

/// Normalises cells, drops trailing empty cells and blank rows, limits rows.
List<List<String>> _cleanRows(Iterable<List<String>> raw) {
  final rows = <List<String>>[];
  for (final rawRow in raw) {
    if (rows.length >= _maxTableRows) break;
    final cells = rawRow
        .map((c) => c.replaceAll(RegExp(r'\s+'), ' ').trim())
        .toList();
    while (cells.isNotEmpty && cells.last.isEmpty) {
      cells.removeLast();
    }
    if (cells.isEmpty || cells.every((c) => c.isEmpty)) continue;
    rows.add(cells);
  }
  return rows;
}

/// Разбор CSV/TSV с поддержкой кавычек и разделителей `,` / `;` / `\t`.
List<List<String>> _parseCsvRows(String text) {
  final sampleLines = text
      .split(RegExp(r'\r?\n'))
      .where((l) => l.trim().isNotEmpty)
      .take(20)
      .toList();
  final delimiter = _detectDelimiter(sampleLines);

  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;

  void addRow() {
    row.add(field.toString());
    field.clear();
    final cells = _cleanRow(row);
    if (cells.isNotEmpty && rows.length < _maxTableRows) rows.add(cells);
    row = <String>[];
  }

  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(ch);
      }
      continue;
    }
    if (ch == '"' && field.isEmpty) {
      inQuotes = true;
    } else if (ch == delimiter) {
      row.add(field.toString());
      field.clear();
    } else if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      addRow();
    } else {
      field.write(ch);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) addRow();

  return rows;
}

List<String> _cleanRow(List<String> raw) {
  final cells = raw
      .map((c) => c.replaceAll(RegExp(r'\s+'), ' ').trim())
      .toList();
  while (cells.isNotEmpty && cells.last.isEmpty) {
    cells.removeLast();
  }
  return cells.every((c) => c.isEmpty) ? const [] : cells;
}

String _detectDelimiter(List<String> lines) {
  const candidates = [',', ';', '\t'];
  if (lines.isEmpty) return ',';
  String? best;
  var bestScore = 0;
  for (final delimiter in candidates) {
    var linesWith = 0;
    var total = 0;
    for (final line in lines) {
      final count = _countOutsideQuotes(line, delimiter);
      if (count > 0) {
        linesWith++;
        total += count;
      }
    }
    final score = linesWith * 1000 + total;
    if (score > bestScore) {
      bestScore = score;
      best = delimiter;
    }
  }
  return best ?? ',';
}

int _countOutsideQuotes(String line, String delimiter) {
  var count = 0;
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        i++;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (!inQuotes && ch == delimiter) {
      count++;
    }
  }
  return count;
}
