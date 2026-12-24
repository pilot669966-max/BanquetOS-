import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/stock_movement.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import 'warehouse_empty_state.dart';

/// История движений склада.
class WarehouseHistoryTab extends StatelessWidget {
  const WarehouseHistoryTab({
    super.key,
    required this.movements,
    required this.hasAnyMovements,
    required this.namesById,
    required this.canEdit,
    required this.onDelete,
  });

  final List<StockMovement> movements;
  final bool hasAnyMovements;
  final Map<String, String> namesById;
  final bool canEdit;
  final ValueChanged<StockMovement> onDelete;

  @override
  Widget build(BuildContext context) {
    if (!hasAnyMovements) {
      return const WarehouseEmptyState(
        icon: LucideIcons.history,
        title: 'Движений пока нет',
        message:
            'Приходы, расходы и списания появятся здесь после операций на складе.',
      );
    }
    if (movements.isEmpty) {
      return const WarehouseEmptyState(
        icon: LucideIcons.search,
        title: 'Ничего не найдено',
        message: 'Измените поисковый запрос или выберите другую категорию.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      itemCount: movements.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final movement = movements[index];
        return _MovementTile(
          movement: movement,
          itemName: namesById[movement.itemId] ?? 'Позиция склада',
          canEdit: canEdit,
          onDelete: () => onDelete(movement),
        );
      },
    );
  }
}

/// Карточка одного движения склада.
class _MovementTile extends StatelessWidget {
  const _MovementTile({
    required this.movement,
    required this.itemName,
    required this.canEdit,
    required this.onDelete,
  });

  final StockMovement movement;
  final String itemName;
  final bool canEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final isIncome = movement.type == StockMovementType.income;
    final color = switch (movement.type) {
      StockMovementType.income => c.accent,
      StockMovementType.expense => c.danger,
      StockMovementType.writeOff => c.accentWarm,
    };
    final icon = switch (movement.type) {
      StockMovementType.income => LucideIcons.packagePlus,
      StockMovementType.expense => LucideIcons.packageMinus,
      StockMovementType.writeOff => LucideIcons.trash2,
    };
    final details = <String>[
      if (movement.supplier != null) 'Поставщик: ${movement.supplier}',
      if (movement.comment != null) movement.comment!,
      if (movement.purchaseId != null && movement.comment == null)
        'Связано с закупкой',
    ].join(' · ');
    final sign = isIncome ? '+' : '−';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: cardDecoration(context: context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(kRadiusButton),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  itemName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${movement.type.label} · ${AppFormats.date(movement.date.toLocal())}',
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: c.textSecondary,
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    details,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall!.copyWith(
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 8, right: 8),
                child: Text(
                  '$sign${AppFormats.number(movement.quantity)} ${movement.unit.label}',
                  style: AppTheme.number(
                    theme.textTheme.bodyMedium!,
                    bold: true,
                  ).copyWith(fontSize: 13, color: color),
                ),
              ),
              if (canEdit)
                IconButton(
                  tooltip: 'Отменить движение',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    LucideIcons.undo2,
                    size: 17,
                    color: c.textSecondary,
                  ),
                  onPressed: onDelete,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
