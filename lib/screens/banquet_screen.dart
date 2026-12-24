import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../models/menu_template.dart';
import '../models/recipe.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';
import '../theme/app_text_styles.dart';
import '../utils/formatters.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/duplicate_order_sheet.dart';
import '../widgets/order_extra_expenses_section.dart';
import 'banquet_estimate_preview_screen.dart';
import 'kitchen_task_preview_screen.dart';
import 'order_form_sheet.dart';
import 'prep_list_screen.dart';
import 'purchase_list_screen.dart';

/// Экран 1.1: «Меню банкета (Смета)» — блюда заказа с ручной правкой
/// выхода, порций и цены, итоговая карточка и список закупки (SPEC.md, этап 4).
class BanquetScreen extends StatefulWidget {
  const BanquetScreen({super.key, required this.orderId});

  final String orderId;

  @override
  State<BanquetScreen> createState() => _BanquetScreenState();
}

class _BanquetScreenState extends State<BanquetScreen> {
  BanquetOrder? _order;
  bool _statusSaving = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _order = DatabaseService.instance.getOrder(widget.orderId);
  }

  /// Проверка права на изменение заказов с понятным сообщением.
  bool _canEditOrders() {
    if (RoleService.instance.canEditOrders) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Недостаточно прав для изменения заказов'),
      ),
    );
    return false;
  }

  Future<void> _save() async {
    if (!_canEditOrders()) return;
    final order = _order;
    if (order != null) await DatabaseService.instance.saveOrder(order);
  }

  Future<void> _changeStatus(OrderStatus status) async {
    final order = _order;
    if (order == null || _statusSaving) return;
    if (!_canEditOrders()) return;
    final previous = order.status;
    if (previous == status) return;
    setState(() {
      order.status = status;
      _statusSaving = true;
    });
    try {
      await _save();
    } catch (e) {
      if (mounted) {
        setState(() => order.status = previous);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось сохранить статус: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _statusSaving = false);
    }
  }

  Future<void> _editOrder() async {
    if (!_canEditOrders()) return;
    final saved = await showOrderFormSheet(context, order: _order);
    if (saved && mounted) setState(_reload);
  }

  /// Создаёт копию заказа с новой датой и числом гостей и открывает её.
  Future<void> _duplicateOrder() async {
    final order = _order;
    if (order == null) return;
    if (!_canEditOrders()) return;
    final copy = await showDuplicateOrderSheet(context, source: order);
    if (!mounted || copy == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BanquetScreen(orderId: copy.id),
      ),
    );
  }

  /// Выбор формата экспорта: коммерческое предложение клиенту или задание кухне.
  Future<void> _openShareSheet() async {
    final format = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => const _ShareFormatSheet(),
    );
    if (format == null || !mounted) return;
    if (format == 'client') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BanquetEstimatePreviewScreen(orderId: widget.orderId),
        ),
      );
    } else if (format == 'kitchen') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => KitchenTaskPreviewScreen(orderId: widget.orderId),
        ),
      );
    }
    if (mounted) setState(_reload);
  }

  Future<void> _deleteOrder() async {
    if (!_canEditOrders()) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = AppThemeColors.of(ctx);
        return AlertDialog(
          title: const Text('Удалить заказ?'),
          content: const Text('Заказ и его смета будут удалены безвозвратно.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: TextButton.styleFrom(foregroundColor: c.danger),
              child: const Text('Удалить'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await DatabaseService.instance.deleteOrder(widget.orderId);
    if (mounted) Navigator.of(context).pop();
  }

  /// Сохранение текущего меню заказа как шаблона (без данных клиента
  /// и допрасходов).
  Future<void> _saveAsTemplate() async {
    final order = _order;
    if (order == null) return;
    final result = await showDialog<({String name, String tag})>(
      context: context,
      // Имя заказчика не подставляем, чтобы данные клиента не попадали в шаблон.
      builder: (_) => const _SaveTemplateDialog(
        initialName: 'Шаблон банкета',
      ),
    );
    if (result == null || !mounted) return;
    final templateId = newId();
    final template = MenuTemplate(
      id: templateId,
      name: result.name,
      tag: result.tag,
      baseGuestsCount: order.guestCount,
      items: [
        for (final dish in order.dishes)
          MenuTemplateItem(
            id: newId(),
            templateId: templateId,
            recipeId: dish.recipeId,
            basePortions: dish.portions,
          ),
      ],
    );
    try {
      await DatabaseService.instance.saveMenuTemplate(template);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Шаблон «${result.name}» сохранён')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить шаблон')),
      );
    }
  }

  void _addDish(Recipe recipe, double portions) {
    if (!_canEditOrders()) return;
    final order = _order!;
    final dish = OrderDish(
      recipeId: recipe.id,
      dishName: recipe.name,
      yieldGrams: recipe.outputWeightGrams,
      portions: portions,
      pricePerPortion: recipe.salePrice,
    );
    setState(() => order.dishes.add(dish));
    _save();
  }

  void _removeDish(OrderDish dish) {
    if (!_canEditOrders()) return;
    setState(() => _order!.dishes.remove(dish));
    _save();
  }

  Future<void> _addExtraExpense() async {
    if (!_canEditOrders()) return;
    final expense = await showOrderExtraExpenseSheet(context);
    if (expense == null || !mounted) return;
    setState(() => _order!.extraExpenses.add(expense));
    await _save();
  }

  Future<void> _editExtraExpense(OrderExtraExpense expense) async {
    if (!_canEditOrders()) return;
    final updated = await showOrderExtraExpenseSheet(
      context,
      expense: expense,
    );
    if (updated == null || !mounted) return;
    final list = _order!.extraExpenses;
    final index = list.indexWhere((e) => e.id == expense.id);
    if (index < 0) return;
    setState(() => list[index] = updated);
    await _save();
  }

  Future<void> _deleteExtraExpense(OrderExtraExpense expense) async {
    if (!_canEditOrders()) return;
    setState(() => _order!.extraExpenses.removeWhere((e) => e.id == expense.id));
    await _save();
  }

  /// Контекстное меню блюда: количество порций, правка выхода/цены
  /// или удаление блюда из сметы.
  Future<void> _openDishMenu(OrderDish dish) async {
    if (!_canEditOrders()) return;
    final remove = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DishMenuSheet(
        dish: dish,
        guestCount: _order?.guestCount ?? 0,
        onChanged: () {
          if (mounted) setState(() {});
          _save();
        },
      ),
    );
    if (remove == true && mounted) _removeDish(dish);
  }

  /// Выбор блюда из «Кулинарной книги» (bottom-sheet), затем выбор
  /// количества блюд (порций) во втором контекстном меню.
  Future<void> _pickDish() async {
    if (!_canEditOrders()) return;
    final recipe = await showModalBottomSheet<Recipe>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DishPickerSheet(order: _order!),
    );
    if (recipe == null || !mounted) return;
    final order = _order!;
    final initialPortions = order.guestCount > 0 ? order.guestCount.toDouble() : 1.0;
    final portions = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _DishQuantitySheet(
        recipe: recipe,
        initialPortions: initialPortions,
        guestCount: order.guestCount,
      ),
    );
    if (portions == null || portions <= 0 || !mounted) return;
    _addDish(recipe, portions);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Добавлено: ${recipe.name} · ${AppFormats.number(portions)} порц.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final order = _order;
    final c = AppThemeColors.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('Меню банкета'),
        actions: [
          IconButton(
            tooltip: 'Поделиться',
            icon: const Icon(LucideIcons.share2, size: 18),
            onPressed: order == null ? null : _openShareSheet,
          ),
          // Удаление и параметры вынесены в меню, чтобы заголовок
          // «Меню банкета» не обрезался на узких экранах.
          PopupMenuButton<String>(
            tooltip: 'Действия с заказом',
            enabled: order != null,
            icon: const Icon(LucideIcons.moreVertical, size: 18),
            onSelected: (value) {
              if (value == 'edit') {
                _editOrder();
              } else if (value == 'duplicate') {
                _duplicateOrder();
              } else if (value == 'template') {
                _saveAsTemplate();
              } else if (value == 'delete') {
                _deleteOrder();
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'edit',
                child: Text('Параметры заказа'),
              ),
              const PopupMenuItem(
                value: 'duplicate',
                child: Text('Повторить банкет'),
              ),
              const PopupMenuItem(
                value: 'template',
                child: Text('Сохранить как шаблон'),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Text(
                  'Удалить заказ',
                  style: TextStyle(color: c.danger),
                ),
              ),
            ],
          ),
        ],
      ),
          body: order == null
              ? Center(
                  child: Text(
                    'Заказ не найден',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                  children: [
                    _HeaderCard(
                      order: order,
                      onStatusChanged: _changeStatus,
                      enabled: !_statusSaving,
                    ),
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
                        decoration: cardDecoration(context: context),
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
                          onTap: () => _openDishMenu(order.dishes[i]),
                        ),
                        const SizedBox(height: 6),
                      ],
                    OrderExtraExpensesSection(
                      order: order,
                      onAdd: _addExtraExpense,
                      onEdit: _editExtraExpense,
                      onDelete: _deleteExtraExpense,
                    ),
                  ],
                ),
        // Итоги и переход к закупке закреплены снизу и не уезжают при прокрутке.
        bottomNavigationBar: order == null
            ? null
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: c.card,
                  border: Border(
                    top: BorderSide(color: c.cardBorder, width: 1),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _TotalsCard(order: order),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    PrepListScreen(orderId: order.id),
                              ),
                            ),
                            icon: const Icon(
                              LucideIcons.clipboardList,
                              size: 18,
                            ),
                            label: const Text('Чек-лист заготовок'),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => PurchaseListScreen(order: order),
                              ),
                            ),
                            icon: const Icon(LucideIcons.shoppingCart, size: 18),
                            label: const Text('Список закупки продуктов'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Диалог сохранения меню как шаблона: название и тег.
class _SaveTemplateDialog extends StatefulWidget {
  const _SaveTemplateDialog({required this.initialName});

  final String initialName;

  @override
  State<_SaveTemplateDialog> createState() => _SaveTemplateDialogState();
}

class _SaveTemplateDialogState extends State<_SaveTemplateDialog> {
  late final TextEditingController _nameCtrl;
  String _tag = kMenuTemplateTags.first;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Укажите название шаблона');
      return;
    }
    Navigator.of(context).pop((name: name, tag: _tag));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Сохранить как шаблон'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'Название',
              errorText: _error,
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 12),
          Text('Тег', style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in kMenuTemplateTags)
                ChoiceChip(
                  label: Text(tag),
                  selected: _tag == tag,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _tag = tag),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: _submit,
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

