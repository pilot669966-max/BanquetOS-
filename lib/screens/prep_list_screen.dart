import 'dart:io';

import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/database_service.dart';
import '../models/banquet_order.dart';
import '../models/recipe.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/prep_list.dart';
import '../utils/prep_list_export.dart';
import '../widgets/banquet_pattern_background.dart';

/// Экран «Чек-лист заготовок»: П/Ф (за 24 ч) и блюда по цехам
/// с интерактивными чекбоксами, сохраняемыми в заказе. Без цен.
class PrepListScreen extends StatefulWidget {
  const PrepListScreen({super.key, required this.orderId});

  final String orderId;

  @override
  State<PrepListScreen> createState() => _PrepListScreenState();
}

class _PrepListScreenState extends State<PrepListScreen> {
  BanquetOrder? _order;
  PrepListSummary? _summary;
  final Set<String> _completed = {};
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    final order = DatabaseService.instance.getOrder(widget.orderId);
    _order = order;
    if (order != null) {
      _summary = buildPrepListSummary(order);
      _completed.addAll(order.completedPrepItemIds);
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggle(PrepTaskItem item) async {
    final order = _order;
    if (order == null) return;
    setState(() {
      if (_completed.contains(item.id)) {
        _completed.remove(item.id);
      } else {
        _completed.add(item.id);
      }
    });
    final updated = order.copyWith(
      completedPrepItemIds: _completed.toList(),
    );
    _order = updated;
    try {
      await DatabaseService.instance.saveOrder(updated);
    } catch (_) {
      _showSnack('Не удалось сохранить отметку');
    }
  }

  Future<void> _openShareOptions() async {
    if (_sharing) return;
    final format = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(LucideIcons.send, size: 20),
              title: const Text('Отправить текстом (Telegram)'),
              onTap: () => Navigator.of(ctx).pop('text'),
            ),
            ListTile(
              leading: const Icon(LucideIcons.fileDown, size: 20),
              title: const Text('Сохранить/поделиться PDF'),
              onTap: () => Navigator.of(ctx).pop('pdf'),
            ),
          ],
        ),
      ),
    );
    if (format == null || !mounted) return;
    if (format == 'text') {
      await _shareText();
    } else if (format == 'pdf') {
      await _sharePdf();
    }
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
          text: buildPrepListText(
            order,
            summary: _summary,
            settings: settings,
          ),
          subject: 'Чек-лист заготовок — ${AppFormats.date(order.eventDate)}',
        ),
      );
    } catch (e) {
      _showSnack('Не удалось отправить чек-лист: $e');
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
      final bytes = await buildPrepListPdf(
        order,
        summary: _summary,
        settings: settings,
      );
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/chek_list_zagotovok_${order.id}.pdf');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'Чек-лист заготовок — ${AppFormats.date(order.eventDate)}',
          subject: 'Чек-лист заготовок',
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
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final order = _order;
    final summary = _summary;
    final items = summary?.allItems ?? const <PrepTaskItem>[];
    final total = items.length;
    final done = items.where((item) => _completed.contains(item.id)).length;
    final progress = total == 0 ? 0.0 : done / total;

    return BanquetPatternBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Чек-лист заготовок')),
      body: order == null || summary == null
          ? Center(
              child: Text(
                'Заказ не найден',
                style: theme.textTheme.bodySmall,
              ),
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
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(kRadiusBadge),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 8,
                          backgroundColor: c.cardBorder,
                          color: c.accent,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Готово: $done из $total задач',
                        style: AppTheme.number(
                          theme.textTheme.bodySmall!,
                          bold: true,
                        ),
                      ),
                    ],
                  ),
                ),
                if (summary.isEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'В заказе нет блюд для чек-листа.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (summary.prepItems.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _GroupHeader(
                    title: kKitchenStationLabels[kStationPrep24h]!,
                    count: summary.prepItems.length,
                  ),
                  const SizedBox(height: 6),
                  _GroupCard(
                    items: summary.prepItems,
                    completed: _completed,
                    onToggle: _toggle,
                  ),
                ],
                for (final group in summary.stationGroups) ...[
                  const SizedBox(height: 14),
                  _GroupHeader(
                    title: group.title,
                    count: group.items.length,
                  ),
                  const SizedBox(height: 6),
                  _GroupCard(
                    items: group.items,
                    completed: _completed,
                    onToggle: _toggle,
                  ),
                ],
                if (summary.missingRecipeDishes > 0) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Блюд без ТТК в книге: ${summary.missingRecipeDishes} — '
                    'они не попали в чек-лист.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
      bottomNavigationBar: order == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _sharing ? null : _openShareOptions,
                    icon: const Icon(LucideIcons.send, size: 18),
                    label: const Text('Отправить на кухню (Telegram / PDF)'),
                  ),
                ),
              ),
            ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleSmall!.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Text('$count', style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.items,
    required this.completed,
    required this.onToggle,
  });

  final List<PrepTaskItem> items;
  final Set<String> completed;
  final ValueChanged<PrepTaskItem> onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: cardDecoration(context: context),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, indent: 12, endIndent: 12),
            _PrepTaskTile(
              item: items[i],
              done: completed.contains(items[i].id),
              onTap: () => onToggle(items[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _PrepTaskTile extends StatelessWidget {
  const _PrepTaskTile({
    required this.item,
    required this.done,
    required this.onTap,
  });

  final PrepTaskItem item;
  final bool done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Checkbox(
              value: done,
              onChanged: (_) => onTap(),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: theme.textTheme.bodyMedium!.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      decoration: done ? TextDecoration.lineThrough : null,
                      color: done ? c.textSecondary : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.quantityLabel,
                    style: AppTheme.number(theme.textTheme.bodySmall!),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
