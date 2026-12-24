String _requiredId(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('Некорректное поле "$field"');
  }
  return value;
}

String _stringOr(Map<String, dynamic> json, String field, [String fallback = '']) {
  final value = json[field];
  return value is String ? value : fallback;
}

double _doubleOr(Map<String, dynamic> json, String field, double fallback) {
  final value = json[field];
  return value is num && value.isFinite ? value.toDouble() : fallback;
}

DateTime? _dateOr(Map<String, dynamic> json, String field) {
  final value = json[field];
  return value is String ? DateTime.tryParse(value) : null;
}

Map<String, dynamic>? _stringMap(Object? value) {
  if (value is! Map) return null;
  final result = <String, dynamic>{};
  for (final entry in value.entries) {
    if (entry.key is! String) return null;
    result[entry.key as String] = entry.value;
  }
  return result;
}

/// Статус банкетного заказа (SPEC.md, экран 1).
enum OrderStatus {
  newOrder('Новый'),
  menuAgreed('Меню согласовано'),
  contractSigning('Договор на подписании'),
  prepayment('Предоплата'),
  estimating('Расчёт сметы'),
  archived('Архив/Отменен');

  const OrderStatus(this.label);
  final String label;

  /// Подпись для бейджа; для предоплаты показываем процент: «Предоплата X%».
  String labelWithPercent(double percent) =>
      this == OrderStatus.prepayment ? 'Предоплата ${percent.toStringAsFixed(0)}%' : label;

  static OrderStatus fromName(String? name) =>
      OrderStatus.values.firstWhere((e) => e.name == name, orElse: () => OrderStatus.newOrder);
}

/// Блюдо в смете банкета. Выход порции и цена подтягиваются из ТТК,
/// но доступны для ручного изменения внутри конкретного заказа.
class OrderDish {
  OrderDish({
    required this.recipeId,
    required this.dishName,
    this.yieldGrams = 0,
    this.portions = 0,
    this.pricePerPortion = 0,
    this.note = '',
  });

  /// Ссылка на рецепт в «Кулинарной книге».
  final String recipeId;

  /// Наименование блюда (денормализовано для отображения и экспорта).
  String dishName;

  /// Выход 1 порции (г) — ручная корректировка внутри заказа.
  double yieldGrams;

  /// Кол-во порций (по умолчанию = кол-во гостей).
  double portions;

  /// Цена за 1 порцию (BYN) — ручная корректировка внутри заказа.
  double pricePerPortion;

  /// Необязательный комментарий к блюду (например, из импорта заказа).
  String note;

  /// Общий вес (кг) = (выход 1 порции * кол-во порций) / 1000.
  double get totalWeightKg {
    final value = yieldGrams * portions / 1000;
    return value.isFinite ? value : 0;
  }

  /// Сумма (BYN) = цена за 1 порцию * кол-во порций.
  double get total {
    final value = pricePerPortion * portions;
    return value.isFinite ? value : 0;
  }

  Map<String, dynamic> toJson() => {
        'recipeId': recipeId,
        'dishName': dishName,
        'yieldGrams': yieldGrams,
        'portions': portions,
        'pricePerPortion': pricePerPortion,
        'note': note,
      };

  factory OrderDish.fromJson(Map<String, dynamic> json) => OrderDish(
        recipeId: _requiredId(json, 'recipeId'),
        dishName: _stringOr(json, 'dishName'),
        yieldGrams: _doubleOr(json, 'yieldGrams', 0),
        portions: _doubleOr(json, 'portions', 0),
        pricePerPortion: _doubleOr(json, 'pricePerPortion', 0),
        // Старые записи без поля note читаются как пустой комментарий.
        note: _stringOr(json, 'note'),
      );
}

/// Категория непищевого расхода заказа.
enum OrderExtraExpenseCategory {
  staff('Персонал'),
  delivery('Доставка'),
  tablewareRental('Аренда посуды'),
  consumables('Расходники');

  const OrderExtraExpenseCategory(this.label);
  final String label;

  static OrderExtraExpenseCategory fromName(String? name) =>
      OrderExtraExpenseCategory.values.firstWhere(
        (e) => e.name == name,
        orElse: () => OrderExtraExpenseCategory.staff,
      );
}

/// Непищевой расход заказа (персонал, доставка, аренда посуды, расходники).
class OrderExtraExpense {
  OrderExtraExpense({
    required this.id,
    required this.title,
    this.category = OrderExtraExpenseCategory.staff,
    this.costPrice = 0,
    this.clientPrice = 0,
  });

  final String id;
  String title;
  OrderExtraExpenseCategory category;

