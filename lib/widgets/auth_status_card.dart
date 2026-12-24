import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/auth_models.dart';
import '../screens/auth/auth_screen.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import 'auth_status_body.dart';
import 'delete_account_dialog.dart';

/// Карточка статуса аккаунта для экрана «Настройки».
/// Показывает текущий режим (Триал / Вход выполнен / Офлайн-сессия /
/// Требуется вход), email и кнопку «Войти» или «Выйти», а для вошедшего
/// пользователя — destructive-кнопку «Удалить аккаунт».
class AuthStatusCard extends StatelessWidget {
  const AuthStatusCard({super.key, this.service, this.clearLocalData});

  final AuthService? service;

  /// Подмена очистки локальной БД (для тестов); по умолчанию
  /// [DatabaseService.instance.clearAllData].
  final Future<void> Function()? clearLocalData;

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

  Future<void> _deleteAccount(BuildContext context, AuthService service) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DeleteAccountDialog(service: service),
    );
    if (deleted != true) return;
    var cleared = false;
    try {
      final clear = clearLocalData;
      if (clear != null) {
        await clear();
      } else {
        await DatabaseService.instance.clearAllData();
      }
      cleared = true;
    } catch (e) {
      debugPrint('[AuthStatusCard] ошибка очистки локальных данных: $e');
    }
    if (messenger == null || !messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          cleared
              ? 'Аккаунт удалён. Локальные данные очищены'
              : 'Облачный аккаунт удалён, но локальные данные очистить не '
                  'удалось. Очистите данные приложения вручную или '
                  'переустановите его.',
        ),
      ),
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
              AuthStatusBody(status: status),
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
              if (hasSession) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('delete_account_button'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => _deleteAccount(context, auth),
                    icon: const Icon(LucideIcons.trash2, size: 15),
                    label: const Text('Удалить аккаунт'),
                  ),
                ),
              ],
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
