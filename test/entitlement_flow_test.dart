import 'dart:convert';

import 'package:chef_book/models/entitlement.dart';
import 'package:chef_book/screens/auth/auth_screen.dart';
import 'package:chef_book/screens/auth_gate.dart';
import 'package:chef_book/screens/paywall_screen.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/services/entitlement_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

/// Фейковый Worker + Supabase Auth без реальной сети (M4).
class _FakeBackend {
  _FakeBackend({required this.now});

  final DateTime now;

  bool offline = false;

  /// Выданные ключи: ключ → (тариф, срок действия).
  final Map<String, ({String plan, DateTime expiresAt})> keys = {
    'CHEF-OK': (plan: 'chef', expiresAt: DateTime.utc(2027, 1, 23)),
  };

  /// Текущее серверное право аккаунта (null — права нет / отозвано).
  String? activePlan;
  DateTime? activeExpiresAt;

  /// Если true — сервер отдаёт active=false (тариф отозван).
  bool revoked = false;

  int entitlementCalls = 0;
  int activateCalls = 0;

  late final http.Client client = MockClient(_handle);

  Future<http.Response> _handle(http.Request request) async {
    if (offline) throw Exception('network down');
    final path = request.url.path;
    if (path == '/auth/refresh') return _refreshResponse();
    if (path == '/auth/logout') return http.Response('{}', 204);
    if (path == '/v1/entitlement') {
      entitlementCalls++;
      return _entitlementResponse();
    }
    if (path == '/v1/entitlement/activate') {
      activateCalls++;
      return _activate(request);
    }
    return http.Response('{}', 404);
  }

  http.Response _refreshResponse() {
    return http.Response(
      jsonEncode({
        'access_token': 'access-new',
        'refresh_token': 'refresh-new',
        'expires_at':
            now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
        'user': {'id': 'user-1', 'email': 'chef@example.com'},
      }),
      200,
    );
  }

  http.Response _entitlementJson({
    required bool active,
    String? plan,
    DateTime? expiresAt,
    String source = 'manual',
    int maxDevices = 3,
    int aiLimit = 1000,
  }) {
    return http.Response(
      jsonEncode({
        'entitlement': {
          'active': active,
          'plan': active ? plan : null,
          'expires_at':
              active ? expiresAt?.toUtc().toIso8601String() : null,
          'source': active ? source : null,
          'max_devices': active ? maxDevices : 0,
          'ai_limit': active ? aiLimit : 0,
          'ai_used': 0,
          'ai_period_start': '2026-12-01T00:00:00.000Z',
          'checked_at': now.toIso8601String(),
        },
      }),
      200,
    );
  }

  http.Response _entitlementResponse() {
    final plan = activePlan;
    if (plan == null || revoked) {
      return _entitlementJson(active: false);
    }
    return _entitlementJson(
      active: true,
      plan: plan,
      expiresAt: activeExpiresAt,
    );
  }

  http.Response _activate(http.Request request) {
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final key = body['license_key'] as String?;
    final spec = keys[key];
    if (spec == null) return _error(404, 'LICENSE_NOT_FOUND');
    if (revoked) return _error(409, 'LICENSE_REVOKED');
    if (!spec.expiresAt.isAfter(now)) return _error(410, 'LICENSE_EXPIRED');
    activePlan = spec.plan;
    activeExpiresAt = spec.expiresAt;
    return _entitlementJson(
      active: true,
      plan: spec.plan,
      expiresAt: spec.expiresAt,
    );
  }

  http.Response _error(int status, String code) {
    return http.Response(
      jsonEncode({'error': code, 'message': code}),
      status,
    );
  }
}

