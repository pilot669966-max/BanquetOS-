import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../services/auth_service.dart';
import '../theme/app_theme.dart';

/// Диалог необратимого удаления аккаунта: предупреждение, список удаляемого,
/// пароль и подтверждение словом «УДАЛИТЬ».
/// Закрывается с `true` только после подтверждённого ответа сервера
/// (сессия к этому моменту уже очищена [AuthService.deleteAccount]).
class DeleteAccountDialog extends StatefulWidget {
  const DeleteAccountDialog({super.key, required this.service});

  final AuthService service;

  /// Фраза, которую пользователь должен ввести для подтверждения.
  static const String confirmPhrase = 'УДАЛИТЬ';

  @override
  State<DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<DeleteAccountDialog> {
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  bool get _canSubmit =>
      !_submitting &&
      _passwordController.text.trim().isNotEmpty &&
      _confirmController.text.trim() == DeleteAccountDialog.confirmPhrase;

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final result = await widget.service.deleteAccount(
      password: _passwordController.text,
    );
    if (!mounted) return;
    if (result.success) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _submitting = false;
      _error = result.errorMessage ??
          'Не удалось удалить аккаунт. Попробуйте ещё раз.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall!;
    return AlertDialog(
      scrollable: true,
      titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      contentPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      actionsPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      title: Row(
        children: [
          Icon(
            LucideIcons.alertTriangle,
            color: c.danger,
            size: 22,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Удалить аккаунт?',
              style: theme.textTheme.titleMedium!.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Действие необратимо. Восстановить аккаунт и данные после '
              'удаления не получится.',
            ),
            const SizedBox(height: 16),
            Text(
              'Что будет удалено:',
              style: theme.textTheme.bodyMedium!.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            const _DeleteBullet(
              'Аккаунт и вход на всех устройствах.',
            ),
            const _DeleteBullet(
              'Облачные данные синхронизации: продукты, рецепты, заказы, '
              'шаблоны меню и настройки.',
            ),
            const _DeleteBullet(
              'Устройства, привязанные к аккаунту.',
            ),
            const _DeleteBullet(
              'Право доступа и подписка аккаунта.',
            ),
            const _DeleteBullet(
              'Локальные данные на этом устройстве: продукты, рецепты, '
              'заказы, шаблоны меню и настройки.',
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.background,
                borderRadius: BorderRadius.circular(kRadiusButton),
                border: Border.all(color: c.cardBorder, width: 1),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      LucideIcons.shieldCheck,
                      size: 16,
                      color: c.accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Лицензионный ключ будет отвязан от аккаунта. Сама запись '
                      'о ключе не удаляется и остаётся в бухгалтерских записях.',
                      style: small,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('delete_account_password'),
              controller: _passwordController,
              obscureText: true,
              enabled: !_submitting,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Пароль',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('delete_account_confirm'),
              controller: _confirmController,
              enabled: !_submitting,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Введите УДАЛИТЬ',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(kRadiusButton),
                  border: Border.all(color: c.danger, width: 1),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        LucideIcons.alertTriangle,
                        size: 16,
                        color: c.danger,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: small.copyWith(
                          color: c.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('delete_account_cancel'),
          onPressed:
              _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Отмена'),
        ),
        ElevatedButton(
          key: const Key('delete_account_submit'),
          style: ElevatedButton.styleFrom(
            backgroundColor: c.danger,
            foregroundColor: Theme.of(context).colorScheme.onError,
            disabledBackgroundColor: c.cardBorder,
            disabledForegroundColor: c.textSecondary,
          ),
          onPressed: _canSubmit ? _submit : null,
          child: _submitting
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Theme.of(context).colorScheme.onError,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('Удаление…'),
                  ],
                )
              : const Text('Удалить'),
        ),
      ],
    );
  }
}

class _DeleteBullet extends StatelessWidget {
  const _DeleteBullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Icon(
              LucideIcons.x,
              size: 12,
              color: c.danger,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: theme.textTheme.bodySmall!),
          ),
        ],
      ),
    );
  }
}
