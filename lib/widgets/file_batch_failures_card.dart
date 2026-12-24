import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/file_batch.dart';
import '../theme/app_theme.dart';

/// Переиспользуемая карточка с файлами, которые не удалось обработать в пакете.
///
/// Показывает имя файла и причину ошибки. Кнопки повтора и скрытия выводятся
/// только если переданы соответствующие колбэки.
class FileBatchFailuresCard extends StatelessWidget {
  const FileBatchFailuresCard({
    super.key,
    required this.failures,
    this.onRetry,
    this.onDismiss,
    this.note,
  });

  final List<FileBatchFailure> failures;
  final VoidCallback? onRetry;
  final VoidCallback? onDismiss;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = AppThemeColors.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      decoration: cardDecoration(context: context),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                LucideIcons.alertTriangle,
                size: 18,
                color: c.danger,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Не удалось обработать файлов: ${failures.length}',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (onDismiss != null)
                IconButton(
                  onPressed: onDismiss,
                  icon: const Icon(LucideIcons.x, size: 18),
                  tooltip: 'Скрыть',
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 168),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              itemCount: failures.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final failure = failures[index];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      failure.fileName,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      failure.reason,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note!, style: theme.textTheme.bodySmall),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(LucideIcons.refreshCw, size: 17),
                label: const Text('Повторить упавшие'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
