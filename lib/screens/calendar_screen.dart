import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../theme/app_theme.dart';
import '../utils/calendar_events.dart';
import '../utils/formatters.dart';
import '../utils/prep_list.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/event_calendar.dart';
import 'banquet_screen.dart';

/// Экран календаря событий: месяц, выбранный день, ближайшие заказы и
/// нагрузка заготовок.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _selectedDay;
  late DateTime _visibleMonth;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDay = dateOnly(now);
    _visibleMonth = DateTime(now.year, now.month, 1);
  }

  void _onDaySelected(DateTime day) {
    final date = dateOnly(day);
    setState(() {
      _selectedDay = date;
      _visibleMonth = DateTime(date.year, date.month, 1);
    });
  }

  void _changeMonth(int delta) {
    setState(() {
      _visibleMonth =
          DateTime(_visibleMonth.year, _visibleMonth.month + delta, 1);
    });
  }

  void _goToday() {
    final now = dateOnly(DateTime.now());
    setState(() {
      _selectedDay = now;
      _visibleMonth = DateTime(now.year, now.month, 1);
    });
  }

  void _shiftWeek(int delta) {
    _onDaySelected(DateTime(
      _selectedDay.year,
      _selectedDay.month,
      _selectedDay.day + delta * 7,
    ));
  }

  void _openOrder(BanquetOrder order) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => BanquetScreen(orderId: order.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BanquetPatternBackground(
      child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Календарь событий'),
        actions: [
          TextButton(onPressed: _goToday, child: const Text('Сегодня')),
        ],
      ),
      body: ListenableBuilder(
        listenable: DatabaseService.instance,
        builder: (context, _) {
          final db = DatabaseService.instance;
          final orders =
              db.isInitialized ? db.getOrders() : const <BanquetOrder>[];
          final dayOrders = ordersOnDay(orders, _selectedDay);
          final dayType = calendarDayType(orders, _selectedDay);
          final weekOrders = ordersInWeek(orders, _selectedDay);
          final upcoming = upcomingEvents(orders, from: DateTime.now());
          final nextDay = DateTime(
            _selectedDay.year,
            _selectedDay.month,
            _selectedDay.day + 1,
          );
          final prepTarget = dayOrders.isNotEmpty
              ? dayOrders
              : dayType == CalendarDayType.prep
                  ? ordersOnDay(orders, nextDay)
                  : const <BanquetOrder>[];
          final prepLoad = db.isInitialized && prepTarget.isNotEmpty
              ? buildPrepLoadForOrders(prepTarget)
              : PrepLoadSummary.empty;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              EventCalendar(
                month: _visibleMonth,
                selectedDay: _selectedDay,
                orders: orders,
                onDaySelected: _onDaySelected,
                onMonthChanged: _changeMonth,
              ),
              const SizedBox(height: 16),
              _DaySection(
                day: _selectedDay,
                type: dayType,
                orders: dayOrders,
                weekOrders: weekOrders,
                onOpenOrder: _openOrder,
              ),
              const SizedBox(height: 16),
              _WeekSection(
                weekStart: startOfWeek(_selectedDay),
                orders: weekOrders,
                onOpenOrder: _openOrder,
                onShiftWeek: _shiftWeek,
              ),
              const SizedBox(height: 16),
              _UpcomingSection(orders: upcoming, onOpenOrder: _openOrder),
              const SizedBox(height: 16),
              _PrepLoadSection(
                title: dayType == CalendarDayType.prep && dayOrders.isEmpty
                    ? 'Нагрузка заготовок · ${AppFormats.date(nextDay)}'
                    : 'Нагрузка заготовок',
                load: prepLoad,
              ),
            ],
          );
        },
      ),
      ),
    );
  }
}

const _weekdayNames = [
  'Понедельник',
  'Вторник',
  'Среда',
  'Четверг',
  'Пятница',
  'Суббота',
  'Воскресенье',
];

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context: context, radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _DayTypeBadge extends StatelessWidget {
  const _DayTypeBadge({required this.type});

  final CalendarDayType type;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final color = switch (type) {
      CalendarDayType.banquet => c.accent,
      CalendarDayType.prep => c.accentWarm,
      CalendarDayType.loading || CalendarDayType.dayOff => c.textSecondary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(kRadiusBadge),
      ),
      child: Text(
        type.label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

class _DaySection extends StatelessWidget {
  const _DaySection({
    required this.day,
    required this.type,
    required this.orders,
    required this.weekOrders,
    required this.onOpenOrder,
  });

  final DateTime day;
  final CalendarDayType type;
  final List<BanquetOrder> orders;
  final List<BanquetOrder> weekOrders;
  final ValueChanged<BanquetOrder> onOpenOrder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weekGuests =
        weekOrders.fold<int>(0, (sum, order) => sum + order.guestCount);
    final emptyText = switch (type) {
      CalendarDayType.prep =>
        'Банкетов нет — день подготовки к завтрашнему банкету.',
      CalendarDayType.dayOff => 'Выходной день без банкетов.',
      _ => 'Банкетов нет — рабочий день без событий.',
    };
    return _SectionCard(
      title: '${_weekdayNames[day.weekday - 1]}, ${AppFormats.date(day)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _DayTypeBadge(type: type),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'На неделе: ${weekOrders.length} · ${AppFormats.guests(weekGuests)}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (orders.isEmpty)
            Text(emptyText, style: theme.textTheme.bodySmall)
          else
            for (var i = 0; i < orders.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              CalendarEventTile(
                order: orders[i],
                showDate: false,
                onTap: () => onOpenOrder(orders[i]),
              ),
            ],
        ],
      ),
    );
  }
}

