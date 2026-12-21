import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/database_service.dart';
import 'auth_service.dart';
import 'http_retry.dart';
import 'keys_service.dart';

/// Результат операции синхронизации для показа в UI.
class SyncResult {
  const SyncResult(this.ok, this.message);
  final bool ok;
  final String message;
}

/// Результат авторизованного запроса: ответ или ошибка истекшей сессии.
class _AuthorizedResult {
  const _AuthorizedResult.response(this.response) : error = null;
  const _AuthorizedResult.sessionExpired(this.error) : response = null;

  final http.Response? response;
  final String? error;
}

/// Облачная синхронизация через Supabase (таблица chef_sync_data).
/// Строка принадлежит аккаунту Supabase Auth: user_id (id = user_id),
/// payload (jsonb со всеми данными), updated_at.
/// Автосинхронизация: при включенном флаге загрузки локальных изменений
/// с задержкой и синхронизация при старте приложения.
class SyncService extends ChangeNotifier {
  SyncService({
    http.Client? client,
    AuthService? auth,
    String? supabaseUrl,
    String? supabaseKey,
  })  : // Приватные named-параметры недоступны из тестов, поэтому имена открытые.
        // ignore: prefer_initializing_formals
        _client = client,
        _auth = auth ?? AuthService.instance,
        // ignore: prefer_initializing_formals
        _supabaseUrl = supabaseUrl,
        // ignore: prefer_initializing_formals
        _supabaseKey = supabaseKey;

  static final SyncService instance = SyncService();

  static const _table = 'chef_sync_data';
  static const _autoDelay = Duration(seconds: 8);
  static const _timeout = Duration(seconds: 30);
  static const _sessionExpiredMessage =
      'Сессия истекла — войдите в аккаунт заново.';
  static const _corruptedFormatMessage =
      'В облаке поврежденный формат данных.';

  /// SQL для создания/миграции таблицы (показывается в настройках).
  static const createTableSql = '''
create table if not exists public.chef_sync_data (
  id text primary key,
  user_id uuid references auth.users(id) on delete cascade,
  payload jsonb,
  updated_at timestamptz
);
alter table public.chef_sync_data
  add column if not exists user_id uuid references auth.users(id) on delete cascade;
create unique index if not exists chef_sync_data_user_id_key
  on public.chef_sync_data (user_id);
alter table public.chef_sync_data enable row level security;
drop policy if exists "anon full access" on public.chef_sync_data;
drop policy if exists "owner full access" on public.chef_sync_data;
create policy "owner full access" on public.chef_sync_data
  for all to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);
grant select, insert, update, delete on table public.chef_sync_data to authenticated;
''';

  final http.Client? _client;
  final AuthService _auth;
  final String? _supabaseUrl;
  final String? _supabaseKey;

  bool _busy = false;
  bool get busy => _busy;

  String? _lastError;
  String? get lastError => _lastError;

  DateTime? get lastSyncAt => DatabaseService.instance.getSettings().lastSyncAt;

  String? get _url {
    final raw = (_supabaseUrl ?? KeysService.instance.supabaseUrl)?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.replaceAll(RegExp(r'/+$'), '');
  }

