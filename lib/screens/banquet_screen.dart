import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../models/recipe.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'order_form_sheet.dart';
import 'purchase_list_screen.dart';

/// Экран 1.1: «Меню банкета (Смета)» — блюда заказа с ручной правкой
/// выхода, порций и цены, итоговая карточка и список закупки (SPEC.md, этап 4).
class BanquetScreen extends StatefulWidget {
  const BanquetScreen({super.key, required this.orderId});

  final String orderId;

  @override
  State<BanquetScreen> createState() => _BanquetScreenState();
}

/// Контроллеры числовых полей блюда в смете.
class _DishControllers {
  _DishControllers(OrderDish dish)
      : yieldCtrl = TextEditingController(text: AppFormats.number(dish.yieldGrams)),
        portionsCtrl = TextEditingController(text: AppFormats.number(dish.portions)),
        priceCtrl = TextEditingController(text: AppFormats.number(dish.pricePerPortion, decimals: 2));

  final TextEditingController yieldCtrl;
  final TextEditingController portionsCtrl;
  final TextEditingController priceCtrl;

  void dispose() {
    yieldCtrl.dispose();
    portionsCtrl.dispose();
    priceCtrl.dispose();
  }
}

class _BanquetScreenState extends State<BanquetScreen> {
  BanquetOrder? _order;
  final Map<OrderDish, _DishControllers> _controllers = {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _reload() {
    final old = _controllers.values.toList();
    _controllers.clear();
    final order = DatabaseService.instance.getOrder(widget.orderId);
    _order = order;
    if (order != null) {
      for (final dish in order.dishes) {
        _controllers[dish] = _DishControllers(dish);
      }
    }
    // Старые контроллеры освобождаем после кадра, когда TextField перестроены.
    if (old.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final c in old) {
          c.dispose();
        }
      });
    }
  }

  Future<void> _save() async {
    final order = _order;
    if (order != null) await DatabaseService.instance.saveOrder(order);
  }

  void _changeStatus(OrderStatus status) {
    setState(() => _order!.status = status);
    _save();
  }

  Future<void> _editOrder() async {
    final saved = await showOrderFormSheet(context, order: _order);
    if (saved && mounted) setState(_reload);
  }

  Future<void> _deleteOrder() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить заказ?'),
        content: const Text('Заказ и его смета будут удалены безвозвратно.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await DatabaseService.instance.deleteOrder(widget.orderId);
    if (mounted) Navigator.of(context).pop();
  }

  void _addDish(Recipe recipe) {
    final order = _order!;
    final dish = OrderDish(
      recipeId: recipe.id,
      dishName: recipe.name,
      yieldGrams: recipe.yieldGrams,
      portions: order.guestCount > 0 ? order.guestCount.toDouble() : 1,
      pricePerPortion: recipe.salePrice,
    );
    setState(() {
      order.dishes.add(dish);
      _controllers[dish] = _DishControllers(dish);
    });
    _save();
  }

  void _removeDish(OrderDish dish) {
    final controllers = _controllers.remove(dish);
    setState(() => _order!.dishes.remove(dish));
    _save();
    if (controllers != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => controllers.dispose());
    }
  }

  /// Выбор блюда из «Кулинарной книги» с живым поиском (bottom-sheet).
  Future<void> _pickDish() async {
    final searchCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        var query = '';
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final recipes = DatabaseService.instance.getRecipes().where((r) =>
                query.isEmpty || r.name.toLowerCase().contains(query)).toList();
            final addedIds = _order!.dishes.map((d) => d.recipeId).toSet();
            return Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.65,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                      child: TextField(
                        controller: searchCtrl,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        onChanged: (value) =>
                            setSheetState(() => query = value.trim().toLowerCase()),
                        decoration: InputDecoration(
                          hintText: 'Поиск блюда в кулинарной книге',
                          prefixIcon: const Icon(LucideIcons.search, size: 18),
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Очистить',
                                  icon: const Icon(LucideIcons.x, size: 18),
                                  onPressed: () {
                                    searchCtrl.clear();
                                    setSheetState(() => query = '');
                                  },
                                ),
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: recipes.isEmpty
                          ? Center(
                              child: Text(
                                'Ничего не найдено',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              itemCount: recipes.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1, indent: 12, endIndent: 12),
                              itemBuilder: (ctx, index) {
                                final recipe = recipes[index];
                                final added = addedIds.contains(recipe.id);
                                return ListTile(
                                  title: Text(
                                    recipe.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${recipe.category.label} · '
                                    'Выход ${AppFormats.number(recipe.yieldGrams)} г · '
                                    '${AppFormats.money(recipe.salePrice)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.number(
                                      Theme.of(ctx).textTheme.bodySmall!,
                                    ).copyWith(fontSize: 11.5),
                                  ),
                                  trailing: Icon(
                                    added ? LucideIcons.check : LucideIcons.plus,
                                    size: 18,
                                    color: added ? AppColors.accent : AppColors.textSecondary,
                                  ),
                                  onTap: () {
                                    _addDish(recipe);
                                    setSheetState(() {});
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(content: Text('Добавлено: ${recipe.name}')),
                                    );
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    searchCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final order = _order;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Меню банкета'),
        actions: [
          IconButton(
            tooltip: 'Параметры заказа',
            icon: const Icon(LucideIcons.pencil, size: 18),
            onPressed: order == null ? null : _editOrder,
          ),
          IconButton(
            tooltip: 'Удалить заказ',
            icon: const Icon(LucideIcons.trash2, size: 18),
            onPressed: order == null ? null : _deleteOrder,
          ),
        ],
      ),
      body: order == null
          ? Center(
              child: Text('Заказ не найден', style: Theme.of(context).textTheme.bodySmall),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              children: [
                _HeaderCard(order: order, onStatusChanged: _changeStatus),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _pickDish,
                    icon: const Icon(LucideIcons.plus, size: 16),
                    label: const Text('Добавить блюдо'),
                  ),
                ),
                const SizedBox(height: 8),
                if (order.dishes.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: cardDecoration(),
                    child: Text(
                      'Смета пуста. Добавьте блюда из кулинарной книги.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                else
                  for (var i = 0; i < order.dishes.length; i++) ...[
                    _DishCard(
                      index: i + 1,
                      dish: order.dishes[i],
                      controllers: _controllers[order.dishes[i]]!,
                      onChanged: () {
                        setState(() {});
                        _save();
                      },
                      onRemove: () => _removeDish(order.dishes[i]),
                    ),
                    const SizedBox(height: 6),
                  ],
                _TotalsCard(order: order),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => PurchaseListScreen(order: order)),
                    ),
                    icon: const Icon(LucideIcons.shoppingCart, size: 18),
                    label: const Text('Список закупки продуктов'),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Шапка сметы: заказчик, гости, дата и смена статуса.
class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.order, required this.onStatusChanged});

  final BanquetOrder order;
  final ValueChanged<OrderStatus> onStatusChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            order.customer.isEmpty ? 'Без заказчика' : order.customer,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '${AppFormats.guests(order.guestCount)} · ${AppFormats.date(order.eventDate)}',
            style: AppTheme.number(theme.textTheme.bodySmall!),
          ),
          const SizedBox(height: 8),
          PopupMenuButton<OrderStatus>(
            tooltip: 'Сменить статус',
            onSelected: onStatusChanged,
            itemBuilder: (ctx) => [
              for (final status in OrderStatus.values)
                PopupMenuItem(
                  value: status,
                  child: Text(
                    status.labelWithPercent(order.prepaymentPercent),
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
            ],
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppTheme.statusBadgeWidget(
                  order.status,
                  label: order.status.labelWithPercent(order.prepaymentPercent),
                ),
                const SizedBox(width: 4),
                const Icon(LucideIcons.chevronDown, size: 14),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Компактная карточка блюда в смете: №, наименование, ручная правка
/// выхода/порций/цены, авторасчёт веса и суммы позиции.
class _DishCard extends StatelessWidget {
  const _DishCard({
    required this.index,
    required this.dish,
    required this.controllers,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final OrderDish dish;
  final _DishControllers controllers;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fieldStyle = AppTheme.number(theme.textTheme.bodyMedium!).copyWith(fontSize: 13);
    const fieldDecoration = InputDecoration(
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '$index.',
                style: AppTheme.number(theme.textTheme.bodySmall!),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  dish.dishName.isEmpty ? 'Без названия' : dish.dishName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Убрать блюдо',
                visualDensity: VisualDensity.compact,
                icon: const Icon(LucideIcons.trash2, size: 16),
                onPressed: onRemove,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controllers.yieldCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: fieldStyle,
                    decoration: fieldDecoration.copyWith(labelText: 'Выход, г'),
                    onChanged: (value) {
                      dish.yieldGrams = parseDecimal(value) ?? 0;
                      onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: controllers.portionsCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: fieldStyle,
                    decoration: fieldDecoration.copyWith(labelText: 'Порции'),
                    onChanged: (value) {
                      dish.portions = parseDecimal(value) ?? 0;
                      onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: controllers.priceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: fieldStyle,
                    decoration: fieldDecoration.copyWith(labelText: 'Цена, BYN'),
                    onChanged: (value) {
                      dish.pricePerPortion = parseDecimal(value) ?? 0;
                      onChanged();
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              children: [
                Text(
                  'Вес: ${AppFormats.kg(dish.totalWeightKg)}',
                  style: AppTheme.number(theme.textTheme.bodySmall!).copyWith(fontSize: 12),
                ),
                const Spacer(),
                Text(
                  'Сумма: ${AppFormats.money(dish.total)}',
                  style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                      .copyWith(fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Итоговая карточка: общий вес, сумма, предоплата и остаток к доплате.
class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.order});

  final BanquetOrder order;

  @override
  Widget build(BuildContext context) {
    final prepayLabel = order.prepaymentAmount > 0
        ? 'Предоплата (фикс.)'
        : 'Предоплата (${AppFormats.percent(order.prepaymentPercent)})';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(),
      child: Column(
        children: [
          _TotalRow(label: 'Общий вес банкета', value: AppFormats.kg(order.totalWeightKg)),
          const SizedBox(height: 6),
          _TotalRow(
            label: 'Итоговая сумма',
            value: AppFormats.money(order.totalAmount),
            valueStyle: AppTheme.total(context),
          ),
          const SizedBox(height: 6),
          _TotalRow(label: prepayLabel, value: AppFormats.money(order.prepaymentSum)),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1),
          ),
          _TotalRow(
            label: 'Остаток к доплате',
            value: AppFormats.money(order.remainder),
            valueStyle: AppTheme.total(context).copyWith(color: AppColors.accent),
          ),
        ],
      ),
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow({required this.label, required this.value, this.valueStyle});

  final String label;
  final String value;
  final TextStyle? valueStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(label, style: theme.textTheme.bodyMedium),
        ),
        Text(
          value,
          style: valueStyle ?? AppTheme.number(theme.textTheme.bodyMedium!),
        ),
      ],
    );
  }
}
