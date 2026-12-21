import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../theme/app_theme.dart';
import '../theme/app_text_styles.dart';
import '../utils/formatters.dart';
import '../widgets/banquet_pattern_background.dart';
import 'banquet_screen.dart';
import 'order_form_sheet.dart';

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

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openOrderForm([BanquetOrder? order]) async {
    final saved = await showOrderFormSheet(context, order: order);
    if (!mounted || !saved) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(order == null ? 'Заказ создан' : 'Заказ сохранён')),
    );
  }

  void _openBanquet(BanquetOrder order) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => BanquetScreen(orderId: order.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Заказы')),
      body: Column(
        children: [
          Padding(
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
          ),
          const Divider(height: 1),
          Expanded(
            child: ListenableBuilder(
              listenable: DatabaseService.instance,
              builder: (context, _) {
                final orders = DatabaseService.instance.getOrders().where((o) {
                  if (_statusFilter != null && o.status != _statusFilter) return false;
                  if (_query.isEmpty) return true;
                  return o.customer.toLowerCase().contains(_query);
                }).toList();
                if (orders.isEmpty) {
                  return _EmptyOrders(hasFilter: _query.isNotEmpty || _statusFilter != null);
                }
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Row(
                        children: [
                          Text(
                            'Найдено: ${orders.length}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                        itemCount: orders.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) => _OrderRow(
                          order: orders[index],
                          onTap: () => _openBanquet(orders[index]),
                        ),
                      ),
                    ),
                  ],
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
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: AppColors.accent,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected ? AppColors.card : AppColors.textPrimary,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusBadge),
        side: selected ? BorderSide.none : kCardBorderSide,
      ),
      onSelected: (_) => onSelected(),
    );
  }
}

class _EmptyOrders extends StatelessWidget {
  const _EmptyOrders({required this.hasFilter});

  final bool hasFilter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.receipt, size: 40, color: AppColors.textSecondary),
            const SizedBox(height: 8),
            Text(
              hasFilter ? 'Ничего не найдено' : 'Заказов пока нет',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              hasFilter
                  ? 'Проверьте запрос или сбросьте фильтр статусов.'
                  : 'Нажмите «Новый заказ», чтобы создать первый банкет.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// Компактная строка заказа: заказчик, гости, дата, бейдж статуса
/// и итоговая сумма BYN справа.
class _OrderRow extends StatelessWidget {
  const _OrderRow({required this.order, required this.onTap});

  final BanquetOrder order;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    return Container(
      decoration: cardShadowDecoration(),
      child: Material(
        color: AppColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
          side: kCardBorderSide,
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
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  AppFormats.money(order.totalAmount),
                  textAlign: TextAlign.right,
                  style: AppTextStyles.priceLarge.copyWith(fontSize: 15),
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
