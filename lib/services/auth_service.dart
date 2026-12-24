import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, Platform, SocketException;
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../data/database_service.dart';
import '../models/auth_models.dart';
import 'entitlement_service.dart';
import 'http_retry.dart';
import 'keys_service.dart';

/// Авторизация (Supabase Auth REST), сохранённая сессия и 14-дневный триал.
///
/// Реактивное состояние: [statusNotifier] — [ValueNotifier<AuthStatus>].
/// Сессия и дата старта триала хранятся в [FlutterSecureStorage]
/// (не в Hive), чтобы пользователь не мог обнулить триал очисткой кэша.
///
/// Для тестов конструктор принимает мок хранилища ([FlutterSecureStorage]
/// через `setMockInitialValues` или подмену платформы) и HTTP-клиент.
/// Итог продления access-токена: позволяет отличить временный сетевой сбой
/// от подтверждённого 401/400 (недействительный refresh-токен).
enum TokenRefreshStatus { fresh, networkError, expired }

/// Итог тихой проверки сохранённой сессии при запуске приложения.
enum StartupSessionResult {
  /// Сохранённой сессии нет.
  none,

  /// Сессия подтверждена/обновлена онлайн.
  online,

  /// Нет сети, но локальный токен ещё не истёк — вход в офлайн-режиме.
  offline,

  /// Сервер отклонил сессию (401/403/истёк refresh) — сессия очищена.
  expired,

  /// Нет сети, а локальный токен уже истёк — сессия очищена.
  offlineExpired,

  /// Рабочих мест больше нет: сервер отклонил вход с кодом
  /// DEVICE_LIMIT_EXCEEDED — сессия очищена, нужно заменить устройство.
  deviceLimit,
}

/// Итог удаления аккаунта на сервере для UI.
class DeleteAccountResult {
  const DeleteAccountResult({
    required this.success,
    this.errorMessage,
    this.errorCode,
  });

  const DeleteAccountResult.ok()
      : success = true,
        errorMessage = null,
        errorCode = null;

  const DeleteAccountResult.fail(this.errorMessage, {this.errorCode})
      : success = false;

  final bool success;
  final String? errorMessage;
  final String? errorCode;
}

class AuthService {
  AuthService({
    FlutterSecureStorage? storage,
    http.Client? client,
    DateTime Function()? now,
    String? supabaseUrl,
    String? supabaseKey,
    String? workerBaseUrl,
    bool enablePeriodicStatusCheck = false,
    this.trialDays = defaultTrialDays,
  })  : _storage = storage ?? const FlutterSecureStorage(aOptions: AndroidOptions()),
        // Приватный named-параметр нельзя передать из тестов (другая library),
        // поэтому имя параметра открытое, а поле приватное.
        // ignore: prefer_initializing_formals
        _client = client,
        _now = now ?? DateTime.now,
        // ignore: prefer_initializing_formals
        _supabaseUrl = supabaseUrl,
        // ignore: prefer_initializing_formals
        _supabaseKey = supabaseKey,
        // ignore: prefer_initializing_formals
        _workerBaseUrl = workerBaseUrl,
        // ignore: prefer_initializing_formals
        _enablePeriodicStatusCheck = enablePeriodicStatusCheck;

  /// Единственный экземпляр для продакшена (см. Этап 4 — main.dart).
  static final AuthService instance =
      AuthService(enablePeriodicStatusCheck: true);

  /// Длительность пробного периода по умолчанию.
  static const int defaultTrialDays = 14;

  /// Таймаут одного сетевого запроса к Supabase (секунды).
  static const Duration networkTimeout = Duration(seconds: 6);

  /// Страница-заглушка GitHub Pages для сброса пароля.
  static const String passwordResetRedirectUrl =
      'https://pilot669966-max.github.io/BanquetOS-/reset-password.html';

  /// Допустимое расхождение системных часов назад (анти-чит триала).
  static const Duration clockTolerance = Duration(minutes: 10);

  /// Таймаут операций с secure storage: если плагин недоступен/завис,
  /// приложение не блокируется навсегда и работает в памяти.
  static const Duration storageTimeout = Duration(seconds: 2);

  // Ключи в flutter_secure_storage.
  static const kSessionTokenKey = 'auth_session_token';
  static const kUserEmailKey = 'auth_user_email';
  static const kTrialStartedAtKey = 'auth_trial_started_at';
  static const kLastSeenAtKey = 'auth_last_seen_at';
  static const kRefreshTokenKey = 'auth_refresh_token';
  static const kUserIdKey = 'auth_user_id';
  static const kTokenExpiresAtKey = 'auth_token_expires_at';
  static const kDeviceIdKey = 'auth_device_id';
  static const kSubscriptionKey = 'auth_subscription_json';
  static const kPendingLocalWipeKey = 'auth_pending_local_wipe';
  static const kServerTimeAtKey = 'auth_server_time_at';
  static const kServerTimeLocalAtKey = 'auth_server_time_local_at';

  /// Запас до истечения access-токена, после которого нужен refresh.
  static const Duration tokenRefreshLeeway = Duration(seconds: 30);

  /// Интервал фоновой перепроверки триала/анти-чита (если включена).
  static const Duration statusCheckInterval = Duration(minutes: 5);

  final FlutterSecureStorage _storage;
  final http.Client? _client;
  final DateTime Function() _now;
  final String? _supabaseUrl;
  final String? _supabaseKey;
  final String? _workerBaseUrl;
  final bool _enablePeriodicStatusCheck;
  final int trialDays;

  /// Реактивный статус доступа — слушают AuthGate и UI-карточки.
  final ValueNotifier<AuthStatus> statusNotifier =
      ValueNotifier<AuthStatus>(const AuthStatus(state: AuthAccessState.unauthenticated));

  String? _sessionToken;
  String? _userEmail;
  String? _refreshToken;
  String? _userId;
  String? _deviceId;
  SubscriptionInfo? _subscription;
  DateTime? _tokenExpiresAt;
  bool _lastRefreshDeviceLimit = false;
  Future<TokenRefreshStatus>? _refreshInFlight;
  Future<DeleteAccountResult>? _deleteInFlight;
  int _sessionEpoch = 0;
  DateTime? _trialStartedAt;
  DateTime? _lastSeenAt;
  bool _clockTampered = false;
  bool _ready = false;
  bool _offline = false;
  // Запоминать ли сессию в secure storage (флаг «Запомнить меня»).
  // Действует и для последующих refresh, пока сессия активна.
  bool _rememberSession = true;
  DateTime? _serverTimeAt;
  DateTime? _serverTimeLocalAt;
  bool _localWipePending = false;
  Future<AuthResult>? _signInInFlight;
  Future<AuthResult>? _replaceDeviceInFlight;
  Timer? _statusTimer;

  bool get isReady => _ready;

  bool get isLoggedIn => (_sessionToken ?? '').isNotEmpty;

