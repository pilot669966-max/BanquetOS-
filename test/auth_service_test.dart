import 'dart:async';
import 'dart:convert';

import 'package:chef_book/models/auth_models.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storage = FlutterSecureStorage();
  final fixedNow = DateTime.utc(2026, 12, 20, 12);

  AuthService makeService({
    http.Client? client,
    DateTime? now,
    DateTime Function()? clock,
  }) {
    return AuthService(
      storage: storage,
      client: client,
      now: clock ?? () => now ?? fixedNow,
      supabaseUrl: 'https://example.supabase.co',
      supabaseKey: 'anon-key',
      workerBaseUrl: 'https://worker.test',
    );
  }

  String makeJwt(Map<String, dynamic> payload) {
    String enc(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    return '${enc({'alg': 'HS256', 'typ': 'JWT'})}.${enc(payload)}.sig';
  }

  Map<String, String> storedSession({
    String token = 'old-token',
    String email = 'chef@example.com',
    String? refreshToken = 'refresh-old',
    String? userId = 'user-1',
    String? expiresAt,
  }) {
    return {
      AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
      AuthService.kSessionTokenKey: token,
      AuthService.kUserEmailKey: email,
      AuthService.kRefreshTokenKey: ?refreshToken,
      AuthService.kUserIdKey: ?userId,
      AuthService.kTokenExpiresAtKey: ?expiresAt,
    };
  }

  http.Response refreshOkResponse({
    String accessToken = 'access-new',
    String? refreshToken = 'refresh-new',
    String userId = 'user-1',
    String email = 'chef@example.com',
    DateTime? expiresAt,
  }) {
    final expiresAtSeconds =
        expiresAt == null ? null : expiresAt.millisecondsSinceEpoch ~/ 1000;
    return http.Response(
      jsonEncode({
        'access_token': accessToken,
        'refresh_token': ?refreshToken,
        'expires_at': ?expiresAtSeconds,
        'user': {'id': userId, 'email': email},
      }),
      200,
    );
  }

  group('Чистые функции и модели', () {
    test('trialDaysLeftAt: границы', () {
      expect(AuthService.trialDaysLeftAt(null), 0);
      expect(AuthService.trialDaysLeftAt(fixedNow, now: fixedNow), 14);
      expect(
        AuthService.trialDaysLeftAt(
          fixedNow.subtract(const Duration(days: 13)),
          now: fixedNow,
        ),
        1,
      );
      expect(
        AuthService.trialDaysLeftAt(
          fixedNow.subtract(const Duration(days: 14)),
          now: fixedNow,
        ),
        0,
      );
      expect(
        AuthService.trialDaysLeftAt(
          fixedNow.subtract(const Duration(days: 20)),
          now: fixedNow,
        ),
        0,
      );
      // Старт в будущем (расхождение часов) — полный триал.
      expect(
        AuthService.trialDaysLeftAt(
          fixedNow.add(const Duration(days: 1)),
          now: fixedNow,
        ),
        14,
      );
    });

  });

  group('Триал', () {
    test('авто-старт 14-дневного триала при пустом хранилище', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final service = makeService();
      expect(service.isReady, isFalse);

      await service.init();

      expect(service.isReady, isTrue);
      expect(service.trialDaysLeft, 14);
      expect(service.statusNotifier.value.state, AuthAccessState.trialActive);
      expect(service.statusNotifier.value.trialDaysLeft, 14);
      final saved = await storage.read(key: AuthService.kTrialStartedAtKey);
      expect(saved, fixedNow.toIso8601String());
    });

    test('переход в trialExpired по истечении 14 дней', () async {
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kTrialStartedAtKey:
            fixedNow.subtract(const Duration(days: 15)).toIso8601String(),
      });
      final service = makeService();
      await service.init();

      expect(service.trialDaysLeft, 0);
      expect(service.statusNotifier.value.state, AuthAccessState.trialExpired);
    });

    test('init идемпотентен и не перезаписывает дату старта', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final service = makeService();
      await service.init();
      final saved = await storage.read(key: AuthService.kTrialStartedAtKey);

      final later = makeService(now: fixedNow.add(const Duration(days: 3)));
      await later.init();
      final savedLater = await storage.read(key: AuthService.kTrialStartedAtKey);
      expect(savedLater, saved);
      expect(later.trialDaysLeft, 11);

      await later.init();
      expect(later.trialDaysLeft, 11);
    });

    test('перевод часов назад более чем на 10 минут → trialExpired',
        () async {
      final lastSeen = fixedNow;
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
        AuthService.kLastSeenAtKey: lastSeen.toIso8601String(),
      });
      final service = makeService(
        now: fixedNow.subtract(const Duration(minutes: 15)),
      );
      await service.init();

      expect(service.statusNotifier.value.clockTampered, isTrue);
      expect(service.statusNotifier.value.state, AuthAccessState.trialExpired);
      // Даты триала и последнего визита не перезаписываются.
      expect(await storage.read(key: AuthService.kTrialStartedAtKey),
          fixedNow.toIso8601String());
      expect(await storage.read(key: AuthService.kLastSeenAtKey),
          lastSeen.toIso8601String());
    });

    test('перевод часов назад в пределах 10 минут не блокирует триал',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
        AuthService.kLastSeenAtKey: fixedNow.toIso8601String(),
      });
      final service = makeService(
        now: fixedNow.subtract(const Duration(minutes: 5)),
      );
      await service.init();

      expect(service.statusNotifier.value.clockTampered, isFalse);
      expect(service.statusNotifier.value.state, AuthAccessState.trialActive);
      expect(await storage.read(key: AuthService.kLastSeenAtKey),
          fixedNow.toIso8601String());
    });

    test('при подделке часов сессия продолжает работать, флаг выставлен',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kTrialStartedAtKey:
            fixedNow.subtract(const Duration(days: 20)).toIso8601String(),
        AuthService.kLastSeenAtKey: fixedNow.toIso8601String(),
        AuthService.kSessionTokenKey: 'token-123',
        AuthService.kUserEmailKey: 'chef@example.com',
      });
      final service = makeService(
        now: fixedNow.subtract(const Duration(minutes: 30)),
      );
      await service.init();

      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.clockTampered, isTrue);
      expect(service.statusNotifier.value.isOffline, isTrue);
    });
  });

  group('Supabase Auth REST', () {
    test('signIn: успех сохраняет токен и email', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.toString(), 'https://worker.test/auth/login');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['email'], 'chef@example.com');
        expect(body['password'], 'secret1');
        expect((body['deviceId'] as String).isNotEmpty, isTrue);
        expect((body['deviceName'] as String).isNotEmpty, isTrue);
        return http.Response(
          jsonEncode({
            'access_token': 'token-123',
            'user': {'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(service.isLoggedIn, isTrue);
      expect(service.userEmail, 'chef@example.com');
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'token-123');
      expect(await storage.read(key: AuthService.kUserEmailKey), 'chef@example.com');
    });

    test('signIn: 400 → неверный email или пароль', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({'error': 'invalid_grant'}),
            400,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'wrong');

      expect(result.success, isFalse);
      expect(result.errorMessage, 'Неверный email или пароль.');
      expect(service.isLoggedIn, isFalse);
    });

    test('signIn: 403 DEVICE_LIMIT_EXCEEDED → errorCode без входа', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({
              'code': 'DEVICE_LIMIT_EXCEEDED',
              'message': 'Device limit exceeded',
            }),
            403,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'secret1');

      expect(result.success, isFalse);
      expect(result.errorCode, 'DEVICE_LIMIT_EXCEEDED');
      expect(service.isLoggedIn, isFalse);
      expect(await storage.read(key: AuthService.kSessionTokenKey), isNull);
    });

    test('replaceDevice: успех сохраняет сессию и подписку', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final expires = fixedNow.add(const Duration(hours: 1));
      final client = MockClient((request) async {
        expect(request.url.path, '/auth/replace-device');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['email'], 'chef@example.com');
        expect(body['password'], 'secret1');
        expect((body['deviceId'] as String).isNotEmpty, isTrue);
        return http.Response(
          jsonEncode({
            'access_token': 'access-replaced',
            'refresh_token': 'refresh-replaced',
            'expires_at': expires.millisecondsSinceEpoch ~/ 1000,
            'user': {'id': 'user-1', 'email': 'chef@example.com'},
            'subscription': {
              'plan': 'pro',
              'status': 'active',
              'expires_at':
                  fixedNow.add(const Duration(days: 30)).millisecondsSinceEpoch ~/
                      1000,
            },
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.replaceDevice('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(service.isLoggedIn, isTrue);
      expect(service.accessToken, 'access-replaced');
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.subscription?.plan, 'pro');
      expect(service.subscription?.status, 'active');
      expect(await storage.read(key: AuthService.kSessionTokenKey),
          'access-replaced');
      expect(await storage.read(key: AuthService.kSubscriptionKey), isNotNull);
    });

    test('replaceDevice: 401 → неверный email или пароль', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({'error': 'invalid_credentials'}),
            401,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.replaceDevice('chef@example.com', 'wrong');

      expect(result.success, isFalse);
      expect(result.errorMessage, 'Неверный email или пароль.');
      expect(service.isLoggedIn, isFalse);
    });

    test('signIn: invalid_credentials → неверный email или пароль', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({
              'error_code': 'invalid_credentials',
              'message': 'Invalid login credentials',
            }),
            400,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'wrong');

      expect(result.success, isFalse);
      expect(result.errorMessage, 'Неверный email или пароль.');
    });

    test('таймаут 6 секунд: signIn не зависает и возвращает ошибку', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        await Future<void>.delayed(const Duration(seconds: 10));
        return http.Response('{}', 200);
      });
      final service = makeService(client: client);
      await service.init();
      expect(service.isLoggedIn, isFalse);

      final stopwatch = Stopwatch()..start();
      final result = await service.signIn('chef@example.com', 'secret1');
      stopwatch.stop();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('таймаут'));
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 8)));
      expect(service.isLoggedIn, isFalse);
    }, timeout: const Timeout(Duration(seconds: 15)));

    test('signUp: 422 → email уже зарегистрирован', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({'message': 'User already registered'}),
            422,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.signUp('chef@example.com', 'secret1');

      expect(result.success, isFalse);
      expect(result.errorMessage, 'Такой email уже зарегистрирован');
    });

    test('signUp: без access_token → просьба подтвердить email', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({'user': {'email': 'chef@example.com'}}),
            200,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.signUp('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(result.errorMessage, contains('подтвердите email'));
      expect(result.emailConfirmationRequired, isTrue);
      expect(service.isLoggedIn, isFalse);
      expect(await storage.read(key: AuthService.kSessionTokenKey), isNull);
    });

    test('resendConfirmation: успех — POST /auth/v1/resend с type=signup', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/auth/v1/resend');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['type'], 'signup');
        expect(body['email'], 'chef@example.com');
        return http.Response('{}', 200);
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.resendConfirmation('chef@example.com');

      expect(result.success, isTrue);
      expect(result.errorMessage, 'Письмо отправлено повторно');
    });

    test('resendConfirmation: 429 → слишком частая отправка', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({'message': 'Too many requests'}),
            429,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.resendConfirmation('chef@example.com');

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Письмо уже отправлялось недавно'));
    });

    test('resendConfirmation: сетевая ошибка → сообщение о подключении',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        throw http.ClientException('connection failed');
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.resendConfirmation('chef@example.com');

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Нет подключения к Supabase'));
    });

    test('resendConfirmation: таймаут 6 секунд → сообщение о таймауте',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        await Future<void>.delayed(const Duration(seconds: 10));
        return http.Response('{}', 200);
      });
      final service = makeService(client: client);
      await service.init();

      final stopwatch = Stopwatch()..start();
      final result = await service.resendConfirmation('chef@example.com');
      stopwatch.stop();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('таймаут'));
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 8)));
    }, timeout: const Timeout(Duration(seconds: 15)));

    test('resendConfirmation: без конфигурации Supabase → ошибка настройки',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        fail('Запрос не должен отправляться без конфигурации Supabase');
      });
      final service = AuthService(
        storage: storage,
        client: client,
        now: () => fixedNow,
      );
      await service.init();

      final result = await service.resendConfirmation('chef@example.com');

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Supabase не настроен'));
    });

    test('requestPasswordReset: успех — POST /auth/v1/recover с email и redirect_to',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/auth/v1/recover');
        expect(request.headers['apikey'], 'anon-key');
        expect(
          request.url.queryParameters['redirect_to'],
          AuthService.passwordResetRedirectUrl,
        );
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['email'], 'chef@example.com');
        expect(body['redirect_to'], AuthService.passwordResetRedirectUrl);
        return http.Response('{}', 200);
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.requestPasswordReset('chef@example.com');

      expect(result.success, isTrue);
      expect(result.errorMessage, contains('Если этот email зарегистрирован'));
      expect(service.isLoggedIn, isFalse);
      expect(await storage.read(key: AuthService.kSessionTokenKey), isNull);
    });

    test('requestPasswordReset: 429 → слишком частая отправка', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({'message': 'Too many requests'}),
            429,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.requestPasswordReset('chef@example.com');

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Письмо уже отправлялось недавно'));
    });

    test('requestPasswordReset: 500 → ошибка Supabase', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async => http.Response(
            jsonEncode({'message': 'Server error'}),
            500,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.requestPasswordReset('chef@example.com');

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Ошибка Supabase 500'));
    });

    test('requestPasswordReset: сетевая ошибка → сообщение о подключении',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        throw http.ClientException('connection failed');
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.requestPasswordReset('chef@example.com');

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Нет подключения к Supabase'));
    });

    test('requestPasswordReset: таймаут 6 секунд → сообщение о таймауте',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        await Future<void>.delayed(const Duration(seconds: 10));
        return http.Response('{}', 200);
      });
      final service = makeService(client: client);
      await service.init();

      final stopwatch = Stopwatch()..start();
      final result = await service.requestPasswordReset('chef@example.com');
      stopwatch.stop();

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('таймаут'));
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 8)));
    }, timeout: const Timeout(Duration(seconds: 15)));

    test('requestPasswordReset: без конфигурации Supabase → ошибка настройки',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        fail('Запрос не должен отправляться без конфигурации Supabase');
      });
      final service = AuthService(
        storage: storage,
        client: client,
        now: () => fixedNow,
      );
      await service.init();

      final result = await service.requestPasswordReset('chef@example.com');

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Supabase не настроен'));
    });

    test('signUp с access_token: сессия сохранена, authenticated, isOffline false',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        if (request.url.path == '/auth/v1/signup') {
          return http.Response(
            jsonEncode({
              'access_token': 'signup-token',
              'refresh_token': 'signup-refresh',
              'user': {'id': 'user-1', 'email': 'chef@example.com'},
            }),
            200,
          );
        }
        expect(request.url.path, '/auth/login');
        return http.Response(
          jsonEncode({
            'access_token': 'login-token',
            'refresh_token': 'login-refresh',
            'user': {'id': 'user-1', 'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signUp('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(service.isLoggedIn, isTrue);
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'login-token');
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'login-refresh');
    });

    test('signOut очищает сессию и isOffline, но не трогает триал и анти-чит',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
        AuthService.kSessionTokenKey: 'token-123',
        AuthService.kUserEmailKey: 'chef@example.com',
      });
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        return http.Response('', 204);
      });
      final service = makeService(client: client);
      await service.init();
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isTrue);

      await service.signOut();

      expect(service.isLoggedIn, isFalse);
      expect(service.userEmail, isNull);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(await storage.read(key: AuthService.kSessionTokenKey), isNull);
      expect(await storage.read(key: AuthService.kUserEmailKey), isNull);
      expect(await storage.read(key: AuthService.kTrialStartedAtKey),
          fixedNow.toIso8601String());
      expect(await storage.read(key: AuthService.kLastSeenAtKey),
          fixedNow.toIso8601String());
      expect(service.statusNotifier.value.state, AuthAccessState.trialActive);
      expect(paths.where((p) => p.startsWith('/rest/v1/')), isEmpty);
    });

    test('signOut без сессии не трогает триал и возвращает trialExpired',
        () async {
      final expiredStart =
          fixedNow.subtract(const Duration(days: 20)).toIso8601String();
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kTrialStartedAtKey: expiredStart,
      });
      final service = makeService();
      await service.init();
      expect(service.statusNotifier.value.state, AuthAccessState.trialExpired);

      await service.signOut();

      expect(await storage.read(key: AuthService.kTrialStartedAtKey),
          expiredStart);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(service.statusNotifier.value.state, AuthAccessState.trialExpired);
    });
  });

  group('Сессия аккаунта: хранение и JWT', () {
    test('signIn сохраняет refresh_token, user.id и срок из expires_at', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final expires = fixedNow.add(const Duration(hours: 1));
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'access-1',
            'refresh_token': 'refresh-1',
            'expires_at': expires.millisecondsSinceEpoch ~/ 1000,
            'user': {'id': 'user-1', 'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(service.accessToken, 'access-1');
      expect(service.userId, 'user-1');
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'access-1');
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'refresh-1');
      expect(await storage.read(key: AuthService.kUserIdKey), 'user-1');
      expect(
        await storage.read(key: AuthService.kTokenExpiresAtKey),
        expires.toIso8601String(),
      );
    });

    test('signIn: срок из expires_in', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'access-2',
            'refresh_token': 'refresh-2',
            'expires_in': 3600,
            'user': {'id': 'user-2', 'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(
        await storage.read(key: AuthService.kTokenExpiresAtKey),
        fixedNow.add(const Duration(seconds: 3600)).toIso8601String(),
      );
    });

    test('signIn очищает refresh/user_id/срок, если их нет в ответе', () async {
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kRefreshTokenKey: 'old-refresh',
        AuthService.kUserIdKey: 'old-user',
        AuthService.kTokenExpiresAtKey:
            fixedNow.add(const Duration(hours: 1)).toIso8601String(),
      });
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'token-456',
            'user': {'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(service.accessToken, 'token-456');
      expect(service.userId, isNull);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(await storage.read(key: AuthService.kRefreshTokenKey), isNull);
      expect(await storage.read(key: AuthService.kUserIdKey), isNull);
      expect(await storage.read(key: AuthService.kTokenExpiresAtKey), isNull);
    });

    test('signIn: JWT-фолбэк sub/exp без полей user.id и срока', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final expires = fixedNow.add(const Duration(hours: 2));
      final token = makeJwt({
        'sub': 'jwt-user',
        'exp': expires.millisecondsSinceEpoch ~/ 1000,
      });
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': token,
            'user': {'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(service.userId, 'jwt-user');
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(await storage.read(key: AuthService.kUserIdKey), 'jwt-user');
      expect(
        await storage.read(key: AuthService.kTokenExpiresAtKey),
        expires.toIso8601String(),
      );
      expect(await storage.read(key: AuthService.kRefreshTokenKey), isNull);
    });

    test('decodeJwtPayload: валидный JWT и безопасные null для мусора', () {
      final token = makeJwt({'sub': 'user-9', 'exp': 1234567890});
      expect(AuthService.decodeJwtPayload(token), containsPair('sub', 'user-9'));
      expect(AuthService.decodeJwtPayload(token), containsPair('exp', 1234567890));
      expect(AuthService.decodeJwtPayload('token-123'), isNull);
      expect(AuthService.decodeJwtPayload('a.b'), isNull);
      expect(AuthService.decodeJwtPayload('a.!!!.c'), isNull);

      String encText(String text) =>
          base64Url.encode(utf8.encode(text)).replaceAll('=', '');
      final badJson = '${encText('{"alg":"none"}')}.${encText('not-json')}.sig';
      expect(AuthService.decodeJwtPayload(badJson), isNull);
      final notMap = '${encText('{"alg":"none"}')}.${encText('[1,2]')}.sig';
      expect(AuthService.decodeJwtPayload(notMap), isNull);
    });

    test('init: старая сессия (токен+email) получает userId и срок из JWT',
        () async {
      final exp = fixedNow.add(const Duration(hours: 1));
      final token = makeJwt({
        'sub': 'old-user',
        'exp': exp.millisecondsSinceEpoch ~/ 1000,
      });
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kSessionTokenKey: token,
        AuthService.kUserEmailKey: 'chef@example.com',
      });
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = makeService(client: client);

      await service.init();

      expect(service.isLoggedIn, isTrue);
      expect(service.userId, 'old-user');
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isTrue);
      // Срок ещё не наступил — сеть не нужна.
      expect(await service.ensureFreshAccessToken(), isTrue);
      expect(requests, 0);
    });

    test('init: старая сессия с истёкшим JWT без refresh → false без сети',
        () async {
      final exp = fixedNow.subtract(const Duration(seconds: 10));
      final token = makeJwt({
        'sub': 'old-user',
        'exp': exp.millisecondsSinceEpoch ~/ 1000,
      });
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kSessionTokenKey: token,
        AuthService.kUserEmailKey: 'chef@example.com',
      });
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = makeService(client: client);

      await service.init();

      expect(service.userId, 'old-user');
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isTrue);
      expect(await service.ensureFreshAccessToken(), isFalse);
      expect(requests, 0);
      // Без refresh и с истёкшим токеном подтвердить сессию нельзя —
      // она инвалидируется, а не остаётся офлайн-аутентифицированной.
      expect(service.isLoggedIn, isFalse);
      expect(service.userId, isNull);
      expect(service.accessToken, isNull);
      expect(service.statusNotifier.value.state, AuthAccessState.trialActive);
    });

    test('старый не-JWT токен «token-123»: userId/срок неизвестны, не ломает',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kSessionTokenKey: 'token-123',
        AuthService.kUserEmailKey: 'chef@example.com',
      });
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = makeService(client: client);

      await service.init();

      expect(service.isLoggedIn, isTrue);
      expect(service.accessToken, 'token-123');
      expect(service.userId, isNull);
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isTrue);
      // Срок неизвестен (expiresAt == null) → сессию нельзя подтвердить:
      // ensureFreshAccessToken инвалидирует её без сети.
      expect(await service.ensureFreshAccessToken(), isFalse);
      expect(requests, 0);
      expect(service.isLoggedIn, isFalse);
      expect(service.accessToken, isNull);
      expect(service.statusNotifier.value.state, AuthAccessState.trialActive);
    });
  });

  group('ensureFreshAccessToken и refresh', () {
    test('истёкший токен: refresh обновляет токен, refresh_token, userId и срок',
        () async {
      final expired = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expired.toIso8601String()),
      );
      final newExpires = fixedNow.add(const Duration(hours: 1));
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.method, 'POST');
        expect(request.url.path, '/auth/refresh');
        expect(request.headers['apikey'], isNull);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['refresh_token'], 'refresh-old');
        expect((body['deviceId'] as String).isNotEmpty, isTrue);
        return refreshOkResponse(
          accessToken: 'access-new',
          refreshToken: 'refresh-new',
          userId: 'user-2',
          expiresAt: newExpires,
        );
      });
      final service = makeService(client: client);
      await service.init();
      var notifications = 0;
      service.statusNotifier.addListener(() => notifications++);

      final ok = await service.ensureFreshAccessToken();

      expect(ok, isTrue);
      expect(requests, 1);
      expect(notifications, 1, reason: 'refresh снимает офлайн-флаг и эмитит статус');
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(service.accessToken, 'access-new');
      expect(service.userId, 'user-2');
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'access-new');
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'refresh-new');
      expect(await storage.read(key: AuthService.kUserIdKey), 'user-2');
      expect(
        await storage.read(key: AuthService.kTokenExpiresAtKey),
        newExpires.toIso8601String(),
      );
    });

    test('порог 30 с: истечение через 29 с запускает refresh', () async {
      final expires = fixedNow.add(const Duration(seconds: 29));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expires.toIso8601String()),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return refreshOkResponse(
          expiresAt: fixedNow.add(const Duration(hours: 1)),
        );
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.ensureFreshAccessToken(), isTrue);
      expect(requests, 1);
      expect(service.accessToken, 'access-new');
    });

    test('порог 30 с: до истечения 31 с refresh не нужен', () async {
      final expires = fixedNow.add(const Duration(seconds: 31));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expires.toIso8601String()),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return refreshOkResponse();
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.ensureFreshAccessToken(), isTrue);
      expect(requests, 0);
      expect(service.accessToken, 'old-token');
    });

    test('force: refresh даже при действующем токене', () async {
      FlutterSecureStorage.setMockInitialValues(
        storedSession(
          expiresAt: fixedNow.add(const Duration(hours: 1)).toIso8601String(),
        ),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return refreshOkResponse(
          accessToken: 'access-forced',
          refreshToken: 'refresh-forced',
          userId: 'user-9',
          expiresAt: fixedNow.add(const Duration(hours: 2)),
        );
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.ensureFreshAccessToken(force: true), isTrue);
      expect(requests, 1);
      expect(service.accessToken, 'access-forced');
      expect(service.userId, 'user-9');
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'refresh-forced');
    });

    test('ответ без нового refresh_token сохраняет старый', () async {
      final expires = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expires.toIso8601String()),
      );
      final client = MockClient((request) async {
        return refreshOkResponse(
          accessToken: 'access-2',
          refreshToken: null,
          expiresAt: fixedNow.add(const Duration(hours: 1)),
        );
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.ensureFreshAccessToken(), isTrue);
      expect(service.accessToken, 'access-2');
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'refresh-old');
    });

    test('500 при refresh → false, сессия сохранена, isOffline == true',
        () async {
      final expires = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expires.toIso8601String()),
      );
      var failRefresh = false;
      final client = MockClient((request) async {
        if (failRefresh) return http.Response(jsonEncode({'error': 'boom'}), 500);
        return refreshOkResponse(
          expiresAt: fixedNow.add(const Duration(hours: 1)),
        );
      });
      final service = makeService(client: client);
      await service.init();

      // Сначала успешный refresh переводит сессию в онлайн.
      expect(await service.ensureFreshAccessToken(), isTrue);
      expect(service.statusNotifier.value.isOffline, isFalse);

      failRefresh = true;
      expect(await service.ensureFreshAccessToken(force: true), isFalse);
      expect(service.statusNotifier.value.isOffline, isTrue);
      expect(service.isLoggedIn, isTrue);
      expect(service.accessToken, 'access-new');
      expect(service.userId, 'user-1');
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'access-new');
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'refresh-new');
    });

    test('сетевой сбой при refresh → false, сессия сохранена, isOffline == true',
        () async {
      final expires = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expires.toIso8601String()),
      );
      final client = MockClient((request) async {
        throw http.ClientException('Нет сети');
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.ensureFreshAccessToken(), isFalse);
      expect(service.statusNotifier.value.isOffline, isTrue);
      expect(service.isLoggedIn, isTrue);
      expect(service.accessToken, 'old-token');
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'refresh-old');
    });

    test('нет refresh_token при истечении/force → false без сети, isOffline == true',
        () async {
      final expires = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(
          refreshToken: null,
          expiresAt: expires.toIso8601String(),
        ),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.ensureFreshAccessToken(), isFalse);
      expect(await service.ensureFreshAccessToken(force: true), isFalse);
      expect(requests, 0);
      // Истёкший токен без refresh не подтверждается офлайн — сессия
      // очищается, состояние становится unauthenticated.
      expect(service.isLoggedIn, isFalse);
      expect(service.accessToken, isNull);
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(service.statusNotifier.value.state, AuthAccessState.trialActive);
    });

    test('нет сессии: accessToken == null → ensureFreshAccessToken false',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = makeService(client: client);
      await service.init();

      expect(service.accessToken, isNull);
      expect(service.userId, isNull);
      expect(await service.ensureFreshAccessToken(), isFalse);
      expect(await service.ensureFreshAccessToken(force: true), isFalse);
      expect(requests, 0);
    });

    test('параллельные вызовы refresh делают один HTTP-запрос', () async {
      final expires = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expires.toIso8601String()),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return refreshOkResponse(
          accessToken: 'access-par',
          refreshToken: 'refresh-par',
          expiresAt: fixedNow.add(const Duration(hours: 1)),
        );
      });
      final service = makeService(client: client);
      await service.init();

      final results = await Future.wait([
        service.ensureFreshAccessToken(),
        service.ensureFreshAccessToken(),
        service.ensureFreshAccessToken(force: true),
      ]);

      expect(results, [true, true, true]);
      expect(requests, 1);
      expect(service.accessToken, 'access-par');
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'refresh-par');
    });

    test('signOut во время refresh: результат refresh не применяется',
        () async {
      final expires = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expires.toIso8601String()),
      );
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/auth/logout')) {
          return http.Response('', 204);
        }
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return refreshOkResponse(
          accessToken: 'late-token',
          refreshToken: 'late-refresh',
          userId: 'late-user',
          expiresAt: fixedNow.add(const Duration(hours: 1)),
        );
      });
      final service = makeService(client: client);
      await service.init();

      final refreshFuture = service.ensureFreshAccessToken();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await service.signOut();
      final ok = await refreshFuture;

      expect(ok, isFalse);
      expect(service.isLoggedIn, isFalse);
      expect(service.accessToken, isNull);
      expect(service.userId, isNull);
      expect(await storage.read(key: AuthService.kSessionTokenKey), isNull);
      expect(await storage.read(key: AuthService.kRefreshTokenKey), isNull);
      expect(await storage.read(key: AuthService.kUserIdKey), isNull);
      expect(await storage.read(key: AuthService.kTokenExpiresAtKey), isNull);
    });

    test('signOut удаляет новые ключи, но не трогает триал и last_seen',
        () async {
      final expires = fixedNow.add(const Duration(hours: 1));
      FlutterSecureStorage.setMockInitialValues({
        ...storedSession(expiresAt: expires.toIso8601String()),
        AuthService.kLastSeenAtKey: fixedNow.toIso8601String(),
      });
      final client = MockClient((request) async => http.Response('', 204));
      final service = makeService(client: client);
      await service.init();
      expect(service.accessToken, 'old-token');
      expect(service.userId, 'user-1');

      await service.signOut();

      expect(service.isLoggedIn, isFalse);
      expect(service.accessToken, isNull);
      expect(service.userId, isNull);
      for (final key in [
        AuthService.kSessionTokenKey,
        AuthService.kUserEmailKey,
        AuthService.kRefreshTokenKey,
        AuthService.kUserIdKey,
        AuthService.kTokenExpiresAtKey,
      ]) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
      expect(
        await storage.read(key: AuthService.kTrialStartedAtKey),
        fixedNow.toIso8601String(),
      );
      expect(
        await storage.read(key: AuthService.kLastSeenAtKey),
        fixedNow.toIso8601String(),
      );
    });

    test('refresh 400/401 → сессия очищена, статус не authenticated',
        () async {
      for (final status in [400, 401]) {
        final expires = fixedNow.subtract(const Duration(minutes: 1));
        FlutterSecureStorage.setMockInitialValues(
          storedSession(expiresAt: expires.toIso8601String()),
        );
        final client = MockClient((request) async => http.Response(
              jsonEncode({'error': 'invalid_grant'}),
              status,
            ));
        final service = makeService(client: client);
        await service.init();
        var notifications = 0;
        service.statusNotifier.addListener(() => notifications++);

        expect(await service.ensureFreshAccessToken(), isFalse);
        expect(notifications, 1, reason: 'status $status');
        expect(service.isLoggedIn, isFalse);
        expect(service.accessToken, isNull);
        expect(service.userId, isNull);
        expect(service.userEmail, isNull);
        expect(service.statusNotifier.value.state,
            isNot(AuthAccessState.authenticated));
        expect(service.statusNotifier.value.isOffline, isFalse);
        for (final key in [
          AuthService.kSessionTokenKey,
          AuthService.kUserEmailKey,
          AuthService.kRefreshTokenKey,
          AuthService.kUserIdKey,
          AuthService.kTokenExpiresAtKey,
        ]) {
          expect(await storage.read(key: key), isNull, reason: '$status $key');
        }
      }
    });

    test('refresh с невалидным/пустым телом → сессия очищена', () async {
      for (final body in ['not-a-json', '{}']) {
        final expires = fixedNow.subtract(const Duration(minutes: 1));
        FlutterSecureStorage.setMockInitialValues(
          storedSession(expiresAt: expires.toIso8601String()),
        );
        final client = MockClient((request) async => http.Response(body, 200));
        final service = makeService(client: client);
        await service.init();

        expect(await service.ensureFreshAccessToken(), isFalse,
            reason: body);
        expect(service.isLoggedIn, isFalse, reason: body);
        expect(service.accessToken, isNull, reason: body);
        expect(service.userId, isNull, reason: body);
        expect(service.statusNotifier.value.state,
            isNot(AuthAccessState.authenticated), reason: body);
        expect(service.statusNotifier.value.isOffline, isFalse, reason: body);
        expect(await storage.read(key: AuthService.kSessionTokenKey), isNull,
            reason: body);
        expect(await storage.read(key: AuthService.kRefreshTokenKey), isNull,
            reason: body);
      }
    });

    test('refresh 503 и таймаут → offline, сессия сохранена', () async {
      final expires = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues(
        storedSession(expiresAt: expires.toIso8601String()),
      );
      var serverError = true;
      final client = MockClient((request) async {
        if (serverError) {
          return http.Response(jsonEncode({'error': 'unavailable'}), 503);
        }
        throw http.ClientException('Нет сети');
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.ensureFreshAccessToken(), isFalse);
      expect(service.statusNotifier.value.isOffline, isTrue);
      expect(service.isLoggedIn, isTrue);
      expect(service.accessToken, 'old-token');
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'old-token');

      serverError = false;
      expect(await service.ensureFreshAccessToken(force: true), isFalse);
      expect(service.statusNotifier.value.isOffline, isTrue);
      expect(service.isLoggedIn, isTrue);
      expect(await storage.read(key: AuthService.kRefreshTokenKey), 'refresh-old');
    });
  });

  group('Запоминание сессии и restoreSession', () {
    const sessionKeys = [
      AuthService.kSessionTokenKey,
      AuthService.kUserEmailKey,
      AuthService.kRefreshTokenKey,
      AuthService.kUserIdKey,
      AuthService.kTokenExpiresAtKey,
      AuthService.kSubscriptionKey,
    ];

    test('signIn rememberMe: false не пишет сессию и очищает старую',
        () async {
      final oldExpires = fixedNow.add(const Duration(hours: 1));
      FlutterSecureStorage.setMockInitialValues({
        ...storedSession(expiresAt: oldExpires.toIso8601String()),
        AuthService.kDeviceIdKey: 'old-device',
      });
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'access-mem',
            'refresh_token': 'refresh-mem',
            'expires_at':
                fixedNow.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
                    1000,
            'user': {'id': 'user-1', 'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn(
        'chef@example.com',
        'secret1',
        rememberMe: false,
      );

      expect(result.success, isTrue);
      expect(service.accessToken, 'access-mem');
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      for (final key in sessionKeys) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
      // Постоянный ID устройства не зависит от «Запомнить меня».
      expect(
        await storage.read(key: AuthService.kDeviceIdKey),
        'old-device',
      );
    });

    test('signIn rememberMe: true сохраняет сессию (по умолчанию)', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'access-remember',
            'refresh_token': 'refresh-remember',
            'device_id': 'device-42',
            'user': {'id': 'user-1', 'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn('chef@example.com', 'secret1');

      expect(result.success, isTrue);
      expect(
        await storage.read(key: AuthService.kSessionTokenKey),
        'access-remember',
      );
      expect(
        await storage.read(key: AuthService.kDeviceIdKey),
        'device-42',
      );
    });

    test('refresh при rememberMe: false не пишет токен в storage', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final expired = fixedNow.subtract(const Duration(minutes: 1));
      final client = MockClient((request) async {
        if (request.url.path == '/auth/refresh') {
          return refreshOkResponse(
            accessToken: 'access-refreshed',
            refreshToken: 'refresh-refreshed',
            expiresAt: fixedNow.add(const Duration(hours: 1)),
          );
        }
        return http.Response(
          jsonEncode({
            'access_token': 'access-mem',
            'refresh_token': 'refresh-mem',
            'expires_at': expired.millisecondsSinceEpoch ~/ 1000,
            'user': {'id': 'user-1', 'email': 'chef@example.com'},
          }),
          200,
        );
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.signIn(
        'chef@example.com',
        'secret1',
        rememberMe: false,
      );
      expect(result.success, isTrue);
      expect(await service.ensureFreshAccessToken(), isTrue);
      expect(service.accessToken, 'access-refreshed');
      for (final key in sessionKeys) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
      expect(
        await storage.read(key: AuthService.kDeviceIdKey),
        isNotNull,
      );
    });

    test('signOut сохраняет постоянный device_id и удаляет ключи сессии',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        ...storedSession(
          expiresAt: fixedNow.add(const Duration(hours: 1)).toIso8601String(),
        ),
        AuthService.kDeviceIdKey: 'device-1',
      });
      final client = MockClient((request) async => http.Response('', 204));
      final service = makeService(client: client);
      await service.init();

      await service.signOut();

      expect(service.isLoggedIn, isFalse);
      for (final key in sessionKeys) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
      expect(
        await storage.read(key: AuthService.kDeviceIdKey),
        'device-1',
      );
      expect(
        await storage.read(key: AuthService.kTrialStartedAtKey),
        fixedNow.toIso8601String(),
      );
    });

    test('restoreSession: нет сессии → none без сети', () async {
      FlutterSecureStorage.setMockInitialValues({});
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.restoreSession(), StartupSessionResult.none);
      expect(requests, 0);
    });

    test('restoreSession: refresh успешен → online', () async {
      FlutterSecureStorage.setMockInitialValues(
        storedSession(
          expiresAt: fixedNow.add(const Duration(hours: 1)).toIso8601String(),
        ),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return refreshOkResponse(
          accessToken: 'access-online',
          expiresAt: fixedNow.add(const Duration(hours: 2)),
        );
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.restoreSession(), StartupSessionResult.online);
      expect(requests, 1);
      expect(service.accessToken, 'access-online');
      expect(service.statusNotifier.value.isOffline, isFalse);
      expect(
        await storage.read(key: AuthService.kSessionTokenKey),
        'access-online',
      );
    });

    test('restoreSession: 401/403 → expired, сессия очищена', () async {
      for (final status in [401, 403]) {
        FlutterSecureStorage.setMockInitialValues(
          storedSession(
            expiresAt: fixedNow.add(const Duration(hours: 1)).toIso8601String(),
          ),
        );
        final client = MockClient((request) async => http.Response(
              jsonEncode({'error': 'invalid_grant'}),
              status,
            ));
        final service = makeService(client: client);
        await service.init();

        expect(
          await service.restoreSession(),
          StartupSessionResult.expired,
          reason: '$status',
        );
        expect(service.isLoggedIn, isFalse, reason: '$status');
        for (final key in sessionKeys) {
          expect(await storage.read(key: key), isNull, reason: '$status $key');
        }
      }
    });

    test('restoreSession: нет сети + валидный токен → offline', () async {
      FlutterSecureStorage.setMockInitialValues(
        storedSession(
          expiresAt: fixedNow.add(const Duration(hours: 1)).toIso8601String(),
        ),
      );
      final client = MockClient((request) async {
        throw http.ClientException('Нет сети');
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.restoreSession(), StartupSessionResult.offline);
      expect(service.isLoggedIn, isTrue);
      expect(service.accessToken, 'old-token');
      expect(service.statusNotifier.value.isOffline, isTrue);
      expect(
        await storage.read(key: AuthService.kSessionTokenKey),
        'old-token',
      );
    });

    test('restoreSession: нет сети + истёкший токен → offlineExpired, очистка',
        () async {
      FlutterSecureStorage.setMockInitialValues(
        storedSession(
          expiresAt:
              fixedNow.subtract(const Duration(minutes: 1)).toIso8601String(),
        ),
      );
      final client = MockClient((request) async {
        throw http.ClientException('Нет сети');
      });
      final service = makeService(client: client);
      await service.init();

      expect(
        await service.restoreSession(),
        StartupSessionResult.offlineExpired,
      );
      expect(service.isLoggedIn, isFalse);
      for (final key in sessionKeys) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
    });

    test('restoreSession: нет refresh + валидный токен → offline без сети',
        () async {
      FlutterSecureStorage.setMockInitialValues(
        storedSession(
          refreshToken: null,
          expiresAt: fixedNow.add(const Duration(hours: 1)).toIso8601String(),
        ),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.restoreSession(), StartupSessionResult.offline);
      expect(requests, 0);
      expect(service.isLoggedIn, isTrue);
      expect(service.statusNotifier.value.isOffline, isTrue);
    });

    test('restoreSession: нет refresh + истёкший токен → offlineExpired, очистка',
        () async {
      FlutterSecureStorage.setMockInitialValues(
        storedSession(
          refreshToken: null,
          expiresAt:
              fixedNow.subtract(const Duration(minutes: 1)).toIso8601String(),
        ),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response('', 500);
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.restoreSession(), StartupSessionResult.offlineExpired);
      expect(requests, 0);
      expect(service.isLoggedIn, isFalse);
      for (final key in sessionKeys) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
    });

    test('restoreSession: 403 DEVICE_LIMIT_EXCEEDED → deviceLimit, очистка',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        ...storedSession(
          expiresAt: fixedNow.add(const Duration(hours: 1)).toIso8601String(),
        ),
        AuthService.kDeviceIdKey: 'device-1',
      });
      final client = MockClient((request) async => http.Response(
            jsonEncode({'code': 'DEVICE_LIMIT_EXCEEDED'}),
            403,
          ));
      final service = makeService(client: client);
      await service.init();

      expect(await service.restoreSession(), StartupSessionResult.deviceLimit);
      expect(service.isLoggedIn, isFalse);
      for (final key in sessionKeys) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
      expect(
        await storage.read(key: AuthService.kDeviceIdKey),
        'device-1',
      );
    });

    test('restoreSession: нет сети + токен ещё действует 10 с → offline',
        () async {
      FlutterSecureStorage.setMockInitialValues(
        storedSession(
          expiresAt:
              fixedNow.add(const Duration(seconds: 10)).toIso8601String(),
        ),
      );
      final client = MockClient((request) async {
        throw http.ClientException('Нет сети');
      });
      final service = makeService(client: client);
      await service.init();

      expect(await service.restoreSession(), StartupSessionResult.offline);
      expect(service.isLoggedIn, isTrue);
      expect(service.statusNotifier.value.isOffline, isTrue);
    });

    test('restoreSession: подписка восстанавливается из storage', () async {
      final subscription = SubscriptionInfo(
        plan: 'pro',
        status: 'active',
        expiresAt: fixedNow.add(const Duration(days: 10)),
      );
      FlutterSecureStorage.setMockInitialValues({
        ...storedSession(
          expiresAt: fixedNow.add(const Duration(hours: 1)).toIso8601String(),
        ),
        AuthService.kSubscriptionKey: jsonEncode(subscription.toJson()),
      });
      final client = MockClient((request) async {
        throw http.ClientException('Нет сети');
      });
      final service = makeService(client: client);
      await service.init();

      expect(service.subscription?.plan, 'pro');
      expect(service.subscription?.status, 'active');
      expect(service.subscription?.expiresAt, subscription.expiresAt);
    });

    test('refresh без подписки в ответе очищает старую подписку', () async {
      final expires = fixedNow.subtract(const Duration(minutes: 1));
      FlutterSecureStorage.setMockInitialValues({
        ...storedSession(expiresAt: expires.toIso8601String()),
        AuthService.kSubscriptionKey: jsonEncode({
          'plan': 'pro',
          'status': 'active',
        }),
      });
      final client = MockClient((request) async {
        return refreshOkResponse(
          expiresAt: fixedNow.add(const Duration(hours: 1)),
        );
      });
      final service = makeService(client: client);
      await service.init();
      expect(service.subscription?.plan, 'pro');

      expect(await service.ensureFreshAccessToken(), isTrue);
      expect(service.subscription, isNull);
      expect(await storage.read(key: AuthService.kSubscriptionKey), isNull);
    });
  });

  group('Удаление аккаунта', () {
    Map<String, String> fullSession() => {
          AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
          AuthService.kLastSeenAtKey: fixedNow.toIso8601String(),
          AuthService.kDeviceIdKey: 'device-abc',
          AuthService.kSessionTokenKey: 'access-1',
          AuthService.kUserEmailKey: 'chef@example.com',
          AuthService.kRefreshTokenKey: 'refresh-1',
          AuthService.kUserIdKey: 'user-1',
          AuthService.kTokenExpiresAtKey:
              fixedNow.add(const Duration(hours: 1)).toIso8601String(),
          AuthService.kSubscriptionKey: jsonEncode({
            'plan': 'pro',
            'status': 'active',
          }),
        };

    test('успешное удаление: запрос, очистка сессии, сохранение триала',
        () async {
      FlutterSecureStorage.setMockInitialValues(fullSession());
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode({'ok': true}), 200);
      });
      final service = makeService(client: client);
      await service.init();
      expect(service.isLoggedIn, isTrue);
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);

      final result = await service.deleteAccount(password: 'secret');

      expect(result.success, isTrue);
      expect(requests, hasLength(1));
      final request = requests.single;
      expect(request.method, 'POST');
      expect(
        request.url.toString(),
        'https://worker.test/v1/account/delete',
      );
      expect(request.headers['Authorization'], 'Bearer access-1');
      expect(request.headers['Content-Type'], startsWith('application/json'));
      expect(
        jsonDecode(request.body),
        {'confirm': 'DELETE', 'password': 'secret'},
      );

      expect(service.isLoggedIn, isFalse);
      expect(service.accessToken, isNull);
      expect(service.userEmail, isNull);
      expect(service.userId, isNull);
      expect(service.subscription, isNull);
      expect(service.statusNotifier.value.state, AuthAccessState.trialActive);
      expect(service.statusNotifier.value.isOffline, isFalse);
      for (final key in const [
        AuthService.kSessionTokenKey,
        AuthService.kUserEmailKey,
        AuthService.kRefreshTokenKey,
        AuthService.kUserIdKey,
        AuthService.kTokenExpiresAtKey,
        AuthService.kSubscriptionKey,
      ]) {
        expect(await storage.read(key: key), isNull, reason: key);
      }
      expect(await storage.read(key: AuthService.kTrialStartedAtKey),
          fixedNow.toIso8601String());
      expect(await storage.read(key: AuthService.kLastSeenAtKey),
          fixedNow.toIso8601String());
      expect(await storage.read(key: AuthService.kDeviceIdKey), 'device-abc');
    });

    test('истёкший access-токен обновляется перед удалением', () async {
      FlutterSecureStorage.setMockInitialValues({
        ...storedSession(
          expiresAt: fixedNow
              .subtract(const Duration(minutes: 1))
              .toIso8601String(),
        ),
      });
      final paths = <String>[];
      final authHeaders = <String?>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        authHeaders.add(request.headers['Authorization']);
        if (request.url.path == '/auth/refresh') {
          return refreshOkResponse(
            accessToken: 'access-new',
            expiresAt: fixedNow.add(const Duration(hours: 1)),
          );
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.deleteAccount(password: 'secret');

      expect(result.success, isTrue);
      expect(paths, ['/auth/refresh', '/v1/account/delete']);
      expect(authHeaders.last, 'Bearer access-new');
      expect(service.isLoggedIn, isFalse);
    });

    test('неверный пароль (401 INVALID_CREDENTIALS) не очищает сессию',
        () async {
      FlutterSecureStorage.setMockInitialValues(fullSession());
      final client = MockClient((request) async => http.Response(
            jsonEncode({
              'code': 'INVALID_CREDENTIALS',
              'message': 'Invalid credentials',
            }),
            401,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.deleteAccount(password: 'wrong');

      expect(result.success, isFalse);
      expect(result.errorCode, 'INVALID_CREDENTIALS');
      expect(result.errorMessage, contains('Неверный пароль'));
      expect(service.isLoggedIn, isTrue);
      expect(service.statusNotifier.value.state, AuthAccessState.authenticated);
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'access-1');
      expect(await storage.read(key: AuthService.kRefreshTokenKey),
          'refresh-1');
      expect(await storage.read(key: AuthService.kUserEmailKey),
          'chef@example.com');
    });

    test('403 INVALID_CREDENTIALS не очищает сессию', () async {
      FlutterSecureStorage.setMockInitialValues(fullSession());
      final client = MockClient((request) async => http.Response(
            jsonEncode({'error': 'INVALID_CREDENTIALS'}),
            403,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.deleteAccount(password: 'wrong');

      expect(result.success, isFalse);
      expect(result.errorCode, 'INVALID_CREDENTIALS');
      expect(service.isLoggedIn, isTrue);
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'access-1');
    });

    test('401 истёкшей сессии без подтверждения не очищает сессию',
        () async {
      FlutterSecureStorage.setMockInitialValues(fullSession());
      final client = MockClient((request) async => http.Response(
            jsonEncode({'message': 'JWT expired'}),
            401,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.deleteAccount(password: 'secret');

      expect(result.success, isFalse);
      expect(result.errorCode, 'SESSION_EXPIRED');
      expect(result.errorMessage, contains('Сессия истекла'));
      expect(service.isLoggedIn, isTrue);
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'access-1');
    });

    test('401 со структурированным {ok:true} завершает удаление', () async {
      FlutterSecureStorage.setMockInitialValues(fullSession());
      final client = MockClient((request) async => http.Response(
            jsonEncode({'ok': true}),
            401,
          ));
      final service = makeService(client: client);
      await service.init();

      final result = await service.deleteAccount(password: 'secret');

      expect(result.success, isTrue);
      expect(service.isLoggedIn, isFalse);
      expect(await storage.read(key: AuthService.kSessionTokenKey), isNull);
    });

    test('200 без структурированного подтверждения не считается успехом',
        () async {
      FlutterSecureStorage.setMockInitialValues(fullSession());
      final client = MockClient((request) async => http.Response('<html>ok</html>', 200));
      final service = makeService(client: client);
      await service.init();

      final result = await service.deleteAccount(password: 'secret');

      expect(result.success, isFalse);
      expect(result.errorCode, 'UNEXPECTED_RESPONSE');
      expect(service.isLoggedIn, isTrue);
      expect(await storage.read(key: AuthService.kSessionTokenKey), 'access-1');
    });

    test('502/5xx не очищают сессию', () async {
      for (final (status, body, expectedCode) in [
        (502, {'code': 'ACCOUNT_DELETE_FAILED'}, 'ACCOUNT_DELETE_FAILED'),
        (502, {'code': 'WORKER_MISCONFIGURED'}, 'WORKER_MISCONFIGURED'),
        (503, <String, dynamic>{}, 'SERVER_ERROR'),
      ]) {
        FlutterSecureStorage.setMockInitialValues(fullSession());
        final client = MockClient(
          (request) async => http.Response(jsonEncode(body), status),
        );
        final service = makeService(client: client);
        await service.init();

        final result = await service.deleteAccount(password: 'secret');

        expect(result.success, isFalse, reason: '$status $body');
        expect(result.errorCode, expectedCode);
        expect(result.errorMessage, isNotEmpty);
        expect(service.isLoggedIn, isTrue);
        expect(service.statusNotifier.value.state,
            AuthAccessState.authenticated);
        expect(
          await storage.read(key: AuthService.kSessionTokenKey),
          'access-1',
        );
      }
    });

    test('сетевая ошибка и таймаут не очищают сессию', () async {
      for (final error in <Object>[
        http.ClientException('network down'),
        TimeoutException('timeout'),
      ]) {
        FlutterSecureStorage.setMockInitialValues(fullSession());
        final client = MockClient((request) async => throw error);
        final service = makeService(client: client);
        await service.init();

        final result = await service.deleteAccount(password: 'secret');

        expect(result.success, isFalse);
        expect(result.errorCode, 'NETWORK_ERROR');
        expect(result.errorMessage, isNotEmpty);
        expect(service.isLoggedIn, isTrue);
        expect(
          await storage.read(key: AuthService.kSessionTokenKey),
          'access-1',
        );
      }
    });

    test('без сессии запрос не отправляется', () async {
      FlutterSecureStorage.setMockInitialValues({
        AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
      });
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response(jsonEncode({'ok': true}), 200);
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.deleteAccount(password: 'secret');

      expect(result.success, isFalse);
      expect(result.errorCode, 'NO_SESSION');
      expect(requests, 0);
      expect(await storage.read(key: AuthService.kTrialStartedAtKey),
          fixedNow.toIso8601String());
      expect(service.statusNotifier.value.state, AuthAccessState.trialActive);
    });

    test('пустой пароль отклоняется до запроса', () async {
      FlutterSecureStorage.setMockInitialValues(fullSession());
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response(jsonEncode({'ok': true}), 200);
      });
      final service = makeService(client: client);
      await service.init();

      final result = await service.deleteAccount(password: '   ');

      expect(result.success, isFalse);
      expect(result.errorCode, 'PASSWORD_REQUIRED');
      expect(requests, 0);
      expect(service.isLoggedIn, isTrue);
    });

    test('повторные одновременные вызовы делают один HTTP-запрос', () async {
      FlutterSecureStorage.setMockInitialValues(fullSession());
      final completer = Completer<http.Response>();
      var requests = 0;
      final client = MockClient((request) {
        requests++;
        return completer.future;
      });
      final service = makeService(client: client);
      await service.init();

      final first = service.deleteAccount(password: 'secret');
      final second = service.deleteAccount(password: 'secret');
      await Future<void>.delayed(Duration.zero);
      expect(requests, 1);
      completer.complete(http.Response(jsonEncode({'ok': true}), 200));

      final results = await Future.wait([first, second]);
      expect(results.every((r) => r.success), isTrue);
      expect(requests, 1);
    });
  });
}