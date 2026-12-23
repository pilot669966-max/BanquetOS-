import '../utils/formatters.dart';

/// Источник, из которого получен черновик заказа.
enum OrderImportSource { text, photo, excel, pdf }

double? _parseNumber(Object? raw) {
  if (raw == null) return null;
  if (raw is num) return raw.isFinite ? raw.toDouble() : null;
  if (raw is String) {
    final normalized = raw.trim().replaceAll(',', '.');
    if (normalized.isEmpty) return null;
    final value = double.tryParse(normalized);
    return value != null && value.isFinite ? value : null;
  }
  return null;
}

final RegExp _dmyDate = RegExp(r'^(\d{1,2})[./](\d{1,2})[./](\d{2}|\d{4})$');

DateTime? _parseDate(Object? raw) {
  if (raw is! String) return null;
  final value = raw.trim();
  if (value.isEmpty) return null;
  final iso = DateTime.tryParse(value);
  if (iso != null) return iso;
  final match = _dmyDate.firstMatch(value);
  if (match == null) return null;
  final day = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  var year = int.tryParse(match.group(3)!);
  if (day == null || month == null || year == null) return null;
  if (year < 100) year += 2000;
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

Object? _firstKey(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value != null) return value;
  }
  return null;
}

/// Блюдо, распознанное из текста/фото/таблицы клиента.
class ImportedDishDraft {
  ImportedDishDraft({
    String? id,
    required this.name,
    this.recipeId,
    this.portions,
    this.pricePerPortion,
    this.yieldGrams,
    this.note = '',
  }) : id = (id == null || id.trim().isEmpty) ? newId() : id;

  final String id;
  String name;
  String? recipeId;
  double? portions;
  double? pricePerPortion;
  double? yieldGrams;
  String note;

  ImportedDishDraft copyWith({
    String? name,
    String? recipeId,
    bool clearRecipeId = false,
    double? portions,
    bool clearPortions = false,
    double? pricePerPortion,
    bool clearPricePerPortion = false,
    double? yieldGrams,
    bool clearYieldGrams = false,
    String? note,
  }) {
    return ImportedDishDraft(
      id: id,
      name: name ?? this.name,
      recipeId: clearRecipeId ? null : (recipeId ?? this.recipeId),
      portions: clearPortions ? null : (portions ?? this.portions),
      pricePerPortion: clearPricePerPortion
          ? null
          : (pricePerPortion ?? this.pricePerPortion),
      yieldGrams:
          clearYieldGrams ? null : (yieldGrams ?? this.yieldGrams),
      note: note ?? this.note,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'recipeId': recipeId,
        'portions': portions,
        'pricePerPortion': pricePerPortion,
        'yieldGrams': yieldGrams,
        'note': note,
      };

  static ImportedDishDraft? tryFromJson(Object? raw, List<String> warnings) {
    if (raw is! Map) {
      warnings.add('Пропущено блюдо: некорректный формат записи');
      return null;
    }
    final json = Map<String, dynamic>.from(raw);
    final rawName = _firstKey(json, const ['name', 'dishName', 'title']);
    final name = rawName is String ? rawName.trim() : '';
    if (name.isEmpty) {
      warnings.add('Пропущено блюдо без названия');
      return null;
    }
    final rawId = json['id'];
    final recipeRaw = json['recipeId'];
    final recipeId =
        recipeRaw is String && recipeRaw.trim().isNotEmpty ? recipeRaw : null;

    double? number(List<String> keys, {required bool requirePositive}) {
      final value = _parseNumber(_firstKey(json, keys));
      if (value == null) return null;
      if (value < 0 || (requirePositive && value == 0)) {
        warnings.add('Блюдо «$name»: некорректное число, значение сброшено');
        return null;
      }
      return value;
    }

    final portions = number(
      const ['portions', 'quantity', 'qty'],
      requirePositive: true,
    );
    final price = number(
      const ['pricePerPortion', 'price'],
      requirePositive: false,
    );
    final yieldGrams = number(
      const ['yieldGrams', 'yield'],
      requirePositive: true,
    );
    final noteRaw = json['note'];
    return ImportedDishDraft(
      id: rawId is String ? rawId : null,
      name: name,
      recipeId: recipeId,
      portions: portions,
      pricePerPortion: price,
      yieldGrams: yieldGrams,
      note: noteRaw is String ? noteRaw.trim() : '',
    );
  }
}

/// Черновик заказа, полученный из сообщения клиента или таблицы.
class OrderImportDraft {
  OrderImportDraft({
    this.customer,
    this.guestCount,
    this.eventDate,
    this.comment = '',
    List<ImportedDishDraft>? dishes,
    this.source = OrderImportSource.text,
    List<String>? warnings,
  })  : dishes = dishes ?? [],
        warnings = warnings ?? [];

