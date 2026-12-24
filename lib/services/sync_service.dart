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

/// Результат авторизованного запроса: ответ или ошибка (сеть/сессия).
class _AuthorizedResult {
  const _AuthorizedResult.response(this.response) : error = null;
  const _AuthorizedResult.failure(this.error) : response = null;

  final http.Response? response;
  final String? error;
}

/// Результат чтения строки синхронизации из Supabase.
class _ServerRead {
  const _ServerRead({
    this.payload = const <String, dynamic>{},
    this.rowExists = false,
    this.error,
  });

  final Map<String, dynamic> payload;
  final bool rowExists;
  final String? error;
}

/// Результат запроса к Worker `/v1/sync` (merge или pull).
class _WorkerResult {
  const _WorkerResult({
    this.payload = const <String, dynamic>{},
    this.cursor,
    this.error,
    this.rpcMissing = false,
  });

  final Map<String, dynamic> payload;
  final DateTime? cursor;
  final String? error;
  final bool rpcMissing;
}

/// Облачная синхронизация через Supabase (таблица chef_sync_data).
/// Строка принадлежит аккаунту Supabase Auth: user_id (id = user_id),
/// payload (jsonb со всеми данными), updated_at.
/// Дельта-синхронизация: отправляются только изменённые записи (и tombstone-и)
/// с последнего курсора, перед записью выполняется LWW-слияние по updatedAt.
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
  static const _refreshNetworkMessage =
      'Не удалось обновить сессию: нет подключения к интернету. Повторите позже.';
  static const _corruptedFormatMessage =
      'В облаке поврежденный формат данных.';
  static const _listKeys = [
    'products',
    'recipes',
    'orders',
    'menu_templates',
    'ingredient_aliases',
    'priceHistory',
    'inventoryItems',
    'stockMovements',
  ];

  /// Ключи коллекций, которые синхронизируются и присутствуют в payload.
  @visibleForTesting
  static List<String> get syncListKeysForTest => _listKeys;

  /// Тестовый доступ к проверке наличия изменений в дельте.
  @visibleForTesting
  static bool deltaHasChangesForTest(Map<String, dynamic> delta) =>
      _deltaHasChanges(delta);

  /// Тестовый доступ к LWW-слиянию payload.
  @visibleForTesting
  static Map<String, dynamic> mergePayloadsForTest(
    Map<String, dynamic> server,
    Map<String, dynamic> localDelta,
  ) =>
      _mergePayloads(server, localDelta);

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

  /// Полная синхронизация: забрать изменения облака, применить LWW-слияние
  /// и отправить локальную дельту (без перезаписи более новых данных).
  Future<SyncResult> syncNow({bool silent = false}) async {
    if (_disposed) {
      return const SyncResult(false, 'Сервис синхронизации остановлен.');
    }
    if (_busy) {
      _pendingSync = true;
      return const SyncResult(false, 'Синхронизация уже выполняется…');
    }
    return _upload(silent: silent, requireEnabled: false);
  }

  /// Загрузка локальных изменений (дельта) в облако с LWW-слиянием.
  Future<SyncResult> upload({bool silent = false}) =>
      _upload(silent: silent, requireEnabled: true);

  Future<SyncResult> _upload({
    required bool silent,
    required bool requireEnabled,
  }) async {
    final guard = _begin(silent, requireSyncEnabled: requireEnabled);
    if (guard != null) return guard;
    try {
      final db = DatabaseService.instance;
      final url = _url!;
      final key = _key!;
      final userId = _auth.userId!;
      final syncStartedAt = DateTime.now().toUtc();

      final workerUrl = KeysService.instance.syncWorkerUrl;
      if (workerUrl.isEmpty) {
        return await _uploadLegacy(db, url, key, userId, syncStartedAt);
      }

      // Серверный LWW-merge через Worker; старый путь — только как fallback.
      var res = await _workerMerge(db, workerUrl, userId);
      if (res.rpcMissing) {
        return await _uploadLegacy(db, url, key, userId, syncStartedAt);
      }
      if (res.error == null &&
          res.payload.isEmpty &&
          db.getSyncCursor() != null &&
          db.hasLocalData()) {
        // B9: облако пустое, а курсор остался от прошлой синхронизации —
        // выгружаем полный экспорт, иначе старые записи не попадут в облако.
        res = await _workerMerge(db, workerUrl, userId, fullUpload: true);
        if (res.rpcMissing) {
          return await _uploadLegacy(db, url, key, userId, syncStartedAt);
        }
      }
      if (res.error != null) return _fail(res.error!);

      if (res.payload.isNotEmpty) {
        try {
          await _applyRemote(res.payload);
        } catch (_) {
          return _fail('Не удалось применить данные из облака.');
        }
      }
      await db.saveSyncCursor(res.cursor ?? syncStartedAt);
      await _markSynced();
      _auth.reportOnline();
      return const SyncResult(true, 'Данные синхронизированы');
    } catch (e) {
      return _fail(_networkError(e));
    } finally {
      _end();
    }
  }

  /// Старый путь синхронизации (read → merge → upsert в PostgREST).
  /// Используется только как fallback, когда серверный merge недоступен.
  Future<SyncResult> _uploadLegacy(
    DatabaseService db,
    String url,
    String key,
    String userId,
    DateTime syncStartedAt,
  ) async {
    try {
      // 1. Читаем текущее состояние облака.
      final read = await _readPayload(url: url, key: key, userId: userId);
      if (read.error != null) return _fail(read.error!);
      final serverPayload = read.payload;

      // 2. Собираем локальную дельту до применения чужих данных, чтобы в неё
      // не попали только что скачанные записи.
      final cursor = db.getSyncCursor();
      var delta = db.exportDelta(since: cursor, includeLocalOnly: false);
      if (serverPayload.isEmpty &&
          (cursor != null || !_deltaHasChanges(delta)) &&
          db.hasLocalData()) {
        // B9: облако пустое, а локальные данные есть — выгружаем всё,
        // даже если курсор остался от прошлой синхронизации.
        delta = db.exportDelta(includeLocalOnly: false);
      }
      final hasLocalChanges = _deltaHasChanges(delta);

      if (!hasLocalChanges) {
        if (serverPayload.isNotEmpty) {
          try {
            await _applyRemote(serverPayload);
          } catch (_) {
            return _fail('Не удалось применить данные из облака.');
          }
        }
        await db.saveSyncCursor(syncStartedAt);
        await _markSynced();
        _auth.reportOnline();
        return const SyncResult(true, 'Данные синхронизированы');
      }

      // 3. Серверное состояние + дельта сливаются построчно (LWW).
      var merged = _mergePayloads(serverPayload, delta);
      merged = _limitSyncPayload(merged);
      merged['syncedAt'] = DateTime.now().toUtc().toIso8601String();
      final writeError =
          await _writePayload(url, key, userId, merged);
      if (writeError != null) return _fail(writeError);

      // 4. Локальные данные меняем только после успешной записи в облако:
      // при сбое upsert откат не нужен, курсор не сдвигается.
      if (serverPayload.isNotEmpty) {
        try {
          await _applyRemote(serverPayload);
        } catch (_) {
          // Облако уже содержит merged; курсор не двигаем, повторный синк
          // восстановит локальное состояние из облака.
          return _fail('Не удалось применить данные из облака.');
        }
      }

      await db.saveSyncCursor(syncStartedAt);
      await _markSynced();
      _auth.reportOnline();
      return const SyncResult(true, 'Данные загружены в облако');
    } catch (e) {
      return _fail(_networkError(e));
    }
  }

  /// Скачивание данных из облака и слияние с локальной базой
  /// (применяются записи, которые новее локальных).
  /// При пустом облаке и наличии локальных данных выполняется первичная
  /// выгрузка local → cloud (B9).
  Future<SyncResult> download({bool silent = false}) async {
    final guard = _begin(silent);
    if (guard != null) return guard;
    try {
      final db = DatabaseService.instance;
      final url = _url!;
      final key = _key!;
      final userId = _auth.userId!;
      final syncStartedAt = DateTime.now().toUtc();

      final workerUrl = KeysService.instance.syncWorkerUrl;
      if (workerUrl.isEmpty) {
        return await _downloadLegacy(
          db,
          url,
          key,
          userId,
          syncStartedAt,
        );
      }

      final res = await _workerPull(workerUrl, userId);
      if (res.rpcMissing) {
        return await _downloadLegacy(
          db,
          url,
          key,
          userId,
          syncStartedAt,
        );
      }
      if (res.error != null) return _fail(res.error!);

      if (res.payload.isNotEmpty) {
        final int applied;
        try {
          applied = await _applyRemote(res.payload);
        } catch (_) {
          return _fail('Не удалось применить данные из облака.');
        }
        await db.saveSyncCursor(res.cursor ?? syncStartedAt);
        await _markSynced();
        _auth.reportOnline();
        return SyncResult(
          true,
          'Скачано из облака, применено записей: $applied',
        );
      }

      final account = _auth.userEmail ?? userId;
      if (!db.hasLocalData()) {
        return SyncResult(
          true,
          'В облаке пока нет данных для аккаунта $account. '
          'Локальные данные будут загружены в облако.',
        );
      }
      // B9: первичная выгрузка локальных данных тем же POST-merge.
      // Облако пустое — отправляем полный экспорт, а не дельту по курсору.
      final merge = await _workerMerge(
        db,
        workerUrl,
        userId,
        fullUpload: true,
      );
      if (merge.rpcMissing) {
        return await _downloadLegacy(
          db,
          url,
          key,
          userId,
          syncStartedAt,
        );
      }
      if (merge.error != null) return _fail(merge.error!);
      if (merge.payload.isNotEmpty) {
        try {
          await _applyRemote(merge.payload);
        } catch (_) {
          return _fail('Не удалось применить данные из облака.');
        }
      }
      await db.saveSyncCursor(merge.cursor ?? syncStartedAt);
      await _markSynced();
      _auth.reportOnline();
      return SyncResult(
        true,
        'В облаке пока нет данных для аккаунта $account. '
        'Локальные данные загружены в облако.',
      );
    } catch (e) {
      return _fail(_networkError(e));
    } finally {
      _end();
    }
  }

  /// Старый путь скачивания (read → upsert при пустом облаке / merge).
  /// Используется только как fallback, когда серверный merge недоступен.
  Future<SyncResult> _downloadLegacy(
    DatabaseService db,
    String url,
    String key,
    String userId,
    DateTime syncStartedAt,
  ) async {
    try {
      final read = await _readPayload(url: url, key: key, userId: userId);
      if (read.error != null) return _fail(read.error!);

      if (!read.rowExists || read.payload.isEmpty) {
        final account = _auth.userEmail ?? userId;
        if (!db.hasLocalData()) {
          return SyncResult(
            true,
            'В облаке пока нет данных для аккаунта $account. '
            'Локальные данные будут загружены в облако.',
          );
        }
        // B9: первичная выгрузка локальных данных в пустое облако.
        final payload = _limitSyncPayload(db.exportAll(includeLocalOnly: false));
        payload['syncedAt'] = DateTime.now().toUtc().toIso8601String();
        final writeError = await _writePayload(url, key, userId, payload);
        if (writeError != null) return _fail(writeError);
        await db.saveSyncCursor(syncStartedAt);
        await _markSynced();
        _auth.reportOnline();
        return SyncResult(
          true,
          'В облаке пока нет данных для аккаунта $account. '
          'Локальные данные загружены в облако.',
        );
      }

      final int applied;
      try {
        applied = await _applyRemote(read.payload);
      } catch (_) {
        return _fail('Не удалось применить данные из облака.');
      }
      await db.saveSyncCursor(syncStartedAt);
      await _markSynced();
      _auth.reportOnline();
      return SyncResult(true, 'Скачано из облака, применено записей: $applied');
    } catch (e) {
      return _fail(_networkError(e));
    }
  }

  // ---------- Worker /v1/sync ----------

  Future<_WorkerResult> _workerMerge(
    DatabaseService db,
    String workerUrl,
    String userId, {
    bool fullUpload = false,
  }) async {
    // При первичной выгрузке в пустое облако шлём полный экспорт и нулевой
    // курсор, иначе записи старше сохранённого курсора не попадут в облако.
    final cursor = fullUpload ? null : db.getSyncCursor();
    final rawDelta = fullUpload
        ? db.exportDelta(includeLocalOnly: false)
        : db.exportDelta(since: cursor, includeLocalOnly: false);
    final delta = _limitSyncPayload(rawDelta);
    final body = jsonEncode({
      'delta': delta,
      'cursor': cursor?.toUtc().toIso8601String(),
    });
    final uri = Uri.parse('$workerUrl/v1/sync');
    final result = await _sendToWorker(
      label: 'Worker sync merge',
      retryable: false,
      send: (headers) => _post(uri, headers, body),
    );
    if (result.error != null) return _WorkerResult(error: result.error);
    final response = result.response!;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return _workerError(response);
    }
    return _parseWorkerPayload(response);
  }

  Future<_WorkerResult> _workerPull(String workerUrl, String userId) async {
    final uri = Uri.parse('$workerUrl/v1/sync');
    final result = await _sendToWorker(
      label: 'Worker sync pull',
      retryable: true,
      send: (headers) => _get(uri, headers),
    );
    if (result.error != null) return _WorkerResult(error: result.error);
    final response = result.response!;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return _workerError(response);
    }
    return _parseWorkerPayload(response);
  }

  _WorkerResult _parseWorkerPayload(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final map = _toStringMap(decoded);
      if (map == null) {
        return const _WorkerResult(error: _corruptedFormatMessage);
      }
      final payload =
          _toStringMap(map['payload']) ?? const <String, dynamic>{};
      final rawCursor = map['cursor'];
      final cursor = rawCursor is String
          ? DatabaseService.parseUtcDate(rawCursor)
          : null;
      return _WorkerResult(payload: payload, cursor: cursor);
    } catch (_) {
      return const _WorkerResult(error: _corruptedFormatMessage);
    }
  }

  _WorkerResult _workerError(http.Response response) {
    var error = '';
    var detail = '';
    var code = '';
    try {
      final map = _toStringMap(jsonDecode(utf8.decode(response.bodyBytes)));
      if (map != null) {
        if (map['error'] is String) error = map['error'] as String;
        if (map['message'] is String) detail = map['message'] as String;
        if (map['code'] is String) code = map['code'] as String;
      }
    } catch (_) {}

    if (response.statusCode == 404 || code == 'SYNC_RPC_MISSING') {
      return const _WorkerResult(rpcMissing: true);
    }
    if (code == 'WORKER_MISCONFIGURED') {
      final text = detail.isNotEmpty ? detail : error;
      return _WorkerResult(
        error: text.isEmpty
            ? 'Сервер синхронизации настроен неверно. Проверьте настройки Worker.'
            : 'Сервер синхронизации настроен неверно. $text',
      );
    }
    if (response.statusCode == 401) {
      return const _WorkerResult(error: _sessionExpiredMessage);
    }
    if (response.statusCode == 429) {
      final raw = response.headers['retry-after'];
      final seconds = int.tryParse(raw?.trim() ?? '') ?? 60;
      return _WorkerResult(
        error:
            'Слишком много запросов синхронизации. Повторите через $seconds с.',
      );
    }
    if (response.statusCode == 413 || response.statusCode == 400) {
      return const _WorkerResult(
        error: 'Неверный формат данных для синхронизации.',
      );
    }
    if (response.statusCode == 504) {
      return const _WorkerResult(
        error: 'Сервер синхронизации не отвечает (таймаут). Повторите позже.',
      );
    }
    return _WorkerResult(
      error: 'Сервер синхронизации недоступен (${response.statusCode}). '
          'Повторите позже.',
    );
  }

  // ---------- Чтение/запись облака ----------

  Future<_ServerRead> _readPayload({
    required String url,
    required String key,
    required String userId,
  }) async {
    final encodedId = Uri.encodeComponent(userId);
    final uri = Uri.parse(
      '$url/rest/v1/$_table?user_id=eq.$encodedId&select=payload,updated_at',
    );
    final result = await _sendAuthorized(
      key: key,
      label: 'Supabase download',
      retryable: true,
      send: (headers) => _get(uri, headers),
    );
    if (result.error != null) return _ServerRead(error: result.error);
    final response = result.response!;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return _ServerRead(error: _httpError(response));
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! List) {
        return const _ServerRead(error: _corruptedFormatMessage);
      }
      if (decoded.isEmpty) return const _ServerRead();
      final first = decoded.first;
      if (first is! Map) {
        return const _ServerRead(error: _corruptedFormatMessage);
      }
      final rawPayload = first['payload'];
      if (rawPayload is! Map) {
        return const _ServerRead(error: _corruptedFormatMessage);
      }
      final map = <String, dynamic>{};
      for (final entry in rawPayload.entries) {
        if (entry.key is! String) {
          return const _ServerRead(error: _corruptedFormatMessage);
        }
        map[entry.key as String] = entry.value;
      }
      return _ServerRead(payload: map, rowExists: true);
    } catch (_) {
      // Ошибка декодирования/формата — не сетевая ошибка.
      return const _ServerRead(error: _corruptedFormatMessage);
    }
  }

  Future<String?> _writePayload(
    String url,
    String key,
    String userId,
    Map<String, dynamic> payload,
  ) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final uri = Uri.parse('$url/rest/v1/$_table?on_conflict=user_id');
    final body = jsonEncode({
      'id': userId,
      'user_id': userId,
      'payload': payload,
      'updated_at': now,
    });
    final result = await _sendAuthorized(
      key: key,
      label: 'Supabase upload',
      retryable: false,
      prefer: 'resolution=merge-duplicates,return=minimal',
      send: (headers) => _post(uri, headers, body),
    );
    if (result.error != null) return result.error;
    final response = result.response!;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return _httpError(response);
    }
    return null;
  }

  Future<int> _applyRemote(Map<String, dynamic> payload) async {
    final wasApplying = _applyingRemote;
    _applyingRemote = true;
    try {
      return await DatabaseService.instance.mergeAll(payload);
    } finally {
      _applyingRemote = wasApplying;
    }
  }

  // ---------- LWW-слияние payload (server + локальная дельта) ----------

  static bool _deltaHasChanges(Map<String, dynamic> delta) {
    for (final key in _listKeys) {
      final value = delta[key];
      if (value is List && value.isNotEmpty) return true;
    }
    return delta['settings'] is Map;
  }

  static Map<String, dynamic>? _toStringMap(Object? raw) {
    if (raw is! Map) return null;
    final result = <String, dynamic>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (key is! String) return null;
      result[key] = entry.value;
    }
    return result;
  }

  static DateTime? _entryTimestamp(Map<String, dynamic> entry) {
    final deleted = DatabaseService.parseUtcDate(entry['deletedAt']);
    final updated = DatabaseService.parseUtcDate(entry['updatedAt']);
    if (deleted != null && updated != null) {
      return deleted.isAfter(updated) ? deleted : updated;
    }
    return deleted ?? updated;
  }

  static bool _isEntryDeleted(Map<String, dynamic> entry) {
    final raw = entry['deletedAt'];
    return raw != null && raw.toString().isNotEmpty;
  }

  /// Более новая метка побеждает; при равенстве tombstone приоритетнее.
  static bool _isNewerEntry(
    Map<String, dynamic> candidate,
    Map<String, dynamic> existing,
  ) {
    final candidateTs = _entryTimestamp(candidate);
    final existingTs = _entryTimestamp(existing);
    if (candidateTs != null && existingTs != null) {
      if (candidateTs.isAfter(existingTs)) return true;
      if (candidateTs.isBefore(existingTs)) return false;
      return _isEntryDeleted(candidate) && !_isEntryDeleted(existing);
    }
    if (candidateTs != null) return true;
    if (existingTs != null) return false;
    return _isEntryDeleted(candidate) && !_isEntryDeleted(existing);
  }

  static Map<String, dynamic>? _pickNewerSettings(
    Map<String, dynamic>? remote,
    Map<String, dynamic>? local,
  ) {
    if (remote == null && local == null) return null;
    if (remote == null) return Map<String, dynamic>.from(local!);
    if (local == null) return Map<String, dynamic>.from(remote);
    final remoteTs = DatabaseService.parseUtcDate(remote['updatedAt']);
    final localTs = DatabaseService.parseUtcDate(local['updatedAt']);
    if (localTs == null) return Map<String, dynamic>.from(remote);
    if (remoteTs == null) return Map<String, dynamic>.from(local);
    return localTs.isAfter(remoteTs) || localTs.isAtSameMomentAs(remoteTs)
        ? Map<String, dynamic>.from(local)
        : Map<String, dynamic>.from(remote);
  }

  /// Построчный server-side merge по updatedAt (LWW) без потери чужих правок.
  static Map<String, dynamic> _mergePayloads(
    Map<String, dynamic> server,
    Map<String, dynamic> localDelta,
  ) {
    final result = <String, dynamic>{};
    for (final key in _listKeys) {
      final byId = <String, Map<String, dynamic>>{};
      for (final source in [server[key], localDelta[key]]) {
        if (source is! List) continue;
        for (final raw in source) {
          final entry = _toStringMap(raw);
          if (entry == null) continue;
          final id = entry['id'];
          if (id is! String || id.isEmpty) continue;
          final existing = byId[id];
          if (existing == null || _isNewerEntry(entry, existing)) {
            byId[id] = entry;
          }
        }
      }
      result[key] = byId.values.toList();
    }
    final remoteSettings = _toStringMap(server['settings']);
    final localSettings = _toStringMap(localDelta['settings']);
    final chosen = _pickNewerSettings(remoteSettings, localSettings);
    if (chosen != null) {
      // syncEnabled — локальная настройка устройства, в облако не пишется.
      chosen.remove('syncEnabled');
      result['settings'] = chosen;
    }
    return result;
  }

  // ---------- Лимит размера sync-payload (~2 МБ) ----------

  /// Максимальный размер исходящего payload синхронизации в байтах.
  static const _maxSyncPayloadBytes = 2 * 1024 * 1024;

  /// Тестовый доступ к лимиту payload.
  @visibleForTesting
  static int get maxSyncPayloadBytesForTest => _maxSyncPayloadBytes;

  /// Тестовый доступ к усечению payload.
  @visibleForTesting
  static Map<String, dynamic> limitSyncPayloadForTest(
    Map<String, dynamic> delta,
  ) =>
      _limitSyncPayload(delta);

  static int _utf8Size(String value) => utf8.encode(value).length;

  /// Коллекции, которые можно безопасно усечь при переполнении payload:
  /// оставляем самые свежие записи, не блокируя остальные данные.
  static const _trimmableSyncKeys = [
    'priceHistory',
    'inventoryItems',
    'stockMovements',
  ];

  /// Записи коллекции отсортированы от новых к старым; при равной метке
  /// tombstone (удаление) приоритетнее, чтобы удаления не потерялись.
  static List<Map<String, dynamic>> _sortedEntriesForSync(Object? raw) {
    final entries = <Map<String, dynamic>>[];
    if (raw is! List) return entries;
    for (final item in raw) {
      final entry = _toStringMap(item);
      if (entry == null) continue;
      entries.add(entry);
    }
    entries.sort((a, b) {
      final aTs = _entryTimestamp(a);
      final bTs = _entryTimestamp(b);
      if (aTs != null && bTs != null) {
        final byTime = bTs.compareTo(aTs);
        if (byTime != 0) return byTime;
      } else if (aTs != null) {
        return -1;
      } else if (bTs != null) {
        return 1;
      }
      final aDeleted = _isEntryDeleted(a);
      final bDeleted = _isEntryDeleted(b);
      if (aDeleted != bDeleted) return aDeleted ? -1 : 1;
      return 0;
    });
    return entries;
  }

  /// Усекает большие синхронизируемые коллекции (`priceHistory`,
  /// `inventoryItems`, `stockMovements`) в [delta], чтобы сериализованный JSON
  /// не превышал [_maxSyncPayloadBytes]. Оставляет самые свежие записи (по
  /// updatedAt/date, tombstone приоритетнее) и распределяет бюджет между
  /// коллекциями, чтобы переполнение одной не блокировало остальные данные.
  static Map<String, dynamic> _limitSyncPayload(Map<String, dynamic> delta) {
    if (_utf8Size(jsonEncode(delta)) <= _maxSyncPayloadBytes) return delta;

    final lists = <String, List<Map<String, dynamic>>>{};
    final base = Map<String, dynamic>.of(delta);
    for (final key in _trimmableSyncKeys) {
      final raw = delta[key];
      if (raw is List && raw.isNotEmpty) {
        lists[key] = _sortedEntriesForSync(raw);
        base.remove(key);
      }
    }
    if (lists.isEmpty) {
      debugPrint(
        'SyncService: данные превышают лимит синхронизации '
        '($_maxSyncPayloadBytes байт) — усекаемых коллекций нет',
      );
      return delta;
    }
    final baseSize = _utf8Size(jsonEncode(base));
    if (baseSize > _maxSyncPayloadBytes) {
      debugPrint(
        'SyncService: остальные данные превышают лимит синхронизации '
        '($_maxSyncPayloadBytes байт) — большие коллекции не отправляются',
      );
      return base;
    }

    Map<String, dynamic> build(Map<String, int> counts) {
      final result = Map<String, dynamic>.of(base);
      for (final key in _trimmableSyncKeys) {
        final sorted = lists[key];
        if (sorted == null) continue;
        result[key] = sorted.take(counts[key] ?? 0).toList();
      }
      return result;
    }

    int sizeWith(Map<String, int> counts) =>
        _utf8Size(jsonEncode(build(counts)));

    // 1. Находим максимальный общий лимит записей на коллекцию, помещающийся
    // в бюджет: так ни одна коллекция не съедает бюджет целиком.
    var maxLength = 0;
    for (final sorted in lists.values) {
      if (sorted.length > maxLength) maxLength = sorted.length;
    }
    Map<String, int> countsAtCap(int cap) => {
          for (final entry in lists.entries)
            entry.key:
                entry.value.length < cap ? entry.value.length : cap,
        };
    var lo = 0;
    var hi = maxLength;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (sizeWith(countsAtCap(mid)) <= _maxSyncPayloadBytes) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final counts = countsAtCap(lo);

    // 2. Оставшийся бюджет добираем по коллекциям (снова с свежих записей).
    for (final key in _trimmableSyncKeys) {
      final sorted = lists[key];
      if (sorted == null) continue;
      var low = counts[key] ?? 0;
      var high = sorted.length;
      if (low >= high) continue;
      while (low < high) {
        final mid = (low + high + 1) ~/ 2;
        final candidate = Map<String, int>.of(counts)..[key] = mid;
        if (sizeWith(candidate) <= _maxSyncPayloadBytes) {
          low = mid;
        } else {
          high = mid - 1;
        }
      }
      counts[key] = low;
    }

    final result = build(counts);
    final details = counts.entries
        .map((e) => '${e.key}: ${lists[e.key]!.length} -> ${e.value}')
        .join(', ');
    debugPrint(
      'SyncService: большие коллекции усечены ($details), '
      'лимит $_maxSyncPayloadBytes байт',
    );
    return result;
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
    final settings = db.getSettings()..lastSyncAt = DateTime.now().toUtc();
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
  /// Сетевой сбой refresh не трактуется как истёкшая сессия (B4).
  Future<_AuthorizedResult> _sendAuthorized({
    required String key,
    required String label,
    required Future<http.Response> Function(Map<String, String> headers) send,
    String? prefer,
    bool retryable = true,
  }) {
    return _runAuthorized(
      label: label,
      retryable: retryable,
      send: send,
      headersFor: (token) => _headers(key, token, prefer: prefer),
    );
  }

  /// Запрос к Cloudflare Worker `/v1/sync`: только Bearer-токен без apikey.
  Future<_AuthorizedResult> _sendToWorker({
    required String label,
    required Future<http.Response> Function(Map<String, String> headers) send,
    bool retryable = false,
  }) {
    return _runAuthorized(
      label: label,
      retryable: retryable,
      send: send,
      headersFor: (token) => {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
    );
  }

  /// Общий цикл авторизованного запроса: продление до запроса, при 401 —
  /// принудительное обновление токена и ровно один повтор.
  /// Сетевой сбой refresh не трактуется как истёкшая сессия (B4).
  Future<_AuthorizedResult> _runAuthorized({
    required String label,
    required Future<http.Response> Function(Map<String, String> headers) send,
    required Map<String, String> Function(String token) headersFor,
    bool retryable = true,
  }) async {
    Future<http.Response> run(String token) {
      return HttpRetry.send(
        () => send(headersFor(token)).timeout(_timeout),
        label: label,
        retryable: retryable,
      );
    }

    final first = await _auth.ensureTokenStatus();
    if (first == TokenRefreshStatus.networkError) {
      return const _AuthorizedResult.failure(_refreshNetworkMessage);
    }
    if (first != TokenRefreshStatus.fresh) {
      return const _AuthorizedResult.failure(_sessionExpiredMessage);
    }
    var token = _auth.accessToken;
    if (token == null || token.isEmpty) {
      return const _AuthorizedResult.failure(_sessionExpiredMessage);
    }
    var response = await run(token);
    if (response.statusCode == 401) {
      final refreshed = await _auth.ensureTokenStatus(force: true);
      if (refreshed == TokenRefreshStatus.networkError) {
        return const _AuthorizedResult.failure(_refreshNetworkMessage);
      }
      if (refreshed != TokenRefreshStatus.fresh) {
        return const _AuthorizedResult.failure(_sessionExpiredMessage);
      }
      token = _auth.accessToken;
      if (token == null || token.isEmpty) {
        return const _AuthorizedResult.failure(_sessionExpiredMessage);
      }
      response = await run(token);
      if (response.statusCode == 401 || response.statusCode == 403) {
        return const _AuthorizedResult.failure(_sessionExpiredMessage);
      }
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      // Успешный ответ сервера снимает офлайн-режим сессии (B5).
      _auth.reportOnline();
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
