import 'product.dart';

String _requiredProductId(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Некорректное поле "productId"');
  }
  return trimmed;
}

double _finiteOrZero(Object? value) {
  if (value is num && value.isFinite) return value.toDouble();
  return 0;
}

DateTime? _dateOrNull(Object? value) {
  if (value is DateTime) return value.toUtc();
  if (value is num) {
    return DateTime.fromMillisecondsSinceEpoch(value.round(), isUtc: true);
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return DateTime.tryParse(trimmed)?.toUtc();
  }
  return null;
}

String? _optionalText(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Запись истории изменения цены продукта.
///
/// Хранится в Hive-box `price_history` под ключом [id]. Для удаления
/// используется tombstone с тем же ключом (`updatedAt`/`deletedAt`),
/// поэтому [id] должен быть стабильным между устройствами и бэкапами.
class PriceHistoryEntry {
  PriceHistoryEntry({
    String? id,
    required String productId,
    required DateTime date,
    required double oldPrice,
    required double newPrice,
    this.priceBase = PriceBase.perKg,
    this.unit = ProductUnit.kilogram,
    String? source,
    String? supplier,
    DateTime? updatedAt,
    DateTime? deletedAt,
  })  : productId = _requiredProductId(productId),
        id = (id != null && id.trim().isNotEmpty)
            ? id.trim()
            : idFor(productId, date),
        date = date.toUtc(),
        oldPrice = _finiteOrZero(oldPrice),
        newPrice = _finiteOrZero(newPrice),
        source = _optionalText(source),
        supplier = _optionalText(supplier),
        updatedAt = (updatedAt ?? date).toUtc(),
        deletedAt = deletedAt?.toUtc();

  /// Стабильный составной ключ записи: продукт + момент изменения цены (UTC).
  static String idFor(String productId, DateTime date) =>
      '${productId.trim()}:${date.toUtc().toIso8601String()}';

  final String id;
  final String productId;
  final DateTime date;
  final double oldPrice;
  final double newPrice;
  final PriceBase priceBase;
  final ProductUnit unit;
  final String? source;
  final String? supplier;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'productId': productId,
        'date': date.toUtc().toIso8601String(),
        'oldPrice': oldPrice,
        'newPrice': newPrice,
        'priceBase': priceBase.name,
        'unit': unit.name,
        if (source != null) 'source': source,
        if (supplier != null) 'supplier': supplier,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null) 'deletedAt': deletedAt!.toUtc().toIso8601String(),
      };

  factory PriceHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawProductId = json['productId'];
    final productId =
        _requiredProductId(rawProductId is String ? rawProductId : '');
    final updatedAt = _dateOrNull(json['updatedAt']);
    final deletedAt = _dateOrNull(json['deletedAt']);
    final date = _dateOrNull(json['date']) ?? updatedAt ?? deletedAt;
    if (date == null) {
      throw const FormatException('Некорректное поле "date"');
    }
    final rawId = json['id'];
    final rawPriceBase = json['priceBase'];
    final rawUnit = json['unit'];
    return PriceHistoryEntry(
      id: rawId is String ? rawId : null,
      productId: productId,
      date: date,
      oldPrice: _finiteOrZero(json['oldPrice']),
      newPrice: _finiteOrZero(json['newPrice']),
      priceBase: PriceBase.fromName(
        rawPriceBase is String ? rawPriceBase : null,
      ),
      unit: ProductUnit.fromName(rawUnit is String ? rawUnit : null),
      source: _optionalText(json['source']),
      supplier: _optionalText(json['supplier']),
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }
}
