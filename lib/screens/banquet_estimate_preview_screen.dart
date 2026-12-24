import 'dart:async';
import 'dart:io';

import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../theme/app_theme.dart';
import '../utils/banquet_estimate.dart';
import '../utils/banquet_estimate_pdf.dart';
import '../utils/formatters.dart';
import '../widgets/banquet_pattern_background.dart';

/// Предпросмотр сметы банкета для заказчика: правка цены за порцию,
/// пересчёт итогов и отправка документа текстом или PDF.
class BanquetEstimatePreviewScreen extends StatefulWidget {
  const BanquetEstimatePreviewScreen({super.key, required this.orderId});

  final String orderId;

  @override
  State<BanquetEstimatePreviewScreen> createState() =>
      _BanquetEstimatePreviewScreenState();
}

class _BanquetEstimatePreviewScreenState
    extends State<BanquetEstimatePreviewScreen> {
  BanquetOrder? _order;
  final List<TextEditingController> _priceControllers = [];
  Timer? _saveDebounce;
  Future<void> _saveQueue = Future<void>.value();
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    final debounce = _saveDebounce;
    _saveDebounce = null;
    if (debounce != null && debounce.isActive) {
      debounce.cancel();
      // Не теряем последнюю введённую цену при закрытии экрана.
      unawaited(_saveNow());
    }
    for (final controller in _priceControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _load() {
    final order = DatabaseService.instance.getOrder(widget.orderId);
    _order = order;
    for (final controller in _priceControllers) {
      controller.dispose();
    }
    _priceControllers.clear();
    if (order != null) {
      for (final dish in order.dishes) {
        _priceControllers.add(
          TextEditingController(
            text: AppFormats.number(dish.pricePerPortion, decimals: 2),
          ),
        );
      }
    }
  }

  /// Цена из поля ввода применяется к блюду сразу и сохраняется в заказ,
  /// чтобы отправленный документ совпадал с сохранённой сметой.
  void _onPriceChanged(int index, String value) {
    final order = _order;
    if (order == null || index >= order.dishes.length) return;
    final parsed = parseDecimal(value);
    if (parsed == null || parsed < 0) return;
    order.dishes[index].pricePerPortion = parsed;
    setState(() {});
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 400), () {
      _saveDebounce = null;
      unawaited(_saveNow());
    });
  }

  /// Сохраняет текущее состояние заказа цепочкой: параллельных записей нет,
  /// а последний поставленный в очередь вызов запишет самую свежую смету.
  Future<bool> _saveNow() {
    final order = _order;
    if (order == null) return Future<bool>.value(true);
    final next = _saveQueue.then((_) async {
      try {
        await DatabaseService.instance.saveOrder(order);
        return true;
      } catch (e) {
        _showSnack('Не удалось сохранить смету: $e');
        return false;
      }
    });
    _saveQueue = next.then((_) {});
    return next;
  }

  Future<bool> _flushPendingSave() {
    final debounce = _saveDebounce;
    _saveDebounce = null;
    if (debounce != null && debounce.isActive) debounce.cancel();
    return _saveNow();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _shareText() async {
    if (_sharing) return;
    final order = _order;
    if (order == null) return;
    setState(() => _sharing = true);
    try {
      if (!await _flushPendingSave()) return;
      if (!mounted) return;
      final settings = DatabaseService.instance.getSettings();
      await SharePlus.instance.share(
        ShareParams(
          text: buildBanquetEstimateText(order, settings: settings),
          subject: 'Смета банкета — ${order.customer}',
        ),
      );
    } catch (e) {
      _showSnack('Не удалось отправить смету: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _sharePdf() async {
    if (_sharing) return;
    final order = _order;
    if (order == null) return;
    setState(() => _sharing = true);
    try {
      if (!await _flushPendingSave()) return;
      if (!mounted) return;
      final settings = DatabaseService.instance.getSettings();
      final bytes = await buildBanquetEstimatePdf(order, settings: settings);
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/smeta_banketa_${order.id}.pdf');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'Смета банкета — ${order.customer}',
          subject: 'Смета банкета',
        ),
      );
    } catch (e) {
      _showSnack('Не удалось создать PDF: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final order = _order;
    final hasDishes = order != null && order.dishes.isNotEmpty;
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Смета для заказчика')),
      body: order == null
          ? Center(
              child: Text(
                'Заказ не найден',
                style: theme.textTheme.bodySmall,
              ),
            )
          : Column(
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
                  child: order.dishes.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              'Смета пуста — добавьте блюда в меню банкета.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                          children: [
                            for (var i = 0; i < order.dishes.length; i++) ...[
                              _EstimateRow(
                                index: i + 1,
                                dish: order.dishes[i],
                                priceController: _priceControllers[i],
                                onPriceChanged: (value) =>
                                    _onPriceChanged(i, value),
                              ),
                              const SizedBox(height: 6),
                            ],
                            if (order.extraExpenses.isNotEmpty) ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: cardDecoration(context: context),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Дополнительные услуги и логистика',
                                      style: theme.textTheme.bodyMedium!
                                          .copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    for (final expense
                                        in order.extraExpenses) ...[
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              expense.title.trim().isEmpty
                                                  ? expense.category.label
                                                  : '${expense.title.trim()} '
                                                      '(${expense.category.label})',
                                              style: theme.textTheme.bodySmall,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            AppFormats.money(
                                              expense.clientPrice,
                                            ),
                                            style: AppTheme.number(
                                              theme.textTheme.bodySmall!,
                                              bold: true,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                            ],
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: cardDecoration(context: context),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'Итого по банкету',
                                          style: theme.textTheme.bodyMedium!
                                              .copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerRight,
                                          child: Text(
                                            AppFormats.money(
                                              order.totalAmount,
                                            ),
                                            style: AppTheme.total(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Общий вес: ${AppFormats.kg(order.totalWeightKg)}',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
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
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: hasDishes && !_sharing ? _shareText : null,
                  icon: const Icon(LucideIcons.share2, size: 16),
                  label: const Text('Отправить текстом (WhatsApp / Telegram)'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: hasDishes && !_sharing ? _sharePdf : null,
                  icon: const Icon(LucideIcons.fileDown, size: 18),
                  label: const Text('Сохранить/поделиться PDF'),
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

/// Строка сметы: блюдо, порции (read-only), редактируемая цена и сумма.
class _EstimateRow extends StatelessWidget {
  const _EstimateRow({
    required this.index,
    required this.dish,
    required this.priceController,
    required this.onPriceChanged,
  });

  final int index;
  final OrderDish dish;
  final TextEditingController priceController;
  final ValueChanged<String> onPriceChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = dish.dishName.trim().isEmpty
        ? 'Блюдо без названия'
        : dish.dishName.trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '$index. $name',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    AppFormats.money(dish.total),
                    textAlign: TextAlign.right,
                    style: AppTheme.number(
                      theme.textTheme.bodyMedium!,
                      bold: true,
                    ).copyWith(fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 150,
                child: TextField(
                  controller: priceController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Цена за порц., BYN',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: onPriceChanged,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${AppFormats.number(dish.portions, decimals: 3)} порц.',
                  style: AppTheme.number(theme.textTheme.bodySmall!),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
