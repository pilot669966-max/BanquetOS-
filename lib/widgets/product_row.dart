import 'package:material_ui/material_ui.dart';

import '../models/product.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

/// Компактная строка продукта: название, брутто/нетто/отход, КБЖУ и цены.
class ProductRow extends StatelessWidget {
  const ProductRow({super.key, required this.product, required this.onTap});

  final Product product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    final now = DateTime.now();
    final wastePercent = product.wastePercentFor(now);
    final netto = product.nettoFromGrossFor(product.grossWeight, now);
    final pricePerKgNetto = product.pricePerKgNettoFor(now);
    final gross = AppFormats.number(product.grossWeight);
    // При нулевом отходе нетто совпадает с брутто — показываем только вес.
    final weightLine = wastePercent <= 0
        ? '$gross г'
        : 'Брутто $gross г → Нетто ${AppFormats.number(netto)} г '
            '(-${AppFormats.percent(wastePercent)})';
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kRadiusCard),
        side: kCardBorderSide,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(kRadiusCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        // Бейдж не забирает больше половины строки, чтобы
                        // название всегда помещалось даже на 320 px.
                        final badgeMaxWidth =
                            ((constraints.maxWidth - 8) * 0.5).clamp(0.0, 110.0).toDouble();
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                product.name,
                                maxLines: 2,
                                softWrap: true,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium!.copyWith(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: badgeMaxWidth),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.background,
                                  borderRadius: BorderRadius.circular(kRadiusBadge),
                                  border: Border.fromBorderSide(kCardBorderSide),
                                ),
                                child: Text(
                                  product.category,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 2),
                    Text(
                      weightLine,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.number(small, bold: false).copyWith(fontSize: 12.5),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'К ${AppFormats.number(product.kcal, decimals: 1)} · '
                      'Б ${AppFormats.number(product.protein, decimals: 1)} · '
                      'Ж ${AppFormats.number(product.fat, decimals: 1)} · '
                      'У ${AppFormats.number(product.carbs, decimals: 1)} на 100 г',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.number(small, bold: false).copyWith(fontSize: 12.5),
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
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.badgeContractBg,
                            borderRadius: BorderRadius.circular(kRadiusBadge),
                          ),
                          child: const Text(
                            'Не указана цена',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.badgeContractText,
                            ),
                          ),
                        )
                      else
                        _PriceText(
                          AppFormats.money(product.price),
                          style: AppTheme.number(
                            theme.textTheme.bodyMedium!,
                            bold: true,
                          ).copyWith(fontSize: 13),
                        ),
                      const SizedBox(height: 1),
                      _PriceText(
                        product.priceBase.label,
                        style: small.copyWith(fontSize: 12),
                      ),
                      const SizedBox(height: 1),
                      _PriceText(
                        'Нетто-кг: ${AppFormats.money(pricePerKgNetto)}',
                        style: AppTheme.number(small, bold: true).copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ],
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
