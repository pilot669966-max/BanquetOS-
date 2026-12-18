import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/database_service.dart';
import 'http_retry.dart';
import 'keys_service.dart';

/// Результат операции синхронизации для показа в UI.
class SyncResult {
  const SyncResult(this.ok, this.message);
  final bool ok;
  final String message;
}

/// Облачная синхронизация через Supabase (таблица chef_sync_data, Этап 5).
/// Колонки: id (код кухни), payload (jsonb со всеми данными), updated_at.
/// Автосинхронизация: при включенном флаге загрузки локальных изменений
/// с задержкой и синхронизация при старте приложения.
class SyncService extends ChangeNotifier {
  SyncService._();

  static final SyncService instance = SyncService._();

  static const _table = 'chef_sync_data';
  static const _autoDelay = Duration(seconds: 8);
  static const _timeout = Duration(seconds: 30);

  /// SQL для создания таблицы (показывается в настройках при ошибке).
  static const createTableSql =
      'create table chef_sync_data (\n'
      '  id text primary key,\n'
      '  payload jsonb,\n'
      '  updated_at timestamptz\n'
      ');\n'
      'alter table chef_sync_data enable row level security;\n'
      'create policy "anon full access" on chef_sync_data\n'
      '  for all to anon using (true) with check (true);';

  bool _busy = false;
  bool get busy => _busy;

  String? _lastError;
  String? get lastError => _lastError;

  DateTime? get lastSyncAt => DatabaseService.instance.getSettings().lastSyncAt;

  bool get isConfigured =>
      KeysService.instance.hasSupabase && KeysService.instance.kitchenCode.isNotEmpty;

  Timer? _autoTimer;
  bool _applyingRemote = false;
  bool _started = false;

  /// Запуск автосинхронизации (вызывается из main после инициализации БД).
  void start() {
    if (_started) return;
    _started = true;
    DatabaseService.instance.addListener(_onLocalChanged);
    final settings = DatabaseService.instance.getSettings();
    if (settings.syncEnabled && isConfigured) {
      unawaited(syncNow(silent: true));
    }
  }

  void _onLocalChanged() {
    if (_applyingRemote || _busy) return;
    final settings = DatabaseService.instance.getSettings();
    if (!settings.syncEnabled || !isConfigured) return;
    _autoTimer?.cancel();
    _autoTimer = Timer(_autoDelay, () => upload(silent: true));
  }

  /// Полная синхронизация: скачать удаленные изменения, затем загрузить свои.
  Future<SyncResult> syncNow({bool silent = false}) async {
    final down = await download(silent: silent);
    if (!down.ok) return down;
    return upload(silent: silent);
  }

  /// Загрузка всех локальных данных в облако (upsert по коду кухни).
  Future<SyncResult> upload({bool silent = false}) async {
    final guard = _begin(silent);
    if (guard != null) return guard;
    try {
      final keys = KeysService.instance;
      final payload = DatabaseService.instance.exportAll();
      final now = DateTime.now().toUtc();
      payload['syncedAt'] = now.toIso8601String();
      final response = await HttpRetry.send(
        () => http
            .post(
              Uri.parse('${keys.supabaseUrl}/rest/v1/$_table?on_conflict=id'),
              headers: _headers(keys.supabaseKey!, prefer: 'resolution=merge-duplicates,return=minimal'),
              body: jsonEncode({
                'id': keys.kitchenCode,
                'payload': payload,
                'updated_at': now.toIso8601String(),
              }),
            )
            .timeout(_timeout),
        label: 'Supabase upload',
      );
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
      final keys = KeysService.instance;
      final code = Uri.encodeComponent(keys.kitchenCode);
      final response = await HttpRetry.send(
        () => http
            .get(
              Uri.parse('${keys.supabaseUrl}/rest/v1/$_table?id=eq.$code&select=payload,updated_at'),
              headers: _headers(keys.supabaseKey!),
            )
            .timeout(_timeout),
        label: 'Supabase download',
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return _fail(_httpError(response));
      }
      final rows = jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      if (rows.isEmpty) {
        return _fail('В облаке нет данных для кода «${keys.kitchenCode}». '
            'Сначала выполните «Загрузить в облако» на другом устройстве.');
      }
      final payload = (rows.first as Map<String, dynamic>)['payload'];
      if (payload is! Map) {
        return _fail('В облаке поврежденный payload.');
      }
      _applyingRemote = true;
      final applied =
          await DatabaseService.instance.mergeAll(Map<String, dynamic>.from(payload));
      await _markSynced();
      _applyingRemote = false;
      return SyncResult(true, 'Скачано из облака, применено записей: $applied');
    } catch (e) {
      _applyingRemote = false;
      return _fail(_networkError(e));
    } finally {
      _end();
    }
  }

  // ---------- Внутреннее ----------

  SyncResult? _begin(bool silent) {
    if (_busy) return const SyncResult(false, 'Синхронизация уже выполняется…');
    final keys = KeysService.instance;
    if (!keys.hasSupabase) {
      return const SyncResult(false, 'Supabase не настроен: проверьте SUPABASE_URL и SUPABASE_ANON_KEY в .env.');
    }
    if (keys.kitchenCode.isEmpty) {
      return const SyncResult(false, 'Задайте общий код кухни в настройках синхронизации.');
    }
    _busy = true;
    _lastError = null;
    if (!silent) notifyListeners();
    return null;
  }

  void _end() {
    _busy = false;
    notifyListeners();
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
    await db.saveSettings(settings);
    _applyingRemote = wasApplying;
  }

  Map<String, String> _headers(String key, {String? prefer}) => {
        'apikey': key,
        'Authorization': 'Bearer $key',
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
    if (response.statusCode == 401 || response.statusCode == 403) {
      return 'Supabase отклонил ключ или доступ запрещен (RLS). $detail';
    }
    return 'Ошибка Supabase ${response.statusCode}. $detail';
  }

  String _networkError(Object e) {
    if (e is TimeoutException) return 'Supabase не отвечает (таймаут). Проверьте интернет.';
    return 'Нет подключения к Supabase. Проверьте интернет и URL в .env.';
  }
}