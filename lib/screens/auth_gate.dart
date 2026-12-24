import 'package:material_ui/material_ui.dart';

import '../models/auth_models.dart';
import '../models/entitlement.dart';
import '../services/auth_service.dart';
import '../services/entitlement_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_logo.dart';
import '../widgets/banquet_pattern_background.dart';
import '../widgets/clock_tampered_banner.dart';
import '../widgets/trial_banner.dart';
import 'auth/auth_screen.dart';
import 'main_screen.dart';
import 'paywall_screen.dart';

/// Стартовый экран-гейт: решает, показать основное приложение, экран входа,
/// пробный режим или экран активации лицензии (paywall).
///
/// Доступ к [MainScreen] для вошедшего аккаунта открывает только серверное
/// право (`GET /v1/entitlement`); локальная подмена флага доступа невозможна.
/// При сетевом сбое допускается офлайн-кеш не старше 7 дней (правило M0).
class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    this.service,
    this.entitlementService,
    this.child,
    this.enableEntitlementGate = true,
  });

  /// Сервис авторизации (по умолчанию [AuthService.instance]); в тестах — фейк.
  final AuthService? service;

  /// Сервис права доступа (по умолчанию [EntitlementService.instance]).
  final EntitlementService? entitlementService;

  /// Основной экран приложения (по умолчанию [MainScreen]).
  final Widget? child;

  /// Гейт по серверному праву доступа. В продакшене всегда включён;
  /// отключать можно только явно в тестах без сервера.
  final bool enableEntitlementGate;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final AuthService _service;
  late final EntitlementService _entitlement;

  /// Идёт тихий bootstrap: init() + restoreSession() + проверка права.
  bool _bootstrapping = true;

  /// Результат тихой проверки сохранённой сессии.
  StartupSessionResult? _startupResult;

  /// Сообщение на экране входа (истёкшая сессия).
  String? _notice;

  bool _checkingEntitlement = false;
  bool _entitlementReady = false;
  bool _lastEntitlementAuth = false;
  int _entitlementEpoch = 0;

  /// Гейт по серверному праву включён по умолчанию; отключается только
  /// явным флагом [AuthGate.enableEntitlementGate] для тестов.
  bool get _gateByEntitlement => widget.enableEntitlementGate;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? AuthService.instance;
    _entitlement = widget.entitlementService ?? EntitlementService.instance;
    _service.statusNotifier.addListener(_handleAuthChanged);
    _bootstrap();
  }

  @override
  void dispose() {
    _service.statusNotifier.removeListener(_handleAuthChanged);
    super.dispose();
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

    if (_gateByEntitlement &&
        result != null &&
        _service.statusNotifier.value.state == AuthAccessState.authenticated) {
      _lastEntitlementAuth = true;
      await _checkEntitlement(notify: false);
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

  Future<void> _handleAuthChanged() async {
    if (_bootstrapping || !_gateByEntitlement) return;
    final loggedIn =
        _service.statusNotifier.value.state == AuthAccessState.authenticated;
    if (loggedIn) {
      _lastEntitlementAuth = true;
      if (!_entitlementReady && !_checkingEntitlement) {
        _checkEntitlement();
      }
      return;
    }
    if (_lastEntitlementAuth) {
      _lastEntitlementAuth = false;
      _entitlementEpoch++;
      _checkingEntitlement = false;
      _entitlementReady = false;
      // Выход из аккаунта сбрасывает кеш права доступа на устройстве.
      await _entitlement.reset();
      if (!mounted) return;
      // Если за время сброса пользователь снова вошёл — перепроверяем право.
      if (_service.statusNotifier.value.state ==
          AuthAccessState.authenticated) {
        _lastEntitlementAuth = true;
        _entitlementEpoch++;
        _checkingEntitlement = false;
        await _checkEntitlement();
      }
    }
  }

  /// Подтверждает право на сервере; при сетевом сбое сервис сам применяет
  /// валидный офлайн-кеш (≤ 7 дней) или закрывает доступ.
  Future<void> _checkEntitlement({bool notify = true}) async {
    final epoch = ++_entitlementEpoch;
    _checkingEntitlement = true;
    _entitlementReady = false;
    if (notify && mounted) setState(() {});
    try {
      await _entitlement.init();
      await _entitlement.refresh();
    } catch (_) {
      // Ошибка не должна оставлять вечный сплэш: состояние определит сервис.
    }
    if (!mounted || epoch != _entitlementEpoch) return;
    _checkingEntitlement = false;
    _entitlementReady = true;
    if (notify) setState(() {});
  }

  void _clearNoticeSoon() {
    if (_notice == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _notice != null) {
        setState(() => _notice = null);
      }
    });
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
        if (status.state == AuthAccessState.authenticated) {
          if (!_gateByEntitlement) {
            _clearNoticeSoon();
            return _buildMain(status, main);
          }
          return ValueListenableBuilder<EntitlementSnapshot>(
            valueListenable: _entitlement.stateNotifier,
            builder: (context, entitlement, _) {
              if (_checkingEntitlement || !_entitlementReady) {
                return const _AuthSplash();
              }
              if (entitlement.status == EntitlementStatus.active) {
                _clearNoticeSoon();
                return _buildMain(status, main);
              }
              return PaywallScreen(
                service: _entitlement,
                auth: _service,
              );
            },
          );
        }
        final bool showTrialMain = status.state == AuthAccessState.trialActive;
        if (!showTrialMain) {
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
        _clearNoticeSoon();
        return _buildMain(status, main);
      },
    );
  }

  /// Единая структура MainScreen с баннерами: слот всегда на одной позиции
  /// с одним ключом, поэтому смена статуса не пересоздаёт его State.
  Widget _buildMain(AuthStatus status, Widget main) {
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
  }
}

/// Сплэш на время чтения локальных хранилищ и проверки права доступа.
class _AuthSplash extends StatelessWidget {
  const _AuthSplash();

  @override
  Widget build(BuildContext context) {
    final c = AppThemeColors.of(context);
    return BanquetPatternBackground(
      child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppLogo(size: 72),
            const SizedBox(height: 16),
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: c.accent,
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
