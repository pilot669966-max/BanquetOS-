import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../data/waste_norms.dart';
import '../models/product.dart';
import '../models/scan_results.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/category_manager_sheet.dart';
import '../widgets/price_history_sheet.dart';
import '../widgets/product_save_bar.dart';
import '../widgets/scan_items_preview.dart';
import 'scanner/kbju_scan.dart';

/// Карточка продукта: ручное добавление/редактирование, брутто/нетто,
/// авторасчёт % отхода и цены чистого веса нетто, поля КБЖУ.
class ProductEditScreen extends StatefulWidget {
  const ProductEditScreen({super.key, this.product});

  final Product? product;

  @override
  State<ProductEditScreen> createState() => _ProductEditScreenState();
}

class _ProductEditScreenState extends State<ProductEditScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;

  late final TextEditingController _grossCtrl;
  late final TextEditingController _nettoCtrl;
  late final TextEditingController _wasteCtrl;
  late final TextEditingController _kcalCtrl;
  late final TextEditingController _proteinCtrl;
  late final TextEditingController _fatCtrl;
  late final TextEditingController _carbsCtrl;

  late String _category;
  late ProductUnit _unit;
  late PriceBase _priceBase;

  /// Базовый расходник (вода, специи): не попадает в список закупки.
  late bool _isExcludedFromPurchase;
  bool _saving = false;
  bool _kbjuBusy = false;

  /// Защита от рекурсивного срабатывания слушателей при синхронизации полей.
  bool _syncing = false;

  /// Вариант обработки для сезонной нормы: «очищенный» / «неочищенный».
  /// null — вариант по умолчанию из справочника (очищенный/базовый).
  String? _processingVariant;

  bool get _isEditing => widget.product != null;
  double get _initialPrice => widget.product?.price ?? 0;
  PriceBase get _initialPriceBase =>
      widget.product?.priceBase ?? PriceBase.perKg;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _priceCtrl = TextEditingController(
      text: p == null || p.price == 0 ? '' : _initialNumber(p.price),
    );
    final now = DateTime.now();
    final hasNorm = p != null && WasteNorms().findWastePercent(p.name, now) != null;
    _grossCtrl = TextEditingController(text: _initialNumber(p?.grossWeight ?? 1000));
    _nettoCtrl = TextEditingController(text: _initialNumber(p?.nettoWeight ?? 1000));
    _wasteCtrl = TextEditingController(text: _initialWasteText(p, now, hasNorm));
    // При сезонной норме нетто производное от брутто, а не ручное значение.
    if (p != null && hasNorm) {
      final nettoFromNorm = p.nettoFromGrossFor(p.grossWeight, now);
      if (nettoFromNorm > 0) {
        _nettoCtrl.text = AppFormats.number(nettoFromNorm, decimals: 2);
      }
    }
    _kcalCtrl = TextEditingController(text: p == null || p.kcal == 0 ? '' : _initialNumber(p.kcal));
    _proteinCtrl =
        TextEditingController(text: p == null || p.protein == 0 ? '' : _initialNumber(p.protein));
    _fatCtrl = TextEditingController(text: p == null || p.fat == 0 ? '' : _initialNumber(p.fat));
    _carbsCtrl = TextEditingController(text: p == null || p.carbs == 0 ? '' : _initialNumber(p.carbs));
    final categories = DatabaseService.instance.getSettings().productCategories;
    _category = p?.category ?? Product.defaultCategory;
    if (!categories.contains(_category)) {
      _category = categories.isNotEmpty ? categories.first : Product.defaultCategory;
    }
    _unit = p?.unit ?? ProductUnit.kilogram;
    _priceBase = p?.priceBase ?? PriceBase.perKg;
    _isExcludedFromPurchase = p?.isExcludedFromPurchase ?? false;

    _priceCtrl.addListener(_recalc);
    _grossCtrl.addListener(_onGrossChanged);
    _nettoCtrl.addListener(_onNettoChanged);
    _wasteCtrl.addListener(_onWasteChanged);
    _nameCtrl.addListener(_onNameChanged);
  }

  static String _initialNumber(double value) {
    if (!value.isFinite) return '';
    if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    return value.toString().replaceAll('.', ',');
  }

  /// Начальный процент отхода: норма, либо ручной расчёт без обрезки сверху,
  /// чтобы некорректные данные (> 99%) сразу показывали ошибку.
  static String _initialWasteText(Product? p, DateTime now, bool hasNorm) {
    if (p == null) return '0';
    if (hasNorm) return AppFormats.number(p.wastePercentFor(now), decimals: 2);
    if (!p.grossWeight.isFinite || p.grossWeight <= 0) return '0';
    final raw = (p.grossWeight - p.nettoWeight) / p.grossWeight * 100;
    if (!raw.isFinite) return '0';
    return AppFormats.number(raw < 0 ? 0 : raw, decimals: 2);
  }

  void _recalc() {
    if (mounted) setState(() {});
  }

  /// Сезонная норма отхода по текущему названию (приоритетнее ручного ввода).
  double? _seasonalNorm() {
    final norm = WasteNorms().findWastePercent(
      _nameCtrl.text.trim(),
      DateTime.now(),
      _processingVariant,
    );
    if (norm == null || !norm.isFinite) return null;
    return norm.clamp(0.0, Product.maxWastePercent).toDouble();
  }

  /// Ручной отход по введённым брутто/нетто без обрезки сверху:
  /// значения > 99% должны показать ошибку, а не подменяться молча.
  double? _rawManualWastePercent() {
    final gross = _gross;
    if (gross <= 0) return null;
    final percent = (gross - _netto) / gross * 100;
    return percent.isFinite ? percent : null;
  }

  /// Записать текст в поле, не запуская слушатели синхронизации.
  void _setSyncedText(TextEditingController ctrl, String text) {
    _syncing = true;
    try {
      if (ctrl.text != text) ctrl.text = text;
    } finally {
      _syncing = false;
    }
  }

  /// Ручной процент отхода из брутто/нетто в безопасном диапазоне.
  double _manualWastePercentFor(double gross, double netto) {
    if (!gross.isFinite || gross <= 0) return 0;
    final safeNetto = netto.isFinite ? netto : 0;
    final percent = (gross - safeNetto) / gross * 100;
    if (!percent.isFinite || percent <= 0) return 0;
    return percent.clamp(0.0, Product.maxWastePercent).toDouble();
  }

  /// Эффективный отход: норма выбранного варианта обработки приоритетнее
  /// ручного расчёта из введённых брутто/нетто.
  double _effectiveWastePercent() {
    return _seasonalNorm() ?? _manualWastePercentFor(_gross, _netto);
  }

  /// Цена за кг нетто по цене брутто и проценту отхода (формула Product).
  double _pricePerKgNetto(double pricePerKgGross, double wastePercent) {
    final nettoShare = 1 - wastePercent / 100;
    if (!nettoShare.isFinite || nettoShare <= 0) return 0;
    final value = pricePerKgGross / nettoShare;
    return value.isFinite ? value : 0;
  }

  /// Смена варианта обработки: пересчитать нетто и отход по норме варианта.
  void _onVariantChanged(String? value) {
    final next = value == null || value.isEmpty ? null : value;
    if (next == _processingVariant) return;
    setState(() => _processingVariant = next);
    _syncNettoFromNorm();
    _syncWasteFromWeights();
    _recalc();
  }

  /// Синхронизировать поле «Отход, %» с эффективным процентом продукта
  /// (сезонная норма приоритетнее ручного ввода). Ручной отход > 99%
  /// остаётся в поле как есть — валидатор покажет ошибку и заблокирует сохранение.
  void _syncWasteFromWeights() {
    if (_syncing) return;
    final norm = _seasonalNorm();
    double? percent;
    if (norm != null) {
      percent = norm;
    } else {
      final raw = _rawManualWastePercent();
      if (raw == null) return;
      // Нетто больше брутто — зона валидатора нетто, отход показываем нулём.
      percent = raw < 0 ? 0 : raw;
    }
    _setSyncedText(_wasteCtrl, AppFormats.number(percent, decimals: 2));
  }

  /// Нетто по сезонной норме от текущего брутто.
  void _syncNettoFromNorm() {
    final norm = _seasonalNorm();
    if (norm == null) return;
    final gross = _gross;
    if (gross <= 0) return;
    final netto = gross * (1 - norm / 100);
    if (!netto.isFinite || netto <= 0) return;
    _setSyncedText(_nettoCtrl, AppFormats.number(netto, decimals: 2));
  }

  void _onGrossChanged() {
    if (_syncing) return;
    _syncNettoFromNorm();
    _syncWasteFromWeights();
    _recalc();
  }

  /// При сезонной норме нетто задаёт брутто; при ручном режиме — процент отхода.
  void _onNettoChanged() {
    if (_syncing) return;
    final norm = _seasonalNorm();
    if (norm != null) {
      final netto = _netto;
      if (netto > 0) {
        final gross = netto * 100 / (100 - norm);
        if (gross.isFinite && gross > 0) {
          _setSyncedText(_grossCtrl, AppFormats.number(gross, decimals: 2));
        }
      }
    }
    _syncWasteFromWeights();
    _recalc();
  }

  void _onNameChanged() {
    if (_syncing) return;
    _syncNettoFromNorm();
    _syncWasteFromWeights();
    _recalc();
  }

  /// При ручном вводе валидного процента пересчитать нетто от брутто.
  void _onWasteChanged() {
    if (_syncing) return;
    final percent = parseDecimal(_wasteCtrl.text);
    if (percent != null &&
        percent.isFinite &&
        percent >= 0 &&
        percent <= Product.maxWastePercent) {
      final gross = _gross;
      if (gross > 0) {
        final netto = gross * (1 - percent / 100);
        if (netto.isFinite && netto > 0) {
          _setSyncedText(_nettoCtrl, AppFormats.number(netto, decimals: 2));
        }
      }
    }
    _recalc();
  }

  /// Применить сезонную норму отхода к весам брутто/нетто.
  /// Нетто (очищенный продукт) сохраняется, брутто пересчитывается;
  /// если нетто не задано — нетто считается от текущего брутто.
  void _applySeasonalNorm() {
    final normPercent = WasteNorms().findWastePercent(
      _nameCtrl.text.trim(),
      DateTime.now(),
      _processingVariant,
    );
    if (normPercent == null || !normPercent.isFinite) return;
    final safePercent = normPercent.clamp(0.0, Product.maxWastePercent).toDouble();
    final netto = _netto;
    if (netto > 0) {
      final gross = netto * 100 / (100 - safePercent);
      if (!gross.isFinite || gross <= 0) return;
      _grossCtrl.text = AppFormats.number(gross, decimals: 2);
    } else {
      final gross = _gross;
      if (gross <= 0) return;
      final newNetto = gross * (100 - safePercent) / 100;
      if (!newNetto.isFinite || newNetto <= 0) return;
      _nettoCtrl.text = AppFormats.number(newNetto, decimals: 2);
    }
    setState(() {});
  }

  @override
  void dispose() {
    for (final c in [
      _nameCtrl,
      _priceCtrl,
      _grossCtrl,
      _nettoCtrl,
      _wasteCtrl,
      _kcalCtrl,
      _proteinCtrl,
      _fatCtrl,
      _carbsCtrl,
    ]) {
      c.removeListener(_recalc);
      c.removeListener(_onGrossChanged);
      c.removeListener(_onNettoChanged);
      c.removeListener(_onNameChanged);
      c.removeListener(_onWasteChanged);
      c.dispose();
    }
    super.dispose();
  }

  double get _gross => parseDecimal(_grossCtrl.text) ?? 0;
  double get _netto => parseDecimal(_nettoCtrl.text) ?? 0;
  double get _price => parseDecimal(_priceCtrl.text) ?? 0;

  /// Текущая категория с подстановкой первой доступной, если её удалили.
  String get _activeCategory {
    final categories = DatabaseService.instance.getSettings().productCategories;
    if (categories.contains(_category)) return _category;
    return categories.isNotEmpty ? categories.first : Product.defaultCategory;
  }

  /// Временный продукт для живого авторасчёта показателей.
  Product get _preview => Product(
        id: widget.product?.id ?? '',
        name: _nameCtrl.text,
        category: _activeCategory,
        unit: _unit,
        grossWeight: _gross,
        nettoWeight: _netto,
        price: _price,
        priceBase: _priceBase,
      );

  String? _validateNonNegative(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final parsed = parseDecimal(text);
    if (parsed == null || parsed < 0) return 'Введите число от 0';
    return null;
  }

  String? _validateWaste(String? value) {
    final parsed = parseDecimal(value ?? '');
    if (parsed == null ||
        !parsed.isFinite ||
        parsed < 0 ||
        parsed > Product.maxWastePercent) {
      return 'Введите отход от 0 до 99%';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    // Без права редактирования цен изменение цены/базы не сохраняем.
    final priceChanged = (_price - _initialPrice).abs() > 0.0001 ||
        _priceBase != _initialPriceBase;
    if (priceChanged && !RoleService.instance.canEditPrices) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Недостаточно прав для изменения цены'),
          ),
        );
      }
      return;
    }

    final norm = _seasonalNorm();
    final wastePercent = norm ?? _manualWastePercentFor(_gross, _netto);
    final netto = norm != null
        ? _gross * (1 - norm / 100)
        : _netto;
    final validWaste = wastePercent.isFinite &&
        wastePercent >= 0 &&
        wastePercent <= Product.maxWastePercent;
    if (!validWaste || !netto.isFinite || netto <= 0) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Проверьте брутто и отход от 0 до 99%'),
          ),
        );
      }
      return;
    }
    setState(() => _saving = true);

    final existing = widget.product;
    final product = Product(
      id: existing?.id ?? newId(),
      name: _nameCtrl.text.trim(),
      category: _activeCategory,
      unit: _unit,
      grossWeight: _gross,
      nettoWeight: netto,
      price: _price,
      priceBase: _priceBase,
      isExcludedFromPurchase: _isExcludedFromPurchase,
      kcal: parseDecimal(_kcalCtrl.text) ?? 0,
      protein: parseDecimal(_proteinCtrl.text) ?? 0,
      fat: parseDecimal(_fatCtrl.text) ?? 0,
      carbs: parseDecimal(_carbsCtrl.text) ?? 0,
      createdAt: existing?.createdAt,
    );

    try {
      await DatabaseService.instance.saveProduct(product);
      if (!mounted) return;
      await offerFoodCostRecalcAfterPriceUpdate(context);
      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop('saved');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить продукт')),
      );
    }
  }

  Future<void> _delete() async {
    final c = AppThemeColors.of(context);
    final existing = widget.product;
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить продукт?'),
        content: Text('«${existing.name}» будет удалён из базы продуктов.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: c.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await DatabaseService.instance.deleteProduct(existing.id);
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop('deleted');
  }

  /// Шторка истории цены для сохранённого продукта.
  void _openPriceHistory() {
    final existing = widget.product;
    if (existing == null) return;
    final editedName = _nameCtrl.text.trim();
    showPriceHistorySheet(
      context,
      productId: existing.id,
      productName: editedName.isEmpty ? existing.name : editedName,
    );
  }

  /// Шторка управления категориями продуктов.
  Future<void> _openCategoryManager() async {
    final c = AppThemeColors.of(context);
    final db = DatabaseService.instance;
    final addedCategory = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusCard)),
      ),
      builder: (_) => CategoryManagerSheet(
        title: 'Категории продуктов',
        categories: db.getSettings().productCategories,
        onAdd: (name) async {
          return await db.addProductCategory(name);
        },
        onRemove: (name) async {
          await db.removeProductCategory(name);
        },
      ),
    );
    if (!mounted) return;
    final categories = db.getSettings().productCategories;
    setState(() {
      if (addedCategory != null && categories.contains(addedCategory)) {
        _category = addedCategory;
      } else if (!categories.contains(_category)) {
        _category = categories.isNotEmpty ? categories.first : Product.defaultCategory;
      }
    });
  }

  /// Сканирование этикетки упаковки: фото -> Gemini -> автозаполнение КБЖУ.
  Future<void> _scanLabel() async {
    if (_kbjuBusy) return;
    setState(() => _kbjuBusy = true);
    final result = await scanLabelFlow(context);
    if (!mounted) return;
    setState(() => _kbjuBusy = false);
    if (result == null) return;
    _applyKbju(result);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('КБЖУ заполнено по этикетке')),
    );
  }

  /// Поиск КБЖУ в интернете по названию продукта через Gemini.
  Future<void> _findKbju() async {
    if (_kbjuBusy) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Сначала укажите название продукта')),
      );
      return;
    }
    setState(() => _kbjuBusy = true);
    final result = await findKbjuFlow(context, name);
    if (!mounted) return;
    setState(() => _kbjuBusy = false);
    if (result == null) return;
    _applyKbju(result);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('КБЖУ заполнено по справочным данным')),
    );
  }

  void _applyKbju(KbjuResult result) {
    _kcalCtrl.text = result.kcal > 0 ? _initialNumber(result.kcal) : '';
    _proteinCtrl.text = result.protein > 0 ? _initialNumber(result.protein) : '';
    _fatCtrl.text = result.fat > 0 ? _initialNumber(result.fat) : '';
    _carbsCtrl.text = result.carbs > 0 ? _initialNumber(result.carbs) : '';
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final canEditPrices = RoleService.instance.canEditPrices;
    final preview = _preview;
    final seasonalNorm = _seasonalNorm();
    final effectiveWaste = _effectiveWastePercent();
    final productCategories =
        DatabaseService.instance.getSettings().productCategories;
    final activeCategory = _activeCategory;
    final weightsValid = _gross > 0 && _netto > 0 && _netto <= _gross;
    final grossError = _gross <= 0 ? 'Брутто должно быть больше 0' : null;
    final nettoError = _netto <= 0
        ? 'Нетто должно быть больше 0'
        : (_gross > 0 && _netto > _gross
            ? 'Нетто не может быть больше брутто'
            : null);

    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(_isEditing ? 'Редактирование продукта' : 'Новый продукт'),
        ),
      body: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Section(
                title: 'Основное',
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Наименование',
                      hintText: 'Например, Куриное филе (охлажд.)',
                    ),
                    validator: (value) =>
                        (value ?? '').trim().isEmpty ? 'Укажите наименование' : null,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: ValueKey(activeCategory),
                          initialValue: activeCategory,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Категория продукта',
                          ),
                          items: [
                            for (final category in productCategories)
                              DropdownMenuItem(
                                value: category,
                                child: Text(category, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) setState(() => _category = value);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            backgroundColor: c.card,
                            side: BorderSide(
                              color: c.cardBorder,
                              width: 1,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(kRadiusButton),
                            ),
                          ),
                          onPressed: _openCategoryManager,
                          child: Icon(
                            LucideIcons.slidersHorizontal,
                            size: 19,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<ProductUnit>(
                    initialValue: _unit,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Единица учёта'),
                    items: [
                      for (final unit in ProductUnit.values)
                        DropdownMenuItem(
                          value: unit,
                          child: Text('${unit.label} (${_unitName(unit)})'),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _unit = value);
                    },
                  ),
                  const SizedBox(height: 4),
                  // Своя прозрачная Material-подложка: иначе список-плитка
                  // рисует ink поверх декорированного контейнера секции.
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Не включать в список закупки'),
                      subtitle: const Text('Вода, базовые специи и т. п.'),
                      value: _isExcludedFromPurchase,
                      onChanged: (value) =>
                          setState(() => _isExcludedFromPurchase = value),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _Section(
                title: 'Вес и цена',
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _grossCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Вес брутто, г',
                          ),
                          validator: (value) {
                            final parsed = parseDecimal(value ?? '');
                            if (parsed == null || parsed <= 0) {
                              return 'Брутто должно быть больше 0';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _nettoCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Вес нетто, г',
                          ),
                          validator: (value) {
                            final parsed = parseDecimal(value ?? '');
                            if (parsed == null || parsed <= 0) {
                              return 'Нетто должно быть больше 0';
                            }
                            if (_gross > 0 && parsed > _gross) {
                              return 'Больше брутто';
                            }
                            return null;
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: ValueKey(_processingVariant ?? ''),
                    initialValue: _processingVariant ?? '',
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Вариант обработки',
                    ),
                    items: const [
                      DropdownMenuItem(value: '', child: Text('По умолчанию')),
                      DropdownMenuItem(value: 'очищенный', child: Text('Очищенный')),
                      DropdownMenuItem(value: 'неочищенный', child: Text('Неочищенный')),
                    ],
                    onChanged: _onVariantChanged,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _wasteCtrl,
                    readOnly: seasonalNorm != null,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Отход, %',
                      suffixText: '%',
                      helperText: seasonalNorm != null ? 'По сезонной норме' : null,
                    ),
                    validator: _validateWaste,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _priceCtrl,
                          enabled: canEditPrices,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Цена',
                            suffixText: 'BYN',
                            helperText: canEditPrices
                                ? null
                                : 'Нет прав на изменение цены',
                          ),
                          validator: _validateNonNegative,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<PriceBase>(
                          initialValue: _priceBase,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Цена за'),
                          items: [
                            for (final base in PriceBase.values)
                              DropdownMenuItem(
                                value: base,
                                child: Text(
                                  base.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: canEditPrices
                              ? (value) {
                                  if (value != null) {
                                    setState(() => _priceBase = value);
                                  }
                                }
                              : null,
                        ),
                      ),
                    ],
                  ),
                  if (_isEditing) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          textStyle: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: _openPriceHistory,
                        icon: const Icon(LucideIcons.history, size: 16),
                        label: const Text('История цены'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: cardDecoration(context: context),
                    child: Row(
                      children: [
                        Expanded(
                          child: _CalcCell(
                            label: 'Отход',
                            value: weightsValid
                                ? AppFormats.percent(effectiveWaste)
                                : '—',
                          ),
                        ),
                        Expanded(
                          child: _CalcCell(
                            label: 'Брутто за кг',
                            value: weightsValid
                                ? AppFormats.money(preview.pricePerKgGross)
                                : '—',
                          ),
                        ),
                        Expanded(
                          child: _CalcCell(
                            label: 'Нетто за кг',
                            value: weightsValid
                                ? AppFormats.money(_pricePerKgNetto(
                                    preview.pricePerKgGross,
                                    effectiveWaste,
                                  ))
                                : '—',
                            accent: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (seasonalNorm != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                      decoration: BoxDecoration(
                        color: c.background,
                        borderRadius: BorderRadius.circular(kRadiusBadge),
                        border: Border.all(color: c.cardBorder),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Норма на текущий месяц: '
                              '${AppFormats.percent(seasonalNorm)} (1982)',
                              style: theme.textTheme.bodySmall!.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: _applySeasonalNorm,
                            child: const Text('Применить норму'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (!weightsValid &&
                      (_grossCtrl.text.isNotEmpty || _nettoCtrl.text.isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        grossError ?? nettoError ?? 'Проверьте вес брутто и нетто',
                        style: theme.textTheme.bodySmall!.copyWith(color: c.danger),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              _Section(
                title: 'КБЖУ на 100 г',
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        onPressed: _kbjuBusy ? null : _scanLabel,
                        icon: const Icon(LucideIcons.scanLine, size: 15),
                        label: const Text('Сканировать этикетку (КБЖУ)'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        onPressed: _kbjuBusy ? null : _findKbju,
                        icon: const Icon(LucideIcons.globe, size: 15),
                        label: const Text('Найти КБЖУ в интернете'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _kcalCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Ккал',
                            suffixText: 'ккал',
                          ),
                          validator: _validateNonNegative,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _proteinCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Белки',
                            suffixText: 'г',
                          ),
                          validator: _validateNonNegative,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _fatCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Жиры',
                            suffixText: 'г',
                          ),
                          validator: _validateNonNegative,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _carbsCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Углеводы',
                            suffixText: 'г',
                          ),
                          validator: _validateNonNegative,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (_isEditing)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.danger,
                    side: BorderSide(color: c.cardBorder),
                  ),
                  onPressed: _delete,
                  icon: const Icon(LucideIcons.trash2, size: 17),
                  label: const Text('Удалить продукт'),
                ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: ProductSaveBar(
        saving: _saving,
        onPressed: _save,
      ),
      ),
    );
  }

  String _unitName(ProductUnit unit) {
    switch (unit) {
      case ProductUnit.gram:
        return 'граммы';
      case ProductUnit.kilogram:
        return 'килограммы';
      case ProductUnit.milliliter:
        return 'миллилитры';
      case ProductUnit.liter:
        return 'литры';
      case ProductUnit.piece:
        return 'штуки';
    }
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall!.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}

class _CalcCell extends StatelessWidget {
  const _CalcCell({required this.label, required this.value, this.accent = false});

  final String label;
  final String value;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.bodySmall!.copyWith(fontSize: 12)),
        const SizedBox(height: 1),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: AppTheme.number(
              theme.textTheme.bodyMedium!,
              bold: true,
            ).copyWith(
              fontSize: 13,
              color: accent ? c.accent : c.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
