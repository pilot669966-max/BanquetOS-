import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/audit_log_entry.dart';
import '../../services/audit_log_service.dart';
import '../../theme/app_theme.dart';
import '../empty_state_cta.dart';
import 'audit_log_card.dart';

enum _AuditPeriod {
  all('Всё время'),
  today('Сегодня'),
  week('7 дней'),
  month('30 дней');

  const _AuditPeriod(this.label);

  final String label;
}

/// Шит просмотра локального журнала критических действий с фильтрами.
class AuditLogSheet extends StatefulWidget {
  const AuditLogSheet({super.key});

  @override
  State<AuditLogSheet> createState() => _AuditLogSheetState();
}

class _AuditLogSheetState extends State<AuditLogSheet> {
  List<AuditLogEntry> _entries = const <AuditLogEntry>[];
  bool _loading = true;
  AuditActionType? _typeFilter;
  _AuditPeriod _period = _AuditPeriod.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await AuditLogService.instance.entries();
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _loading = false;
    });
  }

  DateTime? _cutoff() {
    final now = DateTime.now();
    switch (_period) {
      case _AuditPeriod.all:
        return null;
      case _AuditPeriod.today:
        return DateTime(now.year, now.month, now.day);
      case _AuditPeriod.week:
        return now.subtract(const Duration(days: 7));
      case _AuditPeriod.month:
        return now.subtract(const Duration(days: 30));
    }
  }

  List<AuditLogEntry> get _filtered {
    final cutoff = _cutoff()?.toUtc();
    return _entries.where((entry) {
      if (_typeFilter != null && entry.type != _typeFilter) return false;
      if (cutoff != null && entry.date.isBefore(cutoff)) return false;
      return true;
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final filtered = _filtered;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.9,
      child: Container(
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 8),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(
                  children: [
                    Icon(LucideIcons.history, size: 20, color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Журнал действий',
                        style: theme.textTheme.titleMedium!.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(LucideIcons.x, size: 20),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Период',
                      style: theme.textTheme.bodySmall!.copyWith(
                        fontSize: 12.5,
                        color: c.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final period in _AuditPeriod.values) ...[
                            ChoiceChip(
                              label: Text(period.label),
                              selected: _period == period,
                              showCheckmark: false,
                              onSelected: (_) =>
                                  setState(() => _period = period),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Тип действия',
                      style: theme.textTheme.bodySmall!.copyWith(
                        fontSize: 12.5,
                        color: c.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('Все типы'),
                            selected: _typeFilter == null,
                            showCheckmark: false,
                            onSelected: (_) =>
                                setState(() => _typeFilter = null),
                          ),
                          for (final type in AuditActionType.values) ...[
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: Text(type.label),
                              selected: _typeFilter == type,
                              showCheckmark: false,
                              onSelected: (_) =>
                                  setState(() => _typeFilter = type),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : filtered.isEmpty
                        ? EmptyStateCta(
                            icon: LucideIcons.history,
                            title: 'Записей пока нет',
                            message: _entries.isEmpty
                                ? 'Действия с ценами, продуктами, заказами, '
                                    'складом и ролями появятся здесь.'
                                : 'Нет записей под выбранные фильтры. '
                                    'Измените тип или период.',
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) =>
                                AuditLogCard(entry: filtered[index]),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
