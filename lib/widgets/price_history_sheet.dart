import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/price_history_entry.dart';
import '../theme/app_text_styles.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'price_growth_badge.dart';

/// Человекочитаемое название источника изменения цены.
String priceHistorySourceLabel(String? source) {
  final raw = source?.trim();
  if (raw == null || raw.isEmpty) return 'Не указан';
  final key = raw.toLowerCase();
  if (key.contains('scan') || key.contains('receipt') || key.contains('скан')) {
    return 'Сканер';
  }
  if (key.contains('import') || key.contains('price') || key.contains('импорт')) {
    return 'Импорт';
  }
  if (key.contains('manual') || key.contains('edit') || key.contains('ручн')) {
    return 'Вручную';
  }
  if (key.contains('sync') || key.contains('синхр')) return 'Синхронизация';
  return raw;
}

/// Открывает нижнюю шторку с историей изменения цены продукта.
Future<void> showPriceHistorySheet(
  BuildContext context, {
  required String productId,
  required String productName,
  List<PriceHistoryEntry>? entries,
}) {
  final c = AppThemeColors.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: c.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusCard)),
    ),
    builder: (_) => PriceHistorySheet(
      productId: productId,
      productName: productName,
      entries: entries,
    ),
  );
}

/// Содержимое шторки истории цены: список изменений и пустое состояние.
class PriceHistorySheet extends StatefulWidget {
  const PriceHistorySheet({
    super.key,
    required this.productId,
    required this.productName,
    this.entries,
  });

  final String productId;
  final String productName;

  /// Готовая история; если null — читается из [DatabaseService].
  final List<PriceHistoryEntry>? entries;

  @override
  State<PriceHistorySheet> createState() => _PriceHistorySheetState();
}

class _PriceHistorySheetState extends State<PriceHistorySheet> {
  late List<PriceHistoryEntry> _entries;

  @override
  void initState() {
    super.initState();
    final source = widget.entries ??
        DatabaseService.instance.getPriceHistory(widget.productId);
    // Копия без tombstone, новые сверху — даже если снаружи передали сырой список.
    _entries = source.where((entry) => !entry.isDeleted).toList()
      ..sort((a, b) {
        final byDate = b.date.compareTo(a.date);
        if (byDate != 0) return byDate;
        return b.updatedAt.compareTo(a.updatedAt);
      });
  }

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.8;
    final name = widget.productName.trim();

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Icon(LucideIcons.history, size: 20, color: c.accent),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'История цены',
                          style: theme.textTheme.titleMedium!.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (name.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            name,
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
                  IconButton(
                    tooltip: 'Закрыть',
                    icon: const Icon(LucideIcons.x, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: c.cardBorder),
            if (_entries.isEmpty)
              const _EmptyPriceHistory()
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(16),
                  itemCount: _entries.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) =>
                      _PriceHistoryTile(entry: _entries[index]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyPriceHistory extends StatelessWidget {
  const _EmptyPriceHistory();

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(LucideIcons.clock, size: 32, color: c.textSecondary),
          const SizedBox(height: 16),
          Text(
            'История цены пока пуста',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium!.copyWith(
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Изменения стоимости появятся здесь после сохранения новой цены.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall!.copyWith(color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _PriceHistoryTile extends StatelessWidget {
  const _PriceHistoryTile({required this.entry});

  final PriceHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final meta = <String>[
      '${entry.priceBase.label} · ${entry.unit.label}',
      'Источник: ${priceHistorySourceLabel(entry.source)}',
      if (entry.supplier != null) 'Поставщик: ${entry.supplier}',
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context: context, radius: kRadiusButton),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  AppFormats.date(entry.date.toLocal()),
                  style: theme.textTheme.bodySmall!.copyWith(
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PriceGrowthBadge(entry: entry),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                AppFormats.money(entry.oldPrice),
                style: AppTextStyles.weightAndMacros.copyWith(
                  fontWeight: FontWeight.w500,
                  color: c.textSecondary,
                  decoration: TextDecoration.lineThrough,
                ),
              ),
              Icon(LucideIcons.arrowRight, size: 14, color: c.textSecondary),
              Text(
                AppFormats.money(entry.newPrice),
                style: AppTextStyles.priceLarge.copyWith(
                  fontSize: 14,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            meta,
            style: theme.textTheme.bodySmall!.copyWith(
              fontSize: 12,
              color: c.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
