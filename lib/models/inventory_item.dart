import 'product.dart';

String _requiredText(Object? value, String field) {
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  throw FormatException('Некорректное поле "$field"');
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

/// Количество на складе: конечное неотрицательное число.
double _quantityOrZero(Object? value) {
  if (value is num && value.isFinite && value > 0) return value.toDouble();
  return 0;
}

/// Остаток продукта на складе.
///
/// Хранится в Hive-box склада под ключом [id]. Для удаления используется
/// tombstone с тем же ключом (`updatedAt`/`deletedAt`), поэтому [id] должен
/// быть стабильным между устройствами и бэкапами.
class InventoryItem {
  InventoryItem({
    String? id,
    required String productId,
    required String name,
    this.unit = ProductUnit.kilogram,
    double quantity = 0,
    DateTime? updatedAt,
    DateTime? deletedAt,
  })  : productId = _requiredText(productId, 'productId'),
        name = _requiredText(name, 'name'),
        id = (id != null && id.trim().isNotEmpty)
            ? id.trim()
            : _requiredText(productId, 'productId'),
        quantity = _quantityOrZero(quantity),
        updatedAt = (updatedAt ?? DateTime.now()).toUtc(),
        deletedAt = deletedAt?.toUtc();

  final String id;
  final String productId;
  final String name;
  final ProductUnit unit;
  final double quantity;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  InventoryItem copyWith({
    String? productId,
    String? name,
    ProductUnit? unit,
    double? quantity,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) {
    return InventoryItem(
      id: id,
      productId: productId ?? this.productId,
      name: name ?? this.name,
      unit: unit ?? this.unit,
      quantity: quantity ?? this.quantity,
      updatedAt: updatedAt ?? DateTime.now(),
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'productId': productId,
        'name': name,
        'unit': unit.name,
        'quantity': quantity,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null)
          'deletedAt': deletedAt!.toUtc().toIso8601String(),
      };

  factory InventoryItem.fromJson(Map<String, dynamic> json) {
    final rawUpdatedAt = json['updatedAt'];
    final deletedAt = _dateOrNull(json['deletedAt']);
    final updatedAt = _dateOrNull(rawUpdatedAt) ??
        deletedAt ??
        DateTime.now().toUtc();
    final rawId = json['id'];
    final rawProductId = json['productId'];
    final productId = _requiredText(rawProductId, 'productId');
    final rawName = json['name'];
    final name = (rawName is String && rawName.trim().isNotEmpty)
        ? rawName
        : productId;
    final rawUnit = json['unit'];
    return InventoryItem(
      id: rawId is String ? rawId : null,
      productId: productId,
      name: name,
      unit: ProductUnit.fromName(rawUnit is String ? rawUnit : null),
      quantity: _quantityOrZero(json['quantity']),
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }
}