  String? customer;
  int? guestCount;
  DateTime? eventDate;
  String comment;
  List<ImportedDishDraft> dishes;
  OrderImportSource source;
  final List<String> warnings;

  OrderImportDraft copyWith({
    String? customer,
    bool clearCustomer = false,
    int? guestCount,
    bool clearGuestCount = false,
    DateTime? eventDate,
    bool clearEventDate = false,
    String? comment,
    List<ImportedDishDraft>? dishes,
    OrderImportSource? source,
    List<String>? warnings,
  }) {
    return OrderImportDraft(
      customer: clearCustomer ? null : (customer ?? this.customer),
      guestCount: clearGuestCount ? null : (guestCount ?? this.guestCount),
      eventDate: clearEventDate ? null : (eventDate ?? this.eventDate),
      comment: comment ?? this.comment,
      dishes: dishes ?? this.dishes,
      source: source ?? this.source,
      warnings: warnings ?? List.of(this.warnings),
    );
  }

  Map<String, dynamic> toJson() => {
        'customer': customer,
        'guestCount': guestCount,
        'eventDate': eventDate?.toIso8601String(),
        'comment': comment,
        'dishes': dishes.map((e) => e.toJson()).toList(),
        'source': source.name,
        'warnings': warnings,
      };

  factory OrderImportDraft.fromJson(Map<String, dynamic> json) {
    final warnings = <String>[];
    final rawCustomer = _firstKey(json, const ['customer', 'client', 'name']);
    final customer = rawCustomer is String && rawCustomer.trim().isNotEmpty
        ? rawCustomer.trim()
        : null;

    int? guestCount;
    final rawGuests = _firstKey(json, const ['guestCount', 'guests']);
    final parsedGuests = _parseNumber(rawGuests);
    if (parsedGuests != null) {
      if (parsedGuests > 0) {
        guestCount = parsedGuests.round();
      } else {
        warnings.add('Некорректное количество гостей');
      }
    }

    final eventDate = _parseDate(
      _firstKey(json, const ['eventDate', 'date']),
    );

    final commentRaw = json['comment'];
    final comment = commentRaw is String ? commentRaw.trim() : '';

    final dishes = <ImportedDishDraft>[];
    final rawDishes = json['dishes'];
    if (rawDishes is List) {
      for (final raw in rawDishes) {
        final dish = ImportedDishDraft.tryFromJson(raw, warnings);
        if (dish != null) dishes.add(dish);
      }
    }

    final rawSource = json['source'];
    final source = OrderImportSource.values.firstWhere(
      (e) => e.name == rawSource,
      orElse: () => OrderImportSource.text,
    );

    final rawWarnings = json['warnings'];
    if (rawWarnings is List) {
      for (final item in rawWarnings) {
        if (item is String && item.trim().isNotEmpty) {
          warnings.add(item.trim());
        }
      }
    }

    return OrderImportDraft(
      customer: customer,
      guestCount: guestCount,
      eventDate: eventDate,
      comment: comment,
      dishes: dishes,
      source: source,
      warnings: warnings,
    );
  }
}
