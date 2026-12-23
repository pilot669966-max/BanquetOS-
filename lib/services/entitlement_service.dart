import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../models/entitlement.dart';
import 'auth_service.dart';
import 'http_retry.dart';
import 'keys_service.dart';

/// Клиентский сервис права доступа (M2).
///
/// Онлайн-статус всегда подтверждается сервером (`GET /v1/entitlement`).
/// Кеш на устройстве — только подсказка для офлайна: действует не более
/// 7 дней с последней успешной проверки и не дольше срока тарифа.
/// Выход из аккаунта сбрасывает кеш.
class EntitlementService {
  EntitlementService({
    AuthService? auth,
    http.Client? client,
    FlutterSecureStorage? storage,
    DateTime Function()? now,
    String? workerBaseUrl,
  })  : _auth = auth ?? AuthService.instance,
        // Приватный named-параметр нельзя передать из тестов (другая library),
        // поэтому поле приватное, а параметр открытый.
        // ignore: prefer_initializing_formals
        _client = client,
        _storage = storage ?? const FlutterSecureStorage(aOptions: AndroidOptions()),
        _now = now ?? DateTime.now,
        // ignore: prefer_initializing_formals
        _workerBaseUrl = workerBaseUrl {
    _wasLoggedIn = _auth.isLoggedIn;
    _lastAuthUserId = _auth.userId;
    _auth.statusNotifier.addListener(_handleAuthStatus);
  }

  static final EntitlementService instance = EntitlementService();

  /// Ключ офлайн-кеша в secure storage.
  static const kCacheKey = 'entitlement_cache_json';

  /// Максимальный срок доверия офлайн-кешу (правило M0).
  static const Duration offlineAllowance = Duration(days: 7);

  static const Duration networkTimeout = Duration(seconds: 6);
  static const Duration _storageTimeout = Duration(seconds: 2);

  final AuthService _auth;
  final http.Client? _client;
  final FlutterSecureStorage _storage;
  final DateTime Function() _now;
  final String? _workerBaseUrl;

  /// Реактивное состояние права доступа — слушают AuthGate/Paywall.
  final ValueNotifier<EntitlementSnapshot> stateNotifier =
      ValueNotifier<EntitlementSnapshot>(const EntitlementSnapshot.none());

  Entitlement? _cached;
  bool _initialized = false;
  bool _wasLoggedIn = false;
  String? _lastAuthUserId;

  EntitlementSnapshot get snapshot => stateNotifier.value;

  /// Есть ли доступ сейчас (с учётом срока и офлайн-окна).
  bool get hasAccess => snapshot.status == EntitlementStatus.active;

  String get _workerBase {
    final raw = _workerBaseUrl ?? KeysService.instance.workerBaseUrl;
    return raw.replaceAll(RegExp(r'/+$'), '');
  }