  /// Себестоимость расхода (BYN) — только для внутреннего учёта.
  double costPrice;

  /// Цена для клиента (BYN) — попадает в смету.
  double clientPrice;

  OrderExtraExpense copyWith({
    String? title,
    OrderExtraExpenseCategory? category,
    double? costPrice,
    double? clientPrice,
  }) {
    return OrderExtraExpense(
      id: id,
      title: title ?? this.title,
      category: category ?? this.category,
      costPrice: costPrice ?? this.costPrice,
      clientPrice: clientPrice ?? this.clientPrice,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': category.name,
        'costPrice': costPrice,
        'clientPrice': clientPrice,
      };

  factory OrderExtraExpense.fromJson(Map<String, dynamic> json) {
    final rawCategory = json['category'];
    return OrderExtraExpense(
      id: _requiredId(json, 'id'),
      title: _stringOr(json, 'title'),
      category: OrderExtraExpenseCategory.fromName(
        rawCategory is String ? rawCategory : null,
      ),
      costPrice: _doubleOr(json, 'costPrice', 0),
      clientPrice: _doubleOr(json, 'clientPrice', 0),
    );
  }
}

/// Банкетный заказ.
class BanquetOrder {
  BanquetOrder({
    required this.id,
    required this.customer,
    this.guestCount = 0,
    DateTime? eventDate,
    this.status = OrderStatus.newOrder,
    this.prepaymentPercent = 0,
    this.prepaymentAmount = 0,
    List<OrderDish>? dishes,
    List<OrderExtraExpense>? extraExpenses,
    List<String>? completedPrepItemIds,
    this.comment = '',
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : eventDate = eventDate ?? DateTime.now(),
        dishes = dishes ?? [],
        extraExpenses = extraExpenses ?? [],
        completedPrepItemIds = completedPrepItemIds ?? [],
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  final String id;

  /// Заказчик / организация, например «ООО „БелТехСнаб“ (Ковалёв А.В.)».
  String customer;

  /// Количество гостей.
  int guestCount;

  /// Дата мероприятия (формат отображения ДД.ММ.ГГГГ).
  DateTime eventDate;

  OrderStatus status;

  /// Процент предоплаты (%).
  double prepaymentPercent;

  /// Фиксированная сумма предоплаты (BYN); если > 0, имеет приоритет над процентом.
  double prepaymentAmount;

  /// Таблица блюд в заказе (смета).
  List<OrderDish> dishes;

  /// Непищевые расходы и логистика заказа.
  List<OrderExtraExpense> extraExpenses;

  /// ID выполненных пунктов чек-листа заготовок (prep-листа).
  List<String> completedPrepItemIds;

  /// Произвольный комментарий к заказу.
  String comment;

  final DateTime createdAt;
  DateTime updatedAt;

  /// Общий вес банкета (кг).
  double get totalWeightKg {
    final value = dishes.fold<double>(0, (sum, d) => sum + d.totalWeightKg);
    return value.isFinite ? value : 0;
  }

  /// Общий вес банкета (г).
  double get totalWeightGrams => totalWeightKg * 1000;

  /// Выход еды на одного гостя (г); 0, если гости не указаны.
  double get gramsPerGuest {
    if (guestCount <= 0) return 0;
    final value = totalWeightGrams / guestCount;
    return value.isFinite ? value : 0;
  }

  /// Сумма блюд сметы (BYN) без дополнительных расходов.
  double get dishesAmount {
    final value = dishes.fold<double>(0, (sum, d) => sum + d.total);
    return value.isFinite ? value : 0;
  }

  /// Себестоимость блюд для внутреннего учёта (в модели заказа хранится
  /// продажная сумма позиций — используем её как базу food-cost).
  double get foodCost => dishesAmount;

  /// Себестоимость непищевых расходов (BYN).
  double get extraExpensesCost {
    final value = extraExpenses.fold<double>(
      0,
      (sum, e) => sum + (e.costPrice.isFinite ? e.costPrice : 0),
    );
    return value.isFinite ? value : 0;
  }

  /// Сумма непищевых расходов по ценам для клиента (BYN).
  double get extraExpensesClientTotal {
    final value = extraExpenses.fold<double>(
      0,
      (sum, e) => sum + (e.clientPrice.isFinite ? e.clientPrice : 0),
    );
    return value.isFinite ? value : 0;
  }

  /// Полная себестоимость заказа (блюда + непищевые расходы).
  double get totalOrderCost {
    final value = foodCost + extraExpensesCost;
    return value.isFinite ? value : 0;
  }

  /// Итоговая сумма банкета для клиента (блюда + доп. расходы), BYN.
  double get totalAmount {
    final value = dishesAmount + extraExpensesClientTotal;
    return value.isFinite ? value : 0;
  }

  /// Сумма предоплаты (BYN): фиксированная или процент от итоговой суммы.
  double get prepaymentSum {
    final fixed = prepaymentAmount.isFinite ? prepaymentAmount : 0.0;
    if (fixed > 0) return fixed;
    final percent = prepaymentPercent.isFinite ? prepaymentPercent : 0.0;
    final value = totalAmount * percent / 100;
    return value.isFinite ? value : 0;
  }

  /// Остаток к оплате (BYN).
  double get remainder {
    final value = totalAmount - prepaymentSum;
    return value.isFinite ? value.clamp(0, double.infinity).toDouble() : 0;
  }

  BanquetOrder copyWith({
    String? id,
    String? customer,
    int? guestCount,
    DateTime? eventDate,
    OrderStatus? status,
    double? prepaymentPercent,
    double? prepaymentAmount,
    List<OrderDish>? dishes,
    List<OrderExtraExpense>? extraExpenses,
    List<String>? completedPrepItemIds,
    String? comment,
    DateTime? createdAt,
  }) {
    return BanquetOrder(
      id: id ?? this.id,
      customer: customer ?? this.customer,
      guestCount: guestCount ?? this.guestCount,
      eventDate: eventDate ?? this.eventDate,
      status: status ?? this.status,
      prepaymentPercent: prepaymentPercent ?? this.prepaymentPercent,
      prepaymentAmount: prepaymentAmount ?? this.prepaymentAmount,
      dishes: dishes ?? this.dishes,
      extraExpenses: extraExpenses ?? this.extraExpenses,
      completedPrepItemIds:
          completedPrepItemIds ?? this.completedPrepItemIds,
      comment: comment ?? this.comment,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'customer': customer,
        'guestCount': guestCount,
        'eventDate': eventDate.toIso8601String(),
        'status': status.name,
        'prepaymentPercent': prepaymentPercent,
        'prepaymentAmount': prepaymentAmount,
        'dishes': dishes.map((e) => e.toJson()).toList(),
        'extraExpenses': extraExpenses.map((e) => e.toJson()).toList(),
        'completedPrepItemIds': completedPrepItemIds,
        'comment': comment,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory BanquetOrder.fromJson(Map<String, dynamic> json) {
    final dishes = <OrderDish>[];
    final rawDishes = json['dishes'];
    if (rawDishes is List) {
      for (final raw in rawDishes) {
        final map = _stringMap(raw);
        if (map == null) continue;
        try {
          dishes.add(OrderDish.fromJson(map));
        } catch (_) {
          // Повреждённое блюдо пропускаем, остальные сохраняем.
        }
      }
    }
    final extraExpenses = <OrderExtraExpense>[];
    final rawExtraExpenses = json['extraExpenses'];
    if (rawExtraExpenses is List) {
      for (final raw in rawExtraExpenses) {
        final map = _stringMap(raw);
        if (map == null) continue;
        try {
          extraExpenses.add(OrderExtraExpense.fromJson(map));
        } catch (_) {
          // Повреждённый расход пропускаем, остальные сохраняем.
        }
      }
    }
    final completedPrepItemIds = <String>[];
    final rawCompleted = json['completedPrepItemIds'];
    if (rawCompleted is List) {
      for (final item in rawCompleted) {
        if (item is String && item.trim().isNotEmpty &&
            !completedPrepItemIds.contains(item)) {
          completedPrepItemIds.add(item);
        }
      }
    }
    final rawGuestCount = json['guestCount'];
    final rawStatus = json['status'];
    return BanquetOrder(
      id: _requiredId(json, 'id'),
      customer: _stringOr(json, 'customer'),
      guestCount: rawGuestCount is num && rawGuestCount.isFinite
          ? rawGuestCount.toInt()
          : 0,
      eventDate: _dateOr(json, 'eventDate'),
      status: OrderStatus.fromName(rawStatus is String ? rawStatus : null),
      prepaymentPercent: _doubleOr(json, 'prepaymentPercent', 0),
      prepaymentAmount: _doubleOr(json, 'prepaymentAmount', 0),
      dishes: dishes,
      extraExpenses: extraExpenses,
      completedPrepItemIds: completedPrepItemIds,
      comment: _stringOr(json, 'comment'),
      createdAt: _dateOr(json, 'createdAt'),
      updatedAt: _dateOr(json, 'updatedAt'),
    );
  }
}