class _Probe extends StatelessWidget {
  const _Probe();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('MAIN_PROBE')));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storage = FlutterSecureStorage();
  final fixedNow = DateTime.utc(2026, 12, 20, 12);

  Map<String, String> sessionValues({DateTime? trialStartedAt}) => {
        AuthService.kTrialStartedAtKey:
            (trialStartedAt ?? fixedNow).toIso8601String(),
        AuthService.kSessionTokenKey: 'old-token',
        AuthService.kUserEmailKey: 'chef@example.com',
        AuthService.kRefreshTokenKey: 'refresh-old',
        AuthService.kUserIdKey: 'user-1',
        AuthService.kDeviceIdKey: 'device-1',
        AuthService.kTokenExpiresAtKey:
            fixedNow.add(const Duration(hours: 1)).toIso8601String(),
      };

  /// Создаёт валидный подписанный кеш права через реальный refresh и
  /// возвращает записи хранилища (кеш + локальный ключ MAC).
  Future<Map<String, String>> signedCache({
    DateTime? verifiedAt,
    DateTime? expiresAt,
  }) async {
    final when = verifiedAt ?? fixedNow;
    FlutterSecureStorage.setMockInitialValues(sessionValues());
    final seedBackend = _FakeBackend(now: when)
      ..activePlan = 'chef'
      ..activeExpiresAt = expiresAt ?? DateTime.utc(2027, 1, 23);
    final seedAuth = AuthService(
      storage: storage,
      client: seedBackend.client,
      now: () => fixedNow,
      supabaseUrl: 'https://example.supabase.co',
      supabaseKey: 'anon-key',
      workerBaseUrl: 'https://worker.test',
    );
    final seedEntitlement = EntitlementService(
      auth: seedAuth,
      client: seedBackend.client,
      storage: storage,
      now: () => when,
      workerBaseUrl: 'https://worker.test',
    );
    try {
      await seedAuth.init();
      await seedEntitlement.init();
      final refreshed = await seedEntitlement.refresh();
      expect(refreshed.success, isTrue);
    } finally {
      seedAuth.dispose();
      seedEntitlement.dispose();
    }
    final cache = await storage.read(key: EntitlementService.kCacheKey);
    final macKey = await storage.read(key: 'entitlement_cache_mac_key_v1');
    expect(cache, isNotNull);
    expect(macKey, isNotNull);
    return {
      EntitlementService.kCacheKey: cache!,
      'entitlement_cache_mac_key_v1': macKey!,
    };
  }

  Future<(_FakeBackend, AuthService, EntitlementService)> boot({
    bool offline = false,
    Map<String, String>? extraStorage,
    bool seedActive = false,
    bool seedExpired = false,
    bool seedRevoked = false,
    DateTime? trialStartedAt,
  }) async {
    FlutterSecureStorage.setMockInitialValues({
      ...sessionValues(trialStartedAt: trialStartedAt),
      ...?extraStorage,
    });
    final backend = _FakeBackend(now: fixedNow)..offline = offline;
    if (seedActive) {
      backend.activePlan = 'chef';
      backend.activeExpiresAt = DateTime.utc(2027, 1, 23);
    }
    if (seedExpired) {
      backend.activePlan = 'chef';
      backend.activeExpiresAt = fixedNow.subtract(const Duration(days: 1));
    }
    if (seedRevoked) {
      backend.activePlan = 'chef';
      backend.activeExpiresAt = DateTime.utc(2027, 1, 23);
      backend.revoked = true;
    }
    final auth = AuthService(
      storage: storage,
      client: backend.client,
      now: () => fixedNow,
      supabaseUrl: 'https://example.supabase.co',
      supabaseKey: 'anon-key',
      workerBaseUrl: 'https://worker.test',
    );
    final entitlement = EntitlementService(
      auth: auth,
      client: backend.client,
      storage: storage,
      now: () => fixedNow,
      workerBaseUrl: 'https://worker.test',
    );
    addTearDown(entitlement.dispose);
    return (backend, auth, entitlement);
  }

  Future<void> pumpApp(
    WidgetTester tester,
    AuthService auth,
    EntitlementService entitlement,
  ) async {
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

  testWidgets('нет права → paywall → активация ключа → доступ', (tester) async {
    final (backend, auth, entitlement) = await boot();
    await pumpApp(tester, auth, entitlement);

    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(backend.entitlementCalls, 1);

    await tester.enterText(
      find.byKey(const ValueKey('paywallKeyField')),
      'CHEF-OK',
    );
    await tester.tap(find.byKey(const ValueKey('paywallActivateButton')));
    await tester.pumpAndSettle();

    expect(backend.activateCalls, 1);
    expect(find.text('MAIN_PROBE'), findsOneWidget);
    expect(find.byType(PaywallScreen), findsNothing);
    expect(entitlement.snapshot.status, EntitlementStatus.active);
    expect(entitlement.snapshot.entitlement?.plan, 'chef');
    expect(await storage.read(key: EntitlementService.kCacheKey), isNotNull);
  });

  testWidgets('неверный ключ оставляет на paywall с понятной ошибкой',
      (tester) async {
    final (backend, auth, entitlement) = await boot();
    await pumpApp(tester, auth, entitlement);
    expect(find.byType(PaywallScreen), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('paywallKeyField')),
      'WRONG-KEY',
    );
    await tester.tap(find.byKey(const ValueKey('paywallActivateButton')));
    await tester.pumpAndSettle();

    expect(backend.activateCalls, 1);
    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(
      find.text('Ключ активации не найден. Проверьте ввод.'),
      findsOneWidget,
    );
  });

  testWidgets('офлайн с валидным кешем (≤7 дней) → доступ', (tester) async {
    final (backend, auth, entitlement) = await boot(
      offline: true,
      extraStorage: await signedCache(),
    );
    await pumpApp(tester, auth, entitlement);

    expect(find.text('MAIN_PROBE'), findsOneWidget);
    expect(find.byType(PaywallScreen), findsNothing);
    expect(backend.entitlementCalls, 0);
    expect(entitlement.snapshot.status, EntitlementStatus.active);
    expect(entitlement.snapshot.fromCache, isTrue);
  });

  testWidgets('офлайн без кеша → paywall', (tester) async {
    final (_, auth, entitlement) = await boot(offline: true);
    await pumpApp(tester, auth, entitlement);

    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(
      find.textContaining('Нет подключения к серверу'),
      findsWidgets,
    );
    expect(entitlement.hasAccess, isFalse);
  });

  testWidgets('офлайн с кешем старше 7 дней → paywall', (tester) async {
    final (_, auth, entitlement) = await boot(
      offline: true,
      extraStorage: await signedCache(
        verifiedAt: fixedNow.subtract(const Duration(days: 8)),
      ),
    );
    await pumpApp(tester, auth, entitlement);

    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(entitlement.hasAccess, isFalse);
  });

  testWidgets('отзыв права на сервере закрывает доступ даже при кеше',
      (tester) async {
    final (_, auth, entitlement) = await boot(
      extraStorage: await signedCache(),
      seedRevoked: true,
    );
    await pumpApp(tester, auth, entitlement);

    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(entitlement.snapshot.fromCache, isFalse);
    expect(entitlement.hasAccess, isFalse);
  });

  testWidgets('просрочка права → paywall с текстом об истечении',
      (tester) async {
    final (_, auth, entitlement) = await boot(seedExpired: true);
    await pumpApp(tester, auth, entitlement);

    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(entitlement.snapshot.status, EntitlementStatus.expired);
    expect(
      find.textContaining('Срок действия тарифа истёк'),
      findsOneWidget,
    );
  });

  testWidgets('выход из аккаунта на paywall: AuthScreen и кеш удалён',
      (tester) async {
    final (_, auth, entitlement) = await boot(
      extraStorage: await signedCache(),
      trialStartedAt: fixedNow.subtract(const Duration(days: 30)),
    );
    await pumpApp(tester, auth, entitlement);
    expect(find.byType(PaywallScreen), findsOneWidget);
    expect(await storage.read(key: EntitlementService.kCacheKey), isNotNull);

    final logout = find.byKey(const ValueKey('paywallLogoutButton'));
    await tester.ensureVisible(logout);
    await tester.tap(logout);
    await tester.pumpAndSettle();

    expect(auth.isLoggedIn, isFalse);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(entitlement.snapshot.status, EntitlementStatus.none);
    expect(await storage.read(key: EntitlementService.kCacheKey), isNull);
  });

  testWidgets('выход из аккаунта при активном праве закрывает MainScreen',
      (tester) async {
    final (_, auth, entitlement) = await boot(
      extraStorage: await signedCache(),
      seedActive: true,
      trialStartedAt: fixedNow.subtract(const Duration(days: 30)),
    );
    await pumpApp(tester, auth, entitlement);
    expect(find.text('MAIN_PROBE'), findsOneWidget);

    await auth.signOut();
    await tester.pumpAndSettle();

    expect(find.text('MAIN_PROBE'), findsNothing);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(entitlement.hasAccess, isFalse);
    expect(await storage.read(key: EntitlementService.kCacheKey), isNull);
  });
}