  /// Загружает офлайн-кеш (идемпотентно). Онлайн-статус подтверждает [refresh].
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    if (!_auth.isLoggedIn) return;
    await _loadCache();
    final ent = _cached;
    if (ent == null) return;
    final now = _now().toUtc();
    if (ent.isUsableAt(now, maxAge: offlineAllowance)) {
      _emit(
        EntitlementSnapshot(
          status: EntitlementStatus.active,
          entitlement: ent,
          fromCache: true,
        ),
      );
    } else if (ent.statusAt(now) == EntitlementStatus.expired) {
      _emit(
        EntitlementSnapshot(
          status: EntitlementStatus.expired,
          entitlement: ent,
          fromCache: true,
        ),
      );
    } else {
      _emit(const EntitlementSnapshot.none());
    }
  }

  /// Подтверждает статус на сервере. При сетевом сбое/5xx/429 отдаёт
  /// валидный офлайн-кеш (не более 7 дней), иначе закрывает доступ.
  Future<EntitlementResult> refresh() async {
    _initialized = true;
    if (!_auth.isLoggedIn) {
      await reset();
      return const EntitlementResult.fail(
        'Требуется вход в аккаунт',
        errorCode: 'UNAUTHORIZED',
      );
    }

    final response = await _authorizedSend(
      label: 'entitlement',
      send: (headers) => _get(Uri.parse('$_workerBase/v1/entitlement'), headers),
    );

    if (response.network) {
      return _offlineFallback(
        message: 'Нет подключения к серверу',
        errorCode: 'NETWORK_ERROR',
      );
    }
    if (response.unauthorized) {
      _emit(const EntitlementSnapshot.none(
        errorCode: 'UNAUTHORIZED',
        errorMessage: 'Сессия истекла',
      ));
      return const EntitlementResult.fail(
        'Сессия истекла. Войдите снова.',
        errorCode: 'UNAUTHORIZED',
      );
    }

    final res = response.response!;
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final ent = _parseEntitlementBody(res.body);
      if (ent == null) {
        return _offlineFallback(
          message: 'Некорректный ответ сервера',
          errorCode: 'SERVER_ERROR',
        );
      }
      final now = _now().toUtc();
      final verified = ent.copyWith(verifiedAt: now);
      await _saveCache(verified);
      final status = verified.statusAt(now);
      final snap = EntitlementSnapshot(
        status: status,
        entitlement: verified,
        fromCache: false,
      );
      _emit(snap);
      if (status == EntitlementStatus.active) {
        _auth.reportOnline();
        return EntitlementResult.ok(snap);
      }
      return EntitlementResult.fail(
        status == EntitlementStatus.expired
            ? 'Срок действия доступа истёк'
            : 'Активного права доступа нет',
        errorCode: status == EntitlementStatus.expired
            ? 'ENTITLEMENT_EXPIRED'
            : 'ENTITLEMENT_INACTIVE',
        snapshot: snap,
      );
    }

    final parsed = _parseError(res.body, res.statusCode);
    if (res.statusCode == 429) {
      return _offlineFallback(
        message: parsed.message ?? 'Слишком много запросов, попробуйте позже',
        errorCode: parsed.code ?? 'RATE_LIMITED',
      );
    }
    if (res.statusCode >= 500) {
      return _offlineFallback(
        message: parsed.message ?? 'Сервер временно недоступен',
        errorCode: parsed.code ?? 'SERVER_ERROR',
      );
    }
    if (res.statusCode == 403) {
      final snap = const EntitlementSnapshot.none(
        errorCode: 'FORBIDDEN',
        errorMessage: 'Доступ запрещён',
      );
      _emit(snap);
      return EntitlementResult.fail(
        parsed.message ?? 'Доступ запрещён',
        errorCode: parsed.code ?? 'FORBIDDEN',
        snapshot: snap,
      );
    }
    final message = parsed.message ?? 'Не удалось проверить статус доступа';
    return EntitlementResult.fail(
      message,
      errorCode: parsed.code,
      snapshot: snapshot,
    );
  }

  /// Активирует лицензионный ключ через `POST /v1/entitlement/activate`.
  Future<EntitlementResult> activate(String licenseKey) async {
    final key = licenseKey.trim();
    if (key.isEmpty) {
      return const EntitlementResult.fail(
        'Введите ключ активации',
        errorCode: 'INVALID_REQUEST',
      );
    }
    if (!_auth.isLoggedIn) {
      return const EntitlementResult.fail(
        'Требуется вход в аккаунт',
        errorCode: 'UNAUTHORIZED',
      );
    }

    final body = jsonEncode({
      'license_key': key,
      'device_id': _auth.deviceId,
    });
    final response = await _authorizedSend(
      label: 'entitlement-activate',
      send: (headers) => _post(
        Uri.parse('$_workerBase/v1/entitlement/activate'),
        headers,
        body,
      ),
    );

    if (response.network) {
      return const EntitlementResult.fail(
        'Нет подключения к серверу. Проверьте интернет и повторите.',
        errorCode: 'NETWORK_ERROR',
      );
    }
    if (response.unauthorized) {
      return const EntitlementResult.fail(
        'Сессия истекла. Войдите снова.',
        errorCode: 'UNAUTHORIZED',
      );
    }

    final res = response.response!;
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final ent = _parseEntitlementBody(res.body);
      if (ent == null) {
        return const EntitlementResult.fail(
          'Некорректный ответ сервера',
          errorCode: 'SERVER_ERROR',
        );
      }
      final now = _now().toUtc();
      final verified = ent.copyWith(verifiedAt: now);
      await _saveCache(verified);
      final status = verified.statusAt(now);
      final snap = EntitlementSnapshot(
        status: status,
        entitlement: verified,
        fromCache: false,
      );
      _emit(snap);
      if (status == EntitlementStatus.active) {
        _auth.reportOnline();
        return EntitlementResult.ok(snap);
      }
      return EntitlementResult.fail(
        'Ключ не даёт активного доступа',
        errorCode: 'ENTITLEMENT_INACTIVE',
        snapshot: snap,
      );
    }

    final parsed = _parseError(res.body, res.statusCode);
    // Известные коды показываем понятным пользователю текстом, а не сырым
    // сообщением сервера; неизвестные — серверным сообщением или дефолтом.
    final mapped = _messageForCode(parsed.code);
    final message = mapped ??
        parsed.message ??
        'Не удалось активировать ключ';
    return EntitlementResult.fail(message, errorCode: parsed.code);
  }

  /// Сбрасывает память и кеш на устройстве (выход из аккаунта).
  Future<void> reset() async {
    _cached = null;
    try {
      await _storage.delete(key: kCacheKey).timeout(_storageTimeout);
    } catch (_) {}
    _emit(const EntitlementSnapshot.none());
  }

  void dispose() {
    _auth.statusNotifier.removeListener(_handleAuthStatus);
  }

  // ---------- Внутреннее ----------

  void _handleAuthStatus() {
    final loggedIn = _auth.isLoggedIn;
    final userId = _auth.userId;
    final userChanged = _lastAuthUserId != null &&
        userId != null &&
        _lastAuthUserId != userId;
    if (_wasLoggedIn && !loggedIn) {
      _wasLoggedIn = false;
      _lastAuthUserId = null;
      // Выход/инвалидация сессии (в т.ч. лимит устройств) — кеш сбрасывается.
      reset();
      return;
    }
    if (loggedIn && userChanged) {
      _lastAuthUserId = userId;
      _wasLoggedIn = true;
      reset();
      return;
    }
    _wasLoggedIn = loggedIn;
    if (userId != null) _lastAuthUserId = userId;
  }

  void _emit(EntitlementSnapshot snap) {
    stateNotifier.value = snap;
  }

  Future<EntitlementResult> _offlineFallback({
    required String message,
    String? errorCode,
  }) async {
    if (_cached == null) await _loadCache();
    final ent = _cached;
    final now = _now().toUtc();
    if (ent != null && ent.isUsableAt(now, maxAge: offlineAllowance)) {
      final snap = EntitlementSnapshot(
        status: EntitlementStatus.active,
        entitlement: ent,
        fromCache: true,
      );
      _emit(snap);
      return EntitlementResult.fail(
        message,
        errorCode: errorCode,
        snapshot: snap,
        offlineFallback: true,
      );
    }
    final status = ent != null &&
            ent.active &&
            ent.statusAt(now) == EntitlementStatus.expired
        ? EntitlementStatus.expired
        : EntitlementStatus.none;
    final snap = EntitlementSnapshot(
      status: status,
      entitlement: ent,
      fromCache: ent != null,
      errorCode: errorCode,
      errorMessage: message,
    );
    _emit(snap);
    return EntitlementResult.fail(
      message,
      errorCode: errorCode,
      snapshot: snap,
      offlineFallback: true,
    );
  }

  Future<_AuthSendResult> _authorizedSend({
    required String label,
    required Future<http.Response> Function(Map<String, String> headers) send,
  }) async {
    Future<http.Response> run(String token) {
      final headers = {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };
      return HttpRetry.send(
        () => send(headers).timeout(networkTimeout),
        label: label,
        retryable: false,
      );
    }

    final first = await _auth.ensureTokenStatus();
    if (first == TokenRefreshStatus.networkError) {
      return const _AuthSendResult.network();
    }
    if (first != TokenRefreshStatus.fresh) {
      return const _AuthSendResult.unauthorized();
    }
    var token = _auth.accessToken;
    if (token == null || token.isEmpty) {
      return const _AuthSendResult.unauthorized();
    }
    http.Response res;
    try {
      res = await run(token);
    } catch (_) {
      return const _AuthSendResult.network();
    }
    if (res.statusCode == 401) {
      final refreshed = await _auth.ensureTokenStatus(force: true);
      if (refreshed == TokenRefreshStatus.networkError) {
        return const _AuthSendResult.network();
      }
      if (refreshed != TokenRefreshStatus.fresh) {
        return const _AuthSendResult.unauthorized();
      }
      token = _auth.accessToken;
      if (token == null || token.isEmpty) {
        return const _AuthSendResult.unauthorized();
      }
      try {
        res = await run(token);
      } catch (_) {
        return const _AuthSendResult.network();
      }
      if (res.statusCode == 401) {
        return const _AuthSendResult.unauthorized();
      }
    }
    return _AuthSendResult.response(res);
  }

  Entitlement? _parseEntitlementBody(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final raw = decoded['entitlement'];
      if (raw is! Map) return null;
      return Entitlement.fromJson(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  ({String? code, String? message}) _parseError(String body, int status) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final code = decoded['code'] ?? decoded['error'];
        final message = decoded['message'];
        return (
          code: code is String && code.trim().isNotEmpty ? code.trim() : null,
          message: message is String && message.trim().isNotEmpty
              ? message.trim()
              : null,
        );
      }
    } catch (_) {}
    return (code: null, message: null);
  }

  String? _messageForCode(String? code) {
    switch (code) {
      case 'INVALID_REQUEST':
        return 'Некорректный ключ активации';
      case 'LICENSE_NOT_FOUND':
        return 'Ключ активации не найден. Проверьте ввод.';
      case 'LICENSE_ALREADY_BOUND':
        return 'Ключ уже привязан к другому аккаунту или устройству';
      case 'LICENSE_REVOKED':
        return 'Ключ активации отозван';
      case 'LICENSE_EXPIRED':
        return 'Срок действия ключа истёк';
      case 'DEVICE_LIMIT_EXCEEDED':
        return 'Превышен лимит устройств для этого тарифа';
      case 'RATE_LIMITED':
        return 'Слишком много попыток. Повторите позже.';
      case 'TRIAL_ALREADY_USED':
        return 'Пробный период уже использован на этом устройстве';
      default:
        return null;
    }
  }

  Future<void> _saveCache(Entitlement ent) async {
    _cached = ent;
    try {
      final payload = jsonEncode({
        'user_id': _auth.userId,
        'entitlement': ent.toJson(),
      });
      await _storage
          .write(key: kCacheKey, value: payload)
          .timeout(_storageTimeout);
    } catch (_) {}
  }

  Future<void> _loadCache() async {
    try {
      final raw = await _storage.read(key: kCacheKey).timeout(_storageTimeout);
      if (raw == null || raw.trim().isEmpty) {
        _cached = null;
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        _cached = null;
        return;
      }
      final cachedUserId = decoded['user_id'];
      final currentUserId = _auth.userId;
      if (currentUserId != null &&
          cachedUserId is String &&
          cachedUserId.isNotEmpty &&
          cachedUserId != currentUserId) {
        _cached = null;
        return;
      }
      final entRaw = decoded['entitlement'];
      if (entRaw is! Map) {
        _cached = null;
        return;
      }
      _cached = Entitlement.fromJson(Map<String, dynamic>.from(entRaw));
    } catch (_) {
      _cached = null;
    }
  }

  Future<http.Response> _get(Uri uri, Map<String, String> headers) {
    final client = _client;
    if (client != null) return client.get(uri, headers: headers);
    return http.get(uri, headers: headers);
  }

  Future<http.Response> _post(
    Uri uri,
    Map<String, String> headers,
    String body,
  ) {
    final client = _client;
    if (client != null) {
      return client.post(uri, headers: headers, body: body);
    }
    return http.post(uri, headers: headers, body: body);
  }
}

class _AuthSendResult {
  const _AuthSendResult.response(this.response)
      : network = false,
        unauthorized = false;

  const _AuthSendResult.network()
      : response = null,
        network = true,
        unauthorized = false;

  const _AuthSendResult.unauthorized()
      : response = null,
        network = false,
        unauthorized = true;

  final http.Response? response;
  final bool network;
  final bool unauthorized;
}
