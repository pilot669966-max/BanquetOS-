import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/app_settings.dart';
import '../models/product.dart';
import '../models/scan_results.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/product_dedupe.dart';
import '../utils/product_purchase_flags.dart';

/// Позиция предпросмотра с правками пользователя: название, цена, флаг сохранения.
class EditedScanItem {
  EditedScanItem({
    required this.source,
    required this.name,
    required this.price,
    this.included = true,
    PriceBase? priceBase,
    this.unitWeightGrams,
    String? category,
    this.categoryEdited = false,
  })  : priceBase = priceBase ?? source.priceBase,
        category = category ?? source.category;

  final ScannedItem source;
  String name;
  double price;
  bool included;

  /// Категория товара (распознанная ИИ или выбранная пользователем).
  final String category;

  /// Пользователь явно поменял категорию в предпросмотре.
  final bool categoryEdited;

  /// Выбранная пользователем база цены (за 1 кг или за 1 шт/уп.).
  final PriceBase priceBase;

  /// Вес одной штуки/упаковки в граммах (из названия или введён вручную).
  final double? unitWeightGrams;
}

/// Приводит категорию к актуальному списку настроек:
/// неизвестная категория заменяется на «Прочее» (или первую из списка).
String resolveProductCategory(String raw, List<String> productCategories) {
  final value = raw.trim();
  if (value.isNotEmpty && productCategories.contains(value)) return value;
  if (productCategories.contains(Product.defaultCategory)) {
    return Product.defaultCategory;
  }
  return productCategories.isNotEmpty
      ? productCategories.first
      : Product.defaultCategory;
}

/// Сохранение подтвержденных позиций в базу продуктов:
/// существующим обновляется цена, отсутствующие создаются.
/// Запись в Hive выполняется пакетно одним `putAll`.
/// Возвращает (обновлено цен, добавлено продуктов).
Future<(int, int)> saveScannedItems(
  List<EditedScanItem> rows, {
  String source = 'scan',
  String? supplier,
}) async {
  final db = DatabaseService.instance;
  final productCategories = db.getSettings().productCategories;

  final known = db.getProducts();
  final usedIds = <String>{for (final product in known) product.id};

  String nextId() {
    var candidate = newId();
    var suffix = 1;
    while (!usedIds.add(candidate)) {
      candidate = '${newId()}_${suffix++}';
    }
    return candidate;
  }

  var updated = 0;
  var added = 0;
  final toSave = <Product>[];
  for (final row in rows) {
    if (!row.included || row.name.trim().isEmpty) continue;
    final name = row.name.trim();
    final existing = findProductByIdentity(name, known)?.product;
    final hasValidPrice = row.price.isFinite && row.price > 0;
    final safePrice = hasValidPrice ? row.price : 0.0;
    final category = resolveProductCategory(row.category, productCategories);
    if (existing != null) {
      // Нулевая/некорректная входящая цена не должна затирать цену товара.
      var changed = applyIncomingProductPrice(
        existing,
        price: safePrice,
        priceBase: row.priceBase,
      );
      // Категорию существующего продукта меняем только по явному выбору
      // пользователя или если он был неразобранным («Прочее»).
      if (row.categoryEdited ||
          (existing.category == Product.defaultCategory &&
              category != Product.defaultCategory)) {
        changed = changed.copyWith(category: category);
      }
      // Не затираем ручные брутто/нетто: базовые веса ставим только
      // если у продукта нет собственного процента отхода.
      final hasManualWaste = existing.grossWeight.isFinite &&
          existing.nettoWeight.isFinite &&
          existing.nettoWeight > 0 &&
          existing.grossWeight > existing.nettoWeight;
      if (row.priceBase == PriceBase.perKg) {
        changed = changed.copyWith(
          unit: ProductUnit.kilogram,
          grossWeight: hasManualWaste ? existing.grossWeight : 1000,
          nettoWeight: hasManualWaste ? existing.nettoWeight : 1000,
        );
      } else {
        final weight = row.unitWeightGrams;
        if (!hasManualWaste &&
            weight != null &&
            weight.isFinite &&
            weight > 0) {
          changed = changed.copyWith(
            unit: ProductUnit.piece,
            grossWeight: weight,
            nettoWeight: weight,
          );
        }
      }
      final index = known.indexWhere((p) => p.id == existing.id);
      if (index >= 0) {
        known[index] = changed;
      } else {
        known.add(changed);
      }
      toSave.add(changed);
      updated++;
    } else {
      // Вес брутто/нетто по умолчанию 1000 г; для штучных — вес 1 шт.
      var weight = 1000.0;
      if (row.priceBase == PriceBase.perUnit) {
        final explicit = row.unitWeightGrams;
        if (explicit != null && explicit.isFinite && explicit > 0) {
          weight = explicit;
        } else {
          final totalWeight = row.source.totalWeightGrams;
          if (row.source.unit == ProductUnit.piece &&
              totalWeight != null &&
              totalWeight.isFinite &&
              totalWeight > 0 &&
              row.source.quantity.isFinite &&
              row.source.quantity > 0) {
            weight = totalWeight / row.source.quantity;
          }
        }
      }
      if (!weight.isFinite || weight <= 0) weight = 1000.0;
      final product = Product(
        id: nextId(),
        name: name,
        category: category,
        unit: row.priceBase == PriceBase.perKg ? ProductUnit.kilogram : ProductUnit.piece,
        grossWeight: weight,
        nettoWeight: weight,
        price: safePrice,
        priceBase: row.priceBase,
        isExcludedFromPurchase: isWaterProductName(name),
      );
      known.add(product);
      toSave.add(product);
      added++;
    }
  }
  await db.saveProducts(toSave, source: source, supplier: supplier);
  return (updated, added);
}

