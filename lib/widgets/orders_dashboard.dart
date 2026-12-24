import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/banquet_order.dart';
import '../theme/app_theme.dart';
import '../theme/app_text_styles.dart';
import '../utils/formatters.dart';

/// Компактный мини-дашборд вкладки «Заказы»: сводка (количество, сумма,
/// предоплата), загрузка на ближайшую неделю и ближайшие банкеты.
class OrdersDashboard extends StatelessWidget {
  const OrdersDashboard({
    super.key,
    required this.orders,
    this.onOpenOrder,
    this.onOpenCalendar,
    this.loading = false,
  });

  final List<BanquetOrder> orders;
  final ValueChanged<BanquetOrder>? onOpenOrder;

  /// Переход к экрану календаря событий; если null — плашка недели не кликабельна.
  final VoidCallback? onOpenCalendar;

  /// Показывает skeleton-заглушку, пока данные первого кадра ещё не готовы.
  final bool loading;

  static DateTime _dayStart(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  bool _isUpcoming(BanquetOrder order, DateTime today) {
    if (order.status == OrderStatus.archived) return false;
    return !_dayStart(order.eventDate).isBefore(today);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    if (loading) return const _DashboardSkeleton();

    final active = orders
        .where((o) => o.status != OrderStatus.archived)
        .toList(growable: false);
    if (active.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: cardDecoration(context: context),
        child: Row(
          children: [
            Icon(
              LucideIcons.calendarDays,
              size: 18,
              color: c.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Нет активных заказов — создайте первый банкет.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      );
    }

    final today = _dayStart(DateTime.now());
    final weekEnd = today.add(const Duration(days: 7));

    final upcoming = active.where((o) => _isUpcoming(o, today)).toList()
      ..sort((a, b) => a.eventDate.compareTo(b.eventDate));

    final weekOrders = upcoming
        .where((o) => _dayStart(o.eventDate).isBefore(weekEnd))
        .toList(growable: false);
    final weekGuests = weekOrders.fold<int>(0, (sum, o) => sum + o.guestCount);
    final weekAmount =
        weekOrders.fold<double>(0, (sum, o) => sum + o.totalAmount);

    final totalAmount = active.fold<double>(0, (sum, o) => sum + o.totalAmount);
    final prepayment = active.fold<double>(0, (sum, o) => sum + o.prepaymentSum);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  label: 'Активных заказов',
                  value: '${active.length}',
                ),
              ),
              Expanded(
                child: _MetricTile(
                  label: 'Сумма',
                  value: AppFormats.money(totalAmount),
                ),
              ),
              Expanded(
                child: _MetricTile(
                  label: 'Предоплаты',
                  value: AppFormats.money(prepayment),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Material(
            color: c.background,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kRadiusBadge + 2),
              side: BorderSide(color: c.cardBorder, width: 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onOpenCalendar,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      LucideIcons.calendarRange,
                      size: 16,
                      color: c.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ближайшая неделя: ${weekOrders.length} '
                        '${_ordersWord(weekOrders.length)} · $weekGuests '
                        '${_guestsWord(weekGuests)} · ${AppFormats.money(weekAmount)}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    if (onOpenCalendar != null) ...[
                      const SizedBox(width: 8),
                      Icon(
                        LucideIcons.chevronRight,
                        size: 16,
                        color: c.textSecondary,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text('Ближайшие банкеты', style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          if (upcoming.isEmpty)
            Text(
              'Запланированных банкетов пока нет.',
              style: theme.textTheme.bodySmall,
            )
          else
            SizedBox(
              height: 66,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: upcoming.length > 8 ? 8 : upcoming.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final order = upcoming[index];
                  return _UpcomingCard(
                    order: order,
                    onTap: onOpenOrder == null
                        ? null
                        : () => onOpenOrder!(order),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

String _ordersWord(int count) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return 'заказ';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return 'заказа';
  return 'заказов';
}

String _guestsWord(int count) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return 'гость';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return 'гостя';
  return 'гостей';
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.priceLarge.copyWith(
            fontSize: 13,
            color: c.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _UpcomingCard extends StatelessWidget {
  const _UpcomingCard({required this.order, this.onTap});

  final BanquetOrder order;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Material(
      color: c.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusBadge + 2),
        side: BorderSide(color: c.cardBorder, width: 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusBadge + 2),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 120, maxWidth: 190),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                AppFormats.date(order.eventDate),
                style: AppTheme.number(
                  theme.textTheme.bodySmall!,
                  bold: true,
                ).copyWith(fontSize: 12),
              ),
              const SizedBox(height: 2),
              Text(
                order.customer.isEmpty ? 'Без заказчика' : order.customer,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                AppFormats.guests(order.guestCount),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Skeleton-заглушка дашборда без сторонних зависимостей.
class _DashboardSkeleton extends StatelessWidget {
  const _DashboardSkeleton();

  Widget _bar(BuildContext context, double width, double height) =>
      Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: AppThemeColors.of(context).cardBorder,
          borderRadius: BorderRadius.circular(kRadiusBadge),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _bar(context, double.infinity, 14)),
              const SizedBox(width: 12),
              Expanded(child: _bar(context, double.infinity, 14)),
              const SizedBox(width: 12),
              Expanded(child: _bar(context, double.infinity, 14)),
            ],
          ),
          const SizedBox(height: 10),
          _bar(context, double.infinity, 32),
          const SizedBox(height: 10),
          _bar(context, 120, 10),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: _bar(context, double.infinity, 66)),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
