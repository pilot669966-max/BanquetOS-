import 'dart:isolate';
import 'dart:typed_data';

import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';

import 'text_encoding.dart';

/// Максимум непустых строк, читаемых из таблицы.
const int _maxTableRows = 500;

/// Максимальный размер входного файла (10 МБ).
const int _maxInputBytes = 10 * 1024 * 1024;

/// Максимум колонок в одной строке таблицы.
const int _maxTableColumns = 200;

/// Максимальная длина одной ячейки в символах.
const int _maxCellLength = 4096;

/// Сколько символов начала CSV анализировать для выбора разделителя.
const int _csvDelimiterSampleChars = 64 * 1024;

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
  if (bytes.length > _maxInputBytes) {
    throw FormatException(
      'Файл «$fileName» слишком большой: максимум ${_maxInputBytes ~/ (1024 * 1024)} МБ.',
    );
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

/// Чтение `.xlsx` через [SpreadsheetDecoder]: объединяет все непустые листы
/// подряд до [_maxTableRows] непустых строк суммарно.
List<List<String>> _readXlsxRows(Uint8List bytes) {
  if (bytes.length > _maxInputBytes) {
    throw FormatException(
      'Файл Excel слишком большой: максимум ${_maxInputBytes ~/ (1024 * 1024)} МБ.',
    );
  }
  try {
    final decoder = SpreadsheetDecoder.decodeBytes(bytes);
    final rows = <List<String>>[];
    for (final table in decoder.tables.values) {
      if (rows.length >= _maxTableRows) break;
      final sheetRows = _cleanRows(
        table.rows.map(
          (row) => row
              .take(_maxTableColumns)
              .map((cell) => cell?.toString() ?? '')
              .toList(),
        ),
        limit: _maxTableRows - rows.length,
      );
      if (sheetRows.isNotEmpty) rows.addAll(sheetRows);
    }
    return rows;
  } on FormatException {
    rethrow;
  } catch (e) {
    throw FormatException('Не удалось прочитать файл Excel: $e');
  }
}

/// Нормализует ячейки, обрезает длину/колонки, убирает пустые строки и лишние
/// пустые ячейки справа, ограничивает число строк параметром [limit].
List<List<String>> _cleanRows(
  Iterable<List<String>> raw, {
  int limit = _maxTableRows,
}) {
  final rows = <List<String>>[];
  for (final rawRow in raw) {
    if (rows.length >= limit) break;
    final cells = rawRow.take(_maxTableColumns).map(_normalizeCell).toList();
    while (cells.isNotEmpty && cells.last.isEmpty) {
      cells.removeLast();
    }
    if (cells.isEmpty || cells.every((c) => c.isEmpty)) continue;
    rows.add(cells);
  }
  return rows;
}

String _normalizeCell(String value) {
  final limited = value.length > _maxCellLength
      ? value.substring(0, _maxCellLength)
      : value;
  return limited.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Разбор CSV/TSV с поддержкой кавычек и разделителей `,` / `;` / `\t`.
List<List<String>> _parseCsvRows(String text) {
  final sampleText = text.length > _csvDelimiterSampleChars
      ? text.substring(0, _csvDelimiterSampleChars)
      : text;
  final sampleLines = sampleText
      .split(RegExp(r'\r?\n'))
      .where((l) => l.trim().isNotEmpty)
      .take(20)
      .toList();
  final delimiter = _detectDelimiter(sampleLines);

  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;

  void writeField(String ch) {
    if (field.length < _maxCellLength) field.write(ch);
  }

  void addRow() {
    if (rows.length >= _maxTableRows) return;
    if (row.length < _maxTableColumns) row.add(field.toString());
    field.clear();
    final cells = _cleanRow(row);
    if (cells.isNotEmpty) rows.add(cells);
    row = <String>[];
  }

  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          writeField('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        writeField(ch);
      }
      continue;
    }
    if (ch == '"' && field.isEmpty) {
      inQuotes = true;
    } else if (ch == delimiter) {
      if (row.length < _maxTableColumns) row.add(field.toString());
      field.clear();
    } else if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      addRow();
      if (rows.length >= _maxTableRows) return rows;
    } else {
      writeField(ch);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) addRow();

  return rows;
}

List<String> _cleanRow(List<String> raw) {
  final cells = raw.take(_maxTableColumns).map(_normalizeCell).toList();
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