/// Названия продуктов, которые уже встречаются в базе несколькими записями
/// с одинаковым нормализованным именем (опционально — только среди [onlyNames]).
List<String> duplicateProductNamesInDatabase({Iterable<String>? onlyNames}) {
  final filter = onlyNames == null
      ? null
      : {for (final name in onlyNames) DatabaseService.normalizeName(name)};
  final counts = <String, int>{};
  final labels = <String, String>{};
  for (final product in DatabaseService.instance.getProducts()) {
    final key = DatabaseService.normalizeName(product.name);
    if (key.isEmpty) continue;
    if (filter != null && !filter.contains(key)) continue;
    counts[key] = (counts[key] ?? 0) + 1;
    labels.putIfAbsent(key, () => product.name.trim());
  }
  final duplicates = [
    for (final entry in counts.entries)
      if (entry.value > 1) labels[entry.key]!,
  ];
  duplicates.sort();
  return duplicates;
}

/// После обновления закупочных цен предлагает пересчитать продажные цены
/// рецептов, если включён режим «prompt_on_scan». Возвращает число
/// пересчитанных рецептов.
Future<int> offerFoodCostRecalcAfterPriceUpdate(BuildContext context) async {
  final db = DatabaseService.instance;
  final settings = db.getSettings();
  if (!settings.foodCostAlertEnabled ||
      settings.foodCostAlertMode != kFoodCostAlertModePromptOnScan) {
    return 0;
  }
  final count = db.countRecipesNeedingReview();
  if (count == 0) return 0;
  final noun = count % 10 == 1 && count % 100 != 11
      ? 'рецепт'
      : (count % 10 >= 2 &&
              count % 10 <= 4 &&
              (count % 100 < 10 || count % 100 >= 20))
          ? 'рецепта'
          : 'рецептов';
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Пересчитать цены блюд?'),
      content: Text(
        'Из-за роста закупочных цен требуют пересмотра $count $noun. '
        'Обновить продажные цены по действующей наценке?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Позже'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Пересчитать'),
        ),
      ],
    ),
  );
  if (confirmed != true) return 0;
  return db.recalcRecipesForPriceReview();
}

/// Короткая подпись единицы для штучных товаров: «за 1 уп.» / «за 1 шт».
String _pieceUnitLabel(String name) {
  final lower = name.toLowerCase();
  if (RegExp(r'(^|[^а-яё])(уп\.?|упак|пачк|пакет|коробк)').hasMatch(lower)) {
    return 'за 1 уп.';
  }
  return 'за 1 шт';
}

String _formatPrice(double value) => AppFormats.number(value, decimals: 2);

