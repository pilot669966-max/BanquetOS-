import '../utils/formatters.dart';
import 'product.dart';

String _requiredText(Object? value, String field) {
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  throw FormatException('Некорректное поле "$field"');
}

String? _optionalText(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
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

double _quantityOrZero(Object? value) {
  if (value is num && value.isFinite && value > 0) return value.toDouble();
  return 0;
}

/// Тип складской операции.
enum StockMovementType {
  income('Приход'),
  expense('Расход'),
  writeOff('Списание');

  const StockMovementType(this.label);

  final String label;

  static StockMovementType fromName(String? name) => StockMovementType.values
      .firstWhere((type) => type.name == name, orElse: () => StockMovementType.income);
}

/// Движение по складу: приход, расход или списание.
///
/// Хранится в Hive-box склада под ключом [id]. Для удаления используется
/// tombstone с тем же ключом (`updatedAt`/`deletedAt`), поэтому [id] должен
/// быть стабильным между устройствами и бэкапами.
class StockMovement {
  StockMovement({
    String? id,
    required String itemId,
    required this.type,
    double quantity = 0,
    this.unit = ProductUnit.kilogram,
    DateTime? date,
    String? comment,
    String? purchaseId,
    String? supplier,
    DateTime? updatedAt,
    DateTime? deletedAt,
  })  : id = (id != null && id.trim().isNotEmpty) ? id.trim() : newId(),
        itemId = _requiredText(itemId, 'itemId'),
        quantity = _quantityOrZero(quantity),
        date = (date ?? DateTime.now()).toUtc(),
        comment = _optionalText(comment),
        purchaseId = _optionalText(purchaseId),
        supplier = _optionalText(supplier),
        updatedAt = (updatedAt ?? date ?? DateTime.now()).toUtc(),
        deletedAt = deletedAt?.toUtc();

  final String id;
  final String itemId;
  final StockMovementType type;
  final double quantity;
  final ProductUnit unit;
  final DateTime date;
  final String? comment;
  final String? purchaseId;
  final String? supplier;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  StockMovement copyWith({
    String? itemId,
    StockMovementType? type,
    double? quantity,
    ProductUnit? unit,
    DateTime? date,
    String? comment,
    String? purchaseId,
    String? supplier,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    bool clearComment = false,
    bool clearPurchaseId = false,
    bool clearSupplier = false,
  }) {
    return StockMovement(
      id: id,
      itemId: itemId ?? this.itemId,
      type: type ?? this.type,
      quantity: quantity ?? this.quantity,
      unit: unit ?? this.unit,
      date: date ?? this.date,
      comment: clearComment ? null : (comment ?? this.comment),
      purchaseId: clearPurchaseId ? null : (purchaseId ?? this.purchaseId),
      supplier: clearSupplier ? null : (supplier ?? this.supplier),
      updatedAt: updatedAt ?? DateTime.now(),
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'itemId': itemId,
        'type': type.name,
        'quantity': quantity,
        'unit': unit.name,
        'date': date.toUtc().toIso8601String(),
        if (comment != null) 'comment': comment,
        if (purchaseId != null) 'purchaseId': purchaseId,
        if (supplier != null) 'supplier': supplier,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null)
          'deletedAt': deletedAt!.toUtc().toIso8601String(),
      };

  factory StockMovement.fromJson(Map<String, dynamic> json) {
    final itemId = _requiredText(json['itemId'], 'itemId');
    final updatedAt = _dateOrNull(json['updatedAt']);
    final deletedAt = _dateOrNull(json['deletedAt']);
    final date = _dateOrNull(json['date']) ?? updatedAt ?? deletedAt;
    if (date == null) {
      throw const FormatException('Некорректное поле "date"');
    }
    final rawId = json['id'];
    final rawType = json['type'];
    final rawUnit = json['unit'];
    return StockMovement(
      id: rawId is String ? rawId : null,
      itemId: itemId,
      type: StockMovementType.fromName(
        rawType is String ? rawType : null,
      ),
      quantity: _quantityOrZero(json['quantity']),
      unit: ProductUnit.fromName(rawUnit is String ? rawUnit : null),
      date: date,
      comment: _optionalText(json['comment']),
      purchaseId: _optionalText(json['purchaseId']),
      supplier: _optionalText(json['supplier']),
      updatedAt: updatedAt,
      deletedAt: deletedAt,
    );
  }
}