  /// Текущий access-токен сессии (null, если сессии нет).
  String? get accessToken => isLoggedIn ? _sessionToken : null;

  /// ID пользователя Supabase (null, если сессии нет или он неизвестен).
  String? get userId => isLoggedIn ? _userId : null;

  /// Остаток триала считается по серверному времени, если оно уже известно.
  int get trialDaysLeft =>
      trialDaysLeftAt(_trialStartedAt, now: _effectiveNow(), trialDays: trialDays);

  String? get userEmail => _userEmail;

  /// Осталась ли незавершённая локальная очистка после удаления аккаунта.
  bool get hasPendingLocalWipe => _localWipePending;

  SubscriptionInfo? get subscription => _subscription;

  /// Постоянный ID устройства. Лениво генерируется (16 случайных байт → hex)
  /// при первом обращении и сохраняется в secure storage; не сбрасывается
  /// при выходе/инвалидации сессии и не зависит от «Запомнить меня».
  String get deviceId {
    final existing = _deviceId;
    if (existing != null && existing.isNotEmpty) return existing;
    final id = _generateDeviceId();
    _deviceId = id;
    // Запись best-effort: геттер синхронный.
    try {
      _writeSecure(kDeviceIdKey, id).catchError((_) {});
    } catch (_) {}
    return id;
  }

