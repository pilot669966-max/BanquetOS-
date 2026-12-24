import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/scan_batch.dart';
import '../../models/scan_results.dart';
import '../../services/batch_scan_retry.dart';
import '../../services/gemini_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/image_pick.dart';
import '../../widgets/banquet_pattern_background.dart';
import '../../widgets/scan_batch_failures_card.dart';
import '../../widgets/scan_items_preview.dart';
import '../../widgets/scan_loading.dart';

/// Сканер чеков и накладных (Этап 5): фото -> Gemini -> предпросмотр -> база.
class ReceiptScanScreen extends StatefulWidget {
  const ReceiptScanScreen({super.key});

  @override
  State<ReceiptScanScreen> createState() => _ReceiptScanScreenState();
}

class _ReceiptScanScreenState extends State<ReceiptScanScreen> {
  bool _loading = false;
  bool _saving = false;
  bool _picking = false;
  bool _cancelRequested = false;
  int _current = 0;
  int _total = 0;
  List<ScannedItem>? _items;
  List<ScanBatchFailure> _failures = [];

  @override
  void dispose() {
    _cancelRequested = true;
    super.dispose();
  }

  Future<void> _pickAndScan(ImageSource source) async {
    if (_picking || _loading) return;
    _picking = true;
    try {
      if (source == ImageSource.camera) {
        final image = await pickScanImage(context, source);
        if (image == null || !mounted) return;
        await _recognize(image);
        return;
      }
      final images = await pickScanImages(context, limit: 10);
      if (images.isEmpty || !mounted) return;
      if (images.length == 1) {
        await _recognize(images.first.file);
      } else {
        await _runBatch(
          [for (final image in images) _BatchEntry(image)],
          appendItems: false,
        );
      }
    } finally {
      _picking = false;
    }
  }

  Future<void> _retryFailed() async {
    if (_loading || _failures.isEmpty) return;
    final entries = [
      for (final failure in _failures)
        _BatchEntry(failure.image, previousReason: failure.reason),
    ];
    await _runBatch(entries, appendItems: true);
  }

  void _dismissFailures() {
    if (_failures.isEmpty) return;
    setState(() => _failures = []);
  }

  Future<void> _runBatch(
    List<_BatchEntry> entries, {
    required bool appendItems,
  }) async {
    if (!mounted || entries.isEmpty) return;
    setState(() {
      _loading = true;
      _cancelRequested = false;
      _current = 0;
      _total = entries.length;
      _failures = [];
      if (!appendItems) _items = null;
    });
    final collected = appendItems ? [...?_items] : <ScannedItem>[];
    final failed = <ScanBatchFailure>[];
    var succeeded = 0;
    var cancelled = false;

    void retainUnprocessed(int start) {
      for (var j = start; j < entries.length; j++) {
        final previous = entries[j].previousReason;
        if (previous != null) {
          failed.add(ScanBatchFailure(
            image: entries[j].image,
            reason: previous,
          ));
        }
      }
    }

    try {
      for (var i = 0; i < entries.length; i++) {
        if (!mounted) return;
        if (_cancelRequested) {
          cancelled = true;
          retainUnprocessed(i);
          break;
        }
        setState(() => _current = i + 1);
        final entry = entries[i];
        try {
          final items = await scanFileWithRetry(
            () => GeminiService.instance.scanReceipt(entry.image.file),
            isCancelled: () => _cancelRequested || !mounted,
          );
          if (!mounted) return;
          collected.addAll(items);
          succeeded++;
        } on GeminiException catch (e) {
          if (!mounted) return;
          if (_cancelRequested) {
            cancelled = true;
            retainUnprocessed(i);
            break;
          }
          failed.add(ScanBatchFailure(image: entry.image, reason: e.message));
        } catch (_) {
          if (!mounted) return;
          if (_cancelRequested) {
            cancelled = true;
            retainUnprocessed(i);
            break;
          }
          failed.add(ScanBatchFailure(
            image: entry.image,
            reason: 'Не удалось распознать документ. Попробуйте другое фото.',
          ));
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _current = 0;
          _total = 0;
          if (collected.isNotEmpty) _items = collected;
          _failures = failed;
        });
      }
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (cancelled) {
      messenger.showSnackBar(SnackBar(
        content: Text(collected.isEmpty
            ? 'Распознавание отменено'
            : 'Распознавание отменено — показаны уже распознанные позиции'),
      ));
    } else if (failed.isNotEmpty) {
      messenger.showSnackBar(SnackBar(
        content: Text('Не распознано файлов: ${failed.length} из ${entries.length}'),
      ));
    } else if (succeeded > 0) {
      messenger.showSnackBar(SnackBar(
        content: Text('Распознано файлов: $succeeded из ${entries.length}'),
      ));
    }
  }

  Future<void> _recognize(File image) async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _failures = [];
    });
    try {
      final items = await scanFileWithRetry(
        () => GeminiService.instance.scanReceipt(image),
        isCancelled: () => _cancelRequested || !mounted,
      );
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } on GeminiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Не удалось распознать документ. Попробуйте другое фото.'),
        ),
      );
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _save(List<EditedScanItem> rows) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final (updated, added) = await saveScannedItems(rows);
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить позиции')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Сканер чеков')),
        body: _loading
            ? ScanLoading(
                text: _total > 0
                    ? 'Распознавание $_current из $_total…'
                    : 'Распознавание чека…',
                onCancel: _total > 0
                    ? () => setState(() => _cancelRequested = true)
                    : null,
              )
            : Column(
                children: [
                  if (_failures.isNotEmpty)
                    ScanBatchFailuresCard(
                      failures: _failures,
                      onRetry: _retryFailed,
                      onDismiss: _dismissFailures,
                      note: _items != null
                          ? 'Распознанные позиции оставлены в предпросмотре — повторятся только упавшие файлы.'
                          : 'Повторятся только упавшие файлы.',
                    ),
                  Expanded(
                    child: _items != null
                        ? ScanItemsPreview(
                            items: _items!,
                            saving: _saving,
                            onSave: _save,
                          )
                        : _buildSourcePicker(theme),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildSourcePicker(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        Container(
          decoration: cardDecoration(context: context),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Как это работает', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                '1. Сфотографируйте чек или накладную (либо выберите до 10 фото из галереи).\n'
                '2. ИИ распознает товары, количество и цены в BYN.\n'
                '3. Проверьте позиции: существующим продуктам обновится цена, '
                'новые будут добавлены в базу.',
                style: theme.textTheme.bodyMedium!.copyWith(height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          onPressed: () => _pickAndScan(ImageSource.camera),
          icon: const Icon(LucideIcons.camera, size: 18),
          label: const Text('Сфотографировать чек'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _pickAndScan(ImageSource.gallery),
          icon: const Icon(LucideIcons.image, size: 17),
          label: const Text('Выбрать из галереи'),
        ),
      ],
    );
  }
}

class _BatchEntry {
  const _BatchEntry(this.image, {this.previousReason});

  final ScanImage image;
  final String? previousReason;
}