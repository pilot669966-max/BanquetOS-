import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/services/sync_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storage = FlutterSecureStorage();
  final fixedNow = DateTime.utc(2026, 12, 20, 12);
  const supabaseUrl = 'https://example.supabase.co';
  const supabaseKey = 'anon-key';
  const userId = 'user-123';
  const userEmail = 'chef@example.com';

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_sync_test_db');
    await DatabaseService.instance.init(path: dir.path);
  });

  setUp(() async {
    await DatabaseService.instance.saveSettings(AppSettings());
  });

  AuthService makeAuth(http.Client client) => AuthService(
        storage: storage,
        client: client,
        now: () => fixedNow,
        supabaseUrl: supabaseUrl,
        supabaseKey: supabaseKey,
      );

  SyncService makeSync(http.Client client, AuthService auth) => SyncService(
        client: client,
        auth: auth,
        supabaseUrl: supabaseUrl,
        supabaseKey: supabaseKey,
      );

  Map<String, String> loggedInValues({
    String token = 'access-token',
    String uid = userId,
    String? refreshToken = 'refresh-token',
  }) {
    final values = <String, String>{
      AuthService.kSessionTokenKey: token,
      AuthService.kUserEmailKey: userEmail,
      AuthService.kUserIdKey: uid,
      AuthService.kTokenExpiresAtKey:
          fixedNow.add(const Duration(hours: 1)).toUtc().toIso8601String(),
      AuthService.kTrialStartedAtKey: fixedNow.toIso8601String(),
      AuthService.kLastSeenAtKey: fixedNow.toIso8601String(),
    };
    if (refreshToken != null) {
      values[AuthService.kRefreshTokenKey] = refreshToken;
    }
    return values;
  }

  http.Response tokenResponse({
    String accessToken = 'access-token',
    String refreshToken = 'refresh-token',
    String uid = userId,
    String email = userEmail,
  }) {
    return http.Response(
      jsonEncode({
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_in': 3600,
        'user': {'id': uid, 'email': email},
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  String? header(http.Request request, String name) {
    for (final entry in request.headers.entries) {
      if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
    }
    return null;
  }

  Future<void> waitFor(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final stopwatch = Stopwatch()..start();
    while (!condition()) {
      if (stopwatch.elapsed > timeout) {
        fail('Условие не выполнено за $timeout');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Map<String, dynamic> decodeBody(http.Request request) =>
      jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;

  /// Тесты старого контракта: Worker отвечает SYNC_RPC_MISSING, и SyncService
  /// уходит в fallback на /rest/v1/chef_sync_data. Запрос к Worker не попадает
  /// в список запросов конкретного теста, поэтому ожидания GET/POST сохраняются.
  MockClient legacyMockClient(
    Future<http.Response> Function(http.Request request) handler,
  ) {
    return MockClient((request) async {
      if (request.url.path == '/v1/sync') {
        return http.Response(
          jsonEncode({'code': 'SYNC_RPC_MISSING'}),
          404,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return handler(request);
    });
  }

  group('SyncService — аккаунт и запросы', () {
    test('без входа — ошибка «привязана к аккаунту» без сетевых запросов',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        return http.Response('[]', 200);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      expect(sync.isConfigured, isFalse);
      for (final result in [
        await sync.upload(),
        await sync.download(),
        await sync.syncNow(),
      ]) {
        expect(result.ok, isFalse);
        expect(result.message, contains('привязана к аккаунту'));
      }
      expect(requests, isEmpty);
    });

    test('upload: POST on_conflict=user_id, apikey, Bearer-токен и тело с user_id',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') return http.Response('[]', 200);
        return http.Response('', 201);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));

      final result = await sync.upload();

      expect(result.ok, isTrue);
      expect(result.message, 'Данные загружены в облако');
      expect(sync.lastError, isNull);
      expect(requests.map((r) => r.method).toList(), ['GET', 'POST']);
      final request = requests.last;
      expect(request.method, 'POST');
      expect(request.url.path, '/rest/v1/chef_sync_data');
      expect(request.url.queryParameters['on_conflict'], 'user_id');
      expect(header(request, 'apikey'), supabaseKey);
      expect(header(request, 'Authorization'), 'Bearer access-token');
      expect(header(request, 'Content-Type'), 'application/json');
      expect(
        header(request, 'Prefer'),
        'resolution=merge-duplicates,return=minimal',
      );
      final body = decodeBody(request);
      expect(body['id'], userId);
      expect(body['user_id'], userId);
      expect(body['payload'], isA<Map<String, dynamic>>());
      expect(body['updated_at'], isA<String>());
      expect(DateTime.tryParse(body['updated_at'] as String), isNotNull);
      final payload = body['payload'] as Map<String, dynamic>;
      expect(payload['syncedAt'], isA<String>());
      expect(payload['products'], isA<List<dynamic>>());
    });

    test('download: GET по user_id, слияние payload и счётчик применённых',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final remoteProduct = Product(
        id: 'sync-test-remote-1',
        name: 'Тестовый продукт',
        updatedAt: fixedNow,
      );
      final remotePayload = {
        'products': [remoteProduct.toJson()],
      };
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode([
            {
              'payload': remotePayload,
              'updated_at': fixedNow.toIso8601String(),
            }
          ]),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.download();

      expect(result.ok, isTrue);
      expect(result.message, contains('применено записей: 1'));
      expect(sync.lastError, isNull);
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/rest/v1/chef_sync_data');
      expect(request.url.queryParameters['user_id'], 'eq.$userId');
      expect(request.url.queryParameters['select'], 'payload,updated_at');
      expect(header(request, 'apikey'), supabaseKey);
      expect(header(request, 'Authorization'), 'Bearer access-token');
      final local = DatabaseService.instance.getProduct('sync-test-remote-1');
      expect(local, isNotNull);
      expect(local!.name, 'Тестовый продукт');
    });

    test('syncNow при пустом облаке: download ok, затем POST upload',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') return http.Response('[]', 200);
        if (request.method == 'POST') return http.Response('', 201);
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.syncNow();

      expect(result.ok, isTrue);
      expect(result.message, 'Данные загружены в облако');
      expect(sync.lastError, isNull);
      expect(requests.map((r) => r.method).toList(), ['GET', 'POST']);
      expect(requests[0].url.queryParameters['user_id'], 'eq.$userId');
    });

    test('401 → refresh через grant_type=refresh_token и повтор с новым токеном',
        () async {
      FlutterSecureStorage.setMockInitialValues(
        loggedInValues(token: 'old-token', refreshToken: 'refresh-token'),
      );
      final authRequests = <http.Request>[];
      final restRequests = <http.Request>[];
      final client = legacyMockClient((request) async {
        if (request.url.path == '/auth/v1/token' &&
            request.url.queryParameters['grant_type'] == 'refresh_token') {
          authRequests.add(request);
          return tokenResponse(
            accessToken: 'new-token',
            refreshToken: 'new-refresh',
          );
        }
        if (request.url.path == '/rest/v1/chef_sync_data') {
          restRequests.add(request);
          if (header(request, 'Authorization') == 'Bearer old-token') {
            return http.Response(jsonEncode({'message': 'JWT expired'}), 401);
          }
          if (header(request, 'Authorization') == 'Bearer new-token') {
            if (request.method == 'GET') return http.Response('[]', 200);
            return http.Response('', 201);
          }
          return http.Response(jsonEncode({'message': 'unexpected token'}), 401);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));

      final result = await sync.upload();

      expect(result.ok, isTrue);
      expect(result.message, 'Данные загружены в облако');
      expect(authRequests, hasLength(1));
      expect(decodeBody(authRequests.single)['refresh_token'], 'refresh-token');
      expect(restRequests, hasLength(3));
      expect(header(restRequests[0], 'Authorization'), 'Bearer old-token');
      expect(header(restRequests[1], 'Authorization'), 'Bearer new-token');
      expect(header(restRequests[2], 'Authorization'), 'Bearer new-token');
      expect(header(restRequests[2], 'apikey'), supabaseKey);
      expect(restRequests[2].method, 'POST');
      expect(auth.accessToken, 'new-token');
    });

    test('повторный 401 после refresh → «Сессия истекла — войдите в аккаунт заново.»',
        () async {
      FlutterSecureStorage.setMockInitialValues(
        loggedInValues(token: 'old-token', refreshToken: 'refresh-token'),
      );
      final authRequests = <http.Request>[];
      final restRequests = <http.Request>[];
      final client = legacyMockClient((request) async {
        if (request.url.path == '/auth/v1/token' &&
            request.url.queryParameters['grant_type'] == 'refresh_token') {
          authRequests.add(request);
          return tokenResponse(
            accessToken: 'new-token',
            refreshToken: 'new-refresh',
          );
        }
        if (request.url.path == '/rest/v1/chef_sync_data') {
          restRequests.add(request);
          return http.Response(jsonEncode({'message': 'JWT expired'}), 401);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));

      final result = await sync.upload();

      expect(result.ok, isFalse);
      expect(result.message, 'Сессия истекла — войдите в аккаунт заново.');
      expect(sync.lastError, 'Сессия истекла — войдите в аккаунт заново.');
      expect(authRequests, hasLength(1));
      expect(restRequests, hasLength(2));
      expect(header(restRequests[1], 'Authorization'), 'Bearer new-token');
    });

    test('401 без refresh_token → сессия истекла без повтора и refresh-запроса',
        () async {
      FlutterSecureStorage.setMockInitialValues(
        loggedInValues(refreshToken: null),
      );
      final authRequests = <http.Request>[];
      final restRequests = <http.Request>[];
      final client = legacyMockClient((request) async {
        if (request.url.path == '/auth/v1/token') {
          authRequests.add(request);
          return tokenResponse();
        }
        if (request.url.path == '/rest/v1/chef_sync_data') {
          restRequests.add(request);
          return http.Response(jsonEncode({'message': 'JWT expired'}), 401);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));

      final result = await sync.upload();

      expect(result.ok, isFalse);
      expect(result.message, 'Сессия истекла — войдите в аккаунт заново.');
      expect(restRequests, hasLength(1));
      expect(authRequests, isEmpty);
    });

    test('пустой ответ download — успешный результат с сообщением про аккаунт',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final client = legacyMockClient((request) async => http.Response('[]', 200));
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.download();

      expect(result.ok, isTrue);
      expect(
        result.message,
        'В облаке пока нет данных для аккаунта $userEmail. '
        'Локальные данные загружены в облако.',
      );
      expect(sync.lastError, isNull);
    });

    test('download: повреждённый JSON и неверная структура — ошибка формата, не сеть',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final responses = <String>[
        'not-a-json',
        jsonEncode({'payload': {}}),
        jsonEncode(['not-a-map']),
        jsonEncode([
          {'payload': 'not-a-map'}
        ]),
      ];
      var index = 0;
      final client = legacyMockClient(
        (request) async => http.Response(responses[index++], 200),
      );
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      for (var i = 0; i < responses.length; i++) {
        final result = await sync.download();
        expect(result.ok, isFalse);
        expect(result.message, 'В облаке поврежденный формат данных.');
        expect(result.message, isNot(contains('Нет подключения')));
        expect(sync.lastError, 'В облаке поврежденный формат данных.');
      }
      expect(index, responses.length);
    });

    test('локальное изменение во время синхронизации не теряется и запускает повторную загрузку',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final posts = <http.Request>[];
      final client = legacyMockClient((request) async {
        if (request.url.path == '/rest/v1/chef_sync_data' &&
            request.method == 'GET') {
          return http.Response('[]', 200);
        }
        if (request.url.path == '/rest/v1/chef_sync_data' &&
            request.method == 'POST') {
          posts.add(request);
          if (posts.length == 1) {
            await DatabaseService.instance.saveProduct(
              Product(id: 'pending-upload-product', name: 'Поздний продукт'),
            );
          }
          return http.Response('', 201);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: false));
      sync.start();
      // Включаем синхронизацию после start, чтобы не было стартового syncNow.
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      final first = await sync.upload();
      expect(first.ok, isTrue);
      await waitFor(() => posts.length >= 2 && !sync.busy);
      final secondPayload =
          decodeBody(posts[1])['payload'] as Map<String, dynamic>;
      final ids = (secondPayload['products'] as List)
          .map((e) => (e as Map)['id'])
          .toList();
      expect(ids, contains('pending-upload-product'));
    }, timeout: const Timeout(Duration(seconds: 10)));

    test('download: старые настройки из облака не затирают локальные',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final localTs = DateTime.now().toUtc();
      await DatabaseService.instance.saveSettings(
        AppSettings(baseMarkupPercent: 333, updatedAt: localTs),
        touch: false,
      );
      final older = localTs.subtract(const Duration(hours: 2));
      final client = legacyMockClient((request) async {
        return http.Response(
          jsonEncode([
            {
              'payload': {
                'settings': {
                  'baseMarkupPercent': 111,
                  'updatedAt': older.toIso8601String(),
                },
              },
              'updated_at': fixedNow.toIso8601String(),
            }
          ]),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.download();

      expect(result.ok, isTrue);
      final settings = DatabaseService.instance.getSettings();
      expect(settings.baseMarkupPercent, 333);
      // Служебная отметка синхронизации не меняет пользовательский updatedAt.
      expect(settings.updatedAt, localTs);
    });

    test('createTableSql содержит RLS владельца и удаление старой anon-политики',
        () {
      final sql = SyncService.createTableSql;
      expect(sql, contains('auth.uid() = user_id'));
      expect(sql, contains('drop policy if exists "anon full access"'));
      expect(sql, contains('user_id uuid'));
      expect(sql, contains('owner full access'));
    });
  });

  group('SyncService — вход, выход и слушатели', () {
    test('signIn запускает тихий syncNow даже при syncEnabled == false',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        if (request.url.path == '/auth/v1/token') {
          return tokenResponse(accessToken: 'access-token-1');
        }
        if (request.url.path == '/rest/v1/chef_sync_data' &&
            request.method == 'GET') {
          return http.Response('[]', 200);
        }
        if (request.url.path == '/rest/v1/chef_sync_data' &&
            request.method == 'POST') {
          return http.Response('', 201);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: false));

      sync.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        requests.where((r) => r.url.path == '/rest/v1/chef_sync_data'),
        isEmpty,
      );

      final result = await auth.signIn(userEmail, 'secret1');

      expect(result.success, isTrue);
      await waitFor(() =>
          !sync.busy &&
          requests.any((r) =>
              r.url.path == '/rest/v1/chef_sync_data' && r.method == 'GET') &&
          requests.any((r) =>
              r.url.path == '/rest/v1/chef_sync_data' && r.method == 'POST'));
      final syncRequests = requests
          .where((r) => r.url.path == '/rest/v1/chef_sync_data')
          .toList();
      expect(syncRequests.map((r) => r.method).toList(), ['GET', 'POST']);
      expect(sync.lastError, isNull);
      expect(DatabaseService.instance.getSettings().syncEnabled, isFalse);
    });

    test('эмит статуса без смены userId (refresh сессии) не запускает синк',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final syncRequests = <http.Request>[];
      final restRequests = <http.Request>[];
      final client = legacyMockClient((request) async {
        if (request.url.path.startsWith('/rest/v1/')) {
          restRequests.add(request);
        }
        if (request.url.path == '/auth/v1/token' &&
            request.url.queryParameters['grant_type'] == 'refresh_token') {
          return tokenResponse(
            accessToken: 'new-token',
            refreshToken: 'new-refresh',
          );
        }
        if (request.url.path == '/rest/v1/chef_sync_data') {
          syncRequests.add(request);
          if (request.method == 'GET') return http.Response('[]', 200);
          return http.Response('', 201);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      sync.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(syncRequests, isEmpty);

      final refreshed = await auth.ensureFreshAccessToken(force: true);
      expect(refreshed, isTrue);
      expect(auth.accessToken, 'new-token');
      expect(auth.userId, userId);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(syncRequests, isEmpty);
      expect(restRequests, isEmpty);
      expect(sync.busy, isFalse);
    });

    test('signOut отменяет запланированный таймер и не удаляет локальные данные',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final syncRequests = <http.Request>[];
      final client = legacyMockClient((request) async {
        if (request.url.path == '/auth/v1/logout') {
          return http.Response('', 204);
        }
        if (request.url.path == '/rest/v1/chef_sync_data') {
          syncRequests.add(request);
          if (request.method == 'GET') return http.Response('[]', 200);
          return http.Response('', 201);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      sync.start();
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(syncRequests, isEmpty);

      await auth.signOut();

      expect(auth.isLoggedIn, isFalse);
      expect(auth.userId, isNull);
      expect(DatabaseService.instance.getSettings().syncEnabled, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 8500));
      expect(syncRequests, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('смена аккаунта id1 → id2 запускает синк по новому user_id', () async {
      FlutterSecureStorage.setMockInitialValues(
        loggedInValues(token: 'token-1', uid: 'user-1'),
      );
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        if (request.url.path == '/auth/v1/token') {
          return tokenResponse(
            accessToken: 'token-2',
            refreshToken: 'refresh-2',
            uid: 'user-2',
            email: 'other@example.com',
          );
        }
        if (request.url.path == '/rest/v1/chef_sync_data' &&
            request.method == 'GET') {
          return http.Response('[]', 200);
        }
        if (request.url.path == '/rest/v1/chef_sync_data' &&
            request.method == 'POST') {
          return http.Response('', 201);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      sync.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        requests.where((r) => r.url.path == '/rest/v1/chef_sync_data'),
        isEmpty,
      );

      final result = await auth.signIn('other@example.com', 'secret2');
      expect(result.success, isTrue);
      expect(auth.userId, 'user-2');

      await waitFor(() =>
          !sync.busy &&
          requests.any((r) =>
              r.url.path == '/rest/v1/chef_sync_data' && r.method == 'GET') &&
          requests.any((r) =>
              r.url.path == '/rest/v1/chef_sync_data' && r.method == 'POST'));
      final syncRequests = requests
          .where((r) => r.url.path == '/rest/v1/chef_sync_data')
          .toList();
      final get = syncRequests.firstWhere((r) => r.method == 'GET');
      final post = syncRequests.firstWhere((r) => r.method == 'POST');
      expect(get.url.queryParameters['user_id'], 'eq.user-2');
      expect(decodeBody(post)['user_id'], 'user-2');
      expect(decodeBody(post)['id'], 'user-2');
      expect(header(post, 'Authorization'), 'Bearer token-2');
    });

    test('start запускает синхронизацию при syncEnabled && isConfigured',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') return http.Response('[]', 200);
        if (request.method == 'POST') return http.Response('', 201);
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      sync.start();

      await waitFor(() => !sync.busy && requests.length >= 2);
      expect(requests.map((r) => r.method).toList(), ['GET', 'POST']);
      expect(sync.lastError, isNull);
    });

    test('dispose отменяет таймер и снимает слушатели БД и статуса', () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final syncRequests = <http.Request>[];
      final client = legacyMockClient((request) async {
        if (request.url.path == '/auth/v1/logout') {
          return http.Response('', 204);
        }
        if (request.url.path == '/auth/v1/token') {
          return tokenResponse(accessToken: 'after-dispose');
        }
        if (request.url.path == '/rest/v1/chef_sync_data') {
          syncRequests.add(request);
          if (request.method == 'GET') return http.Response('[]', 200);
          return http.Response('', 201);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);

      sync.start();
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      sync.dispose();

      // Если слушатель БД остался, повторное сохранение настроек запустит таймер.
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      await Future<void>.delayed(const Duration(milliseconds: 8500));
      expect(syncRequests, isEmpty);

      // Если слушатель statusNotifier остался, signIn запустит синхронизацию.
      await auth.signOut();
      await auth.signIn(userEmail, 'secret1');
      expect(auth.isLoggedIn, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(syncRequests, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 22)));

    test('выключение syncEnabled отменяет таймер и блокирует upload',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') return http.Response('[]', 200);
        return http.Response('', 201);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: false));
      sync.start();
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: false));

      final result = await sync.upload();
      expect(result.ok, isFalse);
      expect(result.message, contains('выключена'));
      expect(requests, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 8500));
      expect(requests, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('syncNow во время _busy выполняется после _end', () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final gate = Completer<void>();
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        if (requests.length == 1) await gate.future;
        if (request.method == 'GET') return http.Response('[]', 200);
        return http.Response('', 201);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final first = sync.download();
      await waitFor(() => sync.busy && requests.length == 1);
      final queued = await sync.syncNow();
      expect(queued.ok, isFalse);
      expect(queued.message, contains('уже выполняется'));

      gate.complete();
      final firstResult = await first;
      expect(firstResult.ok, isTrue);
      await waitFor(() =>
          !sync.busy &&
          requests.where((r) => r.method == 'GET').length >= 2 &&
          requests.any((r) => r.method == 'POST'));
      expect(
        requests.map((r) => r.method).toList(),
        ['GET', 'POST', 'GET', 'POST'],
      );
    }, timeout: const Timeout(Duration(seconds: 10)));

    test('dispose во время запроса: _end не бросает и новые вызовы не идут',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      final gate = Completer<void>();
      final requests = <http.Request>[];
      final client = legacyMockClient((request) async {
        requests.add(request);
        await gate.future;
        if (request.method == 'GET') return http.Response('[]', 200);
        return http.Response('', 201);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);

      final inFlight = sync.upload();
      await waitFor(() => sync.busy && requests.length == 1);
      sync.dispose();
      gate.complete();
      final result = await inFlight;
      expect(result.ok, isTrue);

      final afterUpload = await sync.upload();
      expect(afterUpload.ok, isFalse);
      final afterSync = await sync.syncNow();
      expect(afterSync.ok, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(requests.map((r) => r.method).toList(), ['GET', 'POST']);
    }, timeout: const Timeout(Duration(seconds: 10)));
  });
}
