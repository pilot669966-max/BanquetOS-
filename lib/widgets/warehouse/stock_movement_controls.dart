import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/inventory_item.dart';
import '../../models/stock_movement.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';

/// Шапка шторки движения с заголовком и кнопкой закрытия.
class MovementSheetHeader extends StatelessWidget {
  const MovementSheetHeader({super.key, required this.onClose});

  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(LucideIcons.boxes, size: 18, color: c.accent),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Движение по складу',
            style: theme.textTheme.titleMedium!
                .copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          tooltip: 'Закрыть',
          visualDensity: VisualDensity.compact,
          icon: const Icon(LucideIcons.x, size: 18),
          onPressed: onClose,
        ),
      ],
    );
  }
}

/// Карточка позиции склада в шторке движения.
class MovementItemCard extends StatelessWidget {
  const MovementItemCard({super.key, required this.item});

  final InventoryItem item;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(
        radius: kRadiusButton,
        context: context,
      ),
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
                const SizedBox(height: 4),
                Text(
                  'Остаток: ${AppFormats.number(item.quantity)} ${item.unit.label}',
                  style: AppTheme.number(
                    theme.textTheme.bodySmall!,
                  ).copyWith(color: c.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Переключатель типа складской операции.
class MovementTypeSelector extends StatelessWidget {
  const MovementTypeSelector({
    super.key,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final StockMovementType selected;
  final bool enabled;
  final ValueChanged<StockMovementType> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final type in StockMovementType.values)
          _MovementTypeChip(
            label: type.label,
            selected: selected == type,
            onTap: enabled ? () => onChanged(type) : null,
          ),
      ],
    );
  }
}

/// Пилюля выбора типа складской операции.
class _MovementTypeChip extends StatelessWidget {
  const _MovementTypeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: c.accent,
      disabledColor: c.cardBorder,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected ? c.onAccent : c.textPrimary,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusBadge),
        side: selected
            ? BorderSide.none
            : BorderSide(color: c.cardBorder, width: 1),
      ),
      onSelected: onTap == null ? null : (_) => onTap!(),
    );
  }
}
