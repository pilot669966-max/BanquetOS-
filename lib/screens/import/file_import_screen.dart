import 'dart:isolate';
import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';

import '../../models/file_batch.dart';
import '../../models/product.dart';
import '../../models/scan_results.dart';
import '../../services/gemini_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/file_batch_runner.dart';
import '../../utils/table_markup.dart';
import '../../widgets/banquet_pattern_background.dart';
import '../../utils/text_encoding.dart';
import '../../utils/xls_reader.dart';
import '../../widgets/file_batch_failures_card.dart';
import '../../widgets/scan_items_preview.dart';
import '../../widgets/scan_loading.dart';

/// Импорт прайсов и накладных из файла (Этап 5):
/// PDF отправляется в Gemini напрямую, Excel/TXT/CSV разбираются локально
/// и передаются ИИ для извлечения позиций и цен BYN.
class FileImportScreen extends StatefulWidget {
  const FileImportScreen({super.key});

  @override
  State<FileImportScreen> createState() => _FileImportScreenState();
}

class _FileImportScreenState extends State<FileImportScreen> {
  static const _maxTextLength = 60000;
  /// Максимум файлов в одном пакете.
  static const _maxFiles = 20;
  static const _allowedExtensions = ['pdf', 'xlsx', 'xls', 'txt', 'csv'];
  /// Лимит на объём файла, который читаем в память целиком.
  static const _maxFileBytes = 30 * 1024 * 1024;
  /// Лимит на локальный разбор таблиц и текста (PDF уходит в Gemini).
  static const _maxLocalParseBytes = 10 * 1024 * 1024;
  /// Максимум непустых строк таблицы, которые разбираем локально.
  static const _maxTableRows = 500;
  /// Сколько первых строк отправляем ИИ для определения колонок.
  static const _sampleRowCount = 8;

  bool _loading = false;
  bool _saving = false;
  bool _picking = false;
  bool _cancelRequested = false;
  bool _batchMode = false;
  String _loadingText = 'Разбор файла…';
  List<ScannedItem>? _items;
  String? _fileName;
  final List<String> _importedNames = [];
  List<FileBatchFailure> _failures = const [];
  List<PlatformFile> _failedFiles = const [];

