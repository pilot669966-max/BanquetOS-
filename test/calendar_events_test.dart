import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/utils/calendar_events.dart';
import 'package:chef_book/utils/prep_list.dart';
import 'package:flutter_test/flutter_test.dart';

BanquetOrder _order({
  String id = 'o1',
  required DateTime eventDate,
  OrderStatus status = OrderStatus.newOrder,
  int guestCount = 0,
  List<OrderDish> dishes = const [],
}) {
  return BanquetOrder(
    id: id,
    customer: 'Заказчик $id',
    eventDate: eventDate,
    status: status,
    guestCount: guestCount,
    dishes: dishes,
  );
}

void main() {
  group('dateOnly', () {
    test('обнуляет время и сохраняет дату', () {
      final result = dateOnly(DateTime(2026, 3, 15, 23, 59, 59));
      expect(result, DateTime(2026, 3, 15));
    });
  });

  group('ordersOnDay', () {
    final day = DateTime(2026, 5, 10);

    test('включает границы дня и исключает соседние', () {
      final orders = [
        _order(id: 'prev', eventDate: DateTime(2026, 5, 9, 23, 59, 59)),
        _order(id: 'start', eventDate: DateTime(2026, 5, 10)),
        _order(id: 'mid', eventDate: DateTime(2026, 5, 10, 14, 30)),
        _order(id: 'end', eventDate: DateTime(2026, 5, 10, 23, 59, 59)),
        _order(id: 'next', eventDate: DateTime(2026, 5, 11)),
      ];

      final result = ordersOnDay(orders, day);
      expect(result.map((o) => o.id), ['start', 'mid', 'end']);
    });

    test('пустой список и день без событий дают пустой результат', () {
      expect(ordersOnDay(const [], day), isEmpty);
      expect(
        ordersOnDay([_order(eventDate: DateTime(2026, 5, 11))], day),
        isEmpty,
      );
    });

    test('игнорирует архивные заказы', () {
      final orders = [
        _order(eventDate: DateTime(2026, 5, 10, 12)),
        _order(
          id: 'arch',
          eventDate: DateTime(2026, 5, 10, 13),
          status: OrderStatus.archived,
        ),
      ];

      final result = ordersOnDay(orders, day);
      expect(result.map((o) => o.id), ['o1']);
    });

    test('сортирует события по времени внутри дня', () {
      final orders = [
        _order(id: 'late', eventDate: DateTime(2026, 5, 10, 18)),
        _order(id: 'early', eventDate: DateTime(2026, 5, 10, 9)),
      ];

      expect(
        ordersOnDay(orders, day).map((o) => o.id),
        ['early', 'late'],
      );
    });
  });

  group('ordersInRange', () {
    test('полуинтервал [start, endExclusive) без архивных', () {
      final orders = [
        _order(id: 'before', eventDate: DateTime(2026, 1, 31, 23)),
        _order(id: 'start', eventDate: DateTime(2026, 2, 1)),
        _order(id: 'inside', eventDate: DateTime(2026, 2, 15)),
        _order(id: 'end', eventDate: DateTime(2026, 3, 1)),
        _order(
          id: 'arch',
          eventDate: DateTime(2026, 2, 10),
          status: OrderStatus.archived,
        ),
      ];

      final result = ordersInRange(
        orders,
        DateTime(2026, 2, 1),
        DateTime(2026, 3, 1),
      );
      expect(result.map((o) => o.id), ['start', 'inside']);
    });
  });

  group('startOfWeek / ordersInWeek', () {
    test('возвращает понедельник недели', () {
      // 2026-05-10 — воскресенье.
      expect(startOfWeek(DateTime(2026, 5, 10, 18)), DateTime(2026, 5, 4));
      expect(startOfWeek(DateTime(2026, 5, 4)), DateTime(2026, 5, 4));
    });

    test('границы недели пн 00:00 .. вс 23:59', () {
      final orders = [
        _order(id: 'prevSun', eventDate: DateTime(2026, 5, 3, 23, 59)),
        _order(id: 'mon', eventDate: DateTime(2026, 5, 4)),
        _order(id: 'sun', eventDate: DateTime(2026, 5, 10, 23, 59, 59)),
        _order(id: 'nextMon', eventDate: DateTime(2026, 5, 11)),
      ];

      final result = ordersInWeek(orders, DateTime(2026, 5, 7));
      expect(result.map((o) => o.id), ['mon', 'sun']);
    });

    test('пустая неделя', () {
      expect(ordersInWeek(const [], DateTime(2026, 5, 7)), isEmpty);
    });
  });

  group('upcomingEvents', () {
    final from = DateTime(2026, 6, 10, 15);

    test('включает сегодняшние события начиная с 00:00 и будущие', () {
      final orders = [
        _order(id: 'yesterday', eventDate: DateTime(2026, 6, 9, 20)),
        _order(id: 'todayMorning', eventDate: DateTime(2026, 6, 10, 9)),
        _order(id: 'future', eventDate: DateTime(2026, 6, 12)),
        _order(
          id: 'arch',
          eventDate: DateTime(2026, 6, 11),
          status: OrderStatus.archived,
        ),
      ];

      final result = upcomingEvents(orders, from: from);
      expect(result.map((o) => o.id), ['todayMorning', 'future']);
    });

    test('соблюдает лимит и сортировку', () {
      final orders = [
        _order(id: 'c', eventDate: DateTime(2026, 6, 13)),
        _order(id: 'a', eventDate: DateTime(2026, 6, 11)),
        _order(id: 'b', eventDate: DateTime(2026, 6, 12)),
      ];

      expect(
        upcomingEvents(orders, from: from, limit: 2).map((o) => o.id),
        ['a', 'b'],
      );
      expect(upcomingEvents(orders, from: from, limit: 0), isEmpty);
      expect(upcomingEvents(orders, from: from, limit: -1), isEmpty);
    });
  });

  group('calendarDayType', () {
    test('банкет в день события', () {
      final orders = [_order(eventDate: DateTime(2026, 5, 12, 10))];
      expect(
        calendarDayType(orders, DateTime(2026, 5, 12)),
        CalendarDayType.banquet,
      );
    });

    test('подготовка за день до банкета', () {
      final orders = [_order(eventDate: DateTime(2026, 5, 12, 10))];
      expect(
        calendarDayType(orders, DateTime(2026, 5, 11)),
        CalendarDayType.prep,
      );
    });

    test('банкет важнее подготовки в один день', () {
      final orders = [
        _order(id: 'today', eventDate: DateTime(2026, 5, 12, 10)),
        _order(id: 'tomorrow', eventDate: DateTime(2026, 5, 13, 10)),
      ];
      expect(
        calendarDayType(orders, DateTime(2026, 5, 12)),
        CalendarDayType.banquet,
      );
    });

    test('выходной в сб/вс без событий', () {
      // 2026-05-16 — суббота, 2026-05-17 — воскресенье.
      expect(
        calendarDayType(const [], DateTime(2026, 5, 16)),
        CalendarDayType.dayOff,
      );
      expect(
        calendarDayType(const [], DateTime(2026, 5, 17)),
        CalendarDayType.dayOff,
      );
    });

    test('будний день без событий — загрузка', () {
      // 2026-05-14 — четверг.
      expect(
        calendarDayType(const [], DateTime(2026, 5, 14)),
        CalendarDayType.loading,
      );
    });

    test('архивный заказ не делает день банкетом', () {
      final orders = [
        _order(
          eventDate: DateTime(2026, 5, 14),
          status: OrderStatus.archived,
        ),
      ];
      expect(
        calendarDayType(orders, DateTime(2026, 5, 14)),
        CalendarDayType.loading,
      );
    });

    test('пустой список на будний/выходной', () {
      expect(
        calendarDayType(const [], DateTime(2026, 5, 11)),
        CalendarDayType.loading,
      );
      expect(
        calendarDayType(const [], DateTime(2026, 5, 9)),
        CalendarDayType.dayOff,
      );
    });
  });

  group('aggregatePrepLoads', () {
    PrepListSummary summary({
      List<PrepTaskItem> prepItems = const [],
      List<PrepStationGroup> stationGroups = const [],
      int missing = 0,
    }) {
      return PrepListSummary(
        prepItems: prepItems,
        stationGroups: stationGroups,
        missingRecipeDishes: missing,
      );
    }

    test('пустой набор даёт пустую нагрузку', () {
      final load = aggregatePrepLoads(const []);
      expect(load.isEmpty, isTrue);
      expect(load.totalPrepGrams, 0);
      expect(load.totalDishPortions, 0);
      expect(load.missingRecipeDishes, 0);
      expect(load.orderCount, 0);
      expect(load.guestCount, 0);
    });

    test('суммирует полуфабрикаты по id и блюда по цеху/названию', () {
      final first = summary(
        prepItems: const [
          PrepTaskItem(
            id: 'prep:sauce',
            title: 'Соус',
            station: 'prep24h',
            grams: 500,
            isSemiFinished: true,
          ),
          PrepTaskItem(
            id: 'prep:dough',
            title: 'Тесто',
            station: 'prep24h',
            grams: 300,
            isSemiFinished: true,
          ),
        ],
        stationGroups: const [
          PrepStationGroup(
            station: 'cold',
            title: 'Холодный цех',
            items: [
              PrepTaskItem(
                id: 'dish:r1:0',
                title: 'Салат',
                station: 'cold',
                portions: 10,
                totalWeightKg: 1.5,
              ),
            ],
          ),
        ],
        missing: 1,
      );

      final second = summary(
        prepItems: const [
          PrepTaskItem(
            id: 'prep:sauce',
            title: 'Соус',
            station: 'prep24h',
            grams: 250,
            isSemiFinished: true,
          ),
        ],
        stationGroups: const [
          PrepStationGroup(
            station: 'cold',
            title: 'Холодный цех',
            items: [
              PrepTaskItem(
                id: 'dish:r2:0',
                title: 'салат',
                station: 'cold',
                portions: 5,
                totalWeightKg: 0.75,
              ),
            ],
          ),
          PrepStationGroup(
            station: 'hot',
            title: 'Горячий цех',
            items: [
              PrepTaskItem(
                id: 'dish:r3:0',
                title: 'Суп',
                station: 'hot',
                portions: 8,
                totalWeightKg: 2,
              ),
            ],
          ),
        ],
        missing: 2,
      );

      final load = aggregatePrepLoads(
        [first, second],
        orderCount: 2,
        guestCount: 45,
      );

      expect(load.orderCount, 2);
      expect(load.guestCount, 45);
      expect(load.missingRecipeDishes, 3);
      expect(load.prepItems.map((i) => i.id), ['prep:sauce', 'prep:dough']);
      final sauce = load.prepItems.firstWhere((i) => i.id == 'prep:sauce');
      expect(sauce.grams, 750);
      expect(sauce.title, 'Соус');
      expect(sauce.isSemiFinished, isTrue);
      expect(load.totalPrepGrams, 750 + 300);

      expect(load.stationGroups.map((g) => g.station), ['cold', 'hot']);
      final cold = load.stationGroups.first;
      expect(cold.title, 'Холодный цех');
      expect(cold.items, hasLength(1));
      expect(cold.items.first.title, 'Салат');
      expect(cold.items.first.portions, 15);
      expect(cold.items.first.totalWeightKg, closeTo(2.25, 1e-9));
      expect(load.totalDishPortions, 23);
      expect(load.isEmpty, isFalse);
    });

    test('игнорирует нефинитные/отрицательные значения', () {
      final load = aggregatePrepLoads([
        summary(
          prepItems: const [
            PrepTaskItem(
              id: 'prep:x',
              title: 'X',
              station: 'prep24h',
              grams: -100,
              isSemiFinished: true,
            ),
          ],
          stationGroups: const [
            PrepStationGroup(
              station: 'hot',
              title: 'Горячий цех',
              items: [
                PrepTaskItem(
                  id: 'dish:r:0',
                  title: 'Блюдо',
                  station: 'hot',
                  portions: double.nan,
                  totalWeightKg: double.infinity,
                ),
              ],
            ),
          ],
        ),
      ]);

      expect(load.totalPrepGrams, 0);
      expect(load.totalDishPortions, 0);
      expect(load.stationGroups.single.items.single.totalWeightKg, 0);
    });
  });

  group('buildPrepLoadForOrders', () {
    test('пустой список заказов', () {
      final load = buildPrepLoadForOrders(const []);
      expect(load.isEmpty, isTrue);
      expect(load.orderCount, 0);
    });

    test('только архивные заказы игнорируются', () {
      final load = buildPrepLoadForOrders([
        _order(
          eventDate: DateTime(2026, 5, 10),
          status: OrderStatus.archived,
          guestCount: 20,
        ),
      ]);
      expect(load.isEmpty, isTrue);
      expect(load.orderCount, 0);
      expect(load.guestCount, 0);
    });
  });
}
