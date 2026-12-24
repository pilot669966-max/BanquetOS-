import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Предупреждение об обнаруженном переводе системных часов назад
/// (анти-чит триала). Показывается вверху экрана, пока
/// [AuthStatus.clockTampered] == true.
class ClockTamperedBanner extends StatelessWidget {
  const ClockTamperedBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Material(
      color: c.danger.withValues(alpha: 0.14),
      child: SafeArea(
        bottom: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: c.cardBorder, width: 1),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  LucideIcons.alertTriangle,
                  size: 16,
                  color: c.danger,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Сбой системного времени: часы переведены назад. '
                  'Проверьте дату на устройстве или подключитесь к интернету.',
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: c.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
