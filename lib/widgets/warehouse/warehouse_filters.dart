import '../../models/inventory_item.dart';
import '../../models/product.dart';
import '../../models/stock_movement.dart';

/// Фильтрует позиции склада по поисковому запросу и категории.
List<InventoryItem> filterWarehouseItems(
  List<InventoryItem> items,
  Map<String, Product> products,
  String query,
  String? category,
) {
  final normalized = query.trim().toLowerCase();
  return items.where((item) {
    if (normalized.isNotEmpty &&
        !item.name.toLowerCase().contains(normalized) &&
        !item.productId.toLowerCase().contains(normalized)) {
      return false;
    }
    if (category != null) {
      final itemCategory =
          products[item.productId]?.category ?? Product.defaultCategory;
      if (itemCategory != category) return false;
    }
    return true;
  }).toList();
}

/// Фильтрует историю движений по поисковому запросу и категории.
List<StockMovement> filterWarehouseMovements(
  List<StockMovement> movements,
  List<InventoryItem> items,
  Map<String, Product> products,
  String query,
  String? category,
) {
  final itemById = {for (final item in items) item.id: item};
  final normalized = query.trim().toLowerCase();
  return movements.where((movement) {
    final item = itemById[movement.itemId];
    final name = item?.name ?? products[movement.itemId]?.name ?? '';
    if (category != null) {
      final productId = item?.productId ?? movement.itemId;
      final itemCategory =
          products[productId]?.category ?? Product.defaultCategory;
      if (itemCategory != category) return false;
    }
    if (normalized.isEmpty) return true;
    return name.toLowerCase().contains(normalized) ||
        (movement.comment ?? '').toLowerCase().contains(normalized) ||
        (movement.supplier ?? '').toLowerCase().contains(normalized) ||
        (movement.purchaseId ?? '').toLowerCase().contains(normalized);
  }).toList();
}
