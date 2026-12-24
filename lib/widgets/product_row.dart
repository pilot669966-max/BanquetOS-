import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/price_history_entry.dart';
import '../models/product.dart';
import '../theme/app_theme.dart';
import '../theme/app_text_styles.dart';
import '../utils/formatters.dart';
import 'price_growth_badge.dart';

/// Компактная строка продукта: слева название, категория, вес и КБЖУ,
/// справа — цена, единица измерения и цена за нетто-кг.
class ProductRow extends StatelessWidget {
  const ProductRow({
    super.key,
    required this.product,
    required this.onTap,
    this.priceHistory,
    this.onHistoryTap,
  });

  final Product product;
  final VoidCallback onTap;

  /// История цены продукта (новые сверху); из неё берётся последний рост.
  final List<PriceHistoryEntry>? priceHistory;

  /// Открытие истории цены; null — кнопка истории не показывается.
  final VoidCallback? onHistoryTap;

  PriceHistoryEntry? get _latestHistoryEntry =>
      PriceGrowthBadge.latestEntry(priceHistory);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final small = theme.textTheme.bodySmall!;
    final now = DateTime.now();
    final wastePercent = product.wastePercentFor(now);
    final netto = product.nettoFromGrossFor(product.grossWeight, now);
    final pricePerKgNetto = product.pricePerKgNettoFor(now);
    final gross = AppFormats.number(product.grossWeight);
    // Если все показатели КБЖУ нулевые — не выводим нулевую строку.
    final hasNoKbju = product.kcal == 0 &&
        product.protein == 0 &&
        product.fat == 0 &&
        product.carbs == 0;
    // При нулевом отходе нетто совпадает с брутто — показываем только вес.
    final weightLine = wastePercent <= 0
        ? '$gross г'
        : 'Брутто $gross г → Нетто ${AppFormats.number(netto)} г '
            '(-${AppFormats.percent(wastePercent)})';
    final latestHistory = _latestHistoryEntry;
    return Container(
      decoration: cardShadowDecoration(),
      child: Material(
        color: c.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
          side: BorderSide(color: c.cardBorder, width: 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(kRadiusCard),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        maxLines: 2,
                        softWrap: true,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium!.copyWith(
                          fontWeight: FontWeight.w600,
                          fontSize: 14.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      AppTheme.categoryBadgeWidget(
                        product.category,
                        context: context,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        weightLine,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.weightAndMacros.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (hasNoKbju)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: c.categoryGroceryBg,
                            borderRadius: BorderRadius.circular(kRadiusBadge),
                          ),
                          child: Text(
                            'КБЖУ не задано',
                            style: AppTextStyles.weightAndMacros.copyWith(
                              fontWeight: FontWeight.w600,
                              color: c.textSecondary,
                            ),
                          ),
                        )
                      else
                        Text(
                          'К ${AppFormats.number(product.kcal, decimals: 1)} · '
                          'Б ${AppFormats.number(product.protein, decimals: 1)} · '
                          'Ж ${AppFormats.number(product.fat, decimals: 1)} · '
                          'У ${AppFormats.number(product.carbs, decimals: 1)} на 100 г',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.weightAndMacros.copyWith(
                            color: c.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // Правая колонка по содержимому: валюта BYN не обрезается.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: IntrinsicWidth(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (product.hasNoPrice)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: c.badgeAgreedBg,
                              borderRadius: BorderRadius.circular(kRadiusBadge),
                            ),
                            child: Text(
                              'Цена не указана',
                              style: AppTextStyles.weightAndMacros.copyWith(
                                color: c.badgeAgreedText,
                              ),
                            ),
                          )
                        else
                          _PriceText(
                            AppFormats.money(product.price),
                            style: AppTextStyles.priceLarge.copyWith(
                              color: c.textPrimary,
                            ),
                          ),
                        const SizedBox(height: 2),
                        _PriceText(
                          product.priceBase.label,
                          style: small.copyWith(
                            fontSize: 12,
                            color: c.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        _PriceText(
                          'Нетто-кг',
                          style: small.copyWith(
                            fontSize: 11,
                            color: c.textSecondary,
                          ),
                        ),
                        _PriceText(
                          AppFormats.money(pricePerKgNetto),
                          style: AppTextStyles.priceAccent.copyWith(
                            color: c.accent,
                          ),
                        ),
                        if (latestHistory != null || onHistoryTap != null) ...[
                          const SizedBox(height: 6),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (latestHistory != null)
                                PriceGrowthBadge(
                                  entry: latestHistory,
                                  onTap: onHistoryTap,
                                ),
                              if (latestHistory != null &&
                                  onHistoryTap != null)
                                const SizedBox(width: 4),
                              if (onHistoryTap != null)
                                Tooltip(
                                  message: 'История цены',
                                  child: InkWell(
                                    onTap: onHistoryTap,
                                    borderRadius:
                                        BorderRadius.circular(kRadiusBadge),
                                    child: Padding(
                                      padding: const EdgeInsets.all(3),
                                      child: Icon(
                                        LucideIcons.history,
                                        size: 16,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Текст правой колонки без обрезки: на узком экране масштабируется, но виден целиком.
class _PriceText extends StatelessWidget {
  const _PriceText(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(
        text,
        textAlign: TextAlign.right,
        softWrap: false,
        maxLines: 1,
        style: style,
      ),
    );
  }
}
