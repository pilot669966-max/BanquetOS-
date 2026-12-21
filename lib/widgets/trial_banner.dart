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
      color: AppColors.badgeContractBg,
      child: SafeArea(
        bottom: false,
        child: Container(
          height: 40,
          decoration: const BoxDecoration(
            border: Border(bottom: kCardBorderSide),
          ),
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(
            children: [
              const Icon(
                LucideIcons.clock,
                size: 16,
                color: AppColors.badgeContractText,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Осталось $daysLeft дн.',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: AppColors.badgeContractText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _openLogin(context),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.badgeContractText,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
