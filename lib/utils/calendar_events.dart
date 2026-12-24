import '../models/banquet_order.dart';
import 'prep_list.dart';

/// Тип дня в календаре событий.
enum CalendarDayType {
  banquet('Банкет'),
  prep('Подготовка'),
  loading('Загрузка'),
  dayOff('Выходной');

  const CalendarDayType(this.label);
  final String label;
}

/// Начало дня (00:00) для локальной даты.
DateTime dateOnly(DateTime value) => DateTime(value.year, value.month, value.day);

/// Заказ активен, если он не в архиве/не отменён.
bool isActiveOrder(BanquetOrder order) => order.status != OrderStatus.archived;

/// Понедельник недели, содержащей [day], 00:00.
DateTime startOfWeek(DateTime day) {
  final date = dateOnly(day);
  return DateTime(
    date.year,
    date.month,
    date.day - (date.weekday - DateTime.monday),
  );
}

/// Активные заказы с датой события в полуинтервале [start, endExclusive).
List<BanquetOrder> ordersInRange(
  Iterable<BanquetOrder> orders,
  DateTime start,
  DateTime endExclusive,
) {
  final result = orders.where((order) {
    if (!isActiveOrder(order)) return false;
    final date = order.eventDate;
    return !date.isBefore(start) && date.isBefore(endExclusive);
  }).toList()
    ..sort((a, b) => a.eventDate.compareTo(b.eventDate));
  return result;
}

/// Активные заказы на выбранный день (границы дня — локальные 00:00..24:00).
List<BanquetOrder> ordersOnDay(
  Iterable<BanquetOrder> orders,
  DateTime day,
) {
  final start = dateOnly(day);
  final end = DateTime(start.year, start.month, start.day + 1);
  return ordersInRange(orders, start, end);
}

/// Активные заказы на неделю (пн–вс), содержащую [day].
List<BanquetOrder> ordersInWeek(
  Iterable<BanquetOrder> orders,
  DateTime day,
) {
  final start = startOfWeek(day);
  final end = DateTime(start.year, start.month, start.day + 7);
  return ordersInRange(orders, start, end);
}

/// Ближайшие активные события начиная с дня [from] (включительно).
List<BanquetOrder> upcomingEvents(
  Iterable<BanquetOrder> orders, {
  required DateTime from,
  int limit = 5,
}) {
  if (limit <= 0) return const [];
  final fromDay = dateOnly(from);
  final result = orders
      .where((order) => isActiveOrder(order) && !order.eventDate.isBefore(fromDay))
      .toList()
    ..sort((a, b) => a.eventDate.compareTo(b.eventDate));
  return result.length > limit ? result.sublist(0, limit) : result;
}

DateTime _nextDay(DateTime day) {
  final date = dateOnly(day);
  return DateTime(date.year, date.month, date.day + 1);
}

/// Классификация дня: банкет → подготовка (банкет на следующий день) →
/// выходной (сб/вс) или рабочая загрузка (будний день без событий).
CalendarDayType calendarDayType(
  Iterable<BanquetOrder> orders,
  DateTime day,
) {
  final active = orders.where(isActiveOrder).toList(growable: false);
  if (ordersOnDay(active, day).isNotEmpty) return CalendarDayType.banquet;
  if (ordersOnDay(active, _nextDay(day)).isNotEmpty) return CalendarDayType.prep;
  final weekday = dateOnly(day).weekday;
  if (weekday == DateTime.saturday || weekday == DateTime.sunday) {
    return CalendarDayType.dayOff;
  }
  return CalendarDayType.loading;
}

/// Сводная нагрузка заготовок и блюд по нескольким заказам.
class PrepLoadSummary {
  const PrepLoadSummary({
    required this.prepItems,
    required this.stationGroups,
    required this.missingRecipeDishes,
    this.orderCount = 0,
    this.guestCount = 0,
  });

  static const PrepLoadSummary empty = PrepLoadSummary(
    prepItems: [],
    stationGroups: [],
    missingRecipeDishes: 0,
  );

  /// Агрегированные полуфабрикаты (П/Ф) по всем заказам.
  final List<PrepTaskItem> prepItems;

