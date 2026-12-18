import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/product.dart';
import '../models/scan_results.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Позиция предпросмотра с правками пользователя: название, цена, флаг сохранения.
class EditedScanItem {
  EditedScanItem({
    required this.source,
    required this.name,
    required this.price,
    this.included = true,
  });

  final ScannedItem source;
  String name;
  double price;
  bool included;
}

/// Сохранение подтвержденных позиций в базу продуктов:
/// существующим обновляется цена, отсутствующие создаются.
/// Возвращает (обновлено цен, добавлено продуктов).
Future<(int, int)> saveScannedItems(List<EditedScanItem> rows) async {
  final db = DatabaseService.instance;
  var updated = 0;
  var added = 0;
  for (final row in rows) {
    if (!row.included || row.name.trim().isEmpty) continue;
    final name = row.name.trim();
    final existing = db.findProductByName(name);
    if (existing != null) {
      await db.saveProduct(existing.copyWith(price: row.price, priceBase: row.source.priceBase));
      updated++;
    } else {
      // Вес брутто/нетто по умолчанию 1000 г; для штучных — средний вес штуки.
      var weight = 1000.0;
      final totalWeight = row.source.totalWeightGrams;
      if (row.source.unit == ProductUnit.piece &&
          totalWeight != null &&
          totalWeight > 0 &&
          row.source.quantity > 0) {
        weight = totalWeight / row.source.quantity;
      }
      await db.saveProduct(Product(
        id: newId(),
        name: name,
        unit: row.source.unit,
        grossWeight: weight,
        nettoWeight: weight,
        price: row.price,
        priceBase: row.source.priceBase,
      ));
      added++;
    }
  }
  return (updated, added);
}

/// Экран предпросмотра распознанных позиций перед сохранением в базу.
/// Используется сканером чеков и импортом из файла (Этап 5).
class ScanItemsPreview extends StatefulWidget {
  const ScanItemsPreview({
    super.key,
    required this.items,
    required this.saving,
    required this.onSave,
  });

  final List<ScannedItem> items;
  final bool saving;
  final Future<void> Function(List<EditedScanItem> selected) onSave;

  @override
  State<ScanItemsPreview> createState() => _ScanItemsPreviewState();
}

class _ScanItemsPreviewState extends State<ScanItemsPreview> {
  late final List<_Row> _rows;

  @override
  void initState() {
    super.initState();
    _rows = [
      for (final item in widget.items)
        _Row(
          item: item,
          nameCtrl: TextEditingController(text: item.name),
          priceCtrl: TextEditingController(text: AppFormats.number(item.priceInBase)),
        ),
    ];
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  int get _selectedCount => _rows.where((r) => r.included).length;

  void _setAll(bool value) {
    setState(() {
      for (final row in _rows) {
        row.included = value;
      }
    });
  }

  Future<void> _save() async {
    final edited = [
      for (final row in _rows)
        EditedScanItem(
          source: row.item,
          name: row.nameCtrl.text,
          price: parseDecimal(row.priceCtrl.text) ?? 0,
          included: row.included,
        ),
    ];
    await widget.onSave(edited);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Позиций: ${_rows.length} · выбрано: $_selectedCount',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: () => _setAll(true),
                child: const Text('Все', style: TextStyle(fontSize: 13)),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: () => _setAll(false),
                child: const Text('Снять', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
            itemCount: _rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, index) => _buildRow(theme, _rows[index]),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: widget.saving || _selectedCount == 0 ? null : _save,
              icon: const Icon(LucideIcons.save, size: 18),
              label: Text(widget.saving
                  ? 'Сохранение…'
                  : 'Сохранить в базу ($_selectedCount)'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRow(ThemeData theme, _Row row) {
    final small = theme.textTheme.bodySmall!;
    final item = row.item;
    final match = DatabaseService.instance.findProductByName(row.nameCtrl.text);
    final price = parseDecimal(row.priceCtrl.text) ?? 0;
    return Container(
      decoration: cardDecoration(),
      padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 36,
            child: Checkbox(
              value: row.included,
              visualDensity: VisualDensity.compact,
              onChanged: (value) => setState(() => row.included = value ?? false),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: row.nameCtrl,
                  style: theme.textTheme.bodyMedium!.copyWith(fontSize: 13.5),
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    constraints: BoxConstraints(minHeight: 36),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 3),
                Text(
                  '${AppFormats.number(item.quantity)} ${item.unit.label} · '
                  'сумма ${AppFormats.money(price * item.quantity)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.number(small).copyWith(fontSize: 12.5),
                ),
                const SizedBox(height: 1),
                Text(
                  match == null
                      ? 'Новый продукт'
                      : 'Обновим цену: ${match.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small.copyWith(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: match == null ? AppColors.accentWarm : AppColors.accent,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 92,
            child: TextFormField(
              controller: row.priceCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textAlign: TextAlign.right,
              style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                  .copyWith(fontSize: 13.5),
              decoration: InputDecoration(
                isDense: true,
                labelText: 'BYN',
                helperText: item.priceBase.label,
                helperStyle: small.copyWith(fontSize: 12),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                constraints: const BoxConstraints(minHeight: 36),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row {
  _Row({required this.item, required this.nameCtrl, required this.priceCtrl});

  final ScannedItem item;
  final TextEditingController nameCtrl;
  final TextEditingController priceCtrl;
  bool included = true;

  void dispose() {
    nameCtrl.dispose();
    priceCtrl.dispose();
  }
}