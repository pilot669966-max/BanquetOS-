import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/inventory_item.dart';
import '../../models/product.dart';
import '../../models/stock_movement.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import 'warehouse_empty_state.dart';

/// Список остатков склада.
class WarehouseStockTab extends StatelessWidget {
  const WarehouseStockTab({
    super.key,
    required this.items,
    required this.hasAnyItems,
    required this.products,
    required this.canEdit,
    required this.onTapItem,
    required this.onAction,
  });

  final List<InventoryItem> items;
  final bool hasAnyItems;
  final Map<String, Product> products;
  final bool canEdit;
  final ValueChanged<InventoryItem> onTapItem;
  final void Function(InventoryItem item, StockMovementType type) onAction;

  @override
  Widget build(BuildContext context) {
    if (!hasAnyItems) {
      return const WarehouseEmptyState(
        icon: LucideIcons.warehouse,
        title: 'Склад пока пуст',
        message:
            'Оприходуйте закупку из списка закупок заказа — остатки появятся здесь.',
      );
    }
    if (items.isEmpty) {
      return const WarehouseEmptyState(
        icon: LucideIcons.search,
        title: 'Ничего не найдено',
        message: 'Измените поисковый запрос или выберите другую категорию.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final item = items[index];
        final category =
            products[item.productId]?.category ?? Product.defaultCategory;
        return _InventoryTile(
          item: item,
          category: category,
          canEdit: canEdit,
          onTap: () => onTapItem(item),
          onAction: (type) => onAction(item, type),
        );
      },
    );
  }
}

/// Карточка остатка продукта с меню движений.
class _InventoryTile extends StatelessWidget {
  const _InventoryTile({
    required this.item,
    required this.category,
    required this.canEdit,
    required this.onTap,
    required this.onAction,
  });

  final InventoryItem item;
  final String category;
  final bool canEdit;
  final VoidCallback onTap;
  final ValueChanged<StockMovementType> onAction;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final hasStock = item.quantity > 0;
    return Container(
      decoration: cardDecoration(context: context),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadiusCard),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium!.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          AppTheme.categoryBadgeWidget(
                            category,
                            context: context,
                          ),
                          Text(
                            '${AppFormats.number(item.quantity)} ${item.unit.label}',
                            style: AppTheme.number(
                              theme.textTheme.bodyMedium!,
                              bold: true,
                            ).copyWith(
                              fontSize: 14,
                              color: hasStock ? c.textPrimary : c.danger,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (canEdit)
                  PopupMenuButton<StockMovementType>(
                    tooltip: 'Действия',
                    icon: Icon(
                      LucideIcons.moreVertical,
                      size: 18,
                      color: c.textSecondary,
                    ),
                    onSelected: onAction,
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: StockMovementType.income,
                        child: _MenuRow(
                          icon: LucideIcons.packagePlus,
                          label: 'Приход',
                        ),
                      ),
                      PopupMenuItem(
                        value: StockMovementType.expense,
                        child: _MenuRow(
                          icon: LucideIcons.packageMinus,
                          label: 'Расход',
                        ),
                      ),
                      PopupMenuItem(
                        value: StockMovementType.writeOff,
                        child: _MenuRow(
                          icon: LucideIcons.trash2,
                          label: 'Списание',
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return Row(
      children: [
        Icon(icon, size: 16, color: c.textSecondary),
        const SizedBox(width: 8),
        Text(label, style: const TextStyle(fontSize: 14)),
      ],
    );
  }
}
