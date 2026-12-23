import 'package:chef_book/models/auth_models.dart';
import 'package:chef_book/models/entitlement.dart';
import 'package:chef_book/screens/auth/auth_screen.dart';
import 'package:chef_book/screens/auth_gate.dart';
import 'package:chef_book/screens/paywall_screen.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/services/entitlement_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAuthService extends AuthService {
  _FakeAuthService(
    AuthStatus status, {
    this.startupResult = StartupSessionResult.online,
  }) : super(storage: const FlutterSecureStorage()) {
    statusNotifier.value = status;
  }

  final StartupSessionResult startupResult;
  int restoreCalls = 0;
  int signOutCalls = 0;

  @override
  bool get isReady => true;

  @override
  Future<void> init() async {}

  @override
  Future<StartupSessionResult> restoreSession() async {
    restoreCalls++;
    return startupResult;
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    statusNotifier.value = const AuthStatus(
      state: AuthAccessState.unauthenticated,
    );
  }
}

class _FakeEntitlementService extends EntitlementService {
  _FakeEntitlementService(AuthService auth)
      : super(auth: auth, storage: const FlutterSecureStorage());

  EntitlementSnapshot refreshSnapshot =
      const EntitlementSnapshot.none(errorCode: 'ENTITLEMENT_INACTIVE');
  Future<EntitlementResult> Function(String key)? onActivate;
  int initCalls = 0;
  int refreshCalls = 0;
  int resetCalls = 0;
  int activateCalls = 0;

  @override
  Future<void> init() async {
    initCalls++;
  }

  @override
  Future<EntitlementResult> refresh() async {
    refreshCalls++;
    stateNotifier.value = refreshSnapshot;
    if (refreshSnapshot.status == EntitlementStatus.active) {
      return EntitlementResult.ok(refreshSnapshot);
    }
    return EntitlementResult.fail(
      'Нет активного доступа',
      errorCode: refreshSnapshot.errorCode,
      snapshot: refreshSnapshot,
    );
  }

  @override
  Future<void> reset() async {
    resetCalls++;
    stateNotifier.value = const EntitlementSnapshot.none();
  }

  @override
  Future<EntitlementResult> activate(String licenseKey) async {
    activateCalls++;
    final handler = onActivate;
    if (handler != null) return handler(licenseKey);
    const snap = EntitlementSnapshot(status: EntitlementStatus.active);
    stateNotifier.value = snap;
    return const EntitlementResult.ok(snap);
  }
}

class _Probe extends StatelessWidget {
  const _Probe();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('MAIN_PROBE')));
  }
}

const _authenticated = AuthStatus(state: AuthAccessState.authenticated);
const _activeSnap = EntitlementSnapshot(status: EntitlementStatus.active);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeAuthService auth;
  late _FakeEntitlementService entitlement;

  void setUpCase({AuthStatus status = _authenticated}) {
    auth = _FakeAuthService(status);
    entitlement = _FakeEntitlementService(auth);
  }

  tearDown(() {
    entitlement.dispose();
  });

  Future<void> pumpGate(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AuthGate(
          service: auth,
          entitlementService: entitlement,
          child: const _Probe(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('authenticated + активное право → MainScreen', (tester) async {
    setUpCase();
    entitlement.refreshSnapshot = _activeSnap;
    await pumpGate(tester);

    expect(find.text('MAIN_PROBE'), findsOneWidget);
    expect(find.byType(PaywallScreen), findsNothing);
    expect(find.byType(AuthScreen), findsNothing);
    expect(entitlement.refreshCalls, 1);
  });

  testWidgets('authenticated без активного права → PaywallScreen',
      (tester) async {
    setUpCase();
    await pumpGate(tester);

    // Вход выполнен, но локальный статус не открывает доступ: решает сервер.
    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(auth.statusNotifier.value.state, AuthAccessState.authenticated);
  });

  testWidgets('authenticated + истёкшее право → PaywallScreen', (tester) async {
    setUpCase();
    entitlement.refreshSnapshot = const EntitlementSnapshot(
      status: EntitlementStatus.expired,
      errorCode: 'ENTITLEMENT_EXPIRED',
    );
    await pumpGate(tester);

    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(find.textContaining('Срок действия тарифа истёк'), findsOneWidget);
  });

  testWidgets('paywall → активация ключа → MainScreen', (tester) async {
    setUpCase();
    await pumpGate(tester);
    expect(find.byType(PaywallScreen), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('paywallKeyField')),
      'KEY-OK',
    );
    await tester.tap(find.byKey(const ValueKey('paywallActivateButton')));
    await tester.pumpAndSettle();

    expect(entitlement.activateCalls, 1);
    expect(find.text('MAIN_PROBE'), findsOneWidget);
    expect(find.byType(PaywallScreen), findsNothing);
  });

  testWidgets('paywall: неверный ключ оставляет на экране активации',
      (tester) async {
    setUpCase();
    entitlement.onActivate = (_) async => const EntitlementResult.fail(
          'Ключ не найден',
          errorCode: 'KEY_NOT_FOUND',
        );
    await pumpGate(tester);

    await tester.enterText(
      find.byKey(const ValueKey('paywallKeyField')),
      'BAD',
    );
    await tester.tap(find.byKey(const ValueKey('paywallActivateButton')));
    await tester.pumpAndSettle();

    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(find.text('Ключ не найден'), findsOneWidget);
  });

  testWidgets('выход из аккаунта на paywall → AuthScreen и сброс кеша',
      (tester) async {
    setUpCase();
    await pumpGate(tester);
    expect(find.byType(PaywallScreen), findsOneWidget);

    final logout = find.byKey(const ValueKey('paywallLogoutButton'));
    await tester.ensureVisible(logout);
    await tester.tap(logout);
    await tester.pumpAndSettle();

    expect(auth.signOutCalls, 1);
    expect(entitlement.resetCalls, greaterThanOrEqualTo(1));
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
  });

  testWidgets('выход из аккаунта из MainScreen сбрасывает кеш права',
      (tester) async {
    setUpCase();
    entitlement.refreshSnapshot = _activeSnap;
    await pumpGate(tester);
    expect(find.text('MAIN_PROBE'), findsOneWidget);

    auth.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.unauthenticated,
    );
    await tester.pumpAndSettle();

    expect(entitlement.resetCalls, greaterThanOrEqualTo(1));
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
  });

  testWidgets('вход после выхода заново запрашивает серверное право',
      (tester) async {
    setUpCase();
    await pumpGate(tester);
    expect(entitlement.refreshCalls, 1);
    expect(find.byType(PaywallScreen), findsOneWidget);

    auth.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.unauthenticated,
    );
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);

    entitlement.refreshSnapshot = _activeSnap;
    auth.statusNotifier.value = _authenticated;
    await tester.pumpAndSettle();

    expect(entitlement.refreshCalls, 2);
    expect(find.text('MAIN_PROBE'), findsOneWidget);
  });

  testWidgets('restoreSession offline + активное право → MainScreen',
      (tester) async {
    auth = _FakeAuthService(
      _authenticated,
      startupResult: StartupSessionResult.offline,
    );
    entitlement = _FakeEntitlementService(auth);
    entitlement.refreshSnapshot = _activeSnap;
    await pumpGate(tester);

    expect(find.text('MAIN_PROBE'), findsOneWidget);
    expect(find.byType(PaywallScreen), findsNothing);
  });
}
