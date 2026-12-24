import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Общее пустое состояние с иллюстрацией-иконкой, текстом и CTA-кнопкой.
class EmptyStateCta extends StatelessWidget {
  const EmptyStateCta({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  /// Компактный вариант для тесных контейнеров (низкая высота).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showAction = actionLabel != null && onAction != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final dense = compact || constraints.maxHeight < 180;
        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(dense ? 8 : 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!dense) ...[
                  Icon(icon, size: 40, color: AppColors.textSecondary),
                  const SizedBox(height: 8),
                ],
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
                if (showAction) ...[
                  SizedBox(height: dense ? 8 : 16),
                  SizedBox(
                    width: dense ? null : 260,
                    child: ElevatedButton.icon(
                      onPressed: onAction,
                      icon: actionIcon == null
                          ? const SizedBox.shrink()
                          : Icon(actionIcon, size: 18),
                      label: Text(actionLabel!),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
