import 'package:lucide_icons/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../models/auth_models.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/clock_tampered_banner.dart';
import '../widgets/trial_banner.dart';
import 'auth/auth_screen.dart';
import 'main_screen.dart';

/// Стартовый экран-гейт: решает, показать основное приложение, экран входа
/// или пробный режим с баннером остатка дней.
///
/// Слушает [AuthService.statusNotifier] и реагирует на вход, выход из аккаунта
/// и истечение триала без перезапуска приложения.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, this.service, this.child});

  /// Сервис авторизации (по умолчанию [AuthService.instance]); в тестах — фейк.
  final AuthService? service;

  /// Основной экран приложения (по умолчанию [MainScreen]).
  final Widget? child;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthService _service;

  /// Идёт тихий bootstrap: init() + restoreSession().
  bool _bootstrapping = true;

  /// Результат тихой проверки сохранённой сессии.
  StartupSessionResult? _startupResult;

  /// Сообщение на экране входа (истёкшая сессия).
  String? _notice;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? AuthService.instance;
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      // Идемпотентно: на свежем устройстве авто-стартует 14-дневный триал.
      if (!_service.isReady) {
        await _service.init();
      }
    } catch (_) {
      // Ошибка инициализации не должна оставлять гейт в вечном сплэше.
    }

    StartupSessionResult? result;
    try {
      result = await _service.restoreSession();
    } catch (_) {
      // При ошибке сервиса показываем текущее состояние гейта.
    }

    if (!mounted) return;
    setState(() {
      _startupResult = result;
      _notice = _noticeForResult(result);
      _bootstrapping = false;
    });
  }

  String? _noticeForResult(StartupSessionResult? result) {
    switch (result) {
      case StartupSessionResult.expired:
        return 'Сессия истекла. Войдите снова.';
      case StartupSessionResult.offlineExpired:
        return 'Нет подключения, срок сессии истёк. Войдите снова.';
      case StartupSessionResult.deviceLimit:
        return 'Устройство заменено или лимит устройств превышен. Войдите снова.';
      case StartupSessionResult.none:
      case StartupSessionResult.online:
      case StartupSessionResult.offline:
      case null:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final main = widget.child ?? const MainScreen();
    return ValueListenableBuilder<AuthStatus>(
      valueListenable: _service.statusNotifier,
      builder: (context, status, _) {
        if (_bootstrapping || (!_service.isReady && _startupResult == null)) {
          return const _AuthSplash();
        }
        final bool showMain = status.state == AuthAccessState.authenticated ||
            status.state == AuthAccessState.trialActive;
        if (!showMain) {
          final auth = AuthScreen(service: _service, notice: _notice);
          if (!status.clockTampered) return auth;
          return Column(
            children: [
              const ClockTamperedBanner(key: ValueKey('authGateClockBanner')),
              Expanded(child: auth),
            ],
          );
        }
        // Успешный вход или повторный показ MainScreen сбрасывает notice,
        // чтобы старое сообщение не всплыло после следующего выхода.
        if (_notice != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _notice != null) {
              setState(() => _notice = null);
            }
          });
        }
        // Единая структура для authenticated/trialActive/clockTampered:
        // слот MainScreen всегда на одной позиции с одним ключом, поэтому
        // смена статуса доступа и баннеров не пересоздаёт его State.
        return Column(
          children: [
            if (status.clockTampered)
              const ClockTamperedBanner(key: ValueKey('authGateClockBanner')),
            if (status.state == AuthAccessState.trialActive)
              TrialBanner(
                key: const ValueKey('authGateTrialBanner'),
                daysLeft: status.trialDaysLeft,
                service: _service,
              ),
            Expanded(
              key: const ValueKey('authGateMainSlot'),
              child: KeyedSubtree(
                key: const ValueKey('authGateMain'),
                child: main,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Сплэш на время чтения локальных хранилищ.
class _AuthSplash extends StatelessWidget {
  const _AuthSplash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.chefHat, size: 48, color: AppColors.accent),
            SizedBox(height: 16),
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
