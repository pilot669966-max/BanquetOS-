import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/app_settings.dart';
import '../models/product.dart';
import '../services/gemini_service.dart';
import '../theme/app_theme.dart';
import '../widgets/banquet_pattern_background.dart';
import '../utils/formatters.dart';
import '../utils/recipe_resolver.dart';
import '../widgets/auth_status_card.dart';
import '../widgets/branding_settings_section.dart';
import '../widgets/sync_onboarding_card.dart';
import 'about_screen.dart';
import 'sync_section.dart';
import 'team_screen.dart';

/// Экран 4: «Настройки» — наценки, автопересчёт цен и калькулятор маржи.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _baseCtrl;
  final Map<String, TextEditingController> _categoryCtrls = {};
  List<String> _recipeCategories = [];
  final TextEditingController _costCtrl = TextEditingController();
  late final TextEditingController _maxFoodCostCtrl;
  String? _calcCategory;
  bool _autoRecalc = true;
  bool _foodCostAlertEnabled = true;
  double _priceJumpSensitivity = 10.0;
  String _foodCostAlertMode = kFoodCostAlertModeHighlight;
  String _themeMode = kThemeModeSystem;
  bool _saving = false;
  bool _categorizing = false;

  @override
  void initState() {
    super.initState();
    final settings = DatabaseService.instance.getSettings();
    _baseCtrl = TextEditingController(text: _formatMarkup(settings.baseMarkupPercent));
    _syncCategoryControllers(settings);
    _autoRecalc = settings.autoRecalcPrices;
    _foodCostAlertEnabled = settings.foodCostAlertEnabled;
    _priceJumpSensitivity = settings.priceJumpSensitivityPercent;
    _foodCostAlertMode = settings.foodCostAlertMode;
    _themeMode = settings.themeMode;
    _maxFoodCostCtrl = TextEditingController(
      text: _formatMarkup(settings.maxFoodCostPercent),
    );
    _baseCtrl.addListener(_onFieldChanged);
    _costCtrl.addListener(_onFieldChanged);
    _maxFoodCostCtrl.addListener(_onFieldChanged);
    DatabaseService.instance.addListener(_onDatabaseChanged);
  }

  void _onDatabaseChanged() {
    if (!mounted) return;
    final settings = DatabaseService.instance.getSettings();
    _syncCategoryControllers(settings);
    _themeMode = settings.themeMode;
    setState(() {});
  }

  /// Синхронизирует поля наценок со списком категорий блюд из настроек,
  /// сохраняя уже введённые пользователем значения.
  void _syncCategoryControllers(AppSettings settings) {
    final categories = settings.recipeCategories;
    final removed = _categoryCtrls.keys
        .where((c) => !categories.contains(c))
        .toList();
    for (final category in removed) {
      final ctrl = _categoryCtrls.remove(category);
      ctrl?.removeListener(_onFieldChanged);
      ctrl?.dispose();
    }
    for (final category in categories) {
      if (_categoryCtrls.containsKey(category)) continue;
      final individual = settings.categoryMarkups[category];
      final ctrl = TextEditingController(
        text: individual == null ? '' : _formatMarkup(individual),
      );
      ctrl.addListener(_onFieldChanged);
      _categoryCtrls[category] = ctrl;
    }
    if (_calcCategory != null && !categories.contains(_calcCategory)) {
      _calcCategory = null;
    }
    _recipeCategories = List.of(categories);
  }

  static String _formatMarkup(double value) {
    if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    return value.toString().replaceAll('.', ',');
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    DatabaseService.instance.removeListener(_onDatabaseChanged);
    _baseCtrl.removeListener(_onFieldChanged);
    _baseCtrl.dispose();
    for (final ctrl in _categoryCtrls.values) {
      ctrl.removeListener(_onFieldChanged);
      ctrl.dispose();
    }
    _costCtrl.removeListener(_onFieldChanged);
    _costCtrl.dispose();
    _maxFoodCostCtrl.removeListener(_onFieldChanged);
    _maxFoodCostCtrl.dispose();
    super.dispose();
  }

  double get _baseMarkup {
    final value = parseDecimal(_baseCtrl.text) ?? 0;
    return value.isFinite ? value : 0;
  }

  /// Наценка для калькулятора: индивидуальная по категории или базовая.
  double _markupForCalculator() {
    final category = _calcCategory;
    if (category == null) return _baseMarkup;
    final parsed = parseDecimal(_categoryCtrls[category]!.text);
    if (parsed == null || !parsed.isFinite) return _baseMarkup;
    return parsed;
  }

  static double _safeSalePrice(double cost, double markup) {
    final safeCost = cost.isFinite ? cost : 0.0;
    final safeMarkup = markup.isFinite ? markup : 0.0;
    final sale = safeCost * (1 + safeMarkup / 100);
    return sale.isFinite ? sale : 0;
  }

  String? _validateBase(String? value) {
    final parsed = parseDecimal(value ?? '');
    if (parsed == null) return 'Укажите процент наценки';
    if (parsed < 0) return 'Наценка не может быть отрицательной';
    return null;
  }

  String? _validateCategory(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final parsed = parseDecimal(text);
    if (parsed == null || parsed < 0) return 'Число от 0 или пусто';
    return null;
  }

  Future<bool> _saveSettings({bool showSnack = true}) async {
    if (!(_formKey.currentState?.validate() ?? false)) return false;
    final db = DatabaseService.instance;
    final base = parseDecimal(_baseCtrl.text)!;
    final categoryMarkups = <String, double>{};
    for (final entry in _categoryCtrls.entries) {
      final text = entry.value.text.trim();
      if (text.isEmpty) continue;
      categoryMarkups[entry.key] = parseDecimal(text)!;
    }

    final maxFoodCost = parseDecimal(_maxFoodCostCtrl.text) ??
        db.getSettings().maxFoodCostPercent;
    final settings = db.getSettings()
      ..baseMarkupPercent = base
      ..categoryMarkups = categoryMarkups
      ..autoRecalcPrices = _autoRecalc
      ..foodCostAlertEnabled = _foodCostAlertEnabled
      ..maxFoodCostPercent =
          maxFoodCost.isFinite && maxFoodCost > 0 ? maxFoodCost : 35.0
      ..priceJumpSensitivityPercent = _priceJumpSensitivity
      ..foodCostAlertMode = _foodCostAlertMode
      ..themeMode = _themeMode;
    await db.saveSettings(settings);

    var recalculated = 0;
    if (_autoRecalc) {
      recalculated = await _recalcRecipePrices(settings);
    }

    if (!mounted) return true;
    if (showSnack) {
      final tail = _autoRecalc
          ? (recalculated > 0
              ? ' Цены пересчитаны в рецептах: $recalculated.'
              : ' Рецептов для пересчёта нет.')
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Настройки сохранены.$tail')),
      );
    }
    return true;
  }

  /// Пересчёт продажных цен всех рецептов по себестоимости и наценке.
  Future<int> _recalcRecipePrices(AppSettings settings) async {
    final db = DatabaseService.instance;
    final products = {for (final p in db.getProducts()) p.id: p};
    final allRecipes = db.getRecipes();
    final recipesMap = {for (final r in allRecipes) r.id: r};
    final now = DateTime.now();
    var changed = 0;
    for (final recipe in allRecipes) {
      final cost = recipeCostPerPortion(recipe, recipesMap, products, now);
      final rawMarkup =
          recipe.markupPercentOverride ?? settings.markupFor(recipe.category);
      final markup = rawMarkup.isFinite ? rawMarkup : 0.0;
      final sale = _safeSalePrice(cost, markup) * 100;
      final roundedSale = sale.isFinite ? sale.roundToDouble() / 100 : 0.0;
      if (!recipe.salePrice.isFinite ||
          (roundedSale - recipe.salePrice).abs() > 0.00001 ||
          recipe.needsPriceReview) {
        await db.saveRecipe(
          recipe.copyWith(
            salePrice: roundedSale,
            needsPriceReview: false,
          ),
        );
        changed++;
      }
    }
    return changed;
  }

  Future<void> _onSavePressed() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _saveSettings();
    } catch (_) {
      _showSnack('Не удалось сохранить настройки');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _onAutoRecalcChanged(bool value) async {
    if (_saving) return;
    final previous = _autoRecalc;
    setState(() {
      _saving = true;
      _autoRecalc = value;
    });
    var invalid = false;
    var failed = false;
    try {
      final saved = await _saveSettings(showSnack: false);
      if (!saved) invalid = true;
    } catch (_) {
      failed = true;
    }
    if (invalid || failed) {
      final db = DatabaseService.instance;
      // Если новое значение успело записаться до ошибки пересчёта —
      // возвращаем прежнее, иначе переключатель синхронизируем с Hive.
      try {
        final current = db.getSettings();
        if (current.autoRecalcPrices != previous) {
          current.autoRecalcPrices = previous;
          await db.saveSettings(current, touch: false);
        }
      } catch (_) {
        failed = true;
      }
      if (!mounted) return;
      var actual = previous;
      try {
        actual = db.getSettings().autoRecalcPrices;
      } catch (_) {}
      setState(() {
        _autoRecalc = actual;
        _saving = false;
      });
      _showSnack(invalid
          ? 'Проверьте корректность наценок'
          : 'Не удалось сохранить настройки');
      return;
    }
    if (mounted) setState(() => _saving = false);
  }

  /// Тема применяется сразу: сохраняем только поле режима, не трогая
  /// несохранённые правки наценок в форме.
  Future<void> _onThemeModeChanged(String mode) async {
    if (_saving || mode == _themeMode) return;
    final previous = _themeMode;
    setState(() {
      _saving = true;
      _themeMode = mode;
    });
    var failed = false;
    try {
      final db = DatabaseService.instance;
      final settings = db.getSettings()..themeMode = mode;
      await db.saveSettings(settings);
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    if (failed) {
      final db = DatabaseService.instance;
      var actual = previous;
      try {
        actual = db.getSettings().themeMode;
      } catch (_) {}
      setState(() {
        _themeMode = actual;
        _saving = false;
      });
      _showSnack('Не удалось сохранить тему');
      return;
    }
    setState(() => _saving = false);
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Массовая рассортировка продуктов из «Прочего» через Gemini:
  /// названия отправляются чанками по 60 штук, категории пишутся в Hive.
  Future<void> _autoCategorizeProducts() async {
    if (_categorizing) return;
    final db = DatabaseService.instance;
    final settings = db.getSettings();
    final candidates = db
        .getProducts()
        .where((p) => p.category == Product.defaultCategory)
        .toList();
    if (candidates.isEmpty) {
      _showSnack('В категории «Прочее» нет продуктов.');
      return;
    }

    setState(() => _categorizing = true);
    var updated = 0;
    try {
      const chunkSize = 60;
      for (var start = 0; start < candidates.length; start += chunkSize) {
        final end = start + chunkSize < candidates.length
            ? start + chunkSize
            : candidates.length;
        final chunk = candidates.sublist(start, end);
        final namesById = {for (final product in chunk) product.id: product.name};
        final result = await GeminiService.instance.categorizeProducts(
          namesById,
          categories: settings.productCategories,
        );
        final changed = <Product>[];
        for (final product in chunk) {
          final category = result[product.id];
          if (category == null || category == product.category) continue;
          changed.add(product.copyWith(category: category));
        }
        if (changed.isNotEmpty) {
          await db.saveProducts(changed);
          updated += changed.length;
        }
      }
      _showSnack(updated == 0
          ? 'Все продукты уже рассортированы.'
          : 'Рассортировано продуктов: $updated.');
    } on GeminiException catch (e) {
      _showSnack(e.message);
    } catch (_) {
      _showSnack('Не удалось рассортировать продукты.');
    } finally {
      if (mounted) setState(() => _categorizing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseLabel = AppFormats.number(_baseMarkup);
    final cost = parseDecimal(_costCtrl.text) ?? 0;
    final markup = _markupForCalculator();
    final salePrice = _safeSalePrice(cost, markup);
    final margin = salePrice - cost;
    final foodCost =
        salePrice.isFinite && salePrice > 0 ? cost / salePrice * 100 : 0.0;

    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Настройки')),
      body: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AuthStatusCard(),
              const SizedBox(height: 8),
              const SyncOnboardingCard(),
              const SizedBox(height: 8),
              _SettingsCard(
                title: 'Наценки',
                children: [
                  TextFormField(
                    controller: _baseCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Базовый процент наценки',
                      suffixText: '%',
                    ),
                    validator: _validateBase,
                  ),
                  const SizedBox(height: 8),
                  Theme(
                    data: theme.copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      initiallyExpanded: false,
                      maintainState: true,
                      shape: const Border(),
                      collapsedShape: const Border(),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(top: 8),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Наценка по категориям блюд',
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          Text(
                            'пусто = база',
                            style: theme.textTheme.bodySmall!.copyWith(fontSize: 12),
                          ),
                        ],
                      ),
                      children: [
                        for (final category in _recipeCategories)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 16),
                                    child: Text(
                                      category,
                                      style: theme.textTheme.bodyMedium!
                                          .copyWith(fontSize: 13.5),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 120,
                                  child: TextFormField(
                                    controller: _categoryCtrls[category],
                                    keyboardType: const TextInputType
                                        .numberWithOptions(decimal: true),
                                    textAlign: TextAlign.right,
                                    decoration: InputDecoration(
                                      hintText: baseLabel,
                                      suffixText: '%',
                                    ),
                                    validator: _validateCategory,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Material-обёртка: карточка красит фон через BoxDecoration,
                  // иначе ink-эффект ListTile не виден (assert в debug).
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: _autoRecalc,
                      onChanged: _saving ? null : _onAutoRecalcChanged,
                      title: Text(
                        'Автоматически пересчитывать продажные цены',
                        style: theme.textTheme.bodyMedium!.copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        'во всех рецептах при изменении наценки',
                        style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ElevatedButton.icon(
                    onPressed: _saving ? null : _onSavePressed,
                    icon: const Icon(LucideIcons.save, size: 18),
                    label: Text(_saving ? 'Сохранение…' : 'Сохранить наценки'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _SettingsCard(
                title: 'Контроль фудкоста',
                children: [
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: _foodCostAlertEnabled,
                      onChanged: (value) =>
                          setState(() => _foodCostAlertEnabled = value),
                      title: Text(
                        'Отслеживать рост закупочных цен',
                        style: theme.textTheme.bodyMedium!.copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        'помечать блюда, которые требуют пересмотра цены',
                        style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                      ),
                    ),
                  ),
                  TextFormField(
                    controller: _maxFoodCostCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Критический порог фудкоста',
                      suffixText: '%',
                    ),
                    validator: (value) {
                      if (!_foodCostAlertEnabled) return null;
                      final parsed = parseDecimal(value ?? '');
                      if (parsed == null || parsed <= 0) {
                        return 'Укажите порог больше 0';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Чувствительность к скачку цены продукта',
                    style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final percent in const [5.0, 10.0, 15.0])
                        ChoiceChip(
                          label: Text('+${percent.toStringAsFixed(0)}%'),
                          selected: _priceJumpSensitivity == percent,
                          showCheckmark: false,
                          onSelected: (_) =>
                              setState(() => _priceJumpSensitivity = percent),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: ValueKey(_foodCostAlertMode),
                    initialValue: _foodCostAlertMode,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Реакция на рост цен',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: kFoodCostAlertModeHighlight,
                        child: Text(
                          'Только подсвечивать в Кулинарной книге',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: kFoodCostAlertModePromptOnScan,
                        child: Text(
                          'Спрашивать пересчёт после сохранения чека',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _foodCostAlertMode = value);
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _SettingsCard(
                title: 'Калькулятор маржи',
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _costCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'Себест., BYN',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          key: ValueKey(_calcCategory),
                          initialValue: _calcCategory,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Категория',
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 8.0,
                              vertical: 16.0,
                            ),
                          ),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(
                                'База (${_formatMarkup(_baseMarkup)}%)',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            for (final category in _recipeCategories)
                              DropdownMenuItem<String?>(
                                value: category,
                                child: Text(category, overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (value) => setState(() => _calcCategory = value),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    decoration: cardDecoration(context: context),
                    child: Column(
                      children: [
                        _CalcRow(label: 'Наценка', value: AppFormats.percent(markup)),
                        const SizedBox(height: 8),
                        _CalcRow(
                          label: 'Продажная цена',
                          value: AppFormats.money(salePrice),
                          bold: true,
                          accent: true,
                        ),
                        const Divider(height: 16),
                        _CalcRow(
                          label: 'Чистая маржа',
                          value: AppFormats.money(margin),
                          bold: true,
                        ),
                        const SizedBox(height: 8),
                        _CalcRow(
                          label: 'Food-cost',
                          value: AppFormats.percent(foodCost, decimals: 2),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Расчёт по текущим значениям наценок выше (до сохранения).',
                    style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _SettingsCard(
                title: 'Оформление',
                children: [
                  Text(
                    'Тема применяется сразу и сохраняется на этом устройстве.',
                    style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Системная'),
                        selected: _themeMode == kThemeModeSystem,
                        showCheckmark: false,
                        onSelected: _saving
                            ? null
                            : (_) => _onThemeModeChanged(kThemeModeSystem),
                      ),
                      ChoiceChip(
                        label: const Text('Светлая'),
                        selected: _themeMode == kThemeModeLight,
                        showCheckmark: false,
                        onSelected: _saving
                            ? null
                            : (_) => _onThemeModeChanged(kThemeModeLight),
                      ),
                      ChoiceChip(
                        label: const Text('Тёмная'),
                        selected: _themeMode == kThemeModeDark,
                        showCheckmark: false,
                        onSelected: _saving
                            ? null
                            : (_) => _onThemeModeChanged(kThemeModeDark),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const TeamSettingsTile(),
              const SizedBox(height: 8),
              const BrandingSettingsSection(),
              const SizedBox(height: 8),
              _SettingsCard(
                title: 'База данных',
                children: [
                  Text(
                    'ИИ разложит продукты из «Прочего» по категориям из настроек. '
                    'Названия отправляются в Gemini чанками по 60 штук, '
                    'категории сохраняются в локальной базе.',
                    style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _categorizing ? null : _autoCategorizeProducts,
                    icon: _categorizing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(LucideIcons.tags, size: 18),
                    label: Text(
                      _categorizing
                          ? 'Рассортировка…'
                          : 'Автоматически рассортировать продукты из «Прочего»',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const SyncSection(),
              const SizedBox(height: 8),
              const AboutAppTile(),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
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

class _CalcRow extends StatelessWidget {
  const _CalcRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.accent = false,
  });

  final String label;
  final String value;
  final bool bold;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium!.copyWith(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: AppTheme.number(
                bold ? AppTheme.total(context) : theme.textTheme.bodyMedium!,
                bold: bold,
              ).copyWith(
                fontSize: bold ? 15 : 13.5,
                color: accent ? c.accent : c.textPrimary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