/// Шторка выбора блюда из «Кулинарной книги». Контроллер поиска живёт
/// в State и освобождается после завершения анимации закрытия шторки.
class _DishPickerSheet extends StatefulWidget {
  const _DishPickerSheet({required this.order});

  final BanquetOrder order;

  @override
  State<_DishPickerSheet> createState() => _DishPickerSheetState();
}

class _DishPickerSheetState extends State<_DishPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final recipes = DatabaseService.instance
        .getRecipes()
        .where((r) => _query.isEmpty || r.name.toLowerCase().contains(_query))
        .toList();
    final addedIds = widget.order.dishes.map((d) => d.recipeId).toSet();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.65,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: 'Поиск блюда в кулинарной книге',
                  prefixIcon: const Icon(LucideIcons.search, size: 18),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить',
                          icon: const Icon(LucideIcons.x, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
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
                        style: Theme.of(context).textTheme.bodySmall,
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
                            '${recipe.category} · '
                            'Выход ${AppFormats.number(recipe.outputWeightGrams)} г · '
                            '${AppFormats.money(recipe.salePrice)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.number(
                              Theme.of(ctx).textTheme.bodySmall!,
                            ).copyWith(fontSize: 12.5),
                          ),
                          trailing: Icon(
                            added ? LucideIcons.check : LucideIcons.plus,
                            size: 18,
                            color: added ? c.accent : c.textSecondary,
                          ),
                          onTap: () {
                            FocusManager.instance.primaryFocus?.unfocus();
                            Navigator.of(context).pop(recipe);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Шапка сметы: заказчик, гости, дата и смена статуса.
class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.order,
    required this.onStatusChanged,
    this.enabled = true,
  });

  final BanquetOrder order;
  final ValueChanged<OrderStatus> onStatusChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(context: context),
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
            enabled: enabled,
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

