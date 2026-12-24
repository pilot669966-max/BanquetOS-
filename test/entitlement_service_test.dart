import 'dart:convert';

import 'package:chef_book/models/entitlement.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/services/entitlement_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storage = FlutterSecureStorage();
  final fixedNow = DateTime.utc(2026, 12, 20, 12);

  Map<String, String> sessionValues({String userId = 'user-1'}) => {
        AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
        AuthService.kSessionTokenKey: 'old-token',
        AuthService.kUserEmailKey: 'chef@example.com',
        AuthService.kRefreshTokenKey: 'refresh-old',
        AuthService.kUserIdKey: userId,
        AuthService.kTokenExpiresAtKey:
            fixedNow.add(const Duration(hours: 1)).toIso8601String(),
      };

  http.Response entitlementOk({
    bool active = true,
    String? plan = 'chef',
    DateTime? expiresAt,
    String source = 'manual',
    int maxDevices = 3,
    int aiLimit = 1000,
    int aiUsed = 0,
  }) {
    return http.Response(
      jsonEncode({
        'entitlement': {
          'active': active,
          'plan': plan,
          'expires_at':
              expiresAt?.toUtc().toIso8601String() ?? (active ? '2027-01-23T00:00:00.000Z' : null),
          'source': source,
          'max_devices': maxDevices,
          'ai_limit': aiLimit,
          'ai_used': aiUsed,
          'ai_period_start': '2026-12-01T00:00:00.000Z',
          'checked_at': fixedNow.toIso8601String(),
        },
      }),
      200,
    );
  }

  http.Response refreshOk({String accessToken = 'access-new'}) {
    return http.Response(
      jsonEncode({
        'access_token': accessToken,
        'refresh_token': 'refresh-new',
        'expires_at':
            fixedNow.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
        'user': {'id': 'user-1', 'email': 'chef@example.com'},
      }),
      200,
    );
  }

  http.Response errorResponse(int status, String code, [String? message]) {
    return http.Response(
      jsonEncode({'error': code, 'code': code, 'message': message ?? code}),
      status,
    );
  }

  Future<(AuthService, EntitlementService)> setUpService(
    Future<http.Response> Function(http.Request request) handler, {
    DateTime? now,
    Map<String, String>? stored,
    http.Client? client,
  }) async {
    FlutterSecureStorage.setMockInitialValues(stored ?? sessionValues());
    var currentNow = now ?? fixedNow;
    final mockClient = client ?? MockClient(handler);
    final auth = AuthService(
      storage: storage,
      client: mockClient,
      now: () => currentNow,
      supabaseUrl: 'https://example.supabase.co',
      supabaseKey: 'anon-key',
      workerBaseUrl: 'https://worker.test',
    );
    await auth.init();
    final service = EntitlementService(
      auth: auth,
      client: mockClient,
      storage: storage,
      now: () => currentNow,
      workerBaseUrl: 'https://worker.test',
    );
    return (auth, service);
  }

  /// Создаёт валидный подписанный кеш через успешный refresh и возвращает
  /// записи хранилища (кеш + локальный ключ MAC) для повторного использования.
  Future<Map<String, String>> signedCacheEntries({
    DateTime? verifiedAt,
    String userId = 'user-1',
  }) async {
    final when = verifiedAt ?? fixedNow;
    final (_, seedService) = await setUpService(
      (request) async => entitlementOk(),
      now: when,
      stored: sessionValues(userId: userId),
    );
    final refreshed = await seedService.refresh();
    expect(refreshed.success, isTrue);
    final cache = await storage.read(key: EntitlementService.kCacheKey);
    final macKey = await storage.read(key: 'entitlement_cache_mac_key_v1');
    expect(cache, isNotNull);
    expect(macKey, isNotNull);
    return {
      EntitlementService.kCacheKey: cache!,
      'entitlement_cache_mac_key_v1': macKey!,
    };
  }

  group('Модель Entitlement', () {
    test('fromJson/toJson и статусы active/expired/none', () {
      final ent = Entitlement.fromJson({
        'active': true,
        'plan': 'chef',
        'expires_at': '2027-01-23T00:00:00.000Z',
        'source': 'manual',
        'max_devices': 3,
        'ai_limit': 1000,
        'ai_used': 12,
        'ai_period_start': '2026-12-01T00:00:00.000Z',
        'checked_at': '2026-12-23T12:00:00.000Z',
      });
      expect(ent.statusAt(fixedNow), EntitlementStatus.active);
      expect(
        ent.statusAt(DateTime.utc(2027, 1, 24)),
        EntitlementStatus.expired,
      );
      expect(ent.maxDevices, 3);
      expect(ent.aiUsed, 12);

      final none = Entitlement.fromJson({'active': false, 'plan': null});
      expect(none.statusAt(fixedNow), EntitlementStatus.none);

      final unlimited = Entitlement.fromJson({
        'active': true,
        'plan': 'unlimited',
        'expires_at': null,
      });
      expect(unlimited.statusAt(fixedNow), EntitlementStatus.active);
      expect(unlimited.isUsableAt(fixedNow), isFalse);
      final verified = unlimited.copyWith(verifiedAt: fixedNow);
      expect(verified.isUsableAt(fixedNow), isTrue);
      expect(
        verified.isUsableAt(fixedNow.add(const Duration(days: 8))),
        isFalse,
      );
      expect(verified.toJson()['plan'], 'unlimited');
    });
  });

  group('EntitlementService.refresh', () {
    test('успех: активный тариф подтверждается сервером и кешируется', () async {
      var requests = 0;
      final (auth, service) = await setUpService((request) async {
        requests++;
        expect(request.url.path, '/v1/entitlement');
        expect(request.headers['Authorization'], 'Bearer old-token');
        return entitlementOk();
      });
      expect(auth.isLoggedIn, isTrue);

      final result = await service.refresh();

      expect(result.success, isTrue);
      expect(service.snapshot.status, EntitlementStatus.active);
      expect(service.snapshot.entitlement?.plan, 'chef');
      expect(service.snapshot.fromCache, isFalse);
      expect(service.hasAccess, isTrue);
      expect(requests, 1);
      expect(await storage.read(key: EntitlementService.kCacheKey), isNotNull);
    });

    test('401 → принудительный refresh токена и один повтор', () async {
      var entitlementCalls = 0;
      var refreshCalls = 0;
      final (auth, service) = await setUpService((request) async {
        if (request.url.path == '/auth/refresh') {
          refreshCalls++;
          return refreshOk();
        }
        entitlementCalls++;
        if (entitlementCalls == 1) {
          expect(request.headers['Authorization'], 'Bearer old-token');
          return errorResponse(401, 'UNAUTHORIZED');
        }
        expect(request.headers['Authorization'], 'Bearer access-new');
        return entitlementOk();
      });

      final result = await service.refresh();

      expect(result.success, isTrue);
      expect(service.snapshot.status, EntitlementStatus.active);
      expect(refreshCalls, 1);
      expect(entitlementCalls, 2);
      expect(auth.accessToken, 'access-new');
    });

    test('401 и неудачный refresh → сессия сброшена, доступа нет', () async {
      final (auth, service) = await setUpService((request) async {
        if (request.url.path == '/auth/refresh') {
          return errorResponse(401, 'invalid_grant');
        }
        return errorResponse(401, 'UNAUTHORIZED');
      });

      final result = await service.refresh();

      // Инвалидация сессии поднимает epoch entitlement-сервиса, поэтому
      // незавершённый запрос возвращает STALE, а доступа нет.
      expect(result.success, isFalse);
      expect(result.errorCode, 'STALE');
      expect(auth.isLoggedIn, isFalse);
      expect(service.snapshot.status, EntitlementStatus.none);
      expect(service.hasAccess, isFalse);
    });

    test('403 → доступ запрещён, состояние none', () async {
      final (_, service) = await setUpService(
        (request) async => errorResponse(403, 'FORBIDDEN'),
      );

      final result = await service.refresh();

      expect(result.success, isFalse);
      expect(result.errorCode, 'FORBIDDEN');
      expect(service.snapshot.status, EntitlementStatus.none);
      expect(service.hasAccess, isFalse);
    });

    test('429 без кеша → нет доступа; с валидным кешем → офлайн-фолбэк',
        () async {
      final (_, service) = await setUpService(
        (request) async => errorResponse(429, 'RATE_LIMITED'),
      );
      final failed = await service.refresh();
      expect(failed.success, isFalse);
      expect(failed.errorCode, 'RATE_LIMITED');
      expect(service.hasAccess, isFalse);

      final storedWithCache = sessionValues()
        ..addAll(await signedCacheEntries());
      final (_, service2) = await setUpService(
        (request) async => errorResponse(429, 'RATE_LIMITED'),
        stored: storedWithCache,
      );
      final result = await service2.refresh();
      expect(result.success, isFalse);
      expect(result.offlineFallback, isTrue);
      expect(result.snapshot?.status, EntitlementStatus.active);
      expect(service2.snapshot.fromCache, isTrue);
      expect(service2.hasAccess, isTrue);
    });

    test('сетевой сбой без кеша → доступа нет (не открывает навсегда)',
        () async {
      final (_, service) = await setUpService((request) async {
        throw Exception('network down');
      });

      final result = await service.refresh();

      expect(result.success, isFalse);
      expect(result.errorCode, 'NETWORK_ERROR');
      expect(result.offlineFallback, isTrue);
      expect(service.snapshot.status, EntitlementStatus.none);
      expect(service.hasAccess, isFalse);
    });

    test('сетевой сбой с валидным кешем → офлайн-доступ ≤ 7 дней', () async {
      final stored = sessionValues()
        ..addAll(await signedCacheEntries(
          verifiedAt: fixedNow.subtract(const Duration(days: 6)),
        ));
      final (_, service) = await setUpService(
        (request) async => throw Exception('offline'),
        stored: stored,
      );

      await service.init();
      expect(service.snapshot.status, EntitlementStatus.active);
      expect(service.snapshot.fromCache, isTrue);

      final result = await service.refresh();
      expect(result.success, isFalse);
      expect(result.offlineFallback, isTrue);
      expect(service.snapshot.status, EntitlementStatus.active);
      expect(service.snapshot.fromCache, isTrue);
    });

    test('офлайн-кеш старше 7 дней → доступ закрыт', () async {
      final stored = sessionValues()
        ..addAll(await signedCacheEntries(
          verifiedAt: fixedNow.subtract(const Duration(days: 8)),
        ));
      final (_, service) = await setUpService(
        (request) async => throw Exception('offline'),
        stored: stored,
      );

      await service.init();
      expect(service.snapshot.status, EntitlementStatus.none);

      final result = await service.refresh();
      expect(result.snapshot?.status, EntitlementStatus.none);
      expect(service.hasAccess, isFalse);
    });

    test('кеш другого пользователя игнорируется', () async {
      final stored = sessionValues(userId: 'user-2')
        ..addAll(await signedCacheEntries(userId: 'user-1'));
      final (_, service) = await setUpService(
        (request) async => throw Exception('offline'),
        stored: stored,
      );

      await service.init();
      expect(service.snapshot.status, EntitlementStatus.none);
      final result = await service.refresh();
      expect(result.snapshot?.status, EntitlementStatus.none);
    });

    test('истёкший срок тарифа → статус expired, доступа нет', () async {
      final (_, service) = await setUpService(
        (request) async => entitlementOk(
          expiresAt: fixedNow.subtract(const Duration(days: 1)),
        ),
      );

      final result = await service.refresh();

      expect(result.success, isFalse);
      expect(result.errorCode, 'ENTITLEMENT_EXPIRED');
      expect(service.snapshot.status, EntitlementStatus.expired);
      expect(service.hasAccess, isFalse);
    });

    test('active=false → статус none', () async {
      final (_, service) = await setUpService(
        (request) async => entitlementOk(active: false, plan: null),
      );

      final result = await service.refresh();

      expect(result.success, isFalse);
      expect(result.errorCode, 'ENTITLEMENT_INACTIVE');
      expect(service.snapshot.status, EntitlementStatus.none);
    });
  });

  group('EntitlementService.activate', () {
    test('успешная активация ключа сохраняет право', () async {
      final (_, service) = await setUpService((request) async {
        expect(request.url.path, '/v1/entitlement/activate');
        expect(request.method, 'POST');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['license_key'], 'BNQ-TEST-KEY');
        expect((body['device_id'] as String).isNotEmpty, isTrue);
        return entitlementOk(
          plan: 'start',
          source: 'license',
          maxDevices: 1,
          aiLimit: 300,
        );
      });

      final result = await service.activate('  BNQ-TEST-KEY  ');

      expect(result.success, isTrue);
      expect(service.snapshot.status, EntitlementStatus.active);
      expect(service.snapshot.entitlement?.plan, 'start');
      expect(service.snapshot.entitlement?.source, 'license');
      expect(await storage.read(key: EntitlementService.kCacheKey), isNotNull);
    });

    test('пустой ключ → INVALID_REQUEST без сети', () async {
      var called = false;
      final (_, service) = await setUpService((request) async {
        called = true;
        return entitlementOk();
      });

      final result = await service.activate('   ');

      expect(result.success, isFalse);
      expect(result.errorCode, 'INVALID_REQUEST');
      expect(called, isFalse);
    });

    test('ошибки ключа 403/404/409/410/429 дают понятные коды', () async {
      final cases = <int, String>{
        403: 'LICENSE_ALREADY_BOUND',
        404: 'LICENSE_NOT_FOUND',
        409: 'LICENSE_REVOKED',
        410: 'LICENSE_EXPIRED',
        429: 'RATE_LIMITED',
      };
      for (final entry in cases.entries) {
        final (_, service) = await setUpService(
          (request) async => errorResponse(entry.key, entry.value),
        );
        final result = await service.activate('BNQ-KEY');
        expect(result.success, isFalse, reason: entry.value);
        expect(result.errorCode, entry.value);
        expect(result.errorMessage, isNotEmpty);
        expect(service.hasAccess, isFalse);
      }
    });

    test('403 DEVICE_LIMIT_EXCEEDED', () async {
      final (_, service) = await setUpService(
        (request) async => errorResponse(403, 'DEVICE_LIMIT_EXCEEDED'),
      );
      final result = await service.activate('BNQ-KEY');
      expect(result.errorCode, 'DEVICE_LIMIT_EXCEEDED');
      expect(result.errorMessage, contains('лимит устройств'));
    });

    test('сетевой сбой при активации', () async {
      final (_, service) = await setUpService((request) async {
        throw Exception('offline');
      });
      final result = await service.activate('BNQ-KEY');
      expect(result.success, isFalse);
      expect(result.errorCode, 'NETWORK_ERROR');
      expect(service.hasAccess, isFalse);
    });
  });

  group('Интеграция с AuthService: выход', () {
    test('signOut очищает кеш и сбрасывает состояние доступа', () async {
      final (auth, service) = await setUpService((request) async {
        if (request.url.path == '/auth/logout') return http.Response('{}', 200);
        return entitlementOk();
      });

      await service.refresh();
      expect(service.hasAccess, isTrue);
      expect(await storage.read(key: EntitlementService.kCacheKey), isNotNull);

      await auth.signOut();
      // Даём слушателю статуса завершить асинхронную очистку хранилища.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(service.snapshot.status, EntitlementStatus.none);
      expect(service.hasAccess, isFalse);
      expect(await storage.read(key: EntitlementService.kCacheKey), isNull);
    });

    test('без входа refresh не открывает доступ', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final auth = AuthService(
        storage: storage,
        client: MockClient((request) async => http.Response('{}', 200)),
        now: () => fixedNow,
        supabaseUrl: 'https://example.supabase.co',
        supabaseKey: 'anon-key',
        workerBaseUrl: 'https://worker.test',
      );
      final service = EntitlementService(
        auth: auth,
        client: MockClient((request) async => entitlementOk()),
        storage: storage,
        now: () => fixedNow,
        workerBaseUrl: 'https://worker.test',
      );

      final result = await service.refresh();
      expect(result.success, isFalse);
      expect(result.errorCode, 'UNAUTHORIZED');
      expect(service.hasAccess, isFalse);
    });
  });
}
