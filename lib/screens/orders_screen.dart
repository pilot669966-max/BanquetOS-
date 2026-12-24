import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';
import '../theme/app_text_styles.dart';
import '../utils/formatters.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/duplicate_order_sheet.dart';
import '../widgets/empty_state_cta.dart';
import '../widgets/orders_dashboard.dart';
import 'banquet_screen.dart';
import 'calendar_screen.dart';
import 'estimates/quick_estimate_screen.dart';
import 'menu_templates_screen.dart';
import 'order_form_sheet.dart';
import 'orders/order_import_screen.dart';

/// Экран 1: «Заказы» — список банкетов с живым поиском по заказчику
/// и фильтром по статусам (SPEC.md, этап 4).
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  OrderStatus? _statusFilter;
  // Данные заказов читаются синхронно из Hive, skeleton не нужен.
  static const bool _dashboardLoading = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (mounted) setState(() {});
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

  Future<void> _duplicateOrder(BanquetOrder order) async {
    if (!_canEditOrders()) return;
    final copy = await showDuplicateOrderSheet(context, source: order);
    if (!mounted || copy == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Копия заказа создана на ${AppFormats.date(copy.eventDate)}',
        ),
      ),
    );
  }

  void _resetFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _statusFilter = null;
    });
  }

  Future<void> _openOrderForm([BanquetOrder? order]) async {
    if (!_canEditOrders()) return;
    final saved = await showOrderFormSheet(context, order: order);
    if (!mounted || !saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(order == null ? 'Заказ создан' : 'Заказ сохранён')),
    );
  }

  Future<void> _openOrderImport() async {
    if (!_canEditOrders()) return;
    final orderId = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const OrderImportScreen()),
    );
    if (!mounted || orderId == null || orderId.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Заказ создан из импорта')),
    );
  }

  void _openBanquet(BanquetOrder order) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => BanquetScreen(orderId: order.id)),
    );
  }

  void _openCalendar() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const CalendarScreen()),
    );
  }

  bool get _hasFilter => _query.isNotEmpty || _statusFilter != null;

  List<BanquetOrder> _visibleOrders() {
    return DatabaseService.instance.getOrders().where((o) {
      if (_statusFilter != null && o.status != _statusFilter) return false;
      if (_query.isEmpty) return true;
      return o.customer.toLowerCase().contains(_query);
    }).toList();
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Поиск по заказчику',
              prefixIcon: const Icon(LucideIcons.search, size: 18),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Очистить',
                      icon: const Icon(LucideIcons.x, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _openOrderForm(),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Новый заказ'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _openOrderImport,
              icon: const Icon(LucideIcons.fileUp, size: 18),
              label: const Text('Импорт заказа'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _StatusChip(
                  label: 'Все',
                  selected: _statusFilter == null,
                  onSelected: () => setState(() => _statusFilter = null),
                ),
                for (final status in OrderStatus.values) ...[
                  const SizedBox(width: 6),
                  _StatusChip(
                    label: status.label,
                    selected: _statusFilter == status,
                    onSelected: () => setState(
                      () => _statusFilter = _statusFilter == status ? null : status,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrdersPanel(
    BuildContext context,
    List<BanquetOrder> orders,
    bool hasFilter,
    List<BanquetOrder> allOrders,
  ) {
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: OrdersDashboard(
                orders: allOrders,
                loading: _dashboardLoading,
                onOpenOrder: _openBanquet,
                onOpenCalendar: _openCalendar,
              ),
            ),
          ),
          if (orders.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _EmptyOrders(
                hasFilter: hasFilter,
                onAction: hasFilter ? _resetFilters : () => _openOrderForm(),
                actionLabel: hasFilter ? 'Сбросить фильтр' : 'Создать заказ',
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                child: Text(
                  'Найдено: ${orders.length}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
              sliver: SliverList.builder(
                itemCount: orders.length,
                itemBuilder: (context, index) => Padding(
                  padding: EdgeInsets.only(
                    bottom: index == orders.length - 1 ? 0 : 6,
                  ),
                  child: _OrderRow(
                    order: orders[index],
                    onTap: () => _openBanquet(orders[index]),
                    onDuplicate: () => _duplicateOrder(orders[index]),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildOrderSlivers(
    BuildContext context,
    List<BanquetOrder> orders,
    bool hasFilter,
    List<BanquetOrder> allOrders,
  ) {
    final dashboard = SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: OrdersDashboard(
          orders: allOrders,
          loading: _dashboardLoading,
          onOpenOrder: _openBanquet,
          onOpenCalendar: _openCalendar,
        ),
      ),
    );
    if (orders.isEmpty) {
      return [
        dashboard,
        SliverFillRemaining(
          hasScrollBody: false,
          child: _EmptyOrders(
            hasFilter: hasFilter,
            onAction: hasFilter ? _resetFilters : () => _openOrderForm(),
            actionLabel: hasFilter ? 'Сбросить фильтр' : 'Создать заказ',
          ),
        ),
      ];
    }
    final theme = Theme.of(context);
    return [
      dashboard,
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: Text(
            'Найдено: ${orders.length}',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
        sliver: SliverList.builder(
          itemCount: orders.length,
          itemBuilder: (context, index) => Padding(
            padding: EdgeInsets.only(bottom: index == orders.length - 1 ? 0 : 6),
            child: _OrderRow(
              order: orders[index],
              onTap: () => _openBanquet(orders[index]),
              onDuplicate: () => _duplicateOrder(orders[index]),
            ),
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('Заказы'),
          actions: [
            IconButton(
              tooltip: 'Календарь событий',
              icon: const Icon(LucideIcons.calendarDays, size: 18),
              onPressed: _openCalendar,
            ),
            IconButton(
              tooltip: 'Быстрый калькулятор сметы',
              icon: const Icon(LucideIcons.calculator, size: 18),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const QuickEstimateScreen(),
                  ),
                );
              },
            ),
            PopupMenuButton<String>(
              tooltip: 'Действия',
              icon: const Icon(LucideIcons.moreVertical, size: 18),
              onSelected: (value) {
                if (value == 'templates') {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const MenuTemplatesScreen(),
                    ),
                  );
                }
              },
              itemBuilder: (ctx) => const [
                PopupMenuItem(
                  value: 'templates',
                  child: Text('Шаблоны меню'),
                ),
              ],
            ),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            // В ландшафте/при низкой высоте фиксированная шапка съедает всё место.
            final compact = constraints.maxHeight < 320;
            return ListenableBuilder(
              listenable: DatabaseService.instance,
              builder: (context, _) {
                final orders = _visibleOrders();
                final allOrders = DatabaseService.instance.getOrders();
                if (!compact) {
                  return Column(
                    children: [
                      _buildHeader(context),
                      const Divider(height: 1),
                      Expanded(
                        child: _buildOrdersPanel(
                          context,
                          orders,
                          _hasFilter,
                          allOrders,
                        ),
                      ),
                    ],
                  );
                }
                if (constraints.maxWidth >= 560) {
                  final panelWidth =
                      (constraints.maxWidth * 0.42).clamp(200.0, 320.0);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: panelWidth,
                        child: ListView(
                          padding: EdgeInsets.zero,
                          children: [_buildHeader(context)],
                        ),
                      ),
                      const VerticalDivider(width: 1, thickness: 1),
                      Expanded(
                        child: _buildOrdersPanel(
                          context,
                          orders,
                          _hasFilter,
                          allOrders,
                        ),
                      ),
                    ],
                  );
                }
                return RefreshIndicator(
                  onRefresh: _refresh,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(child: _buildHeader(context)),
                      const SliverToBoxAdapter(child: Divider(height: 1)),
                      ..._buildOrderSlivers(
                        context,
                        orders,
                        _hasFilter,
                        allOrders,
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// Пилюля-фильтр статуса.
class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: c.accent,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected ? c.onAccent : c.textPrimary,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusBadge),
        side: selected ? BorderSide.none : BorderSide(color: c.cardBorder, width: 1),
      ),
      onSelected: (_) => onSelected(),
    );
  }
}

class _EmptyOrders extends StatelessWidget {
  const _EmptyOrders({
    required this.hasFilter,
    required this.actionLabel,
    required this.onAction,
  });

  final bool hasFilter;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return EmptyStateCta(
      icon: hasFilter ? LucideIcons.searchX : LucideIcons.receipt,
      title: hasFilter ? 'Ничего не найдено' : 'Заказов пока нет',
      message: hasFilter
          ? 'Проверьте запрос или сбросьте фильтр статусов.'
          : 'Создайте первый банкет — блюда, смета и закупка будут в одном месте.',
      actionLabel: actionLabel,
      actionIcon: hasFilter ? LucideIcons.x : LucideIcons.plus,
      onAction: onAction,
    );
  }
}

/// Компактная строка заказа: заказчик, гости, дата, бейдж статуса
/// и итоговая сумма BYN справа.
class _OrderRow extends StatelessWidget {
  const _OrderRow({
    required this.order,
    required this.onTap,
    required this.onDuplicate,
  });

  final BanquetOrder order;
  final VoidCallback onTap;
  final VoidCallback onDuplicate;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    return Container(
      decoration: cardShadowDecoration(),
      child: Material(
        color: c.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
          side: BorderSide(color: c.cardBorder, width: 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadiusCard),
          onTap: onTap,
          child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.customer.isEmpty ? 'Без заказчика' : order.customer,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium!.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        AppTheme.statusBadgeWidget(
                          order.status,
                          label: order.status.labelWithPercent(order.prepaymentPercent),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${AppFormats.guests(order.guestCount)} · ${AppFormats.date(order.eventDate)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.number(small).copyWith(fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      AppFormats.money(order.totalAmount),
                      textAlign: TextAlign.right,
                      style: AppTextStyles.priceLarge.copyWith(fontSize: 15, color: c.textPrimary),
                    ),
                  ),
                  const SizedBox(height: 4),
                  IconButton(
                    tooltip: 'Повторить банкет',
                    onPressed: onDuplicate,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    icon: Icon(
                      LucideIcons.copy,
                      size: 16,
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