/// Список событий выбранной недели (пн–вс) с переходом к заказу.
class _WeekSection extends StatelessWidget {
  const _WeekSection({
    required this.weekStart,
    required this.orders,
    required this.onOpenOrder,
    required this.onShiftWeek,
  });

  final DateTime weekStart;
  final List<BanquetOrder> orders;
  final ValueChanged<BanquetOrder> onOpenOrder;
  final ValueChanged<int> onShiftWeek;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final weekEnd = DateTime(
      weekStart.year,
      weekStart.month,
      weekStart.day + 6,
    );
    final weekGuests =
        orders.fold<int>(0, (sum, order) => sum + order.guestCount);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context: context, radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('События недели', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      '${AppFormats.date(weekStart)} — '
                      '${AppFormats.date(weekEnd)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Предыдущая неделя',
                icon: const Icon(LucideIcons.chevronLeft, size: 20),
                onPressed: () => onShiftWeek(-1),
              ),
              IconButton(
                tooltip: 'Следующая неделя',
                icon: const Icon(LucideIcons.chevronRight, size: 20),
                onPressed: () => onShiftWeek(1),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (orders.isEmpty)
            Text(
              'На выбранной неделе событий нет.',
              style: theme.textTheme.bodySmall,
            )
          else ...[
            Text(
              'Событий: ${orders.length} · ${AppFormats.guests(weekGuests)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < orders.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              CalendarEventTile(
                order: orders[i],
                onTap: () => onOpenOrder(orders[i]),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _UpcomingSection extends StatelessWidget {
  const _UpcomingSection({required this.orders, required this.onOpenOrder});

  final List<BanquetOrder> orders;
  final ValueChanged<BanquetOrder> onOpenOrder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _SectionCard(
      title: 'Ближайшие события',
      child: orders.isEmpty
          ? Text('Ближайших событий нет.', style: theme.textTheme.bodySmall)
          : Column(
              children: [
                for (var i = 0; i < orders.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  CalendarEventTile(
                    order: orders[i],
                    onTap: () => onOpenOrder(orders[i]),
                  ),
                ],
              ],
            ),
    );
  }
}

class _PrepLoadSection extends StatelessWidget {
  const _PrepLoadSection({required this.title, required this.load});

  final String title;
  final PrepLoadSummary load;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return _SectionCard(
      title: title,
      child: load.isEmpty
          ? Text(
              'Заготовок нет — на выбранный день нет блюд с рецептами.',
              style: theme.textTheme.bodySmall,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Заказов: ${load.orderCount} · '
                  'Гостей: ${load.guestCount} · '
                  'П/Ф: ${PrepTaskItem.formatGrams(load.totalPrepGrams)}',
                  style: theme.textTheme.bodySmall,
                ),
                if (load.prepItems.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Полуфабрикаты (24 ч)', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  for (final item in load.prepItems)
                    _PrepRow(
                      title: item.title,
                      value: PrepTaskItem.formatGrams(item.grams),
                      numeric: true,
                    ),
                ],
                for (final group in load.stationGroups) ...[
                  const SizedBox(height: 16),
                  Text(group.title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  for (final item in group.items)
                    _PrepRow(title: item.title, value: item.quantityLabel),
                ],
                if (load.missingRecipeDishes > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Блюд без рецепта: ${load.missingRecipeDishes} — не учтены в заготовках.',
                    style: theme.textTheme.bodySmall?.copyWith(color: c.danger),
                  ),
                ],
              ],
            ),
    );
  }
}

class _PrepRow extends StatelessWidget {
  const _PrepRow({
    required this.title,
    required this.value,
    this.numeric = false,
  });

  final String title;
  final String value;
  final bool numeric;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(child: Text(title, style: theme.textTheme.bodyMedium)),
          const SizedBox(width: 8),
          Text(
            value,
            style: numeric
                ? AppTheme.number(theme.textTheme.bodySmall!, bold: true)
                : theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