  static String _formatMegabytes(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';

  static String _extensionOf(String name) =>
      name.contains('.') ? name.split('.').last.toLowerCase() : '';

  void _setStageLoadingText(String text) {
    if (!mounted || _batchMode) return;
    setState(() => _loadingText = text);
  }

  void _cancelLoading() {
    if (!mounted) return;
    setState(() => _cancelRequested = true);
  }

  void _dismissFailures() {
    if (!mounted) return;
    setState(() {
      _failures = const [];
      _failedFiles = const [];
    });
  }

  void _syncFileName() {
    if (_importedNames.isEmpty) {
      _fileName = null;
    } else if (_importedNames.length == 1) {
      _fileName = _importedNames.first;
    } else {
      _fileName = 'Файлов: ${_importedNames.length}';
    }
  }

  String _formatBatchError(Object error) {
    if (error is _FileBatchError) return error.message;
    if (error is SpreadsheetFormatException) return error.message;
    if (error is GeminiException) return error.message;
    return _errorReason(error);
  }

  Future<void> _pickFiles() async {
    if (_loading || _picking) return;
    _picking = true;
    List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _allowedExtensions,
      );
    } catch (e) {
      if (mounted) _showError('Не удалось открыть файл (${_errorReason(e)}).');
      return;
    } finally {
      _picking = false;
    }
    if (picked.isEmpty || !mounted) return;
    final totalPicked = picked.length;
    if (totalPicked > _maxFiles) {
      picked = picked.take(_maxFiles).toList();
      _showError(
        'Выбрано файлов: $totalPicked. За раз обрабатывается не более $_maxFiles — '
        'взяты первые $_maxFiles.',
      );
    }
    await _runFiles(picked, retrying: false);
  }

  Future<void> _retryFailed() async {
    if (_loading || _picking || _saving || _failedFiles.isEmpty) return;
    final files = List<PlatformFile>.of(_failedFiles);
    await _runFiles(files, retrying: true);
  }

  Future<void> _runFiles(
    List<PlatformFile> files, {
    required bool retrying,
  }) async {
    if (files.isEmpty) return;
    final isBatchRun = files.length > 1;
    setState(() {
      _loading = true;
      _cancelRequested = false;
      _batchMode = isBatchRun;
      _loadingText = isBatchRun
          ? 'Разбор файлов 1 из ${files.length}…'
          : 'Разбор файла…';
    });
    final failedFiles = <PlatformFile>[];
    final succeededNames = <String>[];
    final result = await runFileBatch<PlatformFile, List<ScannedItem>>(
      items: files,
      nameOf: (file) => file.name,
      process: (file) async {
        try {
          final items = await _processFile(file);
          succeededNames.add(file.name);
          return items;
        } catch (_) {
          failedFiles.add(file);
          rethrow;
        }
      },
      formatError: _formatBatchError,
      onProgress: (processed, total) {
        if (!mounted || total <= 1) return;
        final next = processed < total ? processed + 1 : total;
        setState(() => _loadingText = 'Разбор файлов $next из $total…');
      },
      isCancelled: () => _cancelRequested,
    );
    if (!mounted) return;

    final newItems = [for (final items in result.results) ...items];
    var newFailures = result.failures;
    var newFailedFiles = failedFiles;
    if (retrying && result.cancelled && result.processed < files.length) {
      // При отмене повтора необработанные упавшие файлы остаются в списке.
      final processed = result.processed < _failures.length
          ? result.processed
          : _failures.length;
      newFailures = [...result.failures, ..._failures.skip(processed)];
      newFailedFiles = [...failedFiles, ..._failedFiles.skip(processed)];
    }

    setState(() {
      if (newItems.isNotEmpty) {
        _items = [...?_items, ...newItems];
        _importedNames.addAll(succeededNames);
        _syncFileName();
      }
      _failures = newFailures;
      _failedFiles = newFailedFiles;
      _loading = false;
      _batchMode = false;
    });

    if (files.length == 1 && result.failures.isNotEmpty) {
      _showError(result.failures.first.reason);
    }
    if (result.cancelled) {
      _showError(
        result.processed == 0
            ? 'Импорт отменён.'
            : 'Обработка отменена: обработано ${result.processed} из ${result.total}.',
      );
    }
  }

  /// Проверяет формат и размер до чтения байтов, затем последовательно читает
  /// файл и разбирает его существующей логикой.
  Future<List<ScannedItem>> _processFile(PlatformFile file) async {
    final name = file.name;
    final ext = _extensionOf(name);
    if (!_allowedExtensions.contains(ext)) {
      throw _FileBatchError(
        'Файл «$name»: неподдерживаемый формат. '
        'Допустимы PDF, XLSX, XLS, TXT и CSV.',
      );
    }
    // Проверяем размер до чтения байтов, чтобы не переполнить память.
    int? size;
    try {
      size = file.lengthSync();
    } catch (_) {
      size = null;
    }
    if (size == null) {
      try {
        size = await file.length();
      } catch (_) {
        size = null;
      }
    }
    if (size != null && size > _maxFileBytes) {
      throw _FileBatchError(
        'Файл «$name» слишком большой (${_formatMegabytes(size)}). '
        'Максимум — ${_formatMegabytes(_maxFileBytes)}.',
      );
    }

    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (e) {
      throw _FileBatchError(
        'Не удалось прочитать файл «$name» (${_errorReason(e)}).',
      );
    }
    if (bytes.isEmpty) {
      throw _FileBatchError('Файл «$name» пуст.');
    }
    if (bytes.length > _maxFileBytes) {
      throw _FileBatchError(
        'Файл «$name» слишком большой (${_formatMegabytes(bytes.length)}). '
        'Максимум — ${_formatMegabytes(_maxFileBytes)}.',
      );
    }
    final isPdf = _startsWith(bytes, const [0x25, 0x50, 0x44, 0x46]) ||
        ext == 'pdf';
    if (!isPdf && bytes.length > _maxLocalParseBytes) {
      throw _FileBatchError(
        'Файл «$name» слишком большой для локального разбора '
        '(${_formatMegabytes(bytes.length)}). '
        'Максимум — ${_formatMegabytes(_maxLocalParseBytes)}.',
      );
    }

    try {
      final items = await _parseFile(name, bytes);
      if (items.isEmpty) {
        throw GeminiException('В файле не найдено позиций с ценами.');
      }
      return items;
    } on SpreadsheetFormatException catch (e) {
      throw _FileBatchError(e.message);
    } on GeminiException catch (e) {
      throw _FileBatchError(e.message);
    } catch (e) {
      if (e is _FileBatchError) rethrow;
      throw _FileBatchError(
        'Не удалось разобрать «$name» (${_errorReason(e)}).',
      );
    }
  }

  bool _startsWith(Uint8List bytes, List<int> signature) {
    if (bytes.length < signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return false;
    }
    return true;
  }

  Future<List<ScannedItem>> _parseFile(String name, Uint8List bytes) async {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    final gemini = GeminiService.instance;

    // PDF определяем по сигнатуре, а не по расширению.
    if (_startsWith(bytes, const [0x25, 0x50, 0x44, 0x46]) || ext == 'pdf') {
      _setStageLoadingText('Распознавание PDF…');
      return gemini.parsePricePdf(bytes);
    }

    // OLE2-контейнер — настоящий старый .xls (BIFF5/BIFF8), даже если
    // файл назван .xlsx или иначе.
    if (_isOle2(bytes)) {
      _setStageLoadingText('Чтение таблицы…');
      try {
        final rows = await _runXlsRowsInIsolate(bytes);
        if (rows.isNotEmpty) return await _parseTableRows(rows);
      } catch (_) {
        // Не декодируем бинарный OLE2 как текст (CP1251) — в нём картинки
        // и служебные данные, которые дают мусор вроде «IHDR».
      }
      return _parseOleXlsViaGemini(bytes);
    }

    // ZIP — XLSX/ODS (независимо от расширения).
    if (_startsWith(bytes, const [0x50, 0x4B])) {
      _setStageLoadingText('Чтение таблицы…');
      try {
        final rows = await _runXlsxRowsInIsolate(bytes);
        if (rows.isNotEmpty) return await _parseTableRows(rows);
      } catch (e) {
        try {
          return await _parseTextFallback(bytes, ext: ext);
        } catch (_) {
          throw SpreadsheetFormatException(
            'Не удалось прочитать таблицу Excel: ${_errorReason(e)}',
          );
        }
      }
      return await _parseTextFallback(bytes, ext: ext);
    }

    return _parseTextFallback(bytes, ext: ext);
  }

  /// Fallback для файлов с расширением .xls/.xlsx, которые на самом деле
  /// являются HTML/XML-таблицей или текстом с разделителями.
  bool _isOle2(Uint8List bytes) =>
      _startsWith(bytes, const [0xD0, 0xCF, 0x11, 0xE0]);

  /// Бинарный .xls, который не удалось разобрать локально: отправляем байты
  /// напрямую в Gemini; если формат не поддерживается — извлекаем только
  /// читаемые строки и числа и передаём их как текст.
  Future<List<ScannedItem>> _parseOleXlsViaGemini(Uint8List bytes) async {
    final gemini = GeminiService.instance;
    _setStageLoadingText('Распознавание Excel…');
    try {
      return await gemini.parsePriceXls(bytes);
    } on GeminiException catch (directError) {
      final extracted = await _runExtractXlsTextInIsolate(bytes);
      if (extracted.trim().isEmpty) rethrow;
      _setStageLoadingText('Распознавание данных…');
      try {
        return await gemini.parsePriceText(_truncate(extracted));
      } on GeminiException {
        throw directError;
      }
    }
  }

  Future<List<ScannedItem>> _parseTextFallback(Uint8List bytes, {required String ext}) async {
    // Настоящий бинарный OLE2 никогда не декодируем как Windows-1251.
    if (_isOle2(bytes)) return _parseOleXlsViaGemini(bytes);
    final text = decodeTextBytes(bytes);
    final markup = tryExtractTableMarkupFromText(text);
    if (markup != null) {
      final markupRows = _rowsFromMarkup(markup);
      if (markupRows.isNotEmpty) {
        return _parseTableRows(markupRows);
      }
      return GeminiService.instance.parsePriceText(_truncate(_limitLines(markup, 150)));
    }
    final rows = _rowsFromDelimitedText(text, preferComma: ext == 'csv');
    if (rows != null) {
      return _parseTableRows(rows);
    }
    // Если бинарный .xls не распался на текст — не отправляем мусор в ИИ.
    if (_looksBinary(text)) {
      throw SpreadsheetFormatException('Файл не является текстовой таблицей.');
    }
    return GeminiService.instance.parsePriceText(_truncate(_limitLines(text, 150)));
  }

  /// Первые [maxLines] непустых строк текста.
  static String _limitLines(String text, int maxLines) {
    final lines = text.split(RegExp(r'\r?\n'));
    if (lines.length <= maxLines) return text;
    return lines.take(maxLines).join('\n');
  }

  /// Грубая проверка, что декодированные байты — бинарный мусор, а не текст.
  static bool _looksBinary(String text) {
    if (text.isEmpty) return false;
    var control = 0;
    final sample = text.length > 4000 ? text.substring(0, 4000) : text;
    for (final unit in sample.codeUnits) {
      if (unit == 0 || (unit < 0x20 && unit != 0x09 && unit != 0x0A && unit != 0x0D)) {
        control++;
      }
    }
    return control > sample.length * 0.1;
  }

  static String _errorReason(Object error) {
    var reason = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    reason = reason.replaceFirst(RegExp(r'^(Exception|Error):\s*'), '');
    if (reason.length > 160) reason = '${reason.substring(0, 157)}…';
    return reason.isEmpty ? 'неизвестная ошибка' : reason;
  }

  /// Разбор таблицы: ИИ получает только первые [_sampleRowCount] строк
  /// для определения колонок, остальные строки парсятся локально.
  Future<List<ScannedItem>> _parseTableRows(List<List<String>> rows) async {
    if (rows.isEmpty) {
      throw GeminiException('Файл пуст: не найдено текста с позициями.');
    }
    final sample = rows.take(_sampleRowCount).toList();
    _setStageLoadingText('Определение колонок…');

    TableColumns? columns;
    GeminiException? aiError;
    try {
      columns = await GeminiService.instance.detectTableColumns(sample);
    } on GeminiException catch (e) {
      aiError = e;
    }
    final heuristic = _heuristicColumns(sample);
    if (columns == null || columns.name == null || columns.price == null) {
      if (heuristic.name != null && heuristic.price != null) {
        columns = columns == null
            ? heuristic
            : TableColumns(
                name: heuristic.name,
                unit: columns.unit ?? heuristic.unit,
                price: heuristic.price,
                quantity: columns.quantity ?? heuristic.quantity,
                weight: columns.weight ?? heuristic.weight,
                headerRows: columns.headerRows > 0 ? columns.headerRows : heuristic.headerRows,
                weightUnit: columns.weightUnit ?? heuristic.weightUnit,
              );
      } else if (aiError != null) {
        throw aiError;
      } else {
        throw GeminiException(
          'Не удалось определить колонки «Наименование» и «Цена» в таблице.',
        );
      }
    }

    _setStageLoadingText('Разбор строк…');

    final nameCol = columns.name!;
    final priceCol = columns.price!;
    final headerRows = columns.headerRows.clamp(0, rows.length);
    String? headerName;
    if (headerRows > 0) {
      final headerRow = rows[headerRows - 1];
      if (nameCol >= 0 && nameCol < headerRow.length) {
        headerName = headerRow[nameCol].trim().toLowerCase();
      }
    }

    final items = <ScannedItem>[];
    for (var r = headerRows; r < rows.length; r++) {
      final row = rows[r];
      String cell(int? idx) =>
          idx != null && idx >= 0 && idx < row.length ? row[idx].trim() : '';
      final name = cell(nameCol);
      if (name.isEmpty) continue;
      final lowerName = name.toLowerCase();
      if (headerName != null && lowerName == headerName) continue;
      if (_isSummaryRow(lowerName)) continue;

      final price = _parseNumber(cell(priceCol));
      if (price == null || price <= 0) continue;

      final unitLabel = cell(columns.unit);
      final unit = _parseUnit(unitLabel);
      final quantity = _parseNumber(cell(columns.quantity)) ?? 1;
      final weight = _parseWeight(cell(columns.weight), columns.weightUnit);
      items.add(ScannedItem(
        name: name,
        unit: unit,
        quantity: quantity > 0 ? quantity : 1,
        pricePerUnit: price,
        totalWeightGrams: weight,
      ));
    }
    if (items.isEmpty) {
      throw GeminiException('В документе не найдено позиций с ценами.');
    }
    return items;
  }

  /// Эвристическое определение колонок по заголовкам (запасной вариант).
  TableColumns _heuristicColumns(List<List<String>> sample) {
    int? name, unit, price, quantity, weight;
    var headerRow = -1;
    for (var r = 0; r < sample.length && headerRow < 0; r++) {
      final row = sample[r];
      for (var c = 0; c < row.length; c++) {
        final v = row[c].toLowerCase();
        if (v.isEmpty) continue;
        if (name == null && (v.contains('наимен') || v.contains('товар') || v.contains('номенклат') || v.contains('продукт'))) {
          name = c;
          headerRow = r;
        } else if (price == null && (v.contains('цена') || v.contains('стоим') || v.contains('price'))) {
          price = c;
          headerRow = r;
        } else if (unit == null && (v == 'ед' || v.startsWith('ед.') || v.contains('ед. изм') || v.contains('единица'))) {
          unit = c;
          headerRow = r;
        } else if (weight == null && (v.contains('вес') || v.contains('масса'))) {
          weight = c;
          headerRow = r;
        } else if (quantity == null && (v.contains('кол') || v.contains('колич'))) {
          quantity = c;
          headerRow = r;
        }
      }
    }
    if (name != null && price != null) {
      return TableColumns(
        name: name,
        unit: unit,
        price: price,
        quantity: quantity,
        weight: weight,
        headerRows: headerRow + 1,
      );
    }
    // Заголовки распознаны частично или не распознаны: недостающие колонки
    // подбираем по семантике заголовков и виду значений, а не по «первой
    // числовой колонке» (иначе можно взять количество, вес или артикул).
    final fallbackName = name ?? _guessNameColumn(sample);
    final fallbackPrice = price ?? _guessPriceColumn(sample, fallbackName);
    return TableColumns(
      name: fallbackName,
      unit: unit,
      price: fallbackPrice,
      quantity: quantity,
      weight: weight,
      headerRows: headerRow + 1,
    );
  }

  /// Колонка наименования: первая колонка с преобладанием текстовых значений.
  static int _guessNameColumn(List<List<String>> sample) {
    var maxCols = 0;
    for (final row in sample) {
      if (row.length > maxCols) maxCols = row.length;
    }
    for (var c = 0; c < maxCols; c++) {
      var textCount = 0;
      for (final row in sample) {
        if (c >= row.length) continue;
        final v = row[c].trim();
        if (v.isNotEmpty && _parseNumber(v) == null) textCount++;
      }
      if (textCount > 0) return c;
    }
    return 0;
  }

  /// Колонка цены: сначала проверяем заголовок, затем оцениваем значения:
  /// исключаем количество/вес/артикулы/суммы, дробные значения считаем
  /// «денежнее» целых.
  static int? _guessPriceColumn(List<List<String>> sample, int nameCol) {
    var maxCols = 0;
    for (final row in sample) {
      if (row.length > maxCols) maxCols = row.length;
    }
    final headers = <int, String>{};
    for (var c = 0; c < maxCols; c++) {
      for (final row in sample) {
        if (c >= row.length) continue;
        final v = row[c].trim().toLowerCase();
        if (v.isNotEmpty) {
          headers[c] = v;
          break;
        }
      }
    }
    const banned = [
      'кол', 'вес', 'масса', 'артикул', 'штрих', 'код', 'номер', '№',
      'ед', 'упак', 'фасовк', 'тара', 'срок', 'дата', 'ндс', 'скидк',
      'сумм', 'итого',
    ];
    bool isPriceHeader(String header) =>
        header.contains('цена') ||
        header.contains('стоим') ||
        header.contains('price') ||
        header.contains('прайс');

    int? bestCol;
    var bestScore = 0;
    for (var c = 0; c < maxCols; c++) {
      if (c == nameCol) continue;
      final header = headers[c] ?? '';
      if (isPriceHeader(header)) return c;
      if (header.isNotEmpty && banned.any(header.contains)) continue;
      var count = 0;
      var score = 0;
      for (final row in sample) {
        if (c >= row.length) continue;
        final raw = row[c].trim();
        final v = _parseNumber(raw);
        if (v != null && v > 0) {
          count++;
          score += raw.contains(',') || raw.contains('.') ? 3 : 1;
        }
      }
      if (count == 0) continue;
      if (score > bestScore) {
        bestScore = score;
        bestCol = c;
      }
    }
    return bestCol;
  }

  static bool _isSummaryRow(String lower) {
    final s = lower.replaceFirst(RegExp(r'^[\s\-–—•*]+'), '');
    for (final prefix in const [
      'итого', 'всего', 'сумма', 'скидка', 'надбавка', 'ндс',
      'доставка', 'пакеты', 'упаковка', 'услуги',
    ]) {
      if (s.startsWith(prefix)) return true;
    }
    return false;
  }

  static ProductUnit _parseUnit(String label) {
    final l = label.toLowerCase().trim();
    if (l.isEmpty) return ProductUnit.kilogram;
    if (l.startsWith('шт') || l.startsWith('ед') || l.startsWith('уп') || l.startsWith('пач')) {
      return ProductUnit.piece;
    }
    if (l.startsWith('мл')) return ProductUnit.milliliter;
    if (l == 'л' || l.startsWith('л.') || l.startsWith('литр')) return ProductUnit.liter;
    if (l.startsWith('гр') || l == 'г' || l.startsWith('г.')) return ProductUnit.gram;
    if (l.startsWith('кг') || l.contains('килограм')) return ProductUnit.kilogram;
    return ProductUnit.kilogram;
  }

  /// Число из ячейки: «1 234,50», «12.50 BYN», «2,5 кг» и т.п.
  static double? _parseNumber(String raw) {
    var s = raw.replaceAll('\u00A0', ' ').trim();
    if (s.isEmpty) return null;
    s = s.replaceAll(RegExp(r'(byn|руб\.?|р\.?|₽|br)', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'[^0-9,.\-]'), '');
    if (s.isEmpty) return null;
    final lastComma = s.lastIndexOf(',');
    final lastDot = s.lastIndexOf('.');
    if (lastComma >= 0 && lastDot >= 0) {
      if (lastComma > lastDot) {
        s = s.replaceAll('.', '').replaceAll(',', '.');
      } else {
        s = s.replaceAll(',', '');
      }
    } else if (lastComma >= 0) {
      final parts = s.split(',');
      s = parts.length > 2
          ? '${parts.sublist(0, parts.length - 1).join()}.${parts.last}'
          : s.replaceAll(',', '.');
    } else if (lastDot >= 0) {
      final parts = s.split('.');
      if (parts.length > 2) {
        s = '${parts.sublist(0, parts.length - 1).join()}.${parts.last}';
      }
    }
    final parsed = double.tryParse(s);
    return parsed != null && parsed.isFinite ? parsed : null;
  }

  static double? _parseWeight(String raw, String? unitHint) {
    if (raw.trim().isEmpty) return null;
    final value = _parseNumber(raw);
    if (value == null || value <= 0) return null;
    final l = raw.toLowerCase();
    if (l.contains('кг') || l.contains('kg')) return value * 1000;
    if (l.contains('г') || l.contains('g')) return value;
    if (unitHint == 'kg') return value * 1000;
    if (unitHint == 'g') return value;
    // Без явной единицы: небольшие значения считаем килограммами.
    return value < 50 ? value * 1000 : value;
  }

  String _truncate(String text) {
    if (text.trim().isEmpty) {
      throw GeminiException('Файл пуст: не найдено текста с позициями.');
    }
    return text.length <= _maxTextLength ? text : text.substring(0, _maxTextLength);
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save(List<EditedScanItem> rows) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final (updated, added) =
          await saveScannedItems(rows, source: 'import');
      if (!mounted) return;
      final recalculated = await offerFoodCostRecalcAfterPriceUpdate(context);
      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop(
        'Обновлено цен: $updated · добавлено продуктов: $added'
        '${recalculated > 0 ? ' · пересчитано блюд: $recalculated' : ''}',
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showError('Не удалось сохранить позиции');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Импорт из файлов')),
        body: _loading && _items == null
            ? ScanLoading(
                text: _loadingText,
                onCancel: _batchMode ? _cancelLoading : null,
              )
            : _items != null
                ? _buildPreview(theme)
                : _buildPicker(theme),
      ),
    );
  }

  Widget _buildPreview(ThemeData theme) {
    final c = AppThemeColors.of(context);
    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Row(
                children: [
                  Icon(LucideIcons.fileText, size: 14, color: c.textSecondary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _fileName ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            if (_failures.isNotEmpty)
              FileBatchFailuresCard(
                failures: _failures,
                onRetry: _failedFiles.isEmpty ? null : _retryFailed,
                onDismiss: _loading ? null : _dismissFailures,
                note: _failedFiles.isEmpty
                    ? null
                    : 'Остальные файлы добавлены в предпросмотр.',
              ),
            Expanded(
              child: ScanItemsPreview(
                items: _items!,
                saving: _saving || _loading,
                onSave: _save,
              ),
            ),
          ],
        ),
        // Во время повтора упавших предпросмотр остаётся в дереве,
        // чтобы didUpdateWidget дописал новые строки без сброса правок.
        if (_loading) ...[
          Positioned.fill(
            child: ModalBarrier(
              dismissible: false,
              color: theme.colorScheme.surface.withValues(alpha: 0.92),
            ),
          ),
          Positioned.fill(
            child: ScanLoading(
              text: _loadingText,
              onCancel: _batchMode ? _cancelLoading : null,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPicker(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        if (_failures.isNotEmpty)
          FileBatchFailuresCard(
            failures: _failures,
            onRetry: _failedFiles.isEmpty ? null : _retryFailed,
            onDismiss: _dismissFailures,
          ),
        Container(
          decoration: cardDecoration(context: context),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Поддерживаемые форматы', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                'PDF — прайсы, накладные и спецификации (в том числе сканы).\n'
                'Excel (.xlsx, .xls) — таблицы с ценами.\n'
                'TXT / CSV — текстовые выгрузки, в том числе в кодировке Windows-1251.\n\n'
                'Можно выбрать сразу несколько файлов (до $_maxFiles): все успешные '
                'позиции попадут в один общий предпросмотр, где вы сможете проверить '
                'и поправить каждую строку, а затем сохранить всё одним нажатием.',
                style: theme.textTheme.bodyMedium!.copyWith(height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          onPressed: _pickFiles,
          icon: const Icon(LucideIcons.folderOpen, size: 18),
          label: const Text('Выбрать файлы'),
        ),
      ],
    );
  }
}

/// Ошибка обработки одного файла с готовым текстом для карточки ошибок.
class _FileBatchError implements Exception {
  const _FileBatchError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Нормализует строки и отбрасывает пустые, ограничивая лимит строк.
List<List<String>> _cleanRows(Iterable<List<String>> raw, {int maxRows = _FileImportScreenState._maxTableRows}) {
  final rows = <List<String>>[];
  for (final rawRow in raw) {
    if (rows.length >= maxRows) break;
    final cells = rawRow
        .map((c) => c.replaceAll(RegExp(r'\s+'), ' ').trim())
        .toList();
    while (cells.isNotEmpty && cells.last.isEmpty) {
      cells.removeLast();
    }
    if (cells.every((c) => c.isEmpty)) continue;
    rows.add(cells);
  }
  return rows;
}

/// Извлекает из бинарного .xls только читаемые строки (UTF-16LE и CP1251
/// длиной от 3 символов) и числа с плавающей точкой, отбрасывая мусор.
String _extractReadableXlsText(Uint8List bytes) {
  final lines = <String>[];
  final seenLines = <String>{};
  final numbers = <String>[];
  final seenNumbers = <String>{};

  void addRun(String raw) {
    final s = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.length < 3) return;
    for (final m in RegExp(r'\d+(?:[.,]\d+)').allMatches(s)) {
      final n = m.group(0)!;
      if (seenNumbers.add(n)) numbers.add(n);
    }
    final sample = s.length > 200 ? s.substring(0, 200) : s;
    if (!_hasReadableLetters(sample) || _isJunkXlsString(sample)) return;
    var letters = 0;
    for (final unit in sample.codeUnits) {
      if (_isLetterUnit(unit)) letters++;
    }
    if (letters / sample.length < 0.4) return;
    if (seenLines.add(sample) && lines.length < 1500) lines.add(sample);
  }

  void flushUnits(List<int> units) {
    if (units.length < 3) return;
    addRun(String.fromCharCodes(units));
  }

  // UTF-16LE: кириллица (старший байт 0x04) и ASCII (старший байт 0x00).
  for (var parity = 0; parity < 2; parity++) {
    final units = <int>[];
    for (var i = parity; i + 1 < bytes.length; i += 2) {
      final unit = bytes[i] | (bytes[i + 1] << 8);
      if (_isReadableUnit(unit)) {
        units.add(unit);
      } else {
        flushUnits(units);
        units.clear();
      }
    }
    flushUnits(units);
  }

  // CP1251 / ASCII: непрерывные последовательности печатных символов.
  final cpBuffer = <int>[];
  void flushCp() {
    if (cpBuffer.length < 3) return;
    final buffer = StringBuffer();
    for (final b in cpBuffer) {
      if (b < 0x80) {
        buffer.writeCharCode(b);
      } else if (b == 0xA8) {
        buffer.writeCharCode(0x401);
      } else if (b == 0xB8) {
        buffer.writeCharCode(0x451);
      } else {
        buffer.writeCharCode(0x410 + (b - 0xC0));
      }
    }
    addRun(buffer.toString());
  }

  for (final b in bytes) {
    final ok = (b >= 0x20 && b <= 0x7E) ||
        (b >= 0xC0 && b <= 0xFF) ||
        b == 0xA8 ||
        b == 0xB8;
    if (ok) {
      cpBuffer.add(b);
    } else {
      flushCp();
      cpBuffer.clear();
    }
  }
  flushCp();

  final all = <String>[...lines, if (numbers.isNotEmpty) numbers.join(' ')];
  return all.join('\n');
}

bool _isLetterUnit(int unit) =>
    (unit >= 0x0410 && unit <= 0x044F) ||
    unit == 0x0401 ||
    unit == 0x0451 ||
    (unit >= 0x41 && unit <= 0x5A) ||
    (unit >= 0x61 && unit <= 0x7A);

bool _isReadableUnit(int unit) {
  if (_isLetterUnit(unit)) return true;
  if (unit >= 0x30 && unit <= 0x39) return true;
  if (unit >= 0x20 && unit <= 0x7E) return true;
  return unit == 0x2116 || unit == 0x00AB || unit == 0x00BB;
}

bool _hasReadableLetters(String s) {
  var count = 0;
  for (final unit in s.codeUnits) {
    if (_isLetterUnit(unit)) {
      count++;
      if (count >= 2) return true;
    }
  }
  return false;
}

bool _isJunkXlsString(String s) {
  final lower = s.toLowerCase();
  const junk = {
    'ihdr', 'idat', 'iend', 'plte', 'srgb', 'gama', 'chrm', 'phys', 'bkgd',
    'text', 'ztxt', 'itxt', 'time', 'jfif', 'exif', 'adobe', 'dib',
    'root entry', 'workbook', 'summaryinformation',
    'documentsummaryinformation', 'compobj', 'objinfo', 'microsoft excel',
    'standard', 'general', 'excel', 'biff',
  };
  if (junk.contains(lower)) return true;
  if (RegExp(r'^[A-Z]{4}$').hasMatch(s)) return true;
  return false;
}

/// Запуск локального разбора .xls в изоляте: замыкание создаётся в
/// top-level функции, чтобы в изолят уходили только сырые байты, без
/// захвата State, BuildContext, сервисов или Future/Completer.
Future<List<List<String>>> _runXlsRowsInIsolate(Uint8List bytes) =>
    Isolate.run(() => _readXlsRows(bytes));

Future<List<List<String>>> _runXlsxRowsInIsolate(Uint8List bytes) =>
    Isolate.run(() => _readXlsxRows(bytes));

Future<String> _runExtractXlsTextInIsolate(Uint8List bytes) =>
    Isolate.run(() => _extractReadableXlsText(bytes));

/// Чтение старого .xls (OLE2/BIFF) в изолированном потоке.
List<List<String>> _readXlsRows(Uint8List bytes) {
  final sheets = readXlsWorkbook(bytes);
  return _cleanRows(
    sheets.values.expand((rows) => rows),
    maxRows: _FileImportScreenState._maxTableRows,
  );
}

/// Чтение .xlsx/.ods (ZIP) в изолированном потоке.
List<List<String>> _readXlsxRows(Uint8List bytes) {
  Iterable<List<String>> source;
  try {
    final excel = xl.Excel.decodeBytes(bytes);
    source = excel.tables.values
        .expand((table) => table.rows)
        .map((row) => row.map((c) => c?.value?.toString() ?? '').toList());
  } catch (_) {
    final decoder = SpreadsheetDecoder.decodeBytes(bytes);
    source = decoder.tables.values
        .expand((table) => table.rows)
        .map((row) => row.map((c) => c?.toString() ?? '').toList());
  }
  return _cleanRows(source, maxRows: _FileImportScreenState._maxTableRows);
}

/// Строки из HTML/SpreadsheetML-разметки (файлы .xls из 1С и т.п.).
List<List<String>> _rowsFromMarkup(String markup) {
  final rows = <List<String>>[];
  for (final line in markup.split(RegExp(r'\r?\n'))) {
    if (rows.length >= _FileImportScreenState._maxTableRows) break;
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('Лист:')) continue;
    final cells = trimmed.split('|').map((c) => c.trim()).toList();
    while (cells.isNotEmpty && cells.last.isEmpty) {
      cells.removeLast();
    }
    if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
  }
  return rows;
}

/// Строки из TXT/CSV, если текст похож на таблицу с разделителем.
/// Возвращает null для неструктурированного текста.
List<List<String>>? _rowsFromDelimitedText(String text, {bool preferComma = false}) {
  final lines = text
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .take(20)
      .toList();
  if (lines.isEmpty) return null;

  final candidates = preferComma
      ? const [';', ',', '\t', '|']
      : const ['\t', ';', '|'];
  String? delimiter;
  for (final d in candidates) {
    final withDelimiter = lines.where((l) => l.contains(d) && l.split(d).length >= 2).length;
    if (withDelimiter >= 2 && withDelimiter >= lines.length * 0.6) {
      delimiter = d;
      break;
    }
  }
  if (delimiter == null) return null;

  final rows = <List<String>>[];
  for (final line in text.split(RegExp(r'\r?\n'))) {
    if (rows.length >= _FileImportScreenState._maxTableRows) break;
    if (line.trim().isEmpty) continue;
    var cells = line.split(delimiter).map((c) {
      var v = c.trim();
      if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
        v = v.substring(1, v.length - 1).replaceAll('""', '"');
      }
      return v;
    }).toList();
    while (cells.isNotEmpty && cells.last.isEmpty) {
      cells.removeLast();
    }
    if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
  }
  return rows.isEmpty ? null : rows;
}