  /// Блюда по цехам, агрегированные по названию внутри цеха.
  final List<PrepStationGroup> stationGroups;

  final int missingRecipeDishes;
  final int orderCount;
  final int guestCount;

  List<PrepTaskItem> get allItems => [
        ...prepItems,
        for (final group in stationGroups) ...group.items,
      ];

  bool get isEmpty => allItems.isEmpty;

  /// Суммарный вес полуфабрикатов (г).
  double get totalPrepGrams => prepItems.fold<double>(
        0,
        (sum, item) => sum + (item.grams.isFinite ? item.grams : 0),
      );

  /// Суммарное количество порций блюд.
  double get totalDishPortions => stationGroups.fold<double>(
        0,
        (stationSum, group) =>
            stationSum +
            group.items.fold<double>(
              0,
              (sum, item) => sum + (item.portions.isFinite ? item.portions : 0),
            ),
      );
}

/// Агрегирует уже собранные prep-листы заказов без обращения к БД.
PrepLoadSummary aggregatePrepLoads(
  Iterable<PrepListSummary> summaries, {
  int orderCount = 0,
  int guestCount = 0,
}) {
  final prepAcc = <String, ({String title, String station, double grams})>{};
  final dishAcc = <String, ({
    String id,
    String title,
    String station,
    double portions,
    double weightKg,
  })>{};
  final stationTitles = <String, String>{};
  var missing = 0;

  for (final summary in summaries) {
    missing += summary.missingRecipeDishes;
    for (final item in summary.prepItems) {
      final grams = item.grams.isFinite && item.grams > 0 ? item.grams : 0.0;
      final prev = prepAcc[item.id];
      prepAcc[item.id] = (
        title: prev?.title ?? item.title,
        station: prev?.station ?? item.station,
        grams: (prev?.grams ?? 0) + grams,
      );
    }
    for (final group in summary.stationGroups) {
      stationTitles[group.station] = group.title;
      for (final item in group.items) {
        final key = '${group.station}|${item.title.toLowerCase()}';
        final portions =
            item.portions.isFinite && item.portions > 0 ? item.portions : 0.0;
        final weight = item.totalWeightKg.isFinite && item.totalWeightKg > 0
            ? item.totalWeightKg
            : 0.0;
        final prev = dishAcc[key];
        dishAcc[key] = (
          id: prev?.id ?? item.id,
          title: prev?.title ?? item.title,
          station: group.station,
          portions: (prev?.portions ?? 0) + portions,
          weightKg: (prev?.weightKg ?? 0) + weight,
        );
      }
    }
  }

  final prepItems = prepAcc.entries
      .map(
        (entry) => PrepTaskItem(
          id: entry.key,
          title: entry.value.title,
          station: entry.value.station,
          grams: entry.value.grams,
          isSemiFinished: true,
        ),
      )
      .toList()
    ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

  final stationGroups = <PrepStationGroup>[];
  for (final station in stationTitles.keys) {
    final items = dishAcc.entries
        .where((entry) => entry.value.station == station)
        .map(
          (entry) => PrepTaskItem(
            id: entry.value.id,
            title: entry.value.title,
            station: station,
            portions: entry.value.portions,
            totalWeightKg: entry.value.weightKg,
          ),
        )
        .toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    if (items.isEmpty) continue;
    stationGroups.add(
      PrepStationGroup(
        station: station,
        title: stationTitles[station] ?? station,
        items: items,
      ),
    );
  }

  return PrepLoadSummary(
    prepItems: prepItems,
    stationGroups: stationGroups,
    missingRecipeDishes: missing,
    orderCount: orderCount,
    guestCount: guestCount,
  );
}

/// Нагрузка заготовок по активным заказам на основе `prep_list.dart`.
PrepLoadSummary buildPrepLoadForOrders(Iterable<BanquetOrder> orders) {
  final active = orders.where(isActiveOrder).toList(growable: false);
  if (active.isEmpty) return PrepLoadSummary.empty;
  return aggregatePrepLoads(
    active.map(buildPrepListSummary),
    orderCount: active.length,
    guestCount: active.fold<int>(
      0,
      (sum, order) => sum + (order.guestCount > 0 ? order.guestCount : 0),
    ),
  );
}