  static String _generateDeviceId() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  String get _deviceName {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return host;
    } catch (_) {}
    try {
      return Platform.operatingSystem;
    } catch (_) {
      return 'unknown';
    }
  }

  /// База воркера без завершающего слэша.
  String get _workerBase {
    final raw = _workerBaseUrl ?? KeysService.instance.workerBaseUrl;
    return raw.replaceAll(RegExp(r'/+$'), '');
  }

  // ---------- Инициализация и триал ----------

  /// Идемпотентная инициализация: читает secure storage, при первом запуске
  /// стартует 14-дневный триал (записывает `auth_trial_started_at`).
  Future<void> init() async {
    if (_ready) return;
    var storageFailed = false;
    try {
      await _loadFromStorage();
    } catch (e) {
      // Ошибка чтения — не «пустое хранилище»: одна повторная попытка,
      // затем безопасный fallback без перезаписи метаданных триала.
      debugPrint('[AuthService] init: ошибка чтения secure storage: $e');
      try {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await _loadFromStorage();
      } catch (e2) {
        storageFailed = true;
        debugPrint('[AuthService] init: secure storage недоступен: $e2');
      }
    }
    // Сессия из хранилища ещё не подтверждена онлайн — офлайн-режим.
    // Старые сессии без user_id/срока: восстанавливаем из payload JWT.
    if (isLoggedIn) {
      _offline = true;
      final jwt = decodeJwtPayload(_sessionToken!);
      if (jwt != null) {
        if (_userId == null) {
          final sub = jwt['sub'];
          if (sub is String && sub.isNotEmpty) _userId = sub;
        }
        _tokenExpiresAt ??= _jwtExpiry(jwt);
      }
    }
    _rememberSession = isLoggedIn;
    if (storageFailed) {
      // Не сбрасываем и не перезаписываем сохранённые триал/lastSeen/сессию:
      // работаем в памяти, чтение повторится при следующем запуске.
      if (isLoggedIn) _offline = true;
      _ready = true;
      _emit();
      _startPeriodicStatusCheck();
      return;
    }
    // Постоянный ID устройства: генерируем один раз и храним в secure storage.
    if ((_deviceId ?? '').isEmpty) {
      final id = _generateDeviceId();
      _deviceId = id;
      try {
        await _writeSecure(kDeviceIdKey, id);
      } catch (_) {}
    }
    // Анти-чит: перевод системных часов назад более чем на 10 минут
    // (отсчёт по серверному времени, если оно уже известно).
    final now = _effectiveNow();
    final lastSeen = _lastSeenAt;
    if (lastSeen != null && lastSeen.difference(now) > clockTolerance) {
      _clockTampered = true;
    } else {
      _clockTampered = false;
      if (lastSeen == null || now.isAfter(lastSeen)) {
        _lastSeenAt = now;
        try {
          await _writeSecure(
            kLastSeenAtKey,
            now.toIso8601String(),
          );
        } catch (_) {}
      }
    }
    // Авто-старт триала при первом запуске (по серверному времени, если есть).
    if (_trialStartedAt == null) {
      _trialStartedAt = _effectiveNow();
      try {
        await _writeSecure(
          kTrialStartedAtKey,
          _trialStartedAt!.toUtc().toIso8601String(),
        );
      } catch (_) {}
    }
    // Если прошлая очистка после удаления аккаунта не завершилась — повторяем.
    if (_localWipePending) {
      await retryPendingLocalWipe();
    }
    _ready = true;
    _emit();
    _startPeriodicStatusCheck();
  }

  /// Останавливает фоновые таймеры (например, при закрытии приложения/в тестах).
  void dispose() {
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  void _startPeriodicStatusCheck() {
    if (!_enablePeriodicStatusCheck || _statusTimer != null) return;
    _statusTimer = Timer.periodic(statusCheckInterval, (_) {
      // Перепроверяем актуальность триала/анти-чита без доверия только
      // локальным часам: используется серверная поправка времени.
      refreshTrialStatus();
    });
  }

  /// Публичная перепроверка статуса (таймер, возврат приложения в фокус).
  /// Обновляет анти-чит по эффективному (серверному) времени и, при
  /// необходимости, запускает refresh access-токена.
  Future<void> refreshTrialStatus() async {
    final now = _effectiveNow();
    final lastSeen = _lastSeenAt;
    if (lastSeen != null && lastSeen.difference(now) > clockTolerance) {
      if (!_clockTampered) {
        _clockTampered = true;
        _emit();
      }
      return;
    }
    if (lastSeen == null || now.isAfter(lastSeen)) {
      _lastSeenAt = now;
      try {
        await _writeSecure(kLastSeenAtKey, now.toIso8601String());
      } catch (_) {}
    }
    if (_clockTampered) _clockTampered = false;
    _emit();
    if (isLoggedIn &&
        _isAccessTokenExpired() &&
        (_refreshToken ?? '').isNotEmpty) {
      await ensureTokenStatus();
    }
  }

  /// Эффективное «сейчас» с поправкой на последнее известное серверное время.
  /// Если серверное время неизвестно — локальные часы.
  DateTime _effectiveNow() {
    final serverAt = _serverTimeAt;
    final localAt = _serverTimeLocalAt;
    if (serverAt != null && localAt != null) {
      final elapsed = _now().toUtc().difference(localAt);
      // Отрицательный сдвиг (часы назад) не откатывает эффективное время.
      final clamped = elapsed.isNegative ? Duration.zero : elapsed;
      return serverAt.toUtc().add(clamped);
    }
    return _now().toUtc();
  }

  /// Запоминает серверное время ответа (HTTP Date) и локальный момент его
  /// получения; перспективно сохраняет в secure storage.
  Future<void> _recordServerTime(DateTime serverTimeUtc) async {
    final serverUtc = serverTimeUtc.toUtc();
    final localNow = _now().toUtc();
    _serverTimeAt = serverUtc;
    _serverTimeLocalAt = localNow;
    try {
      await _writeSecure(kServerTimeAtKey, serverUtc.toIso8601String());
      await _writeSecure(
        kServerTimeLocalAtKey,
        localNow.toIso8601String(),
      );
    } catch (_) {}
    // Серверное время — эталон анти-чита: last_seen «из будущего» означает
    // перевод системных часов назад.
    final lastSeen = _lastSeenAt;
    if (lastSeen != null && lastSeen.difference(serverUtc) > clockTolerance) {
      if (!_clockTampered) {
        _clockTampered = true;
        _emit();
      }
    } else if (lastSeen == null || serverUtc.isAfter(lastSeen)) {
      _lastSeenAt = serverUtc;
      try {
        await _writeSecure(kLastSeenAtKey, serverUtc.toIso8601String());
      } catch (_) {}
    }
  }

  /// Читает все ключи во временные переменные и применяет только после
  /// успешного чтения всех (частично прочитанное не затирает состояние).
  Future<void> _loadFromStorage() async {
    final token = await _readSecure(kSessionTokenKey);
    final email = await _readSecure(kUserEmailKey);
    final refreshRaw = await _readSecure(kRefreshTokenKey);
    final userIdRaw = await _readSecure(kUserIdKey);
    final expiresRaw = await _readSecure(kTokenExpiresAtKey);
    final trialRaw = await _readSecure(kTrialStartedAtKey);
    final lastSeenRaw = await _readSecure(kLastSeenAtKey);
    final deviceIdRaw = await _readSecure(kDeviceIdKey);
    final subscriptionRaw = await _readSecure(kSubscriptionKey);
    final pendingWipeRaw = await _readSecure(kPendingLocalWipeKey);
    final serverTimeRaw = await _readSecure(kServerTimeAtKey);
    final serverTimeLocalRaw = await _readSecure(kServerTimeLocalAtKey);
    _sessionToken = token;
    _userEmail = email;
    _refreshToken =
        (refreshRaw != null && refreshRaw.isNotEmpty) ? refreshRaw : null;
    _userId = (userIdRaw != null && userIdRaw.isNotEmpty) ? userIdRaw : null;
    _deviceId =
        (deviceIdRaw != null && deviceIdRaw.isNotEmpty) ? deviceIdRaw : null;
    if (subscriptionRaw != null && subscriptionRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(subscriptionRaw);
        _subscription = decoded is Map<String, dynamic>
            ? SubscriptionInfo.fromJson(decoded)
            : null;
      } catch (_) {
        _subscription = null;
      }
    } else {
      _subscription = null;
    }
    _tokenExpiresAt = (expiresRaw != null && expiresRaw.isNotEmpty)
        ? DateTime.tryParse(expiresRaw)?.toUtc()
        : null;
    _trialStartedAt = (trialRaw != null && trialRaw.isNotEmpty)
        ? DateTime.tryParse(trialRaw)
        : null;
    _lastSeenAt = (lastSeenRaw != null && lastSeenRaw.isNotEmpty)
        ? DateTime.tryParse(lastSeenRaw)
        : null;
    _localWipePending = pendingWipeRaw == 'true' || pendingWipeRaw == '1';
    final parsedServerAt = (serverTimeRaw != null && serverTimeRaw.isNotEmpty)
        ? DateTime.tryParse(serverTimeRaw)
        : null;
    final parsedServerLocal =
        (serverTimeLocalRaw != null && serverTimeLocalRaw.isNotEmpty)
            ? DateTime.tryParse(serverTimeLocalRaw)
            : null;
    if (parsedServerAt != null && parsedServerLocal != null) {
      _serverTimeAt = parsedServerAt.toUtc();
      _serverTimeLocalAt = parsedServerLocal.toUtc();
    } else {
      _serverTimeAt = null;
      _serverTimeLocalAt = null;
    }
  }

  // ---------- Онлайн: Supabase Auth REST ----------

  /// Вход по email+паролю через воркер: POST {base}/auth/login.
  /// [rememberMe] == false — сессия не сохраняется в secure storage.
  Future<AuthResult> signIn(
    String email,
    String password, {
    bool rememberMe = true,
  }) {
    // In-flight guard: повторный вызов во время входа возвращает тот же Future
    // и не создаёт гонку/второй запрос.
    final inFlight = _signInInFlight;
    if (inFlight != null) return inFlight;
    late final Future<AuthResult> future;
    future = _signInRequest(email, password, rememberMe: rememberMe)
        .whenComplete(() {
      if (identical(_signInInFlight, future)) _signInInFlight = null;
    });
    _signInInFlight = future;
    return future;
  }

  Future<AuthResult> _signInRequest(
    String email,
    String password, {
    bool rememberMe = true,
  }) async {
    try {
      final response = await _post(
        Uri.parse('$_workerBase/auth/login'),
        headers: _jsonHeaders(),
        body: jsonEncode({
          'email': email,
          'password': password,
          'deviceId': deviceId,
          'deviceName': _deviceName,
        }),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final session = _parseSessionResponse(
          _decodeJson(response),
          fallbackEmail: email,
        );
        if (session == null) {
          return const AuthResult.fail('Не удалось получить токен сессии.');
        }
        _rememberSession = rememberMe;
        await _saveSession(session);
        return const AuthResult.ok();
      }
      if (response.statusCode == 403 &&
          _isDeviceLimitError(_decodeJson(response))) {
        return const AuthResult.fail(
          'Достигнут лимит устройств. Замените устройство, чтобы войти.',
          errorCode: 'DEVICE_LIMIT_EXCEEDED',
        );
      }
      if (response.statusCode == 400 || response.statusCode == 401) {
        return const AuthResult.fail('Неверный email или пароль.');
      }
      return AuthResult.fail(_workerHttpError(response));
    } catch (e) {
      return AuthResult.fail(_workerNetworkError(e));
    }
  }

  /// Замена устройства: POST {base}/auth/replace-device.
  Future<AuthResult> replaceDevice(
    String email,
    String password, {
    bool rememberMe = true,
  }) {
    // In-flight guard, аналогично signIn.
    final inFlight = _replaceDeviceInFlight;
    if (inFlight != null) return inFlight;
    late final Future<AuthResult> future;
    future = _replaceDeviceRequest(email, password, rememberMe: rememberMe)
        .whenComplete(() {
      if (identical(_replaceDeviceInFlight, future)) {
        _replaceDeviceInFlight = null;
      }
    });
    _replaceDeviceInFlight = future;
    return future;
  }

  Future<AuthResult> _replaceDeviceRequest(
    String email,
    String password, {
    bool rememberMe = true,
  }) async {
    try {
      final response = await _post(
        Uri.parse('$_workerBase/auth/replace-device'),
        headers: _jsonHeaders(),
        body: jsonEncode({
          'email': email,
          'password': password,
          'deviceId': deviceId,
          'deviceName': _deviceName,
        }),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final session = _parseSessionResponse(
          _decodeJson(response),
          fallbackEmail: email,
        );
        if (session == null) {
          return const AuthResult.fail('Не удалось получить токен сессии.');
        }
        _rememberSession = rememberMe;
        await _saveSession(session);
        return const AuthResult.ok();
      }
      if (response.statusCode == 400 || response.statusCode == 401) {
        return const AuthResult.fail('Неверный email или пароль.');
      }
      return AuthResult.fail(_workerHttpError(response));
    } catch (e) {
      return AuthResult.fail(_workerNetworkError(e));
    }
  }

  bool _isDeviceLimitError(Map<String, dynamic>? data) {
    if (data == null) return false;
    final code = data['code'] ?? data['error'] ?? data['error_code'];
    if (code is String && code.toUpperCase() == 'DEVICE_LIMIT_EXCEEDED') {
      return true;
    }
    final message = data['message'];
    return message is String &&
        message.toUpperCase().contains('DEVICE_LIMIT_EXCEEDED');
  }

  /// Регистрация: POST /auth/v1/signup.
  /// [rememberMe] == false — сессия не сохраняется в secure storage.
  Future<AuthResult> signUp(
    String email,
    String password, {
    bool rememberMe = true,
  }) async {
    final url = _supabaseUrl ?? KeysService.instance.supabaseUrl;
    final key = _supabaseKey ?? KeysService.instance.supabaseKey;
    if (url == null || key == null) {
      return const AuthResult.fail(
          'Supabase не настроен: проверьте SUPABASE_URL и SUPABASE_ANON_KEY в .env.');
    }
    try {
      final response = await _post(
        Uri.parse('$url/auth/v1/signup'),
        headers: _headers(key),
        body: jsonEncode({'email': email, 'password': password}),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final session = _parseSessionResponse(_decodeJson(response), fallbackEmail: email);
        if (session != null) {
          // Возврат сессии из Supabase — входим через воркер, чтобы получить
          // актуальные deviceId/подписку/токены.
          return await signIn(email, password, rememberMe: rememberMe);
        }
        return const AuthResult.ok(
          'Регистрация выполнена — подтвердите email по ссылке',
          true,
        );
      }
      if (response.statusCode == 422) {
        return const AuthResult.fail('Такой email уже зарегистрирован');
      }
      return AuthResult.fail(_httpError(response));
    } catch (e) {
      return AuthResult.fail(_networkError(e));
    }
  }

  /// Повторная отправка письма подтверждения: POST /auth/v1/resend.
  Future<AuthResult> resendConfirmation(String email) async {
    final url = _supabaseUrl ?? KeysService.instance.supabaseUrl;
    final key = _supabaseKey ?? KeysService.instance.supabaseKey;
    if (url == null || key == null) {
      return const AuthResult.fail(
          'Supabase не настроен: проверьте SUPABASE_URL и SUPABASE_ANON_KEY в .env.');
    }
    try {
      final response = await _post(
        Uri.parse('$url/auth/v1/resend'),
        headers: _headers(key),
        body: jsonEncode({'type': 'signup', 'email': email}),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const AuthResult.ok('Письмо отправлено повторно');
      }
      if (response.statusCode == 429) {
        return const AuthResult.fail(
            'Письмо уже отправлялось недавно. Попробуйте отправить его чуть позже.');
      }
      return AuthResult.fail(_httpError(response));
    } catch (e) {
      return AuthResult.fail(_networkError(e));
    }
  }

  /// Запрос письма для сброса пароля: POST /auth/v1/recover.
  Future<AuthResult> requestPasswordReset(String email) async {
    final url = _supabaseUrl ?? KeysService.instance.supabaseUrl;
    final key = _supabaseKey ?? KeysService.instance.supabaseKey;
    if (url == null || key == null) {
      return const AuthResult.fail(
          'Supabase не настроен: проверьте SUPABASE_URL и SUPABASE_ANON_KEY в .env.');
    }
    try {
      final uri = Uri.parse('$url/auth/v1/recover').replace(
        queryParameters: {'redirect_to': passwordResetRedirectUrl},
      );
      final response = await _post(
        uri,
        headers: _headers(key),
        body: jsonEncode({
          'email': email,
          'redirect_to': passwordResetRedirectUrl,
        }),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const AuthResult.ok(
            'Если этот email зарегистрирован, мы отправили письмо для сброса пароля. Проверьте почту, в том числе папку «Спам».');
      }
      if (response.statusCode == 429) {
        return const AuthResult.fail(
            'Письмо уже отправлялось недавно. Попробуйте отправить его чуть позже.');
      }
      return AuthResult.fail(_httpError(response));
    } catch (e) {
      return AuthResult.fail(_networkError(e));
    }
  }

  /// Продлевает сессию по refresh_token, если access-токен истёк
  /// (порог [tokenRefreshLeeway]) или передан [force].
  Future<bool> ensureFreshAccessToken({bool force = false}) async =>
      await ensureTokenStatus(force: force) == TokenRefreshStatus.fresh;

  /// Как [ensureFreshAccessToken], но возвращает типизированный итог:
  /// [TokenRefreshStatus.networkError] — временный сбой, сессия сохранена;
  /// [TokenRefreshStatus.expired] — refresh отклонён (401/400) и сессия сброшена.
  Future<TokenRefreshStatus> ensureTokenStatus({bool force = false}) {
    if (accessToken == null) return Future.value(TokenRefreshStatus.expired);
    if (!force && !_isAccessTokenExpired()) {
      return Future.value(TokenRefreshStatus.fresh);
    }
    final refreshToken = _refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      final epoch = _sessionEpoch;
      // Без refresh-токена сессию нельзя подтвердить онлайн: если срок
      // неизвестен (expiresAt == null) или истёк — очищаем её.
      if (_isTokenExpired()) {
        return _invalidateSession(epoch);
      }
      _markOffline(epoch);
      return Future.value(TokenRefreshStatus.expired);
    }
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;
    final epoch = _sessionEpoch;
    final future = _refreshAccessToken(refreshToken, epoch);
    _refreshInFlight = future;
    return future.whenComplete(() {
      if (identical(_refreshInFlight, future)) _refreshInFlight = null;
    });
  }

  /// Тихая проверка сохранённой сессии при запуске приложения.
  ///
  /// Онлайн: подтверждает/обновляет сессию через Supabase. Офлайн (таймаут,
  /// [SocketException], 5xx): пускает внутрь, если локальный токен не истёк.
  /// При отказе сервера или истёкшем локальном токене без сети сессия
  /// очищается из secure storage.
  Future<StartupSessionResult> restoreSession() async {
    if (!_ready) await init();
    if (!isLoggedIn) return StartupSessionResult.none;
    final refreshToken = _refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      if (_isTokenExpired()) {
        await _invalidateSession(_sessionEpoch);
        return StartupSessionResult.offlineExpired;
      }
      _offline = true;
      _emit();
      return StartupSessionResult.offline;
    }
    _lastRefreshDeviceLimit = false;
    final status = await ensureTokenStatus(force: true);
    switch (status) {
      case TokenRefreshStatus.fresh:
        return StartupSessionResult.online;
      case TokenRefreshStatus.expired:
        if (_lastRefreshDeviceLimit) {
          _lastRefreshDeviceLimit = false;
          return StartupSessionResult.deviceLimit;
        }
        return StartupSessionResult.expired;
      case TokenRefreshStatus.networkError:
        if (!isLoggedIn) return StartupSessionResult.expired;
        if (_isTokenExpired()) {
          await _invalidateSession(_sessionEpoch);
          return StartupSessionResult.offlineExpired;
        }
        _offline = true;
        _emit();
        return StartupSessionResult.offline;
    }
  }

  /// Сбрасывает офлайн-флаг после любого успешного валидного ответа сервера
  /// (refresh, синхронизация и т.п.) и уведомляет слушателей.
  void reportOnline() {
    if (!_offline) return;
    _offline = false;
    _emit();
  }

  /// Помечает сессию офлайн, если она ещё актуальна, и уведомляет UI
  /// только при изменении флага. Всегда возвращает false.
  bool _markOffline(int epoch) {
    if (epoch != _sessionEpoch || !isLoggedIn) return false;
    if (!_offline) {
      _offline = true;
      _emit();
    }
    return false;
  }

  /// Недействительная сессия (400/401/битый ответ refresh): очищает
  /// локальную сессию и токены, переводит статус в unauthenticated.
  Future<TokenRefreshStatus> _invalidateSession(int epoch) async {
    if (epoch != _sessionEpoch || !isLoggedIn) {
      return TokenRefreshStatus.expired;
    }
    _sessionEpoch++;
    _refreshInFlight = null;
    _resetSessionFields();
    await _clearStoredSession();
    _emit();
    return TokenRefreshStatus.expired;
  }

  /// Выход: best-effort POST {base}/auth/logout, очистка сессии.
  /// Триал (`auth_trial_started_at`), анти-чит (`auth_last_seen_at`)
  /// и постоянный `auth_device_id` не сбрасываются.
  Future<void> signOut() async {
    // Сессия устаревает сразу: незавершённый refresh не применит результат.
    _sessionEpoch++;
    _refreshInFlight = null;
    final token = _sessionToken;
    if (isLoggedIn && token != null && token.isNotEmpty) {
      try {
        await _post(
          Uri.parse('$_workerBase/auth/logout'),
          headers: {
            ..._jsonHeaders(),
            'Authorization': 'Bearer $token',
          },
        );
        // Ошибки выхода игнорируются — сессия очищается локально в любом случае.
      } catch (_) {}
    }
    _resetSessionFields();
    // auth_trial_started_at и auth_last_seen_at не удаляем:
    // выход из аккаунта не должен сбрасывать триал и анти-чит часов.
    await _clearStoredSession();
    // Чувствительные/сервисные ключи (kitchen_code, sync_worker_url,
    // supabase_*) очищаем через KeysService, чтобы они не перешли
    // следующему пользователю на устройстве.
    try {
      await KeysService.instance.clearSensitiveKeys();
    } catch (e) {
      debugPrint('[AuthService] signOut: ошибка очистки ключей: $e');
    }
    _emit();
  }

  /// Удаление аккаунта на сервере (необратимо): POST {base}/v1/account/delete.
  /// Требует активную сессию; при необходимости продлевает access-токен.
  /// При подтверждённом успехе очищает локальную сессию (как [signOut], но
  /// без /auth/logout), сохраняя триал, device_id и last_seen.
  /// Ошибки не очищают сессию и локальные данные.
  Future<DeleteAccountResult> deleteAccount({required String password}) {
    if (!isLoggedIn) {
      return Future.value(const DeleteAccountResult.fail(
        'Требуется вход в аккаунт.',
        errorCode: 'NO_SESSION',
      ));
    }
    if (password.trim().isEmpty) {
      return Future.value(const DeleteAccountResult.fail(
        'Введите пароль.',
        errorCode: 'PASSWORD_REQUIRED',
      ));
    }
    final inFlight = _deleteInFlight;
    if (inFlight != null) return inFlight;
    final future = _deleteAccountRequest(password);
    _deleteInFlight = future;
    return future.whenComplete(() {
      if (identical(_deleteInFlight, future)) _deleteInFlight = null;
    });
  }

  Future<DeleteAccountResult> _deleteAccountRequest(String password) async {
    try {
      // При истёкшем access-токене сначала обновляем его штатным механизмом.
      final refreshStatus = await ensureTokenStatus();
      if (refreshStatus == TokenRefreshStatus.networkError) {
        return const DeleteAccountResult.fail(
          'Нет подключения к серверу. Проверьте интернет и попробуйте снова.',
          errorCode: 'NETWORK_ERROR',
        );
      }
      final token = _sessionToken;
      if (refreshStatus != TokenRefreshStatus.fresh ||
          !isLoggedIn ||
          token == null ||
          token.isEmpty) {
        return const DeleteAccountResult.fail(
          'Сессия истекла. Войдите в аккаунт снова.',
          errorCode: 'SESSION_EXPIRED',
        );
      }
      final epoch = _sessionEpoch;
      final response = await _post(
        Uri.parse('$_workerBase/v1/account/delete'),
        headers: {
          ..._jsonHeaders(),
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'confirm': 'DELETE',
          'password': password,
        }),
        label: 'Auth worker',
      );
      // Пока шёл запрос, сессия сменилась (выход/новый вход) — не применяем.
      if (epoch != _sessionEpoch || !isLoggedIn) {
        return const DeleteAccountResult.fail(
          'Сессия изменилась. Войдите в аккаунт снова.',
          errorCode: 'SESSION_CHANGED',
        );
      }
      final status = response.statusCode;
      final data = _decodeJson(response);
      final confirmed = _isStructuredDeleteConfirmation(data);
      if (status >= 200 && status < 300) {
        if (confirmed) {
          await _clearSessionAfterDelete();
          return const DeleteAccountResult.ok();
        }
        return const DeleteAccountResult.fail(
          'Сервер вернул неожиданный ответ. Проверьте, удалён ли аккаунт, '
          'и повторите попытку.',
          errorCode: 'UNEXPECTED_RESPONSE',
        );
      }
      if (status == 401 && confirmed) {
        // Повтор после уже выполненного удаления: структурированный ответ
        // подтверждает, что аккаунта больше нет.
        await _clearSessionAfterDelete();
        return const DeleteAccountResult.ok();
      }
      final code = _deleteErrorCode(data);
      if (status == 401 || status == 403) {
        if (_isInvalidCredentials(code, data)) {
          return const DeleteAccountResult.fail(
            'Неверный пароль. Проверьте пароль и попробуйте снова.',
            errorCode: 'INVALID_CREDENTIALS',
          );
        }
        return const DeleteAccountResult.fail(
          'Сессия истекла или доступ запрещён. Войдите в аккаунт снова.',
          errorCode: 'SESSION_EXPIRED',
        );
      }
      if (status == 400) {
        return const DeleteAccountResult.fail(
          'Некорректный запрос на удаление. Проверьте пароль и подтверждение.',
          errorCode: 'INVALID_REQUEST',
        );
      }
      if (status == 429) {
        return const DeleteAccountResult.fail(
          'Слишком много попыток. Попробуйте удалить аккаунт позже.',
          errorCode: 'RATE_LIMITED',
        );
      }
      if (code == 'WORKER_MISCONFIGURED') {
        return const DeleteAccountResult.fail(
          'Удаление аккаунта временно недоступно: сервер не настроен. '
          'Обратитесь в поддержку.',
          errorCode: 'WORKER_MISCONFIGURED',
        );
      }
      if (code == 'ACCOUNT_DELETE_FAILED') {
        return const DeleteAccountResult.fail(
          'Сервер не смог удалить данные аккаунта. Аккаунт не удалён, '
          'попробуйте позже.',
          errorCode: 'ACCOUNT_DELETE_FAILED',
        );
      }
      if (status >= 500 || status == 408) {
        return const DeleteAccountResult.fail(
          'Сервер временно недоступен. Аккаунт не удалён, попробуйте позже.',
          errorCode: 'SERVER_ERROR',
        );
      }
      return DeleteAccountResult.fail(
        'Не удалось удалить аккаунт (ошибка сервера $status). '
        'Попробуйте позже.',
        errorCode: code ?? 'HTTP_$status',
      );
    } catch (e) {
      return DeleteAccountResult.fail(
        _workerNetworkError(e),
        errorCode: 'NETWORK_ERROR',
      );
    }
  }

  /// Очистка сессии после подтверждённого удаления аккаунта: без вызова
  /// /auth/logout, с сохранением триала, последнего server/last_seen и
  /// device_id. Затем централизованный локальный wipe (БД, entitlement-кеш,
  /// чувствительные ключи) с persist-флагом повтора.
  Future<void> _clearSessionAfterDelete() async {
    _sessionEpoch++;
    _refreshInFlight = null;
    _resetSessionFields();
    await _clearStoredSession();
    await _wipeLocalData();
    _emit();
  }

  /// Повтор незавершённой локальной очистки после удаления аккаунта.
  /// Возвращает true, если очистка завершена полностью.
  Future<bool> retryPendingLocalWipe() async {
    if (!_localWipePending) return true;
    return _wipeLocalData();
  }

  /// Централизованный локальный wipe: флаг повтора фиксируется в secure
  /// storage ДО очистки, шаги независимы (сбой одного не отменяет остальные),
  /// флаг снимается только после успешного выполнения всех шагов.
  Future<bool> _wipeLocalData() async {
    _localWipePending = true;
    try {
      await _writeSecure(kPendingLocalWipeKey, 'true');
    } catch (e) {
      debugPrint('[AuthService] wipe: не удалось сохранить флаг повтора: $e');
    }
    var ok = true;
    try {
      await DatabaseService.instance.clearAllData();
    } catch (e) {
      ok = false;
      debugPrint('[AuthService] wipe: ошибка очистки БД: $e');
    }
    try {
      await EntitlementService.instance.reset();
    } catch (e) {
      ok = false;
      debugPrint('[AuthService] wipe: ошибка сброса entitlement: $e');
    }
    try {
      final cleared = await KeysService.instance.clearSensitiveKeys();
      if (!cleared) ok = false;
    } catch (e) {
      ok = false;
      debugPrint('[AuthService] wipe: ошибка очистки ключей: $e');
    }
    if (ok) {
      try {
        await _deleteSecure(kPendingLocalWipeKey);
        _localWipePending = false;
      } catch (e) {
        ok = false;
        debugPrint('[AuthService] wipe: не удалось снять флаг повтора: $e');
      }
    }
    return ok && !_localWipePending;
  }

  String? _deleteErrorCode(Map<String, dynamic>? data) {
    if (data == null) return null;
    for (final field in const ['code', 'error_code', 'error', 'status']) {
      final raw = data[field];
      if (raw is String && raw.trim().isNotEmpty) {
        return raw.trim().toUpperCase();
      }
    }
    return null;
  }

  bool _isInvalidCredentials(String? code, Map<String, dynamic>? data) {
    if (code == 'INVALID_CREDENTIALS') return true;
    final raw = data?['message'] ?? data?['msg'] ?? data?['error_description'];
    if (raw is String) {
      final text = raw.toLowerCase();
      return text.contains('invalid_credentials') ||
          text.contains('invalid credentials') ||
          text.contains('invalid login credentials') ||
          text.contains('неверный пароль');
    }
    return false;
  }

  /// Контракт Worker: `200 { "ok": true }` (либо структурированное
  /// подтверждение при повторе). Неструктурированный 401 общего JWT-фильтра
  /// подтверждением не считается.
  bool _isStructuredDeleteConfirmation(Map<String, dynamic>? data) =>
      data != null && data['ok'] == true;

  /// Сбрасывает поля локальной сессии в памяти (без secure storage и notify).
  void _resetSessionFields() {
    _sessionToken = null;
    _userEmail = null;
    _refreshToken = null;
    _userId = null;
    _subscription = null;
    _tokenExpiresAt = null;
    _offline = false;
    _rememberSession = false;
  }

  /// Удаляет ключи сессии из secure storage. Каждый ключ удаляется независимо,
  /// чтобы ошибка одного не оставила остальные токены в хранилище.
  /// Триал, `auth_last_seen_at` и `auth_device_id` не затрагиваются.
  Future<void> _clearStoredSession() async {
    const keys = [
      kSessionTokenKey,
      kUserEmailKey,
      kRefreshTokenKey,
      kUserIdKey,
      kTokenExpiresAtKey,
      kSubscriptionKey,
    ];
    for (final key in keys) {
      try {
        await _deleteSecure(key);
      } catch (_) {}
    }
  }

  // ---------- Внутреннее ----------

  Future<void> _saveSession(_SessionData session) async {
    _sessionEpoch++;
    _refreshInFlight = null;
    _offline = false;
    await _applySession(session);
    await _touchLastSeen();
    _emit();
  }

  /// Записывает сессию в память и (если «Запомнить меня») в secure storage.
  /// Отсутствующие в ответе поля очищают соответствующие ключи.
  Future<void> _applySession(_SessionData session) async {
    _sessionToken = session.token;
    _userEmail = session.email;
    _refreshToken = session.refreshToken;
    _userId = session.userId;
    _tokenExpiresAt = session.expiresAt?.toUtc();
    _subscription = session.subscription;
    final sessionDevice = session.deviceId;
    final effectiveDevice =
        (sessionDevice != null && sessionDevice.isNotEmpty)
            ? sessionDevice
            : deviceId;
    _deviceId = effectiveDevice;
    // Постоянный ID устройства храним всегда, даже без «Запомнить меня».
    try {
      await _writeSecure(kDeviceIdKey, effectiveDevice);
    } catch (_) {}
    if (!_rememberSession) {
      // Вход без запоминания: токены остаются только в памяти.
      await _clearStoredSession();
      return;
    }
    try {
      await _writeSecure(kSessionTokenKey, session.token);
      await _writeSecure(kUserEmailKey, session.email);
      final refresh = session.refreshToken;
      if (refresh != null && refresh.isNotEmpty) {
        await _writeSecure(kRefreshTokenKey, refresh);
      } else {
        await _deleteSecure(kRefreshTokenKey);
      }
      final userId = session.userId;
      if (userId != null && userId.isNotEmpty) {
        await _writeSecure(kUserIdKey, userId);
      } else {
        await _deleteSecure(kUserIdKey);
      }
      final savedSubscription = _subscription;
      if (savedSubscription != null) {
        await _writeSecure(
          kSubscriptionKey,
          jsonEncode(savedSubscription.toJson()),
        );
      } else {
        await _deleteSecure(kSubscriptionKey);
      }
      final expiresAt = session.expiresAt;
      if (expiresAt != null) {
        await _writeSecure(kTokenExpiresAtKey, expiresAt.toUtc().toIso8601String());
      } else {
        await _deleteSecure(kTokenExpiresAtKey);
      }
    } catch (_) {}
  }

  /// Строгая проверка локального срока токена (без запаса) — для офлайн-веток.
  /// Сессия без срока (`expiresAt == null`) не считается бессрочной: офлайн
  /// её нельзя подтвердить, поэтому она трактуется как истёкшая.
  bool _isTokenExpired() {
    final expiresAt = _tokenExpiresAt;
    if (expiresAt == null) return true;
    return !_effectiveNow().isBefore(expiresAt);
  }

  bool _isAccessTokenExpired() {
    final expiresAt = _tokenExpiresAt;
    if (expiresAt == null) return true;
    final threshold = expiresAt.subtract(tokenRefreshLeeway);
    return !_effectiveNow().isBefore(threshold);
  }

  Future<TokenRefreshStatus> _refreshAccessToken(
    String refreshToken,
    int epoch,
  ) async {
    if (_workerBase.isEmpty) return TokenRefreshStatus.networkError;
    try {
      final response = await _post(
        Uri.parse('$_workerBase/auth/refresh'),
        headers: _jsonHeaders(),
        body: jsonEncode({
          'refresh_token': refreshToken,
          'deviceId': deviceId,
        }),
        notifyOnline: false,
        label: 'Auth worker',
      );
      // Результат устарел (signOut/смена сессии), пока шёл запрос.
      if (epoch != _sessionEpoch || !isLoggedIn) {
        return TokenRefreshStatus.expired;
      }
      final status = response.statusCode;
      if (status < 200 || status >= 300) {
        // 5xx/408 — временная недоступность: сессию не сбрасываем.
        if (status >= 500 || status == 408) {
          _markOffline(epoch);
          return TokenRefreshStatus.networkError;
        }
        // 429 — временное ограничение, сессию не сбрасываем.
        if (status == 429) {
          _markOffline(epoch);
          return TokenRefreshStatus.networkError;
        }
        // 403 DEVICE_LIMIT_EXCEEDED — устройство больше не активно.
        if (status == 403 && _isDeviceLimitError(_decodeJson(response))) {
          _lastRefreshDeviceLimit = true;
          return await _invalidateSession(epoch);
        }
        // Прочие 4xx (400/401/403/422 и т.п.) — refresh-токен недействителен.
        return await _invalidateSession(epoch);
      }
      final decoded = _decodeJson(response);
      if (decoded == null) return await _invalidateSession(epoch);
      final session = _parseSessionResponse(
        decoded,
        fallbackEmail: _userEmail ?? '',
        fallbackRefreshToken: refreshToken,
        fallbackUserId: _userId,
      );
      if (session == null) return await _invalidateSession(epoch);
      // Защита от signOut/смены аккаунта, пока шёл запрос.
      if (epoch != _sessionEpoch || !isLoggedIn) {
        return TokenRefreshStatus.expired;
      }
      await _applySession(session);
      if (epoch != _sessionEpoch) return TokenRefreshStatus.expired;
      _offline = false;
      _emit();
      return TokenRefreshStatus.fresh;
    } catch (_) {
      _markOffline(epoch);
      return TokenRefreshStatus.networkError;
    }
  }

  _SessionData? _parseSessionResponse(
    Map<String, dynamic>? data, {
    required String fallbackEmail,
    String? fallbackRefreshToken,
    String? fallbackUserId,
  }) {
    if (data == null) return null;
    final token = data['access_token'];
    if (token is! String || token.isEmpty) return null;
    final jwt = decodeJwtPayload(token);
    final user = data['user'];
    final userMap = user is Map<String, dynamic> ? user : const <String, dynamic>{};
    final rawEmail = userMap['email'] ?? data['email'];
    final email = rawEmail is String && rawEmail.isNotEmpty ? rawEmail : fallbackEmail;
    final rawRefresh = data['refresh_token'];
    final refreshToken =
        rawRefresh is String && rawRefresh.isNotEmpty ? rawRefresh : fallbackRefreshToken;
    final rawId = userMap['id'] ?? data['user_id'];
    String? userId = rawId is String && rawId.isNotEmpty ? rawId : null;
    if (userId == null) {
      final sub = jwt?['sub'];
      if (sub is String && sub.isNotEmpty) userId = sub;
    }
    userId ??= fallbackUserId;
    final expiresAt = _parseExpiresAt(data) ?? _jwtExpiry(jwt);
    final rawDevice = data['device_id'] ??
        data['deviceId'] ??
        userMap['device_id'] ??
        userMap['deviceId'];
    final deviceId =
        rawDevice is String && rawDevice.isNotEmpty ? rawDevice : null;
    SubscriptionInfo? subscription;
    final rawSubscription = data['subscription'];
    if (rawSubscription is Map<String, dynamic>) {
      subscription = SubscriptionInfo.fromJson(rawSubscription);
    } else if (rawSubscription is Map) {
      subscription =
          SubscriptionInfo.fromJson(Map<String, dynamic>.from(rawSubscription));
    }
    return _SessionData(
      token: token,
      email: email,
      refreshToken: refreshToken,
      userId: userId,
      expiresAt: expiresAt,
      deviceId: deviceId,
      subscription: subscription,
    );
  }

  DateTime? _parseExpiresAt(Map<String, dynamic> data) {
    final expiresAt = data['expires_at'];
    if (expiresAt is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        (expiresAt * 1000).round(),
        isUtc: true,
      );
    }
    final expiresIn = data['expires_in'];
    if (expiresIn is num) {
      return _effectiveNow()
          .add(Duration(milliseconds: (expiresIn * 1000).round()));
    }
    return null;
  }

  static DateTime? _jwtExpiry(Map<String, dynamic>? payload) {
    final exp = payload?['exp'];
    if (exp is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        (exp * 1000).round(),
        isUtc: true,
      );
    }
    return null;
  }

  /// Обновляет максимальное видимое время: если часы переведены назад
  /// более чем на 10 минут — помечает статус как подделанный.
  Future<void> _touchLastSeen() async {
    final now = _effectiveNow();
    final lastSeen = _lastSeenAt;
    if (lastSeen != null && lastSeen.difference(now) > clockTolerance) {
      _clockTampered = true;
      return;
    }
    if (lastSeen == null || now.isAfter(lastSeen)) {
      _lastSeenAt = now;
      try {
        await _writeSecure(kLastSeenAtKey, now.toIso8601String());
      } catch (_) {}
    }
  }

  // ---------- Secure storage (с таймаутом) ----------

  Future<String?> _readSecure(String key) =>
      _storage.read(key: key).timeout(storageTimeout);

  Future<void> _writeSecure(String key, String value) =>
      _storage.write(key: key, value: value).timeout(storageTimeout);

  Future<void> _deleteSecure(String key) =>
      _storage.delete(key: key).timeout(storageTimeout);

  AuthAccessState _computeState() {
    if (isLoggedIn) return AuthAccessState.authenticated;
    // Подделка часов лишает пробного доступа: нужен вход.
    if (_clockTampered) return AuthAccessState.trialExpired;
    if (trialDaysLeft > 0) return AuthAccessState.trialActive;
    if (_trialStartedAt != null) return AuthAccessState.trialExpired;
    return AuthAccessState.unauthenticated;
  }

  void _emit() {
    statusNotifier.value = AuthStatus(
      state: _computeState(),
      trialDaysLeft: trialDaysLeft,
      userEmail: userEmail,
      isOffline: _offline,
      clockTampered: _clockTampered,
    );
  }

  // ---------- HTTP ----------

  // Один запрос ограничен 6 секундами, чтобы UI не «висел»; без повторов.
  Future<http.Response> _post(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
    bool notifyOnline = true,
    String label = 'Supabase auth',
  }) async {
    final client = _client;
    final response = await HttpRetry.send(
      () => (client != null
              ? client.post(uri, headers: headers, body: body)
              : http.post(uri, headers: headers, body: body))
          .timeout(networkTimeout),
      label: label,
      retries: 0,
    );
    // Серверное время из заголовка Date — привязка триала/анти-чита к серверу.
    final dateHeader = response.headers['date'];
    if (dateHeader != null && dateHeader.isNotEmpty) {
      try {
        await _recordServerTime(HttpDate.parse(dateHeader));
      } catch (_) {
        // Некорректный заголовок Date игнорируем — работаем по локальным часам.
      }
    }
    if (notifyOnline &&
        response.statusCode >= 200 &&
        response.statusCode < 300) {
      // Любой успешный ответ Supabase снимает офлайн-режим сессии.
      reportOnline();
    }
    return response;
  }

  Map<String, String> _headers(String key) => {
        'apikey': key,
        'Authorization': 'Bearer $key',
        'Content-Type': 'application/json',
      };

  Map<String, String> _jsonHeaders() => {
        'Content-Type': 'application/json',
      };

  String _workerHttpError(http.Response response) {
    String detail = '';
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is Map<String, dynamic>) {
        final msg = body['message'] ?? body['error'];
        if (msg is String) detail = msg;
      }
    } catch (_) {}
    final text = detail.trim();
    if (text.isNotEmpty) return text;
    if (response.statusCode == 401 || response.statusCode == 403) {
      return 'Доступ запрещён.';
    }
    return 'Ошибка сервера ${response.statusCode}.';
  }

  String _workerNetworkError(Object e) {
    if (e is TimeoutException) {
      return 'Сервер не отвечает (таймаут). Проверьте интернет.';
    }
    return 'Нет подключения к серверу. Проверьте интернет.';
  }

  Map<String, dynamic>? _decodeJson(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  String _httpError(http.Response response) {
    String detail = '';
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is Map<String, dynamic>) {
        detail = (body['message'] as String?) ?? '';
      }
    } catch (_) {}
    if (response.statusCode == 401 || response.statusCode == 403) {
      return 'Supabase отклонил запрос или доступ запрещён. $detail';
    }
    return 'Ошибка Supabase ${response.statusCode}. $detail';
  }

  String _networkError(Object e) {
    if (e is TimeoutException) {
      return 'Supabase не отвечает (таймаут). Проверьте интернет.';
    }
    if (e is SocketException) {
      return 'Нет подключения к Supabase. Проверьте интернет.';
    }
    return 'Нет подключения к Supabase. Проверьте интернет.';
  }

  // ---------- Чистые функции (тестируемые без сети) ----------

  /// Остаток дней триала на момент [now]: никогда не меньше 0.
  /// Старт в будущем (расхождение часов) считается полным триалом.
  static int trialDaysLeftAt(DateTime? startedAt,
      {DateTime? now, int trialDays = defaultTrialDays}) {
    if (startedAt == null) return 0;
    final ref = now ?? DateTime.now();
    final elapsedDays = ref.difference(startedAt).inDays;
    if (elapsedDays <= 0) return trialDays;
    final left = trialDays - elapsedDays;
    return left < 0 ? 0 : left;
  }

  /// Декодирует payload JWT (base64url) без проверки подписи.
  /// При ошибке или не-JWT возвращает null.
  static Map<String, dynamic>? decodeJwtPayload(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    var payload = parts[1].replaceAll('-', '+').replaceAll('_', '/');
    final remainder = payload.length % 4;
    if (remainder == 1) return null;
    if (remainder > 0) payload = payload.padRight(payload.length + (4 - remainder), '=');
    try {
      final decoded = utf8.decode(base64.decode(payload));
      final json = jsonDecode(decoded);
      return json is Map<String, dynamic> ? json : null;
    } catch (_) {
      return null;
    }
  }

}

/// Разобранные данные сессии из ответа Supabase Auth.
class _SessionData {
  const _SessionData({
    required this.token,
    required this.email,
    required this.refreshToken,
    required this.userId,
    required this.expiresAt,
    this.deviceId,
    this.subscription,
  });

  final String token;
  final String email;
  final String? refreshToken;
  final String? userId;
  final DateTime? expiresAt;
  final String? deviceId;
  final SubscriptionInfo? subscription;
}