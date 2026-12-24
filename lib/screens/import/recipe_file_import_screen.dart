import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/file_batch.dart';
import '../../services/batch_scan_retry.dart';
import '../../services/gemini_service.dart';
import '../../services/recipe_batch_importer.dart';
import '../../services/recipe_persist_service.dart';
import '../../utils/file_batch_runner.dart';
import '../../theme/app_theme.dart';
import '../../widgets/banquet_pattern_background.dart';
import '../../widgets/file_batch_failures_card.dart';
import '../../widgets/scan_loading.dart';

/// Пакетный импорт рецептов из файлов: каждый файл распознаётся и
/// сохраняется как отдельный рецепт без ручного предпросмотра.
class RecipeFileImportScreen extends StatefulWidget {
  const RecipeFileImportScreen({super.key});

  @override
  State<RecipeFileImportScreen> createState() => _RecipeFileImportScreenState();
}

enum _FileOutcome { added, duplicate, cancelled }

class _RecipeFileImportScreenState extends State<RecipeFileImportScreen> {
  static const _maxFiles = 20;
  static const _maxFileBytes = 15 * 1024 * 1024;
  static const _allowedExtensions = ['jpg', 'jpeg', 'png', 'webp', 'pdf', 'txt'];

  bool _loading = false;
  bool _picking = false;
  bool _cancelRequested = false;
  String _loadingText = 'Обработка рецептов…';
  bool _hasSummary = false;
  int _total = 0;
  int _added = 0;
  int _skipped = 0;
  int _errors = 0;
  bool _lastRunCancelled = false;
  int _lastRunProcessed = 0;
  int _lastRunTotal = 0;
  List<FileBatchFailure> _failures = const [];
  List<PlatformFile> _failedFiles = const [];

  @override
  void dispose() {
    _cancelRequested = true;
    super.dispose();
  }

  static String _extensionOf(String name) =>
      name.contains('.') ? name.split('.').last.toLowerCase() : '';

  static String _formatMegabytes(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ';

  static String _errorReason(Object error) {
    var reason = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    reason = reason.replaceFirst(RegExp(r'^(Exception|Error):\s*'), '');
    if (reason.length > 160) reason = '${reason.substring(0, 157)}…';
    return reason.isEmpty ? 'неизвестная ошибка' : reason;
  }

  String _formatBatchError(Object error) {
    if (error is _FileBatchError) return error.message;
    if (error is GeminiException) return error.message;
    if (error is RecipeImportException) return error.message;
    return 'Не удалось обработать файл (${_errorReason(error)}).';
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

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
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
      _showMessage('Не удалось открыть файлы (${_errorReason(e)}).');
      return;
    } finally {
      _picking = false;
    }
    if (picked.isEmpty || !mounted) return;
    final totalPicked = picked.length;
    if (totalPicked > _maxFiles) {
      picked = picked.take(_maxFiles).toList();
      _showMessage(
        'Выбрано файлов: $totalPicked. За раз обрабатывается не более $_maxFiles — '
        'взяты первые $_maxFiles.',
      );
    }
    await _runFiles(picked, retrying: false);
  }

  Future<void> _retryFailed() async {
    if (_loading || _picking || _failedFiles.isEmpty) return;
    await _runFiles(List<PlatformFile>.of(_failedFiles), retrying: true);
  }

  Future<void> _runFiles(
    List<PlatformFile> files, {
    required bool retrying,
  }) async {
    if (files.isEmpty || !mounted) return;
    setState(() {
      _loading = true;
      _cancelRequested = false;
      _loadingText = 'Обработка рецептов 1 из ${files.length}…';
      if (!retrying) {
        _total = files.length;
        _added = 0;
        _skipped = 0;
        _errors = 0;
        _hasSummary = false;
        _lastRunCancelled = false;
        _lastRunProcessed = 0;
        _lastRunTotal = files.length;
        _failures = const [];
        _failedFiles = const [];
      }
    });

    final failedFiles = <PlatformFile>[];
    final result = await runFileBatch<PlatformFile, _FileOutcome>(
      items: files,
      nameOf: (file) => file.name,
      process: (file) async {
        try {
          return await _processFile(file);
        } catch (_) {
          // Если пользователь отменил пакет, сбой текущего файла не ошибка.
          if (_cancelRequested) return _FileOutcome.cancelled;
          failedFiles.add(file);
          rethrow;
        }
      },
      formatError: _formatBatchError,
      onProgress: (processed, total) {
        if (!mounted) return;
        final next = processed < total ? processed + 1 : total;
        setState(() => _loadingText = 'Обработка рецептов $next из $total…');
      },
      isCancelled: () => _cancelRequested,
    );
    if (!mounted) return;

    var newFailures = result.failures;
    var newFailedFiles = failedFiles;
    if (retrying && result.cancelled && result.processed < files.length) {
      // При отмене повтора необработанные упавшие файлы остаются в списке.
      newFailures = [...result.failures, ..._failures.skip(result.processed)];
      newFailedFiles = [
        ...failedFiles,
        ..._failedFiles.skip(result.processed),
      ];
    }
    final addedDelta =
        result.results.where((o) => o == _FileOutcome.added).length;
    final skippedDelta =
        result.results.where((o) => o == _FileOutcome.duplicate).length;

    setState(() {
      _added += addedDelta;
      _skipped += skippedDelta;
      _errors = newFailures.length;
      _failures = newFailures;
      _failedFiles = newFailedFiles;
      _hasSummary = true;
      _lastRunCancelled = result.cancelled;
      _lastRunProcessed = result.processed;
      _lastRunTotal = result.total;
      _loading = false;
    });
  }