  String? get _key {
    final raw = (_supabaseKey ?? KeysService.instance.supabaseKey)?.trim();
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  bool get _hasSupabaseConfig => _url != null && _key != null;

  bool get isConfigured =>
      _hasSupabaseConfig && _auth.isLoggedIn && _auth.userId != null;

  Timer? _autoTimer;
  bool _applyingRemote = false;
  bool _started = false;
  bool _disposed = false;
  bool _pendingUpload = false;
  bool _pendingSync = false;
  String? _lastUserId;

  void _emit() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Запуск автосинхронизации (вызывается из main после инициализации БД).
  void start() {
    if (_started || _disposed) return;
    _started = true;
    DatabaseService.instance.addListener(_onLocalChanged);
    _auth.statusNotifier.addListener(_onAuthStatusChanged);
    _lastUserId = _auth.isLoggedIn ? _auth.userId : null;
    final settings = DatabaseService.instance.getSettings();
    if (settings.syncEnabled && isConfigured) {
      unawaited(syncNow(silent: true));
    }
  }

  void _onLocalChanged() {
    if (_disposed || _applyingRemote) return;
    if (_busy) {
      // Локальные изменения во время активной синхронизации не теряем:
      // запоминаем необходимость повторной загрузки.
      _pendingUpload = true;
      return;
    }
    final settings = DatabaseService.instance.getSettings();
    if (!settings.syncEnabled) {
      _autoTimer?.cancel();
      _autoTimer = null;
      return;
    }
    if (!isConfigured) return;
    _autoTimer?.cancel();
    _autoTimer = Timer(_autoDelay, () {
      _autoTimer = null;
      if (_disposed) return;
      final current = DatabaseService.instance.getSettings();
      if (!current.syncEnabled) return;
      unawaited(upload(silent: true));
    });
  }

  /// Реакция только на смену userId: вход/смена аккаунта — однократная
  /// тихая синхронизация независимо от syncEnabled; выход — отмена таймера.
  void _onAuthStatusChanged() {
    if (_disposed) return;
    final current = _auth.isLoggedIn ? _auth.userId : null;
    if (current == _lastUserId) return;
    _lastUserId = current;
    _autoTimer?.cancel();
    _autoTimer = null;
    if (current == null) return;
    if (isConfigured) {
      unawaited(syncNow(silent: true));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _autoTimer?.cancel();
    _autoTimer = null;
    _pendingUpload = false;
    _pendingSync = false;
    DatabaseService.instance.removeListener(_onLocalChanged);
    _auth.statusNotifier.removeListener(_onAuthStatusChanged);
    _started = false;
    _lastUserId = null;
    super.dispose();
  }

  /// Полная синхронизация: скачать удаленные изменения, затем загрузить свои.
  Future<SyncResult> syncNow({bool silent = false}) async {
    if (_disposed) {
      return const SyncResult(false, 'Сервис синхронизации остановлен.');
    }
    if (_busy) {
      _pendingSync = true;
      return const SyncResult(false, 'Синхронизация уже выполняется…');
    }
    final down = await download(silent: silent);
    if (!down.ok) return down;
    return _upload(silent: silent, requireEnabled: false);
  }

  /// Загрузка всех локальных данных в облако (upsert по user_id аккаунта).
  Future<SyncResult> upload({bool silent = false}) =>
      _upload(silent: silent, requireEnabled: true);

  Future<SyncResult> _upload({
    required bool silent,
    required bool requireEnabled,
  }) async {
    final guard = _begin(silent, requireSyncEnabled: requireEnabled);
    if (guard != null) return guard;
    try {
      final url = _url!;
      final key = _key!;
      final userId = _auth.userId!;
      final payload = DatabaseService.instance.exportAll();
      final now = DateTime.now().toUtc();
      payload['syncedAt'] = now.toIso8601String();
      final uri = Uri.parse('$url/rest/v1/$_table?on_conflict=user_id');
      final body = jsonEncode({
        'id': userId,
        'user_id': userId,
        'payload': payload,
        'updated_at': now.toIso8601String(),
      });
      final result = await _sendAuthorized(
        key: key,
        label: 'Supabase upload',
        prefer: 'resolution=merge-duplicates,return=minimal',
        send: (headers) => _post(uri, headers, body),
      );
      if (result.error != null) return _fail(result.error!);
      final response = result.response!;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return _fail(_httpError(response));
      }
      await _markSynced();
      return const SyncResult(true, 'Данные загружены в облако');
    } catch (e) {
      return _fail(_networkError(e));
    } finally {
      _end();
    }
  }

  /// Скачивание данных из облака и слияние с локальной базой
  /// (применяются записи, которые новее локальных).
  Future<SyncResult> download({bool silent = false}) async {
    final guard = _begin(silent);
    if (guard != null) return guard;
    try {
      final url = _url!;
      final key = _key!;
      final userId = _auth.userId!;
      final encodedId = Uri.encodeComponent(userId);
      final uri = Uri.parse(
        '$url/rest/v1/$_table?user_id=eq.$encodedId&select=payload,updated_at',
      );
      final result = await _sendAuthorized(
        key: key,
        label: 'Supabase download',
        send: (headers) => _get(uri, headers),
      );
      if (result.error != null) return _fail(result.error!);
      final response = result.response!;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return _fail(_httpError(response));
      }
      final Map<String, dynamic> payload;
      try {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is! List) {
          return _fail(_corruptedFormatMessage);
        }
        if (decoded.isEmpty) {
          final account = _auth.userEmail ?? userId;
          return SyncResult(
            true,
            'В облаке пока нет данных для аккаунта $account. '
            'Локальные данные будут загружены в облако.',
          );
        }
        final first = decoded.first;
        if (first is! Map) {
          return _fail(_corruptedFormatMessage);
        }
        final rawPayload = first['payload'];
        if (rawPayload is! Map) {
          return _fail(_corruptedFormatMessage);
        }
        final map = <String, dynamic>{};
        for (final entry in rawPayload.entries) {
          if (entry.key is! String) {
            return _fail(_corruptedFormatMessage);
          }
          map[entry.key as String] = entry.value;
        }
        payload = map;
      } catch (_) {
        // Ошибка декодирования/формата — не сетевая ошибка.
        return _fail(_corruptedFormatMessage);
      }
      _applyingRemote = true;
      final int applied;
      try {
        applied = await DatabaseService.instance.mergeAll(payload);
      } catch (_) {
        return _fail('Не удалось применить данные из облака.');
      }
      await _markSynced();
      return SyncResult(true, 'Скачано из облака, применено записей: $applied');
    } catch (e) {
      return _fail(_networkError(e));
    } finally {
      _applyingRemote = false;
      _end();
    }
  }

  // ---------- Внутреннее ----------

  SyncResult? _begin(bool silent, {bool requireSyncEnabled = false}) {
    if (_disposed) {
      return const SyncResult(false, 'Сервис синхронизации остановлен.');
    }
    if (_busy) return const SyncResult(false, 'Синхронизация уже выполняется…');
    if (!_hasSupabaseConfig) {
      return const SyncResult(
        false,
        'Supabase не настроен: проверьте SUPABASE_URL и SUPABASE_ANON_KEY в .env.',
      );
    }
    if (!_auth.isLoggedIn || _auth.userId == null) {
      return const SyncResult(
        false,
        'Синхронизация привязана к аккаунту: войдите в аккаунт в настройках.',
      );
    }
    if (requireSyncEnabled &&
        !DatabaseService.instance.getSettings().syncEnabled) {
      return const SyncResult(
        false,
        'Синхронизация выключена в настройках.',
      );
    }
    _busy = true;
    _lastError = null;
    if (!silent) _emit();
    return null;
  }

  void _end() {
    _busy = false;
    _emit();
    if (_disposed) return;
    if (_pendingSync) {
      // Выход из аккаунта не запускает синхронизацию; флаг остаётся
      // до следующего реального запуска или dispose.
      if (!isConfigured) return;
      _pendingSync = false;
      unawaited(syncNow(silent: true));
      return;
    }
    if (!_pendingUpload) return;
    if (!_started) return;
    final settings = DatabaseService.instance.getSettings();
    if (!settings.syncEnabled || !isConfigured) return;
    _pendingUpload = false;
    unawaited(upload(silent: true));
  }

  SyncResult _fail(String message) {
    _lastError = message;
    return SyncResult(false, message);
  }

  Future<void> _markSynced() async {
    final db = DatabaseService.instance;
    final settings = db.getSettings()..lastSyncAt = DateTime.now();
    final wasApplying = _applyingRemote;
    _applyingRemote = true;
    try {
      // Служебная отметка синхронизации не должна менять пользовательский
      // updatedAt настроек и вызывать ложную повторную загрузку.
      await db.saveSettings(settings, touch: false);
    } finally {
      _applyingRemote = wasApplying;
    }
  }

  /// Запрос с access-токеном аккаунта: продление до запроса, при 401 —
  /// принудительное обновление токена и ровно один повтор.
  Future<_AuthorizedResult> _sendAuthorized({
    required String key,
    required String label,
    required Future<http.Response> Function(Map<String, String> headers) send,
    String? prefer,
  }) async {
    Future<http.Response> run(String token) {
      return HttpRetry.send(
        () => send(_headers(key, token, prefer: prefer)).timeout(_timeout),
        label: label,
      );
    }

    final fresh = await _auth.ensureFreshAccessToken();
    if (!fresh) return const _AuthorizedResult.sessionExpired(_sessionExpiredMessage);
    var token = _auth.accessToken;
    if (token == null || token.isEmpty) {
      return const _AuthorizedResult.sessionExpired(_sessionExpiredMessage);
    }
    var response = await run(token);
    if (response.statusCode == 401) {
      final refreshed = await _auth.ensureFreshAccessToken(force: true);
      if (!refreshed) {
        return const _AuthorizedResult.sessionExpired(_sessionExpiredMessage);
      }
      token = _auth.accessToken;
      if (token == null || token.isEmpty) {
        return const _AuthorizedResult.sessionExpired(_sessionExpiredMessage);
      }
      response = await run(token);
      if (response.statusCode == 401 || response.statusCode == 403) {
        return const _AuthorizedResult.sessionExpired(_sessionExpiredMessage);
      }
    }
    return _AuthorizedResult.response(response);
  }

  Future<http.Response> _post(
    Uri uri,
    Map<String, String> headers,
    String body,
  ) {
    final client = _client;
    if (client != null) return client.post(uri, headers: headers, body: body);
    return http.post(uri, headers: headers, body: body);
  }

  Future<http.Response> _get(Uri uri, Map<String, String> headers) {
    final client = _client;
    if (client != null) return client.get(uri, headers: headers);
    return http.get(uri, headers: headers);
  }

  Map<String, String> _headers(String key, String token, {String? prefer}) => {
        'apikey': key,
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
        'Prefer': ?prefer,
      };

  String _httpError(http.Response response) {
    String detail = '';
    String code = '';
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      detail = (body['message'] as String?) ?? '';
      code = (body['code'] as String?) ?? '';
    } catch (_) {}
    if (code == 'PGRST205' || response.statusCode == 404) {
      return 'Таблица chef_sync_data не найдена в Supabase. '
          'Создайте ее SQL-запросом из кнопки «SQL таблицы».';
    }
    if (code == '42703' ||
        code == 'PGRST204' ||
        (response.statusCode == 400 &&
            detail.contains('user_id') &&
            detail.contains('does not exist'))) {
      return 'Таблица chef_sync_data в Supabase устарела: нет колонки user_id. '
          'Откройте «SQL таблицы» и один раз выполните SQL в Supabase SQL Editor.';
    }
    if (response.statusCode == 401) {
      return _sessionExpiredMessage;
    }
    if (response.statusCode == 403) {
      return 'Supabase отклонил ключ или доступ запрещен (RLS). $detail';
    }
    return 'Ошибка Supabase ${response.statusCode}. $detail';
  }

  String _networkError(Object e) {
    if (e is TimeoutException) return 'Supabase не отвечает (таймаут). Проверьте интернет.';
    return 'Нет подключения к Supabase. Проверьте интернет и URL в .env.';
  }
}
