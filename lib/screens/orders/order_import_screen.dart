import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard;
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/order_import_draft.dart';
import '../../services/gemini_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/image_pick.dart';
import '../../utils/order_table_reader.dart';
import '../../widgets/banquet_pattern_background.dart';
import '../../widgets/scan_loading.dart';
import 'order_import_review_screen.dart';

/// Импорт заказа из текста, фото, PDF или таблицы Excel/CSV.
/// При успехе открывает проверку черновика и возвращает id заказа.
class OrderImportScreen extends StatefulWidget {
  const OrderImportScreen({super.key});

  @override
  State<OrderImportScreen> createState() => _OrderImportScreenState();
}

class _OrderImportScreenState extends State<OrderImportScreen> {
  // Совпадает с лимитом inline-отправки файлов в Gemini.
  static const int _maxFileBytes = 15 * 1024 * 1024;
  static const int _maxTableLines = 500;
  static const int _maxTableChars = 60000;

  final TextEditingController _textCtrl = TextEditingController();
  bool _busy = false;
  bool _filePickInProgress = false;
  String _busyText = 'Распознаём заказ…';

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(
    String loadingText,
    Future<OrderImportDraft> Function() parse,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyText = loadingText;
    });
    OrderImportDraft? draft;
    try {
      draft = await parse();
    } on GeminiException catch (e) {
      if (mounted) _showError(e.message);
    } on FormatException catch (e) {
      if (mounted) {
        _showError(e.message.isEmpty ? 'Файл не удалось прочитать' : e.message);
      }
    } on UnsupportedError catch (_) {
      if (mounted) _showError('Формат файла не поддерживается');
    } catch (_) {
      if (mounted) _showError('Не удалось распознать заказ. Попробуйте ещё раз.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (draft == null || !mounted) return;
    final orderId = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => OrderImportReviewScreen(draft: draft!),
      ),
    );
    if (!mounted) return;
    if (orderId != null && orderId.isNotEmpty) {
      Navigator.of(context).pop(orderId);
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      _showError('Буфер обмена пуст');
      return;
    }
    _textCtrl.text = text;
  }

  Future<void> _recognizeText() async {
    if (_busy) return;
    final text = _textCtrl.text.trim();
    if (text.isEmpty) {
      _showError('Введите текст заказа');
      return;
    }
    await _run(
      'Распознаём заказ из текста…',
      () => GeminiService.instance.parseOrderText(text),
    );
  }

  Future<void> _pickPhoto() async {
    if (_busy) return;
    final source = await showScanSourceSheet(context, title: 'Фото заказа');
    if (source == null || !mounted) return;
    final image = await pickScanImage(context, source);
    if (image == null || !mounted) return;
    await _run(
      'Распознаём заказ с фото…',
      () => GeminiService.instance.parseOrderImage(image),
    );
  }

  Future<void> _pickExcel() async {
    if (_busy || _filePickInProgress) return;
    _filePickInProgress = true;
    try {
      final PlatformFile? picked;
      try {
        picked = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['xlsx', 'xls', 'csv', 'pdf'],
        );
      } catch (_) {
        if (mounted) _showError('Не удалось открыть файл');
        return;
      }
      if (picked == null || !mounted) return;
      final name = picked.name;
      // Ограничиваем размер до readAsBytes(), чтобы не переполнить память.
      int? size = picked.lengthSync();
      if (size == null) {
        try {
          size = await picked.length();
        } catch (_) {
          size = null;
        }
      }
      if (!mounted) return;
      final maxMegabytes = _maxFileBytes ~/ (1024 * 1024);
      if (size != null && size > _maxFileBytes) {
        _showError('Файл «$name» больше $maxMegabytes МБ');
        return;
      }
      final Uint8List bytes;
      try {
        bytes = await picked.readAsBytes();
      } catch (_) {
        if (mounted) _showError('Не удалось прочитать файл «$name»');
        return;
      }
      if (!mounted) return;
      if (bytes.length > _maxFileBytes) {
        _showError('Файл «$name» больше $maxMegabytes МБ');
        return;
      }
      if (bytes.isEmpty) {
        _showError('Файл «$name» пуст');
        return;
      }
      final dot = name.lastIndexOf('.');
      final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
      final isPdf = ext == 'pdf' ||
          (bytes.length >= 4 &&
              bytes[0] == 0x25 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x44 &&
              bytes[3] == 0x46); // сигнатура %PDF
      if (isPdf) {
        await _run(
          'Распознаём PDF…',
          () => GeminiService.instance.parseOrderPdf(bytes),
        );
      } else if (ext == 'xls') {
        await _run(
          'Распознаём таблицу .xls…',
          () => GeminiService.instance.parseOrderXls(bytes),
        );
      } else if (ext == 'xlsx' || ext == 'csv') {
        await _run('Читаем таблицу…', () async {
          final table = await readOrderTable(bytes, name);
          return GeminiService.instance
              .parseOrderText(_limitTableText(table.text));
        });
      } else {
        _showError('Поддерживаются файлы .xlsx, .xls, .csv и .pdf');
      }
    } finally {
      _filePickInProgress = false;
    }
  }

  /// Нормализует переводы строк и ограничивает таблицу по строкам и символам,
  /// чтобы не отправлять в ИИ чрезмерно большой текст.
  String _limitTableText(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    var limited = lines.length > _maxTableLines
        ? lines.take(_maxTableLines).join('\n')
        : normalized;
    if (limited.length > _maxTableChars) {
      var end = _maxTableChars;
      // Не разрезаем суррогатную пару UTF-16 на границе лимита.
      final lastUnit = limited.codeUnitAt(end - 1);
      if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF) end--;
      limited = limited.substring(0, end);
    }
    return limited.trimRight();
  }

  Widget _card({required String title, required String description, required Widget child}) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(description, style: theme.textTheme.bodySmall),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Импорт заказа')),
        body: _busy
          ? ScanLoading(text: _busyText)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Пришлите заказ текстом, фото или файлом — ИИ разберёт блюда '
                  'и параметры, а вы проверите результат перед сохранением.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                _card(
                  title: 'Текст',
                  description: 'Сообщение клиента, список блюд или таблица из мессенджера.',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _textCtrl,
                        minLines: 4,
                        maxLines: 8,
                        keyboardType: TextInputType.multiline,
                        decoration: const InputDecoration(
                          hintText: 'Например: 2 салата Цезарь, 1 борщ, 10 гостей…',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _pasteFromClipboard,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, kMinTouchTarget),
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              icon: const Icon(LucideIcons.clipboardList, size: 16),
                              label: const Text(
                                'Вставить',
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: _busy ? null : _recognizeText,
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(0, kMinTouchTarget),
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              icon: const Icon(LucideIcons.fileText, size: 16),
                              label: const Text(
                                'Распознать',
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _card(
                  title: 'Фото',
                  description: 'Рукописный заказ, скриншот переписки или фото бланка.',
                  child: ElevatedButton.icon(
                    onPressed: _busy ? null : _pickPhoto,
                    icon: const Icon(LucideIcons.image, size: 18),
                    label: const Text('Выбрать фото'),
                  ),
                ),
                _card(
                  title: 'Excel / CSV / PDF',
                  description: 'Таблица (.xlsx, .xls, .csv) или PDF-документ '
                      'со списком блюд и количеством.',
                  child: ElevatedButton.icon(
                    onPressed: _busy ? null : _pickExcel,
                    icon: const Icon(LucideIcons.fileSpreadsheet, size: 18),
                    label: const Text('Выбрать файл'),
                  ),
                ),
              ],
            ),
      ),
    );
  }
}