/// Компактная карточка блюда в смете: №, наименование, порции, выход,
/// цена и сумма позиции. Нажатие открывает контекстное меню блюда.
class _DishCard extends StatelessWidget {
  const _DishCard({
    required this.index,
    required this.dish,
    required this.onTap,
  });

  final int index;
  final OrderDish dish;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final detailsStyle = AppTheme.number(theme.textTheme.bodySmall!).copyWith(fontSize: 12);
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusCard),
        side: BorderSide(color: c.cardBorder, width: 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('$index.', style: detailsStyle),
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
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      children: [
                        Text('Порций: ${AppFormats.number(dish.portions)}', style: detailsStyle),
                        Text('Выход: ${AppFormats.grams(dish.yieldGrams)}', style: detailsStyle),
                        Text('Цена: ${AppFormats.money(dish.pricePerPortion)}', style: detailsStyle),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Вес: ${AppFormats.kg(dish.totalWeightKg)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: detailsStyle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Сумма: ${AppFormats.money(dish.total)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                                .copyWith(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                LucideIcons.chevronRight,
                size: 18,
                color: c.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Второе контекстное меню после выбора блюда: количество блюд (порций)
/// перед добавлением в смету. Возвращает выбранное число порций.
class _DishQuantitySheet extends StatefulWidget {
  const _DishQuantitySheet({
    required this.recipe,
    required this.initialPortions,
    required this.guestCount,
  });

  final Recipe recipe;
  final double initialPortions;
  final int guestCount;

  @override
  State<_DishQuantitySheet> createState() => _DishQuantitySheetState();
}

class _DishQuantitySheetState extends State<_DishQuantitySheet> {
  late final TextEditingController _portionsCtrl;
  late double _portions;

  @override
  void initState() {
    super.initState();
    _portions = widget.initialPortions > 0 ? widget.initialPortions : 1;
    _portionsCtrl = TextEditingController(text: AppFormats.number(_portions));
  }

  @override
  void dispose() {
    _portionsCtrl.dispose();
    super.dispose();
  }

  void _close([double? portions]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(portions);
  }

  void _setPortions(double value) {
    final next = value.isFinite && value > 0 ? value : 0.0;
    _portions = next;
    final text = AppFormats.number(next);
    _portionsCtrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final recipe = widget.recipe;
    final totalWeightKg = recipe.outputWeightGrams * _portions / 1000;
    final totalSum = recipe.salePrice * _portions;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Количество блюд',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    icon: const Icon(LucideIcons.x, size: 18),
                    onPressed: () => _close(),
                  ),
                ],
              ),
              Text(
                recipe.name,
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                '${recipe.category} · '
                'Выход ${AppFormats.number(recipe.outputWeightGrams)} г · '
                '${AppFormats.money(recipe.salePrice)}',
                style: AppTheme.number(theme.textTheme.bodySmall!).copyWith(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              Text('Количество порций', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              Container(
                decoration: BoxDecoration(
                  color: c.card,
                  borderRadius: BorderRadius.circular(kRadiusButton),
                  border: Border.fromBorderSide(
                    BorderSide(color: c.cardBorder, width: 1),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Меньше',
                      icon: const Icon(LucideIcons.minus, size: 18),
                      onPressed: _portions > 0 ? () => _setPortions(_portions - 1) : null,
                    ),
                    Expanded(
                      child: TextField(
                        controller: _portionsCtrl,
                        autofocus: true,
                        textAlign: TextAlign.center,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: AppTheme.number(theme.textTheme.titleMedium!),
                        decoration: const InputDecoration(
                          isDense: true,
                          filled: false,
                          constraints: BoxConstraints(minHeight: 0),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(vertical: 10),
                        ),
                        onChanged: (value) {
                          final parsed = parseDecimal(value) ?? 0;
                          setState(() => _portions = parsed < 0 ? 0 : parsed);
                        },
                      ),
                    ),
                    IconButton(
                      tooltip: 'Больше',
                      icon: const Icon(LucideIcons.plus, size: 18),
                      onPressed: () => _setPortions(_portions + 1),
                    ),
                  ],
                ),
              ),
              if (widget.guestCount > 0) ...[
                const SizedBox(height: 6),
                ActionChip(
                  label: Text('По числу гостей: ${widget.guestCount}'),
                  onPressed: () => _setPortions(widget.guestCount.toDouble()),
                ),
              ],
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: cardDecoration(context: context),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Вес: ${AppFormats.kg(totalWeightKg)}',
                        style: AppTheme.number(theme.textTheme.bodySmall!)
                            .copyWith(fontSize: 12),
                      ),
                    ),
                    Text(
                      'Сумма: ${AppFormats.money(totalSum)}',
                      style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                          .copyWith(fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _close(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(kMinTouchTarget),
                      ),
                      child: const Text('Отмена'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _portions > 0
                          ? () => _close(_portions)
                          : null,
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(kMinTouchTarget),
                      ),
                      icon: const Icon(LucideIcons.plus, size: 16),
                      label: const Text('Добавить'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Контекстное меню блюда (bottom-sheet): выбор количества порций,
/// ручная правка выхода/цены и удаление блюда из сметы.
class _DishMenuSheet extends StatefulWidget {
  const _DishMenuSheet({
    required this.dish,
    required this.guestCount,
    required this.onChanged,
  });

  final OrderDish dish;
  final int guestCount;
  final VoidCallback onChanged;

  @override
  State<_DishMenuSheet> createState() => _DishMenuSheetState();
}

class _DishMenuSheetState extends State<_DishMenuSheet> {
  late final TextEditingController _yieldCtrl;
  late final TextEditingController _portionsCtrl;
  late final TextEditingController _priceCtrl;

  @override
  void initState() {
    super.initState();
    final dish = widget.dish;
    _yieldCtrl = TextEditingController(text: AppFormats.number(dish.yieldGrams));
    _portionsCtrl = TextEditingController(text: AppFormats.number(dish.portions));
    _priceCtrl = TextEditingController(text: AppFormats.number(dish.pricePerPortion, decimals: 2));
  }

  @override
  void dispose() {
    _yieldCtrl.dispose();
    _portionsCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  void _close([bool? remove]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(remove);
  }

  void _setPortions(double value) {
    final next = value.isFinite && value > 0 ? value : 0.0;
    widget.dish.portions = next;
    final text = AppFormats.number(next);
    _portionsCtrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() {});
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final dish = widget.dish;
    final fieldStyle = AppTheme.number(theme.textTheme.bodyMedium!).copyWith(fontSize: 13);
    const fieldDecoration = InputDecoration(
      isDense: true,
      filled: false,
      constraints: BoxConstraints(minHeight: 0),
      contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      dish.dishName.isEmpty ? 'Без названия' : dish.dishName,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    icon: const Icon(LucideIcons.x, size: 18),
                    onPressed: () => _close(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('Количество блюд (порций)', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
              Container(
                decoration: BoxDecoration(
                  color: c.card,
                  borderRadius: BorderRadius.circular(kRadiusButton),
                  border: Border.fromBorderSide(
                    BorderSide(color: c.cardBorder, width: 1),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Меньше',
                      icon: const Icon(LucideIcons.minus, size: 18),
                      onPressed: dish.portions > 0
                          ? () => _setPortions(dish.portions - 1)
                          : null,
                    ),
                    Expanded(
                      child: TextField(
                        controller: _portionsCtrl,
                        textAlign: TextAlign.center,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: AppTheme.number(theme.textTheme.titleMedium!),
                        decoration: const InputDecoration(
                          isDense: true,
                          filled: false,
                          constraints: BoxConstraints(minHeight: 0),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(vertical: 10),
                        ),
                        onChanged: (value) {
                          final parsed = parseDecimal(value) ?? 0;
                          dish.portions = parsed < 0 ? 0 : parsed;
                          setState(() {});
                          widget.onChanged();
                        },
                      ),
                    ),
                    IconButton(
                      tooltip: 'Больше',
                      icon: const Icon(LucideIcons.plus, size: 18),
                      onPressed: () => _setPortions(dish.portions + 1),
                    ),
                  ],
                ),
              ),
              if (widget.guestCount > 0) ...[
                const SizedBox(height: 6),
                ActionChip(
                  label: Text('По числу гостей: ${widget.guestCount}'),
                  onPressed: () => _setPortions(widget.guestCount.toDouble()),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _yieldCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: fieldStyle,
                      decoration: fieldDecoration.copyWith(labelText: 'Выход, г'),
                      onChanged: (value) {
                        dish.yieldGrams = parseDecimal(value) ?? 0;
                        setState(() {});
                        widget.onChanged();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: fieldStyle,
                      decoration: fieldDecoration.copyWith(labelText: 'Цена, BYN'),
                      onChanged: (value) {
                        dish.pricePerPortion = parseDecimal(value) ?? 0;
                        setState(() {});
                        widget.onChanged();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: cardDecoration(context: context),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Вес: ${AppFormats.kg(dish.totalWeightKg)}',
                        style: AppTheme.number(theme.textTheme.bodySmall!)
                            .copyWith(fontSize: 12),
                      ),
                    ),
                    Text(
                      'Сумма: ${AppFormats.money(dish.total)}',
                      style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                          .copyWith(fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _close(true),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.danger,
                    side: BorderSide(color: c.danger),
                    minimumSize: const Size.fromHeight(kMinTouchTarget),
                  ),
                  icon: const Icon(LucideIcons.trash2, size: 16),
                  label: const Text('Убрать блюдо из меню'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Шторка выбора формата экспорта заказа.
class _ShareFormatSheet extends StatelessWidget {
  const _ShareFormatSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Поделиться заказом', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Выберите, какой документ подготовить.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            _ShareFormatTile(
              icon: LucideIcons.fileText,
              title: 'Коммерческое предложение (для клиента)',
              subtitle: 'Блюда, цены, итог, предоплата и остаток к доплате',
              onTap: () => Navigator.of(context).pop('client'),
            ),
            const SizedBox(height: 8),
            _ShareFormatTile(
              icon: LucideIcons.chefHat,
              title: 'Задание для кухни (для поваров)',
              subtitle: 'Блюда, порции, вес и раскладка ингредиентов без цен',
              onTap: () => Navigator.of(context).pop('kitchen'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareFormatTile extends StatelessWidget {
  const _ShareFormatTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusCard),
        side: BorderSide(color: c.cardBorder, width: 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: c.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium!.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(subtitle, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(LucideIcons.chevronRight, size: 18),
            ],
          ),
        ),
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
    final c = AppThemeColors.of(context);
    final prepayLabel = order.prepaymentAmount > 0
        ? 'Предоплата (фикс.)'
        : 'Предоплата (${AppFormats.percent(order.prepaymentPercent)})';
    return Column(
      children: [
        _TotalRow(label: 'Общий вес банкета', value: AppFormats.kg(order.totalWeightKg)),
        if (order.guestCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                '~${AppFormats.number(order.gramsPerGuest, decimals: 0)} г на гостя',
                style: AppTextStyles.weightAndMacros.copyWith(
                  color: c.textSecondary,
                ),
              ),
            ),
          ),
        const SizedBox(height: 6),
        if (order.extraExpenses.isNotEmpty) ...[
          _TotalRow(
            label: 'Блюда меню',
            value: AppFormats.money(order.dishesAmount),
          ),
          _TotalRow(
            label: 'Доп. расходы и логистика',
            value: AppFormats.money(order.extraExpensesClientTotal),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Divider(height: 1),
          ),
        ],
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
          valueStyle: AppTheme.total(context).copyWith(color: c.accent),
        ),
      ],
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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              value,
              style: valueStyle ?? AppTheme.number(theme.textTheme.bodyMedium!),
            ),
          ),
        ),
      ],
    );
  }
}
