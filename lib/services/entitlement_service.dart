import 'dart:async';
import 'dart:convert';
import 'dart:math';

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

  /// Ключ локального секрета для MAC офлайн-кеша.
  static const _kCacheMacKey = 'entitlement_cache_mac_key_v1';
  static const _kCacheMacVersion = 1;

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
  Future<void> _resetChain = Future<void>.value();

  /// Эпоха сессии: увеличивается при сбросе/смене пользователя,
  /// чтобы отбрасывать устаревшие ответы сети и кеша.
  int _epoch = 0;
  Future<EntitlementResult>? _refreshInFlight;
  Future<EntitlementResult>? _activateInFlight;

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
    final epoch = _epoch;
    await _loadCache();
    if (epoch != _epoch) return;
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
  Future<EntitlementResult> refresh() {
    final existing = _refreshInFlight;
    if (existing != null) return existing;
    late final Future<EntitlementResult> future;
    future = _doRefresh().whenComplete(() {
      if (identical(_refreshInFlight, future)) _refreshInFlight = null;
    });
    _refreshInFlight = future;
    return future;
  }

  Future<EntitlementResult> _doRefresh() async {
    _initialized = true;
    if (!_auth.isLoggedIn) {
      await reset();
      return const EntitlementResult.fail(
        'Требуется вход в аккаунт',
        errorCode: 'UNAUTHORIZED',
      );
    }
    final epoch = _epoch;

    final response = await _authorizedSend(
      label: 'entitlement',
      send: (headers) => _get(Uri.parse('$_workerBase/v1/entitlement'), headers),
    );
    if (epoch != _epoch) return _staleResult();

    if (response.network) {
      return _offlineFallback(
        message: 'Нет подключения к серверу',
        errorCode: 'NETWORK_ERROR',
        epoch: epoch,
      );
    }
    if (response.unauthorized) {
      // 401 означает отзыв/истечение сессии: кеш нельзя использовать как офлайн-active.
      await reset();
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
          epoch: epoch,
        );
      }
      final now = _now().toUtc();
      final verified = ent.copyWith(verifiedAt: now);
      await _saveCache(verified);
      if (epoch != _epoch) return _staleResult();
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
        epoch: epoch,
      );
    }
    if (res.statusCode >= 500) {
      return _offlineFallback(
        message: parsed.message ?? 'Сервер временно недоступен',
        errorCode: parsed.code ?? 'SERVER_ERROR',
        epoch: epoch,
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
  Future<EntitlementResult> activate(String licenseKey) {
    final existing = _activateInFlight;
    if (existing != null) return existing;
    late final Future<EntitlementResult> future;
    future = _doActivate(licenseKey).whenComplete(() {
      if (identical(_activateInFlight, future)) _activateInFlight = null;
    });
    _activateInFlight = future;
    return future;
  }

  Future<EntitlementResult> _doActivate(String licenseKey) async {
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
    final epoch = _epoch;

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
    if (epoch != _epoch) return _staleResult();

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
      if (epoch != _epoch) return _staleResult();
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
  /// Вызовы сериализуются, чтобы параллельные delete не перемешивались.
  Future<void> reset() {
    _epoch++;
    _refreshInFlight = null;
    _activateInFlight = null;
    _cached = null;
    _emit(const EntitlementSnapshot.none());
    final next = _resetChain.then((_) async {
      try {
        await _storage.delete(key: kCacheKey).timeout(_storageTimeout);
      } catch (_) {}
    });
    _resetChain = next;
    return next;
  }

  void dispose() {
    _auth.statusNotifier.removeListener(_handleAuthStatus);
  }

  EntitlementResult _staleResult() {
    return const EntitlementResult.fail(
      'Запрос устарел',
      errorCode: 'STALE',
    );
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
      unawaited(reset());
      return;
    }
    if (loggedIn && userChanged) {
      _lastAuthUserId = userId;
      _wasLoggedIn = true;
      unawaited(reset());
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
    required int epoch,
  }) async {
    if (epoch != _epoch) return _staleResult();
    if (_cached == null) await _loadCache();
    if (epoch != _epoch) return _staleResult();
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
      // 401 уже получен от сервера: даже сетевой сбой refresh токена
      // требует повторного входа, а не офлайн-фолбэка как active.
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
    final userId = _auth.userId;
    if (userId == null || userId.isEmpty) {
      _cached = null;
      return;
    }
    _cached = ent;
    try {
      final entJson = ent.toJson();
      final key = await _cacheMacKey(create: true);
      if (key == null) return;
      final payload = _cacheMacPayload(userId, entJson);
      final mac = base64Encode(_hmacSha256(key, utf8.encode(payload)));
      final stored = jsonEncode({
        'v': _kCacheMacVersion,
        'user_id': userId,
        'entitlement': entJson,
        'mac': mac,
      });
      await _storage.write(key: kCacheKey, value: stored).timeout(_storageTimeout);
    } catch (_) {}
  }

  Future<void> _loadCache() async {
    try {
      final currentUserId = _auth.userId;
      if (currentUserId == null || currentUserId.isEmpty) {
        _cached = null;
        return;
      }
      final raw = await _storage.read(key: kCacheKey).timeout(_storageTimeout);
      // Пользователь мог смениться, пока читали хранилище.
      if (_auth.userId != currentUserId) {
        _cached = null;
        return;
      }
      if (raw == null || raw.trim().isEmpty) {
        _cached = null;
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        _cached = null;
        return;
      }
      if (decoded['v'] != _kCacheMacVersion) {
        _cached = null;
        return;
      }
      final cachedUserId = decoded['user_id'];
      if (cachedUserId is! String ||
          cachedUserId.isEmpty ||
          cachedUserId != currentUserId) {
        _cached = null;
        return;
      }
      final mac = decoded['mac'];
      final entRaw = decoded['entitlement'];
      if (mac is! String || mac.isEmpty || entRaw is! Map) {
        _cached = null;
        return;
      }
      final key = await _cacheMacKey(create: false);
      if (key == null) {
        _cached = null;
        return;
      }
      final entJson = Map<String, dynamic>.from(entRaw);
      final payload = _cacheMacPayload(cachedUserId, entJson);
      final expected = _hmacSha256(key, utf8.encode(payload));
      final provided = base64Decode(mac);
      if (!_constantTimeEquals(expected, provided)) {
        _cached = null;
        return;
      }
      _cached = Entitlement.fromJson(entJson);
    } catch (_) {
      _cached = null;
    }
  }

  /// Каноническое тело для MAC: версия, пользователь и право.
  String _cacheMacPayload(String userId, Map<String, dynamic> entJson) {
    return jsonEncode({
      'v': _kCacheMacVersion,
      'user_id': userId,
      'entitlement': entJson,
    });
  }

  /// Локальный секрет MAC в secure storage (создаётся при первой записи).
  Future<List<int>?> _cacheMacKey({required bool create}) async {
    try {
      String? raw;
      try {
        raw = await _storage.read(key: _kCacheMacKey).timeout(_storageTimeout);
      } catch (_) {
        raw = null;
      }
      if (raw != null && raw.isNotEmpty) {
        try {
          final decoded = base64Decode(raw);
          if (decoded.length >= 32) return decoded;
        } catch (_) {}
      }
      if (!create) return null;
      final rng = Random.secure();
      final key = Uint8List(32);
      for (var i = 0; i < key.length; i++) {
        key[i] = rng.nextInt(256);
      }
      await _storage
          .write(key: _kCacheMacKey, value: base64Encode(key))
          .timeout(_storageTimeout);
      return key;
    } catch (_) {
      return null;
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

// ---------- HMAC-SHA256 (без внешних зависимостей) ----------

const List<int> _kSha256 = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xffffffff;

Uint8List _sha256(List<int> data) {
  final bitLen = data.length * 8;
  final paddedLen = ((data.length + 9 + 63) ~/ 64) * 64;
  final msg = Uint8List(paddedLen);
  msg.setRange(0, data.length, data);
  msg[data.length] = 0x80;
  final lenHi = (bitLen ~/ 0x100000000) & 0xffffffff;
  final lenLo = bitLen & 0xffffffff;
  for (var i = 0; i < 4; i++) {
    msg[paddedLen - 8 + i] = (lenHi >>> (24 - i * 8)) & 0xff;
    msg[paddedLen - 4 + i] = (lenLo >>> (24 - i * 8)) & 0xff;
  }

  var h0 = 0x6a09e667;
  var h1 = 0xbb67ae85;
  var h2 = 0x3c6ef372;
  var h3 = 0xa54ff53a;
  var h4 = 0x510e527f;
  var h5 = 0x9b05688c;
  var h6 = 0x1f83d9ab;
  var h7 = 0x5be0cd19;
  final w = List<int>.filled(64, 0);

  for (var offset = 0; offset < paddedLen; offset += 64) {
    for (var i = 0; i < 16; i++) {
      final j = offset + i * 4;
      w[i] = (msg[j] << 24) |
          (msg[j + 1] << 16) |
          (msg[j + 2] << 8) |
          msg[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }

    var a = h0;
    var b = h1;
    var c = h2;
    var d = h3;
    var e = h4;
    var f = h5;
    var g = h6;
    var h = h7;

    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (h + s1 + ch + _kSha256[i] + w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }

    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
    h5 = (h5 + f) & 0xffffffff;
    h6 = (h6 + g) & 0xffffffff;
    h7 = (h7 + h) & 0xffffffff;
  }

  final out = Uint8List(32);
  final hs = [h0, h1, h2, h3, h4, h5, h6, h7];
  for (var i = 0; i < 8; i++) {
    final v = hs[i];
    out[i * 4] = (v >>> 24) & 0xff;
    out[i * 4 + 1] = (v >>> 16) & 0xff;
    out[i * 4 + 2] = (v >>> 8) & 0xff;
    out[i * 4 + 3] = v & 0xff;
  }
  return out;
}

Uint8List _hmacSha256(List<int> key, List<int> message) {
  const blockSize = 64;
  final normKey = key.length > blockSize ? _sha256(key) : key;
  final ipad = Uint8List(blockSize);
  final opad = Uint8List(blockSize);
  for (var i = 0; i < blockSize; i++) {
    final b = i < normKey.length ? normKey[i] : 0;
    ipad[i] = b ^ 0x36;
    opad[i] = b ^ 0x5c;
  }
  final innerInput = Uint8List(blockSize + message.length);
  innerInput.setRange(0, blockSize, ipad);
  innerInput.setRange(blockSize, innerInput.length, message);
  final inner = _sha256(innerInput);
  final outerInput = Uint8List(blockSize + inner.length);
  outerInput.setRange(0, blockSize, opad);
  outerInput.setRange(blockSize, outerInput.length, inner);
  return _sha256(outerInput);
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
