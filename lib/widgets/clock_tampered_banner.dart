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
    final theme = Theme.of(context);
    return Material(
      color: const Color(0xFFFEE2E2),
      child: SafeArea(
        bottom: false,
        child: Container(
          decoration: const BoxDecoration(
            border: Border(bottom: kCardBorderSide),
          ),
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(
                  LucideIcons.alertTriangle,
                  size: 16,
                  color: AppColors.danger,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Сбой системного времени: часы переведены назад. '
                  'Проверьте дату на устройстве или подключитесь к интернету.',
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: AppColors.danger,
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
