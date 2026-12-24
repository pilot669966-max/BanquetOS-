import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database_service.dart';
import '../../models/app_settings.dart';
import '../../models/banquet_order.dart';
import '../../models/menu_template.dart';
import '../../models/product.dart';
import '../../models/recipe.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import '../../utils/quick_estimate.dart';
import '../../widgets/banquet_pattern_background.dart';
import '../banquet_screen.dart';
import '../order_form_sheet.dart';
import 'quick_estimate_line_tile.dart';

/// Быстрый калькулятор сметы по шаблону меню.
class QuickEstimateScreen extends StatefulWidget {
  const QuickEstimateScreen({super.key, this.initialTemplateId});

  final String? initialTemplateId;

  @override
  State<QuickEstimateScreen> createState() => _QuickEstimateScreenState();
}

class _QuickEstimateScreenState extends State<QuickEstimateScreen> {
  late final TextEditingController _guestsCtrl;
  List<MenuTemplate> _templates = const [];
  Map<String, Recipe> _recipes = const {};
  Map<String, Product> _products = const {};
  late AppSettings _settings;
  String? _templateId;
  List<QuickEstimateLine> _lines = const [];
  int _skippedCount = 0;
  final Map<int, double> _manualPrices = {};

  @override
  void initState() {
    super.initState();
    final db = DatabaseService.instance;
    _templates = db.getMenuTemplates();
    _recipes = {for (final r in db.getRecipes()) r.id: r};
    _products = {for (final p in db.getProducts()) p.id: p};
    _settings = db.getSettings();
    MenuTemplate? template;
    for (final item in _templates) {
      if (item.id == widget.initialTemplateId) {
        template = item;
        break;
      }
    }
    template ??= _templates.isNotEmpty ? _templates.first : null;
    _templateId = template?.id;
    final base = template?.baseGuestsCount ?? 1;
    _guestsCtrl = TextEditingController(text: '${base > 0 ? base : 1}');
    _recalculate(resetPrices: true);
  }

  @override
  void dispose() {
    _guestsCtrl.dispose();
    super.dispose();
  }

  MenuTemplate? get _template {
    for (final template in _templates) {
      if (template.id == _templateId) return template;
    }
    return null;
  }

  int get _guests => int.tryParse(_guestsCtrl.text.trim()) ?? 0;

  void _recalculate({bool resetPrices = false}) {
    if (resetPrices) _manualPrices.clear();
    final template = _template;
    if (template == null) {
      _lines = const [];
      _skippedCount = 0;
      return;
    }
    final lines = quickEstimateLinesFromTemplate(
      template: template,
      guestCount: _guests,
      recipes: _recipes,
      products: _products,
      settings: _settings,
    );
    for (var i = 0; i < lines.length; i++) {
      final price = _manualPrices[i];
      if (price != null) lines[i] = lines[i].copyWith(pricePerPortion: price);
    }
    _lines = lines;
    _skippedCount = template.items
        .where((item) => !_recipes.containsKey(item.recipeId))
        .length;
  }

  void _selectTemplate(String? id) {
    if (id == null || id == _templateId) return;
    setState(() {
      _templateId = id;
      final base = _template?.baseGuestsCount ?? 0;
      _guestsCtrl.text = '${base > 0 ? base : 1}';
      _recalculate(resetPrices: true);
    });
  }

  void _onGuestsChanged(String _) => setState(_recalculate);

  void _updatePortions(int index, double value) {
    if (index < 0 || index >= _lines.length) return;
    setState(() {
      _lines = [..._lines]..[index] = _lines[index].copyWith(portions: value);
    });
  }

  void _updatePrice(int index, double value) {
    if (index < 0 || index >= _lines.length) return;
    setState(() {
      _manualPrices[index] = value;
      _lines = [..._lines]
        ..[index] = _lines[index].copyWith(pricePerPortion: value);
    });
  }

  Future<void> _toOrder() async {
    final guests = _guests;
    if (guests < 1 || _lines.isEmpty) return;
    final draft = BanquetOrder(
      id: newId(),
      customer: '',
      guestCount: guests,
      eventDate: DateTime.now(),
      status: OrderStatus.newOrder,
      dishes: [
        for (final line in _lines)
          OrderDish(
            recipeId: line.recipeId,
            dishName: line.dishName,
            yieldGrams: line.yieldGrams,
            portions: line.portions,
            pricePerPortion: line.pricePerPortion,
          ),
      ],
    );
    final created = await showOrderFormSheet(context, draft: draft);
    if (!mounted || !created) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Заказ создан')));
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BanquetScreen(orderId: draft.id),
    ));
  }

  Widget _buildControls() {
    final template = _template;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String>(
            key: ValueKey('template-$_templateId'),
            initialValue: _templateId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Шаблон меню'),
            items: [
              for (final item in _templates)
                DropdownMenuItem(
                  value: item.id,
                  child: Text(
                    '${item.name} · ${item.items.length} блюд',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: _selectTemplate,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _guestsCtrl,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Количество гостей',
              helperText: (template?.baseGuestsCount ?? 0) > 0
                  ? 'Шаблон рассчитан на '
                      '${AppFormats.guests(template!.baseGuestsCount)}'
                  : 'Базовое число гостей шаблона не задано',
            ),
            onChanged: _onGuestsChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(bool canOrder) {
    final c = AppThemeColors.of(context);
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        decoration: BoxDecoration(
          color: c.card.withValues(alpha: 0.94),
          border: Border(top: BorderSide(color: c.cardBorder)),
        ),
        child: SizedBox(
          width: double.infinity,
          height: kMinTouchTarget,
          child: FilledButton.icon(
            onPressed: canOrder ? _toOrder : null,
            icon: const Icon(LucideIcons.clipboardList, size: 18),
            label: const Text('В заказ'),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canOrder = _guests >= 1 && _lines.isNotEmpty;
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Быстрый калькулятор сметы')),
        body: _templates.isEmpty
            ? const Center(
                child: QuickEstimateEmptyMessage(
                  icon: LucideIcons.bookOpen,
                  title: 'Нет шаблонов меню',
                  subtitle: 'Создайте шаблон меню, чтобы рассчитать смету.',
                ),
              )
            : Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                      children: [
                        _buildControls(),
                        if (_skippedCount > 0) ...[
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: c.accentWarm.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(kRadiusButton),
                            ),
                            child: Row(
                              children: [
                                Icon(LucideIcons.alertTriangle, size: 18, color: c.accentWarm),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Пропущено блюд: $_skippedCount — '
                                    'рецепты не найдены в базе.',
                                    style: theme.textTheme.bodySmall
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (_lines.isEmpty)
                          const QuickEstimateEmptyMessage(
                            icon: LucideIcons.chefHat,
                            title: 'В шаблоне нет валидных рецептов',
                            subtitle: 'Добавьте в шаблон блюда '
                                'с существующими рецептами.',
                          )
                        else ...[
                          const SizedBox(height: 16),
                          for (var i = 0; i < _lines.length; i++) ...[
                            if (i > 0) const SizedBox(height: 8),
                            QuickEstimateLineTile(
                              key: ValueKey('$_templateId-$i'),
                              line: _lines[i],
                              onPortionsChanged: (value) =>
                                  _updatePortions(i, value),
                              onPriceChanged: (value) => _updatePrice(i, value),
                            ),
                          ],
                          const SizedBox(height: 16),
                          QuickEstimateSummaryCard(lines: _lines),
                        ],
                      ],
                    ),
                  ),
                  _buildBottomBar(canOrder),
                ],
              ),
      ),
    );
  }
}
