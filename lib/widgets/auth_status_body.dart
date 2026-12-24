import 'package:material_ui/material_ui.dart';

import '../models/auth_models.dart';
import '../theme/app_theme.dart';

/// Содержимое карточки аккаунта в зависимости от состояния доступа.
class AuthStatusBody extends StatelessWidget {
  const AuthStatusBody({super.key, required this.status});

  final AuthStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    final email = status.userEmail;
    final hasEmail = email != null && email.isNotEmpty;
    final strong = theme.textTheme.bodyMedium!
        .copyWith(fontWeight: FontWeight.w600);

    if (status.state == AuthAccessState.authenticated) {
      final offline = status.isOffline;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: _StatusPill(
              label: offline ? 'Офлайн-сессия' : 'Вход выполнен',
              bg: offline ? AppColors.badgeNewBg : AppColors.badgeAgreedBg,
              fg: offline ? AppColors.badgeNewText : AppColors.badgeAgreedText,
            ),
          ),
          const SizedBox(height: 8),
          if (hasEmail) ...[
            Text(email, style: strong),
            const SizedBox(height: 2),
          ],
          Text(
            offline
                ? 'Сессия сохранена — приложение работает офлайн.'
                : 'Сессия активна — приложение синхронизируется с аккаунтом.',
            style: small,
          ),
        ],
      );
    }

    if (status.state == AuthAccessState.trialActive) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: _StatusPill(
              label: 'Триал',
              bg: AppColors.categoryVegBg,
              fg: AppColors.categoryVegText,
            ),
          ),
          const SizedBox(height: 8),
          Text('Осталось ${status.trialDaysLeft} дн.', style: strong),
          Text(
            'После окончания пробного периода войдите в аккаунт.',
            style: small,
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: _StatusPill(
            label: 'Требуется вход',
            bg: AppColors.badgeArchiveBg,
            fg: AppColors.badgeArchiveText,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Войдите в аккаунт, чтобы продолжить работу.',
          style: small,
        ),
      ],
    );
  }
}

/// Маленькая пилюля статуса (мягкий фон + контрастный текст).
class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(kRadiusBadge),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 12,
          height: 1.2,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
