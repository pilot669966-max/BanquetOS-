import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database_service.dart';
import '../models/auth_models.dart';
import '../screens/auth/auth_screen.dart';
import '../services/auth_service.dart';
import '../services/entitlement_service.dart';
import '../services/keys_service.dart';
import '../theme/app_theme.dart';
import 'auth_status_body.dart';
import 'delete_account_dialog.dart';

/// Результат локального wipe после удаления аккаунта.
class LocalWipeResult {
  const LocalWipeResult({
    required this.databaseCleared,
    required this.keysCleared,
    required this.entitlementReset,
  });

  /// Основные данные приложения (Hive) удалены.
  final bool databaseCleared;

  /// Чувствительные ключи (secure storage) удалены.
  final bool keysCleared;

  /// Кеш права доступа сброшен.
  final bool entitlementReset;

  bool get isComplete =>
      databaseCleared && keysCleared && entitlementReset;

  /// Данные удалены, но часть служебных шагов упала — нужен повтор.
  bool get isPartial => databaseCleared && !isComplete;

  /// Нужно ли повторить очистку.
  bool get needsRetry => !isComplete;
}

/// Оркестратор локального wipe: не зависит от жизненного цикла UI,
/// хранит последний результат и позволяет безопасно повторить очистку.
class LocalWipeOrchestrator {
  LocalWipeOrchestrator({
    Future<void> Function()? clearDatabase,
    Future<bool> Function()? clearKeys,
    Future<void> Function()? resetEntitlement,
  })  : _clearDatabase =
            clearDatabase ?? DatabaseService.instance.clearAllData,
        _clearKeys = clearKeys ?? KeysService.instance.clearAll,
        _resetEntitlement =
            resetEntitlement ?? EntitlementService.instance.reset;

  static final LocalWipeOrchestrator instance = LocalWipeOrchestrator();

  final Future<void> Function() _clearDatabase;
  final Future<bool> Function() _clearKeys;
  final Future<void> Function() _resetEntitlement;

  Future<LocalWipeResult>? _inFlight;
  LocalWipeResult? _lastResult;

  LocalWipeResult? get lastResult => _lastResult;

  bool get hasPendingRetry => _lastResult?.needsRetry ?? false;

  /// Выполняет полный локальный wipe. Повторный вызов во время выполнения
  /// возвращает тот же Future; после частичной ошибки запускает все шаги
  /// заново (они идемпотентны).
  Future<LocalWipeResult> wipe({
    Future<void> Function()? clearLocalData,
  }) {
    final inFlight = _inFlight;
    if (inFlight != null) return inFlight;
    final clearDatabase = clearLocalData ?? _clearDatabase;
    late final Future<LocalWipeResult> future;
    future = _run(clearDatabase).whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
    _inFlight = future;
    return future;
  }

  Future<LocalWipeResult> _run(Future<void> Function() clearDatabase) async {
    var databaseCleared = false;
    try {
      await clearDatabase();
      databaseCleared = true;
    } catch (e) {
      debugPrint('[LocalWipe] ошибка очистки локальных данных: $e');
    }

    var keysCleared = false;
    try {
      keysCleared = await _clearKeys();
    } catch (e) {
      debugPrint('[LocalWipe] ошибка очистки ключей: $e');
    }

    var entitlementReset = false;
    try {
      await _resetEntitlement();
      entitlementReset = true;
    } catch (e) {
      debugPrint('[LocalWipe] ошибка сброса права доступа: $e');
    }

    final result = LocalWipeResult(
      databaseCleared: databaseCleared,
      keysCleared: keysCleared,
      entitlementReset: entitlementReset,
    );
    _lastResult = result;
    return result;
  }
}

/// Карточка статуса аккаунта для экрана «Настройки».
/// Показывает текущий режим (Триал / Вход выполнен / Офлайн-сессия /
/// Требуется вход), email и кнопку «Войти» или «Выйти», а для вошедшего
/// пользователя — destructive-кнопку «Удалить аккаунт».
class AuthStatusCard extends StatelessWidget {
  const AuthStatusCard({
    super.key,
    this.service,
    this.clearLocalData,
    this.orchestrator,
  });

  final AuthService? service;

  /// Подмена очистки локальной БД (для тестов); по умолчанию
  /// [DatabaseService.instance.clearAllData].
  final Future<void> Function()? clearLocalData;

  /// Подмена оркестратора локального wipe (для тестов).
  final LocalWipeOrchestrator? orchestrator;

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
    final wipeOrchestrator = orchestrator ?? LocalWipeOrchestrator.instance;
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DeleteAccountDialog(service: service),
    );
    if (deleted != true) return;
    // Запускаем wipe через оркестратор, а не завязываем очистку на UI:
    // результат сохраняется даже если карточка уже размонтирована.
    final result = await wipeOrchestrator.wipe(clearLocalData: clearLocalData);
    if (messenger == null || !messenger.mounted) return;
    _showWipeResult(messenger, result, wipeOrchestrator);
  }

  Future<void> _retryWipe(
    ScaffoldMessengerState messenger,
    LocalWipeOrchestrator wipeOrchestrator,
  ) async {
    final result = await wipeOrchestrator.wipe(clearLocalData: clearLocalData);
    if (!messenger.mounted) return;
    messenger.hideCurrentSnackBar();
    _showWipeResult(messenger, result, wipeOrchestrator);
  }

  void _showWipeResult(
    ScaffoldMessengerState messenger,
    LocalWipeResult result,
    LocalWipeOrchestrator wipeOrchestrator,
  ) {
    if (result.isComplete) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Аккаунт удалён. Локальные данные очищены'),
        ),
      );
      return;
    }
    if (result.isPartial) {
      messenger.showSnackBar(
        SnackBar(
          content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Аккаунт удалён. Локальные данные очищены'),
              SizedBox(height: 4),
              Text(
                'Не удалось очистить часть служебных данных. '
                'Нажмите «Повторить».',
              ),
            ],
          ),
          action: SnackBarAction(
            key: const Key('local_wipe_retry'),
            label: 'Повторить',
            onPressed: () => _retryWipe(messenger, wipeOrchestrator),
          ),
        ),
      );
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: const Text(
          'Облачный аккаунт удалён, но локальные данные очистить не '
          'удалось. Очистите данные приложения вручную или '
          'переустановите его.',
        ),
        action: SnackBarAction(
          key: const Key('local_wipe_retry'),
          label: 'Повторить',
          onPressed: () => _retryWipe(messenger, wipeOrchestrator),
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
        final c = AppThemeColors.of(context);
        final status = auth.statusNotifier.value;
        final hasSession = status.state == AuthAccessState.authenticated;
        return Container(
          decoration: cardDecoration(context: context),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    LucideIcons.shieldCheck,
                    size: 18,
                    color: c.accent,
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
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        LucideIcons.alertTriangle,
                        size: 14,
                        color: c.danger,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Сбой системного времени: часы переведены назад. '
                        'Проверьте дату на устройстве или подключитесь '
                        'к интернету.',
                        style: theme.textTheme.bodySmall!.copyWith(
                          color: c.danger,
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
                      foregroundColor: c.danger,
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