  /// Проверяет формат и размер до чтения байтов, затем распознаёт файл,
  /// повторяя только временные сбои, и сохраняет его как отдельный рецепт.
  Future<_FileOutcome> _processFile(PlatformFile file) async {
    final name = file.name;
    final ext = _extensionOf(name);
    if (!_allowedExtensions.contains(ext)) {
      throw _FileBatchError(
        'Файл «$name»: неподдерживаемый формат. '
        'Допустимы JPG, JPEG, PNG, WEBP, PDF и TXT.',
      );
    }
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

    final scanned = await scanFileWithRetry(
      () => GeminiService.instance.scanRecipeFile(name: name, bytes: bytes),
      isCancelled: () => _cancelRequested || !mounted,
    );
    if (_cancelRequested || !mounted) return _FileOutcome.cancelled;
    try {
      await const RecipeBatchImporter().importRecipe(scanned);
      return _FileOutcome.added;
    } on RecipeDuplicateException {
      // Дубль по содержимому пропускаем со счётчиком, это не ошибка.
      return _FileOutcome.duplicate;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Импорт рецептов из файлов')),
        body: _loading
            ? ScanLoading(text: _loadingText, onCancel: _cancelLoading)
            : _buildBody(theme),
      ),
    );
  }

  Widget _buildBody(ThemeData _) {
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      children: [
        if (_failures.isNotEmpty)
          FileBatchFailuresCard(
            failures: _failures,
            onRetry: _failedFiles.isEmpty ? null : _retryFailed,
            onDismiss: _dismissFailures,
          ),
        if (_hasSummary)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: _ImportSummaryCard(
              added: _added,
              total: _total,
              skipped: _skipped,
              errors: _errors,
              cancelled: _lastRunCancelled,
              processed: _lastRunProcessed,
              runTotal: _lastRunTotal,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: const _ImportInfoCard(
            maxFiles: _maxFiles,
            maxFileBytes: _maxFileBytes,
            formatMegabytes: _formatMegabytes,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: ElevatedButton.icon(
            onPressed: _loading || _picking ? null : _pickFiles,
            icon: const Icon(LucideIcons.folderOpen, size: 18),
            label: Text(
              _hasSummary ? 'Выбрать новую партию' : 'Выбрать файлы',
            ),
          ),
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

/// Карточка итога импорта: добавлено, дубли, ошибки и отмена.
class _ImportSummaryCard extends StatelessWidget {
  const _ImportSummaryCard({
    required this.added,
    required this.total,
    required this.skipped,
    required this.errors,
    required this.cancelled,
    required this.processed,
    required this.runTotal,
  });

  final int added;
  final int total;
  final int skipped;
  final int errors;
  final bool cancelled;
  final int processed;
  final int runTotal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Итог импорта', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            'Добавлено рецептов: $added из $total',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'дублей пропущено: $skipped',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text('ошибок: $errors', style: theme.textTheme.bodyMedium),
          if (cancelled) ...[
            const SizedBox(height: 8),
            Text(
              'Импорт отменён: обработано $processed из $runTotal.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Карточка с описанием поддерживаемых форматов и правил пакетного импорта.
class _ImportInfoCard extends StatelessWidget {
  const _ImportInfoCard({
    required this.maxFiles,
    required this.maxFileBytes,
    required this.formatMegabytes,
  });

  final int maxFiles;
  final int maxFileBytes;
  final String Function(int bytes) formatMegabytes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Поддерживаемые форматы', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            'JPG, JPEG, PNG, WEBP, PDF и TXT — до $maxFiles файлов за раз, '
            'каждый до ${formatMegabytes(maxFileBytes)}.\n\n'
            'Каждый файл сохраняется автоматически как отдельный рецепт. '
            'Дубли по содержимому пропускаются, ошибки не прерывают пакет. '
            'Отсутствующие продукты создаются со статусом '
            '«Не указана цена».',
            style: theme.textTheme.bodyMedium!.copyWith(height: 1.4),
          ),
        ],
      ),
    );
  }
}
