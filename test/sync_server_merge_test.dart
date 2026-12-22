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
  final serverCursor = DateTime.utc(2026, 12, 21, 8, 30);
  const supabaseUrl = 'https://example.supabase.co';
  const supabaseKey = 'anon-key';
  const userId = 'user-123';
  const userEmail = 'chef@example.com';
  const workerSyncPath = '/v1/sync';
  const supabaseSyncPath = '/rest/v1/chef_sync_data';

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_server_merge_db');
    await DatabaseService.instance.init(path: dir.path);
  });

  setUp(() async {
    await DatabaseService.instance.saveSettings(AppSettings());
    await DatabaseService.instance.saveSyncCursor(fixedNow);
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

  http.Response workerSuccessResponse({
    required Map<String, dynamic> payload,
    DateTime? cursor,
    int applied = 1,
  }) {
    return http.Response(
      jsonEncode({
        'payload': payload,
        'cursor': (cursor ?? serverCursor).toIso8601String(),
        'applied': applied,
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

  Map<String, dynamic> decodeBody(http.Request request) =>
      jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;

  List<String> payloadProductIds(Map<String, dynamic> payload) {
    final raw = payload['products'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((entry) => entry['id'])
        .whereType<String>()
        .toList();
  }

  group('SyncService — серверный merge /v1/sync', () {
    test(
        'upload: один POST /v1/sync с Bearer и дельтой, mergeAll и серверный cursor',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      await DatabaseService.instance.saveProduct(
        Product(
          id: 'upload-local-1',
          name: 'Локальный продукт',
          updatedAt: fixedNow,
        ),
      );
      final remoteProduct = Product(
        id: 'upload-remote-1',
        name: 'Серверный продукт',
        updatedAt: fixedNow,
      );
      final workerRequests = <http.Request>[];
      final otherRequests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.url.path == workerSyncPath) {
          workerRequests.add(request);
          return workerSuccessResponse(
            payload: {
              'products': [remoteProduct.toJson()],
            },
          );
        }
        otherRequests.add(request);
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.upload();

      expect(result.ok, isTrue);
      expect(result.message, 'Данные синхронизированы');
      expect(sync.lastError, isNull);
      expect(otherRequests, isEmpty);
      expect(workerRequests, hasLength(1));
      final request = workerRequests.single;
      expect(request.method, 'POST');
      expect(request.url.path, workerSyncPath);
      expect(header(request, 'Authorization'), 'Bearer access-token');
      expect(header(request, 'apikey'), isNull);
      expect(header(request, 'Content-Type'), 'application/json');

      final body = decodeBody(request);
      expect(body['cursor'], fixedNow.toIso8601String());
      final delta = body['delta'] as Map<String, dynamic>;
      expect(payloadProductIds(delta), contains('upload-local-1'));

      final local = DatabaseService.instance.getProduct('upload-remote-1');
      expect(local, isNotNull);
      expect(local!.name, 'Серверный продукт');
      expect(
        DatabaseService.instance.getSyncCursor()?.toUtc(),
        serverCursor,
      );
    });

    test('syncNow: пустая дельта → сервер вернул изменения → они применены',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final futureCursor = DateTime.utc(2100);
      await DatabaseService.instance.saveSyncCursor(futureCursor);
      final remoteProduct = Product(
        id: 'syncnow-remote-1',
        name: 'Продукт из ответа сервера',
        updatedAt: fixedNow,
      );
      final workerRequests = <http.Request>[];
      final otherRequests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.url.path == workerSyncPath) {
          workerRequests.add(request);
          return workerSuccessResponse(
            payload: {
              'products': [remoteProduct.toJson()],
            },
          );
        }
        otherRequests.add(request);
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.syncNow();

      expect(result.ok, isTrue);
      expect(result.message, 'Данные синхронизированы');
      expect(otherRequests, isEmpty);
      expect(workerRequests, hasLength(1));
      final request = workerRequests.single;
      expect(request.method, 'POST');
      expect(request.url.path, workerSyncPath);
      expect(header(request, 'Authorization'), 'Bearer access-token');

      final body = decodeBody(request);
      expect(body['cursor'], futureCursor.toIso8601String());
      final delta = body['delta'] as Map<String, dynamic>;
      for (final key in const [
        'products',
        'recipes',
        'orders',
        'menu_templates',
        'ingredient_aliases',
      ]) {
        expect(delta[key], isEmpty, reason: 'пустая коллекция $key');
      }
      expect(delta.containsKey('settings'), isFalse);

      final local = DatabaseService.instance.getProduct('syncnow-remote-1');
      expect(local, isNotNull);
      expect(local!.name, 'Продукт из ответа сервера');
      expect(
        DatabaseService.instance.getSyncCursor()?.toUtc(),
        serverCursor,
      );
    });

    test('download: GET /v1/sync, применение payload и сохранение cursor',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      final remoteProduct = Product(
        id: 'download-remote-1',
        name: 'Скачанный продукт',
        updatedAt: fixedNow,
      );
      final workerRequests = <http.Request>[];
      final otherRequests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.url.path == workerSyncPath) {
          workerRequests.add(request);
          return workerSuccessResponse(
            payload: {
              'products': [remoteProduct.toJson()],
            },
          );
        }
        otherRequests.add(request);
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.download();

      expect(result.ok, isTrue);
      expect(result.message, 'Скачано из облака, применено записей: 1');
      expect(otherRequests, isEmpty);
      expect(workerRequests, hasLength(1));
      final request = workerRequests.single;
      expect(request.method, 'GET');
      expect(request.url.path, workerSyncPath);
      expect(header(request, 'Authorization'), 'Bearer access-token');
      expect(header(request, 'apikey'), isNull);

      final local = DatabaseService.instance.getProduct('download-remote-1');
      expect(local, isNotNull);
      expect(local!.name, 'Скачанный продукт');
      expect(
        DatabaseService.instance.getSyncCursor()?.toUtc(),
        serverCursor,
      );
    });

    test('502 SYNC_RPC_MISSING → fallback на /rest/v1/chef_sync_data GET→POST',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      await DatabaseService.instance.saveProduct(
        Product(
          id: 'fallback-local-1',
          name: 'Локальный для fallback',
          updatedAt: fixedNow,
        ),
      );
      final remoteProduct = Product(
        id: 'fallback-remote-1',
        name: 'Облачный для fallback',
        updatedAt: fixedNow,
      );
      final workerRequests = <http.Request>[];
      final restRequests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.url.path == workerSyncPath) {
          workerRequests.add(request);
          return http.Response(
            jsonEncode({
              'error': 'sync unavailable',
              'code': 'SYNC_RPC_MISSING',
            }),
            502,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path == supabaseSyncPath) {
          restRequests.add(request);
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode([
                {
                  'payload': {
                    'products': [remoteProduct.toJson()],
                  },
                  'updated_at': fixedNow.toIso8601String(),
                }
              ]),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (request.method == 'POST') {
            return http.Response('', 201);
          }
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.upload();

      expect(result.ok, isTrue);
      expect(result.message, 'Данные загружены в облако');
      expect(sync.lastError, isNull);
      expect(workerRequests, hasLength(1));
      expect(workerRequests.single.method, 'POST');
      expect(workerRequests.single.url.path, workerSyncPath);

      expect(restRequests.map((r) => r.method).toList(), ['GET', 'POST']);
      final get = restRequests[0];
      expect(get.url.path, supabaseSyncPath);
      expect(get.url.queryParameters['user_id'], 'eq.$userId');
      expect(header(get, 'apikey'), supabaseKey);
      expect(header(get, 'Authorization'), 'Bearer access-token');
      final post = restRequests[1];
      expect(post.url.path, supabaseSyncPath);
      expect(post.url.queryParameters['on_conflict'], 'user_id');
      expect(header(post, 'apikey'), supabaseKey);
      expect(header(post, 'Authorization'), 'Bearer access-token');

      final postBody = decodeBody(post);
      expect(postBody['user_id'], userId);
      final mergedPayload = postBody['payload'] as Map<String, dynamic>;
      final ids = payloadProductIds(mergedPayload);
      expect(ids, contains('fallback-local-1'));
      expect(ids, contains('fallback-remote-1'));

      final local = DatabaseService.instance.getProduct('fallback-remote-1');
      expect(local, isNotNull);
      expect(local!.name, 'Облачный для fallback');
    });

    test('сетевая ошибка → ok=false, ошибка сети, без fallback-запроса',
        () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      final workerRequests = <http.Request>[];
      final fallbackRequests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.url.path == workerSyncPath) {
          workerRequests.add(request);
          throw http.ClientException('network down');
        }
        if (request.url.path == supabaseSyncPath) {
          fallbackRequests.add(request);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.upload();

      expect(result.ok, isFalse);
      expect(result.message, contains('Нет подключения к Supabase'));
      expect(sync.lastError, result.message);
      expect(workerRequests, hasLength(1));
      expect(workerRequests.single.url.path, workerSyncPath);
      expect(fallbackRequests, isEmpty);
    });

    test('таймаут → ok=false, ошибка сети, без fallback-запроса', () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      final workerRequests = <http.Request>[];
      final fallbackRequests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.url.path == workerSyncPath) {
          workerRequests.add(request);
          throw TimeoutException('timeout');
        }
        if (request.url.path == supabaseSyncPath) {
          fallbackRequests.add(request);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.upload();

      expect(result.ok, isFalse);
      expect(result.message, contains('таймаут'));
      expect(result.message, isNot(contains('поврежденный формат')));
      expect(sync.lastError, result.message);
      expect(workerRequests, hasLength(1));
      expect(fallbackRequests, isEmpty);
    });

    test('429 → ошибка лимита с Retry-After, без fallback-запроса', () async {
      FlutterSecureStorage.setMockInitialValues(loggedInValues());
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      final workerRequests = <http.Request>[];
      final fallbackRequests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.url.path == workerSyncPath) {
          workerRequests.add(request);
          return http.Response(
            jsonEncode({'error': 'rate limit'}),
            429,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'retry-after': '42',
            },
          );
        }
        if (request.url.path == supabaseSyncPath) {
          fallbackRequests.add(request);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.upload();

      expect(result.ok, isFalse);
      expect(result.message, contains('Слишком много запросов синхронизации'));
      expect(result.message, contains('42'));
      expect(sync.lastError, result.message);
      expect(workerRequests, hasLength(1));
      expect(fallbackRequests, isEmpty);
    });

    test('401 → refresh токена и ровно один повтор POST /v1/sync', () async {
      FlutterSecureStorage.setMockInitialValues(
        loggedInValues(token: 'old-token', refreshToken: 'refresh-token'),
      );
      await DatabaseService.instance
          .saveSettings(AppSettings(syncEnabled: true));
      final remoteProduct = Product(
        id: 'retry-remote-1',
        name: 'Продукт после refresh',
        updatedAt: fixedNow,
      );
      final authRequests = <http.Request>[];
      final workerRequests = <http.Request>[];
      final fallbackRequests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.url.path == '/auth/v1/token' &&
            request.url.queryParameters['grant_type'] == 'refresh_token') {
          authRequests.add(request);
          return tokenResponse(
            accessToken: 'new-token',
            refreshToken: 'new-refresh',
          );
        }
        if (request.url.path == workerSyncPath) {
          workerRequests.add(request);
          final authorization = header(request, 'Authorization');
          if (authorization == 'Bearer old-token') {
            return http.Response(
              jsonEncode({'message': 'JWT expired'}),
              401,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (authorization == 'Bearer new-token') {
            return workerSuccessResponse(
              payload: {
                'products': [remoteProduct.toJson()],
              },
            );
          }
          return http.Response(
            jsonEncode({'message': 'unexpected token'}),
            401,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path == supabaseSyncPath) {
          fallbackRequests.add(request);
        }
        return http.Response('{}', 404);
      });
      final auth = makeAuth(client);
      await auth.init();
      final sync = makeSync(client, auth);
      addTearDown(sync.dispose);

      final result = await sync.upload();

      expect(result.ok, isTrue);
      expect(result.message, 'Данные синхронизированы');
      expect(sync.lastError, isNull);
      expect(fallbackRequests, isEmpty);
      expect(authRequests, hasLength(1));
      expect(
        decodeBody(authRequests.single)['refresh_token'],
        'refresh-token',
      );
      expect(workerRequests, hasLength(2));
      expect(workerRequests[0].method, 'POST');
      expect(header(workerRequests[0], 'Authorization'), 'Bearer old-token');
      expect(header(workerRequests[1], 'Authorization'), 'Bearer new-token');
      expect(header(workerRequests[0], 'apikey'), isNull);
      expect(header(workerRequests[1], 'apikey'), isNull);
      expect(auth.accessToken, 'new-token');

      final local = DatabaseService.instance.getProduct('retry-remote-1');
      expect(local, isNotNull);
      expect(local!.name, 'Продукт после refresh');
      expect(
        DatabaseService.instance.getSyncCursor()?.toUtc(),
        serverCursor,
      );
    });
  });
}
