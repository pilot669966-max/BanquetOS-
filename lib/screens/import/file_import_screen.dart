import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';

import '../../models/scan_results.dart';
import '../../services/gemini_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/text_encoding.dart';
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

  bool _loading = false;
  bool _saving = false;
  String _loadingText = 'Разбор файла…';
  List<ScannedItem>? _items;
  String? _fileName;

  Future<void> _pickFile() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'xlsx', 'xls', 'txt', 'csv'],
    );
    if (file == null || !mounted) return;
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      _showError('Не удалось прочитать файл «${file.name}».');
      return;
    }
    if (!mounted) return;
    if (bytes.isEmpty) {
      _showError('Файл «${file.name}» пуст.');
      return;
    }
    setState(() {
      _fileName = file.name;
      _loading = true;
      _loadingText = 'Разбор файла…';
    });
    try {
      final items = await _parseFile(file.name, bytes);
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } on GeminiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showError(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showError('Не удалось разобрать «${file.name}». '
          'Проверьте формат файла (PDF, XLSX, XLS, TXT, CSV).');
    }
  }

  Future<List<ScannedItem>> _parseFile(String name, Uint8List bytes) async {
    final ext = (name.split('.').last).toLowerCase();
    final gemini = GeminiService.instance;
    switch (ext) {
      case 'pdf':
        setState(() => _loadingText = 'Распознавание PDF…');
        return gemini.parsePricePdf(bytes);
      case 'xlsx':
        return gemini.parsePriceText(_truncate(_xlsxToText(bytes)));
      case 'xls':
        return gemini.parsePriceText(_truncate(_xlsToText(bytes)));
      default:
        return gemini.parsePriceText(_truncate(decodeTextBytes(bytes)));
    }
  }

  /// Листы Excel -> текст таблицы для ИИ.
  String _xlsxToText(Uint8List bytes) {
    final excel = xl.Excel.decodeBytes(bytes);
    final buffer = StringBuffer();
    for (final entry in excel.tables.entries) {
      buffer.writeln('Лист: ${entry.key}');
      for (final row in entry.value.rows) {
        final cells = row.map((c) => c?.value?.toString() ?? '').join(' | ');
        if (cells.replaceAll('|', '').trim().isNotEmpty) buffer.writeln(cells);
      }
    }
    return buffer.toString();
  }

  /// Старый формат .xls -> текст таблицы для ИИ.
  String _xlsToText(Uint8List bytes) {
    final decoder = SpreadsheetDecoder.decodeBytes(bytes);
    final buffer = StringBuffer();
    for (final entry in decoder.tables.entries) {
      buffer.writeln('Лист: ${entry.key}');
      for (final row in entry.value.rows) {
        final cells = row.map((c) => c?.toString() ?? '').join(' | ');
        if (cells.replaceAll('|', '').trim().isNotEmpty) buffer.writeln(cells);
      }
    }
    return buffer.toString();
  }

  String _truncate(String text) {
    if (text.trim().isEmpty) {
      throw GeminiException('Файл пуст: не найдено текста с позициями.');
    }
    return text.length <= _maxTextLength ? text : text.substring(0, _maxTextLength);
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save(List<EditedScanItem> rows) async {
    setState(() => _saving = true);
    try {
      final (updated, added) = await saveScannedItems(rows);
      if (!mounted) return;
      Navigator.of(context).pop('Обновлено цен: $updated · добавлено продуктов: $added');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showError('Не удалось сохранить позиции');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Импорт из файла')),
      body: _loading
          ? ScanLoading(text: _loadingText)
          : _items != null
              ? Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                      child: Row(
                        children: [
                          const Icon(LucideIcons.fileText, size: 14, color: AppColors.textSecondary),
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
                    Expanded(
                      child: ScanItemsPreview(items: _items!, saving: _saving, onSave: _save),
                    ),
                  ],
                )
              : _buildPicker(theme),
    );
  }

  Widget _buildPicker(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        Container(
          decoration: cardDecoration(),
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
                'Позиции и цены в BYN распознает ИИ; перед сохранением '
                'вы сможете проверить и поправить каждую строку.',
                style: theme.textTheme.bodyMedium!.copyWith(height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          onPressed: _pickFile,
          icon: const Icon(LucideIcons.folderOpen, size: 18),
          label: const Text('Выбрать файл'),
        ),
      ],
    );
  }
}