import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/scan_results.dart';
import '../../services/gemini_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/image_pick.dart';
import '../../widgets/banquet_pattern_background.dart';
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
  List<ScannedItem>? _items;

  Future<void> _pickAndScan(ImageSource source) async {
    final image = await pickScanImage(context, source);
    if (image == null || !mounted) return;
    await _recognize(image);
  }

  Future<void> _recognize(File image) async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final items = await GeminiService.instance.scanReceipt(image);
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
            ? const ScanLoading(text: 'Распознавание чека…')
            : _items != null
                ? ScanItemsPreview(items: _items!, saving: _saving, onSave: _save)
                : _buildSourcePicker(theme),
      ),
    );
  }

  Widget _buildSourcePicker(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        Container(
          decoration: cardDecoration(),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Как это работает', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                '1. Сфотографируйте чек или накладную (либо выберите фото из галереи).\n'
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