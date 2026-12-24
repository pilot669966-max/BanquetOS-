import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/audit_log_entry.dart';
import '../../theme/app_theme.dart';

/// Форматирование даты записи аудита в локальном времени.
String formatAuditDate(DateTime date) {
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.day)}.${two(local.month)}.${local.year} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// Карточка одной записи журнала аудита.
class AuditLogCard extends StatelessWidget {
  const AuditLogCard({super.key, required this.entry});

  final AuditLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    final color = _colorFor(c, entry.type);
    return Container(
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(_iconFor(entry.type), size: 18, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(kRadiusBadge),
                        ),
                        child: Text(
                          entry.type.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall!.copyWith(
                            fontSize: 11,
                            color: color,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  entry.description.trim().isEmpty
                      ? entry.type.label
                      : entry.description,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${entry.actorName} · ${entry.actorRole.label}',
                  style: theme.textTheme.bodySmall!.copyWith(fontSize: 12.5),
                ),
                const SizedBox(height: 4),
                Text(
                  formatAuditDate(entry.date),
                  style: theme.textTheme.bodySmall!.copyWith(
                    fontSize: 11.5,
                    color: c.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  IconData _iconFor(AuditActionType type) {
    switch (type) {
      case AuditActionType.priceChange:
        return LucideIcons.coins;
      case AuditActionType.productCreate:
      case AuditActionType.productUpdate:
        return LucideIcons.package;
      case AuditActionType.productDelete:
      case AuditActionType.orderDelete:
      case AuditActionType.stockDelete:
      case AuditActionType.memberRemove:
        return LucideIcons.trash2;
      case AuditActionType.productMerge:
        return LucideIcons.copy;
      case AuditActionType.stockMovement:
        return LucideIcons.clipboardList;
      case AuditActionType.roleChange:
        return LucideIcons.shield;
      case AuditActionType.memberInvite:
        return LucideIcons.userPlus;
      case AuditActionType.other:
        return LucideIcons.history;
    }
  }

  Color _colorFor(AppThemeColors c, AuditActionType type) {
    switch (type) {
      case AuditActionType.priceChange:
      case AuditActionType.roleChange:
        return c.accentWarm;
      case AuditActionType.productDelete:
      case AuditActionType.orderDelete:
      case AuditActionType.stockDelete:
      case AuditActionType.memberRemove:
        return c.danger;
      case AuditActionType.productCreate:
      case AuditActionType.productUpdate:
      case AuditActionType.productMerge:
      case AuditActionType.stockMovement:
      case AuditActionType.memberInvite:
        return c.accent;
      case AuditActionType.other:
        return c.textSecondary;
    }
  }
}
