import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// Переключатель «Остатки / История» в едином скруглённом контейнере.
class WarehouseModeToggle extends StatelessWidget {
  const WarehouseModeToggle({
    super.key,
    required this.showHistory,
    required this.stockCount,
    required this.historyCount,
    required this.onChanged,
  });

  final bool showHistory;
  final int stockCount;
  final int historyCount;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(kRadiusButton),
        border: Border.all(color: c.cardBorder, width: 1),
      ),
      child: Row(
        children: [
          _ModeSegment(
            label: 'Остатки · $stockCount',
            selected: !showHistory,
            onTap: () => onChanged(false),
          ),
          const SizedBox(width: 4),
          _ModeSegment(
            label: 'История · $historyCount',
            selected: showHistory,
            onTap: () => onChanged(true),
          ),
        ],
      ),
    );
  }
}

class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return Expanded(
      child: Material(
        color: selected ? c.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: SizedBox(
            height: 40,
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? c.onAccent : c.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Пилюля-фильтр категории склада.
class WarehouseCategoryChip extends StatelessWidget {
  const WarehouseCategoryChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: c.accent,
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
      onSelected: (_) => onSelected(),
    );
  }
}

/// Предупреждение о режиме только для чтения из-за роли пользователя.
class WarehouseReadOnlyNotice extends StatelessWidget {
  const WarehouseReadOnlyNotice({
    super.key,
    required this.message,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.iconSize = 16,
  });

  final String message;
  final EdgeInsetsGeometry padding;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: c.accentWarm.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.accentWarm.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.lock, size: iconSize, color: c.accentWarm),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(color: c.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}
