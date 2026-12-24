import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/banquet_order.dart';
import '../theme/app_theme.dart';
import '../utils/calendar_events.dart';
import '../utils/formatters.dart';

/// Месячная сетка календаря с индикаторами событий и навигацией по месяцам.
class EventCalendar extends StatelessWidget {
  const EventCalendar({
    super.key,
    required this.month,
    required this.selectedDay,
    required this.orders,
    required this.onDaySelected,
    required this.onMonthChanged,
  });

  /// Первый день отображаемого месяца.
  final DateTime month;
  final DateTime selectedDay;
  final List<BanquetOrder> orders;
  final ValueChanged<DateTime> onDaySelected;
  /// Смещение месяца: -1 — предыдущий, 1 — следующий.
  final ValueChanged<int> onMonthChanged;

  static const _weekdays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
  static const _months = [
    'Январь',
    'Февраль',
    'Март',
    'Апрель',
    'Май',
    'Июнь',
    'Июль',
    'Август',
    'Сентябрь',
    'Октябрь',
    'Ноябрь',
    'Декабрь',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = DateTime(month.year, month.month, 1);
    final gridStart = startOfWeek(first);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context: context, radius: 16),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Предыдущий месяц',
                icon: const Icon(LucideIcons.chevronLeft, size: 20),
                onPressed: () => onMonthChanged(-1),
              ),
              Expanded(
                child: Text(
                  '${_months[first.month - 1]} ${first.year}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Следующий месяц',
                icon: const Icon(LucideIcons.chevronRight, size: 20),
                onPressed: () => onMonthChanged(1),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final label in _weekdays)
                Expanded(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: 42,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisExtent: 48,
            ),
            itemBuilder: (context, index) {
              final date = DateTime(
                gridStart.year,
                gridStart.month,
                gridStart.day + index,
              );
              return _DayCell(
                date: date,
                inMonth: date.month == first.month && date.year == first.year,
                selected: _isSameDay(date, selectedDay),
                today: _isSameDay(date, DateTime.now()),
                type: calendarDayType(orders, date),
                eventCount: ordersOnDay(orders, date).length,
                onTap: () => onDaySelected(date),
              );
            },
          ),
        ],
      ),
    );
  }

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.inMonth,
    required this.selected,
    required this.today,
    required this.type,
    required this.eventCount,
    required this.onTap,
  });

  final DateTime date;
  final bool inMonth;
  final bool selected;
  final bool today;
  final CalendarDayType type;
  final int eventCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);

    Color textColor;
    if (selected) {
      textColor = c.onAccent;
    } else if (today) {
      textColor = c.accent;
    } else if (!inMonth) {
      textColor = c.textSecondary.withValues(alpha: 0.45);
    } else {
      textColor = c.textPrimary;
    }

    final indicators = <Color>[];
    final count = eventCount > 3 ? 3 : eventCount;
    for (var i = 0; i < count; i++) {
      indicators.add(selected ? c.onAccent : c.accent);
    }
    if (indicators.isEmpty) {
      if (type == CalendarDayType.prep) {
        indicators.add(selected ? c.onAccent : c.accentWarm);
      } else if (type == CalendarDayType.loading) {
        indicators.add(
          selected
              ? c.onAccent.withValues(alpha: 0.7)
              : c.textSecondary.withValues(alpha: 0.35),
        );
      }
    }

    return Semantics(
      button: true,
      selected: selected,
      label: '${date.day} ${type.label}',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: selected ? c.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: today && !selected
                ? Border.all(color: c.accent, width: 1)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${date.day}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: textColor,
                  fontWeight: selected || today
                      ? FontWeight.w700
                      : FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 6,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final color in indicators)
                      Container(
                        width: 5,
                        height: 5,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          color: inMonth || selected
                              ? color
                              : color.withValues(alpha: 0.35),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Плоская строка события календаря с переходом к заказу.
class CalendarEventTile extends StatelessWidget {
  const CalendarEventTile({
    super.key,
    required this.order,
    this.onTap,
    this.showDate = true,
  });

  final BanquetOrder order;
  final VoidCallback? onTap;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final title = order.customer.trim().isEmpty ? 'Без заказчика' : order.customer;
    final subtitle = showDate
        ? '${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}'
        : AppFormats.guests(order.guestCount);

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
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    AppTheme.statusBadgeWidget(order.status, context: context),
                  ],
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 8),
                Icon(LucideIcons.chevronRight, size: 18, color: c.textSecondary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
