import 'dart:io';

import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/kitchen_task.dart';
import '../utils/kitchen_task_pdf.dart';
import '../widgets/banquet_pattern_background.dart';

/// Предпросмотр задания для кухни: состав блюд и сводная раскладка
/// ингредиентов без цен и контактов заказчика.
class KitchenTaskPreviewScreen extends StatefulWidget {
  const KitchenTaskPreviewScreen({super.key, required this.orderId});

  final String orderId;

  @override
  State<KitchenTaskPreviewScreen> createState() => _KitchenTaskPreviewScreenState();
}

class _KitchenTaskPreviewScreenState extends State<KitchenTaskPreviewScreen> {
  BanquetOrder? _order;
  KitchenTaskSummary? _summary;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    final order = DatabaseService.instance.getOrder(widget.orderId);
    _order = order;
    if (order != null) _summary = buildKitchenTaskSummary(order);
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _shareText() async {
    if (_sharing) return;
    final order = _order;
    if (order == null) return;
    setState(() => _sharing = true);
    try {
      final settings = DatabaseService.instance.getSettings();
      await SharePlus.instance.share(
        ShareParams(
          text: buildKitchenTaskText(
            order,
            summary: _summary,
            settings: settings,
          ),
          subject: 'Задание для кухни — ${AppFormats.date(order.eventDate)}',
        ),
      );
    } catch (e) {
      _showSnack('Не удалось отправить задание: $e');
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
      final settings = DatabaseService.instance.getSettings();
      final bytes = await buildKitchenTaskPdf(
        order,
        summary: _summary,
        settings: settings,
      );
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/zadanie_kuhnya_${order.id}.pdf');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'Задание для кухни — ${AppFormats.date(order.eventDate)}',
          subject: 'Задание для кухни',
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
    final summary = _summary;
    final hasContent = order != null && order.dishes.isNotEmpty;
    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Задание для кухни')),
      body: order == null
          ? Center(
              child: Text('Заказ не найден', style: theme.textTheme.bodySmall),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: cardDecoration(context: context),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppFormats.date(order.eventDate),
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        AppFormats.guests(order.guestCount),
                        style: AppTheme.number(theme.textTheme.bodySmall!),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (order.dishes.isEmpty)
                  Text(
                    'Блюда не добавлены.',
                    style: theme.textTheme.bodySmall,
                  )
                else
                  for (var i = 0; i < order.dishes.length; i++) ...[
                    _KitchenDishRow(index: i + 1, dish: order.dishes[i]),
                    const SizedBox(height: 6),
                  ],
                if (summary != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Раскладка ингредиентов (нетто)',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: cardDecoration(context: context),
                    child: summary.ingredients.isEmpty
                        ? Text(
                            'Нет данных по ингредиентам.',
                            style: theme.textTheme.bodySmall,
                          )
                        : Column(
                            children: [
                              for (final line in summary.ingredients)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 3),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          line.displayName,
                                          style: theme.textTheme.bodyMedium,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        line.quantityLabel,
                                        style: AppTheme.number(
                                          theme.textTheme.bodyMedium!,
                                          bold: true,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                  ),
                  if (summary.missingRecipeDishes > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Блюд без ТТК в книге: ${summary.missingRecipeDishes} — их состав не учтён.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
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
                  onPressed: hasContent && !_sharing ? _shareText : null,
                  icon: const Icon(LucideIcons.share2, size: 16),
                  label: const Text('Отправить текстом (WhatsApp / Telegram)'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: hasContent && !_sharing ? _sharePdf : null,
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

class _KitchenDishRow extends StatelessWidget {
  const _KitchenDishRow({required this.index, required this.dish});

  final int index;
  final OrderDish dish;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name =
        dish.dishName.trim().isEmpty ? 'Блюдо без названия' : dish.dishName.trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: cardDecoration(context: context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$index. $name',
            style: theme.textTheme.bodyMedium!.copyWith(
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 10,
            runSpacing: 2,
            children: [
              Text(
                'Порций: ${AppFormats.number(dish.portions)}',
                style: AppTheme.number(theme.textTheme.bodySmall!),
              ),
              Text(
                'Вес блюда: ${AppFormats.kg(dish.totalWeightKg)}',
                style: AppTheme.number(theme.textTheme.bodySmall!),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