double _quantityInKg(double quantity, ProductUnit unit) {
  switch (unit) {
    case ProductUnit.gram:
    case ProductUnit.milliliter:
      return quantity / 1000;
    case ProductUnit.kilogram:
    case ProductUnit.liter:
    case ProductUnit.piece:
      return quantity;
  }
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
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _rows = [];
    _appendItems(widget.items);
  }

  @override
  void didUpdateWidget(covariant ScanItemsPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.items.length > oldWidget.items.length) {
      _appendItems(widget.items.skip(oldWidget.items.length));
    }
  }

  /// Добавляет новые позиции, отсекая дубли по единому каскаду идентичности.
  /// При совпадении цена обновляется только валидным значением > 0,
  /// ручной вес/брутто/нетто существующей строки не перезаписываются.
  void _appendItems(Iterable<ScannedItem> items) {
    for (final item in items) {
      final name = item.name.trim();
      if (name.isEmpty) continue;
      final rowProducts = <Product>[
        for (var i = 0; i < _rows.length; i++)
          Product(
            id: '$i',
            name: _rows[i].nameCtrl.text.trim().isNotEmpty
                ? _rows[i].nameCtrl.text.trim()
                : _rows[i].item.name,
          ),
      ];
      final match = findProductByIdentity(name, rowProducts);
      if (match != null) {
        final index = int.tryParse(match.product.id);
        if (index != null && index >= 0 && index < _rows.length) {
          _mergeIncomingPriceIntoRow(_rows[index], item);
        }
        continue;
      }
      _rows.add(_Row(item: item));
    }
  }

  void _mergeIncomingPriceIntoRow(_Row row, ScannedItem item) {
    final incomingMode =
        item.priceBase == PriceBase.perUnit ? PriceBase.perUnit : PriceBase.perKg;
    if (row.mode != incomingMode) return;
    final raw = item.priceBase == PriceBase.per100g
        ? item.priceInBase * 10
        : item.priceInBase;
    if (!raw.isFinite || raw <= 0) return;
    row.priceCtrl.text = _formatPrice(raw);
    row.priceInvalid = false;
    row.onPriceChanged();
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

  /// Предупреждает о дублях в базе перед сохранением выбранных позиций.
  Future<bool?> _confirmSaveWithDuplicates(List<String> names) {
    final preview = names.take(3).join(', ');
    final suffix = names.length > 3 ? ' и ещё ${names.length - 3}' : '';
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('В базе есть дубли'),
        content: Text(
          'Найдено несколько товаров с одинаковым названием: $preview$suffix. '
          'Будет обновлена только первая запись. Продолжить сохранение?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Продолжить'),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    if (_isSaving || widget.saving) return;
    final edited = <EditedScanItem>[];
    var hasInvalidPrice = false;
    for (final row in _rows) {
      final rawText = row.priceCtrl.text.trim();
      final rawPrice = parseDecimal(rawText);
      // 0 и пустое поле — осознанная бесплатная позиция: не блокируем импорт,
      // а цену безопасно сохраняем как 0 (существующая цена не затирается).
      final price = rawPrice != null && rawPrice.isFinite && rawPrice >= 0
          ? rawPrice
          : 0.0;
      final invalid = row.included &&
          rawText.isNotEmpty &&
          (rawPrice == null || !rawPrice.isFinite || rawPrice < 0);
      row.priceInvalid = invalid;
      if (invalid) hasInvalidPrice = true;
      edited.add(EditedScanItem(
        source: row.item,
        name: row.nameCtrl.text,
        price: price,
        included: row.included,
        priceBase: row.mode,
        unitWeightGrams: row.unitWeightGrams,
        category: row.category,
        categoryEdited: row.categoryEdited,
      ));
    }
    if (hasInvalidPrice) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Исправьте некорректную цену у выбранных позиций'),
        ),
      );
      return;
    }
    final duplicateNames = duplicateProductNamesInDatabase(
      onlyNames: edited.where((r) => r.included).map((r) => r.name),
    );
    if (duplicateNames.isNotEmpty) {
      final proceed = await _confirmSaveWithDuplicates(duplicateNames);
      if (proceed != true || !mounted) return;
    }
    setState(() => _isSaving = true);
    try {
      await widget.onSave(edited);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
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
        SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: widget.saving || _isSaving || _selectedCount == 0
                  ? null
                  : _save,
              icon: const Icon(LucideIcons.save, size: 18),
              label: Text(widget.saving || _isSaving
                  ? 'Сохранение…'
                  : 'Сохранить в базу ($_selectedCount)'),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickCategory(_Row row) async {
    final categories = DatabaseService.instance.getSettings().productCategories;
    if (categories.isEmpty) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Категория товара',
                        style: Theme.of(sheetContext)
                            .textTheme
                            .titleMedium!
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      icon: const Icon(LucideIcons.x, size: 18),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: categories.length,
                  itemBuilder: (context, index) {
                    final c = AppThemeColors.of(context);
                    final category = categories[index];
                    final selected = category == row.category;
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        selected ? LucideIcons.check : LucideIcons.tags,
                        size: 18,
                        color: selected ? c.accent : c.textSecondary,
                      ),
                      title: Text(
                        category,
                        style: TextStyle(
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      onTap: () => Navigator.of(context).pop(category),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      row.category = selected;
      row.categoryEdited = true;
    });
  }

  Widget _buildRow(ThemeData theme, _Row row) {
    final c = AppThemeColors.of(context);
    final small = theme.textTheme.bodySmall!;
    final item = row.item;
    final match = DatabaseService.instance.findProductByIdentity(row.nameCtrl.text);
    final price = parseDecimal(row.priceCtrl.text) ?? 0;
    final unitLabel =
        row.mode == PriceBase.perKg ? 'за 1 кг' : _pieceUnitLabel(row.nameCtrl.text);
    final totalQty = row.quantityInMode;
    return Container(
      decoration: cardDecoration(context: context),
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
                  onChanged: (_) {
                    row.onNameChanged();
                    setState(() {});
                  },
                ),
                const SizedBox(height: 3),
                Text(
                  '${AppFormats.number(item.quantity)} ${item.unit.label} · '
                  'сумма ${AppFormats.money(price * totalQty)}',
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
                    color: match == null ? c.accentWarm : c.accent,
                  ),
                ),
                const SizedBox(height: 3),
                Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _pickCategory(row),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: c.badgeAgreedBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: c.badgeAgreedText.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            LucideIcons.tags,
                            size: 13,
                            color: c.badgeAgreedText,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              row.category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: small.copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.badgeAgreedText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 124,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: row.priceCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                      .copyWith(fontSize: 13.5),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: 'BYN',
                    errorText: row.priceInvalid ? 'Некорректная цена' : null,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                    constraints: const BoxConstraints(minHeight: 36),
                  ),
                  onChanged: (_) {
                    row.priceInvalid = false;
                    row.onPriceChanged();
                    setState(() {});
                  },
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(row.toggleMode),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: c.badgeAgreedBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: c.badgeAgreedText.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        unitLabel,
                        style: small.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.badgeAgreedText,
                        ),
                      ),
                    ),
                  ),
                ),
                if (row.mode == PriceBase.perKg && !row.hasNameWeight) ...[
                  const SizedBox(height: 4),
                  TextFormField(
                    controller: row.weightCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: AppTheme.number(theme.textTheme.bodyMedium!)
                        .copyWith(fontSize: 12.5),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'Вес 1 шт (г)',
                      labelStyle: small.copyWith(fontSize: 12),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      constraints: const BoxConstraints(minHeight: 34),
                    ),
                    onChanged: (_) {
                      row.onWeightChanged();
                      setState(() {});
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Row {
  _Row({required this.item})
      : nameCtrl = TextEditingController(text: item.name),
        priceCtrl = TextEditingController() {
    final categories = DatabaseService.instance.isInitialized
        ? DatabaseService.instance.getSettings().productCategories
        : const <String>[];
    category = resolveProductCategory(item.category, categories);
    final detectedKg = parsePackageWeightKg(item.name);
    hasNameWeight = detectedKg != null;
    if (detectedKg != null && detectedKg.isFinite && detectedKg > 0) {
      unitWeightGrams = detectedKg * 1000;
    } else if (item.unit == ProductUnit.piece &&
        item.totalWeightGrams != null &&
        item.totalWeightGrams!.isFinite &&
        item.totalWeightGrams! > 0 &&
        item.quantity.isFinite &&
        item.quantity > 0) {
      unitWeightGrams = item.totalWeightGrams! / item.quantity;
    } else {
      unitWeightGrams = 1000;
    }
    if (!unitWeightGrams.isFinite || unitWeightGrams <= 0) {
      unitWeightGrams = 1000;
    }
    weightCtrl.text = AppFormats.number(unitWeightGrams);
    mode = item.priceBase == PriceBase.perUnit ? PriceBase.perUnit : PriceBase.perKg;
    final rawInitialPrice = item.priceBase == PriceBase.per100g
        ? item.priceInBase * 10
        : item.priceInBase;
    final initialPrice =
        rawInitialPrice.isFinite && rawInitialPrice > 0 ? rawInitialPrice : 0.0;
    final rawPiecePrice = mode == PriceBase.perUnit
        ? initialPrice
        : initialPrice * unitWeightGrams / 1000;
    piecePrice = rawPiecePrice.isFinite && rawPiecePrice >= 0 ? rawPiecePrice : 0;
    priceCtrl.text = _formatPrice(initialPrice);
  }

  final ScannedItem item;
  final TextEditingController nameCtrl;
  final TextEditingController priceCtrl;
  final TextEditingController weightCtrl = TextEditingController();
  late PriceBase mode;
  late String category;
  bool categoryEdited = false;
  bool priceInvalid = false;
  double unitWeightGrams = 1000;
  bool hasNameWeight = false;

  /// Цена за 1 шт/уп., сохраняемая для возврата при обратном переключении.
  double? piecePrice;
  bool included = true;

  double get unitWeightKg => unitWeightGrams / 1000;

  double get quantityInMode {
    final qty = item.quantity.isFinite ? item.quantity : 0.0;
    if (mode == PriceBase.perUnit) {
      if (item.unit == ProductUnit.piece) return qty;
      final kg = _quantityInKg(qty, item.unit);
      return unitWeightKg > 0 ? kg / unitWeightKg : qty;
    }
    if (item.unit == ProductUnit.piece) return qty * unitWeightKg;
    if (item.unit == ProductUnit.gram || item.unit == ProductUnit.milliliter) {
      return _quantityInKg(qty, item.unit);
    }
    return qty;
  }

  double _kgPriceFromPiece(double piece) {
    if (!piece.isFinite || piece < 0) return 0;
    if (unitWeightKg <= 0 || !unitWeightKg.isFinite) return piece;
    final value = piece / unitWeightKg;
    return value.isFinite ? value : 0;
  }

  void toggleMode() {
    if (mode == PriceBase.perUnit) {
      mode = PriceBase.perKg;
      final piece = piecePrice ?? parseDecimal(priceCtrl.text) ?? 0;
      piecePrice = piece.isFinite && piece >= 0 ? piece : 0;
      priceCtrl.text = _formatPrice(_kgPriceFromPiece(piecePrice!));
    } else {
      mode = PriceBase.perUnit;
      final rawPiece = piecePrice ??
          (parseDecimal(priceCtrl.text) ?? 0) * unitWeightGrams / 1000;
      piecePrice = rawPiece.isFinite && rawPiece >= 0 ? rawPiece : 0;
      priceCtrl.text = _formatPrice(piecePrice!);
    }
  }

  void onPriceChanged() {
    final raw = parseDecimal(priceCtrl.text) ?? 0;
    final value = raw.isFinite && raw >= 0 ? raw : 0.0;
    if (mode == PriceBase.perUnit) {
      piecePrice = value;
    } else {
      piecePrice = value * unitWeightGrams / 1000;
      if (!piecePrice!.isFinite) piecePrice = 0;
    }
  }

  void onWeightChanged() {
    final grams = parseDecimal(weightCtrl.text);
    if (grams != null && grams.isFinite && grams > 0) {
      unitWeightGrams = grams;
      if (mode == PriceBase.perKg && piecePrice != null) {
        priceCtrl.text = _formatPrice(_kgPriceFromPiece(piecePrice!));
      }
    }
  }

  void onNameChanged() {
    final detectedKg = parsePackageWeightKg(nameCtrl.text);
    final hadNameWeight = hasNameWeight;
    hasNameWeight = detectedKg != null;
    if (detectedKg != null && detectedKg.isFinite && detectedKg > 0) {
      final grams = detectedKg * 1000;
      if ((grams - unitWeightGrams).abs() > 0.0001) {
        unitWeightGrams = grams;
        if (mode == PriceBase.perKg && piecePrice != null) {
          priceCtrl.text = _formatPrice(_kgPriceFromPiece(piecePrice!));
        }
      }
    } else if (hadNameWeight) {
      final grams = parseDecimal(weightCtrl.text);
      unitWeightGrams = grams != null && grams.isFinite && grams > 0 ? grams : 1000;
      if (weightCtrl.text.trim().isEmpty) {
        weightCtrl.text = AppFormats.number(unitWeightGrams);
      }
      if (mode == PriceBase.perKg && piecePrice != null) {
        priceCtrl.text = _formatPrice(_kgPriceFromPiece(piecePrice!));
      }
    }
  }

  void dispose() {
    nameCtrl.dispose();
    priceCtrl.dispose();
    weightCtrl.dispose();
  }
}
