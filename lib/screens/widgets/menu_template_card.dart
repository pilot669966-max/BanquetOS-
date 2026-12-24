import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/menu_template.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';

/// Карточка шаблона меню: название, тег, состав и действия.
class MenuTemplateCard extends StatelessWidget {
  const MenuTemplateCard({
    super.key,
    required this.template,
    required this.onRename,
    required this.onDelete,
    required this.onCalculate,
  });

  final MenuTemplate template;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onCalculate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: cardDecoration(context: context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  template.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(kRadiusBadge),
                      ),
                      child: Text(
                        template.tag,
                        style: theme.textTheme.bodySmall!.copyWith(
                          color: c.accent,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    Text(
                      '${template.items.length} блюд · '
                      '${AppFormats.guests(template.baseGuestsCount)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Рассчитать смету',
            icon: const Icon(LucideIcons.calculator, size: 18),
            onPressed: onCalculate,
          ),
          IconButton(
            tooltip: 'Переименовать',
            icon: const Icon(LucideIcons.pencil, size: 18),
            onPressed: onRename,
          ),
          IconButton(
            tooltip: 'Удалить',
            icon: const Icon(LucideIcons.trash2, size: 18),
            color: c.danger,
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}
