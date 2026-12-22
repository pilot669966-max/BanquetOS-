import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/auth/auth_screen.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';

/// Компактная плашка остатка пробного периода (высота ≤ 44).
/// Показывается над основным экраном, пока активен триал.
class TrialBanner extends StatelessWidget {
  const TrialBanner({
    super.key,
    required this.daysLeft,
    this.service,
    this.onLogin,
  });

  /// Остаток дней триала (1..14).
  final int daysLeft;

  /// Сервис авторизации — передаётся на экран входа.
  final AuthService? service;

  /// Переопределение действия кнопки (по умолчанию — экран входа).
  final VoidCallback? onLogin;

  void _openLogin(BuildContext context) {
    if (onLogin != null) {
      onLogin!();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AuthScreen(service: service),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: AppColors.categoryVegBg,
      child: SafeArea(
        bottom: false,
        child: Container(
          height: 42,
          decoration: const BoxDecoration(
            border: Border(bottom: kCardBorderSide),
          ),
          padding: const EdgeInsets.only(left: 14, right: 8),
          child: Row(
            children: [
              const Icon(
                LucideIcons.clock,
                size: 16,
                color: AppColors.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Осталось $daysLeft дн.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: AppColors.categoryVegText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _openLogin(context),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.card,
                  backgroundColor: AppColors.accent,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: const Text('Войти'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
