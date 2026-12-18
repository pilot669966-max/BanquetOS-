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
      };

  factory OrderDish.fromJson(Map<String, dynamic> json) => OrderDish(
        recipeId: json['recipeId'] as String,
        dishName: (json['dishName'] as String?) ?? '',
        yieldGrams: (json['yieldGrams'] as num?)?.toDouble() ?? 0,
        portions: (json['portions'] as num?)?.toDouble() ?? 0,
        pricePerPortion: (json['pricePerPortion'] as num?)?.toDouble() ?? 0,
      );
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
    this.comment = '',
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : eventDate = eventDate ?? DateTime.now(),
        dishes = dishes ?? [],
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

  /// Произвольный комментарий к заказу.
  String comment;

  final DateTime createdAt;
  DateTime updatedAt;

  /// Общий вес банкета (кг).
  double get totalWeightKg {
    final value = dishes.fold<double>(0, (sum, d) => sum + d.totalWeightKg);
    return value.isFinite ? value : 0;
  }

  /// Итоговая сумма банкета (BYN).
  double get totalAmount {
    final value = dishes.fold<double>(0, (sum, d) => sum + d.total);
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
    String? customer,
    int? guestCount,
    DateTime? eventDate,
    OrderStatus? status,
    double? prepaymentPercent,
    double? prepaymentAmount,
    List<OrderDish>? dishes,
    String? comment,
  }) {
    return BanquetOrder(
      id: id,
      customer: customer ?? this.customer,
      guestCount: guestCount ?? this.guestCount,
      eventDate: eventDate ?? this.eventDate,
      status: status ?? this.status,
      prepaymentPercent: prepaymentPercent ?? this.prepaymentPercent,
      prepaymentAmount: prepaymentAmount ?? this.prepaymentAmount,
      dishes: dishes ?? this.dishes,
      comment: comment ?? this.comment,
      createdAt: createdAt,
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
        'comment': comment,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory BanquetOrder.fromJson(Map<String, dynamic> json) => BanquetOrder(
        id: json['id'] as String,
        customer: (json['customer'] as String?) ?? '',
        guestCount: (json['guestCount'] as num?)?.toInt() ?? 0,
        eventDate: DateTime.tryParse(json['eventDate'] as String? ?? ''),
        status: OrderStatus.fromName(json['status'] as String?),
        prepaymentPercent: (json['prepaymentPercent'] as num?)?.toDouble() ?? 0,
        prepaymentAmount: (json['prepaymentAmount'] as num?)?.toDouble() ?? 0,
        dishes: (json['dishes'] as List<dynamic>? ?? [])
            .map((e) => OrderDish.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        comment: (json['comment'] as String?) ?? '',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
      );
}