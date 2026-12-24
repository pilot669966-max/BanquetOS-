import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/price_history_entry.dart';
import '../theme/app_theme.dart';
import '../theme/app_text_styles.dart';
import '../utils/formatters.dart';

/// Компактный бейдж последнего изменения цены продукта.
///
/// Показывает процент изменения `oldPrice -> newPrice` и подсвечивает его
/// по порогам: снижение — [AppThemeColors.accent], умеренный рост —
/// [AppThemeColors.accentWarm], заметный рост — [AppThemeColors.danger].
class PriceGrowthBadge extends StatelessWidget {
  const PriceGrowthBadge({super.key, this.entry, this.onTap});

  /// Последняя запись истории цены (новая сверху). Null — бейдж скрыт.
  final PriceHistoryEntry? entry;

  /// Нажатие на бейдж (например, открытие истории цены).
  final VoidCallback? onTap;

  /// Порог умеренного роста цены в процентах.
  static const double moderateGrowthThreshold = 10.0;

  /// Порог заметного роста цены в процентах.
  static const double highGrowthThreshold = 15.0;

  /// Процент изменения цены по записи истории; null — рост не показываем.
  static double? percentFor(PriceHistoryEntry? entry) {
    if (entry == null || entry.isDeleted) return null;
    final oldPrice = entry.oldPrice;
    final newPrice = entry.newPrice;
    if (!oldPrice.isFinite || !newPrice.isFinite || oldPrice <= 0) {
      return null;
    }
    final percent = (newPrice - oldPrice) / oldPrice * 100;
    if (!percent.isFinite) return null;
    return percent;
  }

  /// Самая свежая не удалённая запись истории; null — если записей нет.
  static PriceHistoryEntry? latestEntry(List<PriceHistoryEntry>? entries) {
    if (entries == null || entries.isEmpty) return null;
    PriceHistoryEntry? latest;
    for (final entry in entries) {
      if (entry.isDeleted) continue;
      if (latest == null ||
          entry.date.isAfter(latest.date) ||
          (entry.date == latest.date &&
              entry.updatedAt.isAfter(latest.updatedAt))) {
        latest = entry;
      }
    }
    return latest;
  }

  @override
  Widget build(BuildContext context) {
    final percent = percentFor(entry);
    if (percent == null) return const SizedBox.shrink();
    final c = AppThemeColors.of(context);
    final double value = percent;

    final Color color;
    final Color background;
    final IconData? icon;
    if (value < 0) {
      color = c.accent;
      background = c.accent.withValues(alpha: 0.14);
      icon = LucideIcons.trendingDown;
    } else if (value >= highGrowthThreshold) {
      color = c.danger;
      background = c.danger.withValues(alpha: 0.14);
      icon = LucideIcons.trendingUp;
    } else if (value >= moderateGrowthThreshold) {
      color = c.accentWarm;
      background = c.accentWarm.withValues(alpha: 0.16);
      icon = LucideIcons.trendingUp;
    } else {
      color = c.textSecondary;
      background = c.categoryGroceryBg;
      icon = value > 0 ? LucideIcons.trendingUp : null;
    }

    final label = value > 0
        ? '+${AppFormats.percent(value)}'
        : AppFormats.percent(value);

    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(kRadiusBadge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: AppTextStyles.weightAndMacros.copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );

    final content = onTap == null
        ? badge
        : Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(kRadiusBadge),
              child: badge,
            ),
          );

    return Tooltip(
      message: 'Изменение цены к предыдущему значению',
      child: content,
    );
  }
}
