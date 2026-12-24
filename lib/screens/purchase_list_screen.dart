import 'dart:async';
import 'dart:io';

import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../models/inventory_item.dart';
import '../models/stock_movement.dart';
import '../services/role_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/purchase_list.dart';
import '../utils/purchase_pdf.dart';
import '../widgets/banquet_pattern_background.dart';

/// Сводный экран «Список закупки продуктов» по смете банкета:
/// продукт — вес брутто — стоимость, итог и экспорт (текст / PDF).
class PurchaseListScreen extends StatefulWidget {
  const PurchaseListScreen({super.key, required this.order});

  final BanquetOrder order;

  @override
  State<PurchaseListScreen> createState() => _PurchaseListScreenState();
}

class _PurchaseListScreenState extends State<PurchaseListScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(RoleService.instance.init());
  }

  /// Отправка списка текстом в WhatsApp / Telegram.
  Future<void> _shareText(PurchaseList list) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final order = widget.order;
      await SharePlus.instance.share(
        ShareParams(
          text: purchaseListText(order, list),
          subject: 'Список закупки — ${order.customer}',
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось отправить список')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Генерация PDF (кириллица, Roboto) и сохранение/отправка файла.
  Future<void> _savePdf(PurchaseList list) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final order = widget.order;
      final settings = DatabaseService.instance.getSettings();
      final bytes = await buildPurchasePdf(order, list, settings: settings);
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/zakupka_${order.id}.pdf');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'Список закупки — ${order.customer}',
          subject: 'Список закупки продуктов',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось создать PDF: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Оприходует позиции закупки на склад: создаёт/обновляет остатки
  /// и фиксирует приходы, связанные с заказом.
  Future<void> _receiveStock(PurchaseList list) async {
    if (_busy) return;
    if (!RoleService.instance.canEditWarehouse) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Недостаточно прав для оприходования на склад'),
        ),
      );
      return;
    }
    final actionable = list.items
        .where((item) => item.quantity.isFinite && item.quantity > 0)
        .toList();
    if (actionable.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('В закупке нет позиций с количеством для оприходования'),
        ),
      );
      return;
    }
    final order = widget.order;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Оприходовать на склад?'),
        content: Text(
          'Остатки будут увеличены по ${actionable.length} поз. закупки. '
          'Движения привяжутся к заказу'
          '${order.customer.trim().isEmpty ? '' : ' (${order.customer.trim()})'}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Оприходовать'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    final db = DatabaseService.instance;
    final customer = order.customer.trim();
    final comment = customer.isEmpty
        ? 'Оприходование по закупке'
        : 'Оприходование по закупке · $customer';
    var received = 0;
    final failed = <String>[];
    for (final item in actionable) {
      var created = false;
      try {
        var stockItem = db.getInventoryItem(item.productId);
        if (stockItem == null || stockItem.isDeleted) {
          // Нет живой позиции (или это tombstone после удаления) — создаём
          // живую запись с тем же id; saveInventoryItem перезаписывает tombstone.
          stockItem = stockItem == null
              ? InventoryItem(
                  id: item.productId,
                  productId: item.productId,
                  name: item.name,
                  unit: item.unit,
                  quantity: 0,
                )
              : stockItem.copyWith(
                  name: item.name,
                  unit: item.unit,
                  quantity: 0,
                  clearDeletedAt: true,
                );
          await db.saveInventoryItem(stockItem);
          created = true;
        }
        await db.saveStockMovement(
          StockMovement(
            itemId: stockItem.id,
            type: StockMovementType.income,
            quantity: item.quantity,
            unit: stockItem.unit,
            purchaseId: order.id,
            comment: comment,
          ),
        );
        received++;
      } catch (_) {
        if (created) {
          try {
            await db.deleteInventoryItem(item.productId);
          } catch (_) {}
        }
        failed.add(item.displayName);
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final message = failed.isEmpty
        ? 'Оприходовано на склад: $received поз.'
        : received == 0
            ? 'Не удалось оприходовать позиции: ${failed.length}'
            : 'Оприходовано: $received, ошибок: ${failed.length}';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// Строки закупки по группам категорий со сквозной нумерацией.
  List<Widget> _buildGroupRows(BuildContext context, PurchaseList list) {
    final theme = Theme.of(context);
    final widgets = <Widget>[];
    var index = 0;
    for (final group in list.groups) {
      if (group.items.isEmpty) continue;
      widgets.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
          child: Text(
            group.title,
            style: theme.textTheme.titleSmall!.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      );
      for (final item in group.items) {
        index++;
        widgets.add(_PurchaseRow(index: index, item: item));
        widgets.add(const SizedBox(height: 6));
      }
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: RoleService.instance,
      builder: (context, _) => _buildScreen(context),
    );
  }

  Widget _buildScreen(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final canReceive = RoleService.instance.canEditWarehouse;
    final order = widget.order;
    final list = buildPurchaseList(order);
    final isEmpty = list.items.isEmpty && list.excludedItems.isEmpty;
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Список закупки')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  order.customer.isEmpty ? 'Без заказчика' : order.customer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  '${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}',
                  style: AppTheme.number(theme.textTheme.bodySmall!),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        order.dishes.isEmpty
                            ? 'Смета пуста — добавьте блюда в заказ.'
                            : 'Нет ингредиентов для закупки.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    children: [
                      if (list.missingRecipeDishes > 0) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: c.badgeContractBg,
                            borderRadius: BorderRadius.circular(kRadiusBadge),
                          ),
                          child: Text(
                            'Блюд без ТТК в книге: ${list.missingRecipeDishes}. '
                            'Их ингредиенты не учтены в закупке.',
                            style: TextStyle(
                              fontSize: 13,
                              color: c.badgeContractText,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      ..._buildGroupRows(context, list),
                      if (list.items.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: cardDecoration(context: context),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Итого закупка (${list.items.length} поз.)',
                                  style: theme.textTheme.bodyMedium!
                                      .copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                AppFormats.money(list.totalCost),
                                style: AppTheme.total(context),
                              ),
                            ],
                          ),
                        ),
                        if (list.noPriceCount > 0) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Позиций без цены: ${list.noPriceCount} — уточните стоимость.',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ],
                      if (list.excludedItems.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          decoration: cardDecoration(context: context),
                          child: Theme(
                            data: theme.copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              initiallyExpanded: false,
                              shape: const Border(),
                              collapsedShape: const Border(),
                              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                              childrenPadding: const EdgeInsets.only(bottom: 8),
                              title: Text(
                                'Базовые расходники (не включены в закуп)',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium!.copyWith(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              children: [
                                for (final item in list.excludedItems)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.displayName,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          item.quantityLabel,
                                          style: AppTheme.number(theme.textTheme.bodySmall!)
                                              .copyWith(fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!canReceive) ...[
                const _ReadOnlyNotice(
                  message:
                      'Недостаточно прав для оприходования на склад.',
                ),
                const SizedBox(height: 8),
              ],
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('purchase-receive-stock'),
                  onPressed: isEmpty || _busy || !canReceive
                      ? null
                      : () => _receiveStock(list),
                  icon: const Icon(LucideIcons.packagePlus, size: 18),
                  label: const Text('Оприходовать на склад', maxLines: 1),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: isEmpty || _busy ? null : () => _shareText(list),
                  icon: const Icon(LucideIcons.share2, size: 16),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Отправить текстом (WhatsApp / Telegram)',
                      maxLines: 1,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: isEmpty || _busy ? null : () => _savePdf(list),
                  icon: const Icon(LucideIcons.fileDown, size: 18),
                  label: const Text('Сохранить в PDF', maxLines: 1),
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

/// Предупреждение о режиме только для чтения из-за роли пользователя.
class _ReadOnlyNotice extends StatelessWidget {
  const _ReadOnlyNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.accentWarm.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.accentWarm.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.lock, size: 16, color: c.accentWarm),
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

/// Строка закупки: продукт, вес брутто и ориентировочная стоимость.
class _PurchaseRow extends StatelessWidget {
  const _PurchaseRow({required this.index, required this.item});

  final int index;
  final PurchaseItem item;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: cardDecoration(context: context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$index.',
            style: AppTheme.number(theme.textTheme.bodySmall!),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.quantityLabel,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.number(theme.textTheme.bodySmall!).copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: item.hasPrice
                ? Text(
                    AppFormats.money(item.cost),
                    textAlign: TextAlign.right,
                    style: AppTheme.number(theme.textTheme.bodyMedium!, bold: true)
                        .copyWith(fontSize: 13),
                  )
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: c.badgeContractBg,
                      borderRadius: BorderRadius.circular(kRadiusBadge),
                    ),
                    child: Text(
                      'Не указана цена',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.badgeContractText,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
