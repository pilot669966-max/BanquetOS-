import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/auth_models.dart';
import '../screens/auth/auth_screen.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';

/// Карточка статуса аккаунта для экрана «Настройки».
/// Показывает текущий режим (Триал / Вход выполнен / Офлайн-сессия /
/// Требуется вход), email и кнопку «Войти» или «Выйти».
class AuthStatusCard extends StatelessWidget {
  const AuthStatusCard({super.key, this.service});

  final AuthService? service;

  void _open(BuildContext context, Widget screen) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => screen),
    );
  }

  Future<void> _logout(BuildContext context, AuthService service) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Выйти из аккаунта?'),
        content: const Text(
          'Сессия на этом устройстве будет удалена. '
          'Синхронизация с аккаунтом остановится. '
          'Локальные данные сохранятся. '
          'Для доступа потребуется снова войти.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Выйти'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await service.signOut();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Вы вышли из аккаунта')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = service ?? AuthService.instance;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: auth.statusNotifier,
      builder: (context, _) {
        final status = auth.statusNotifier.value;
        final hasSession = status.state == AuthAccessState.authenticated;
        return Container(
          decoration: cardDecoration(),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    LucideIcons.shieldCheck,
                    size: 18,
                    color: AppColors.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Аккаунт',
                      style: theme.textTheme.titleSmall!
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _StatusBody(status: status),
              if (status.clockTampered) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(
                        LucideIcons.alertTriangle,
                        size: 14,
                        color: AppColors.danger,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Сбой системного времени: часы переведены назад. '
                        'Проверьте дату на устройстве или подключитесь '
                        'к интернету.',
                        style: theme.textTheme.bodySmall!.copyWith(
                          color: AppColors.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: hasSession
                        ? _ActionButton(
                            icon: LucideIcons.logOut,
                            label: 'Выйти',
                            onPressed: () => _logout(context, auth),
                          )
                        : _ActionButton(
                            icon: LucideIcons.logIn,
                            label: 'Войти',
                            onPressed: () =>
                                _open(context, AuthScreen(service: auth)),
                          ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Компактная кнопка действия карточки (не растягивается на всю ширину сама).
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

/// Содержимое карточки в зависимости от состояния доступа.
class _StatusBody extends StatelessWidget {
  const _StatusBody({required this.status});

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
              bg: AppColors.badgeContractBg,
              fg: AppColors.badgeContractText,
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
