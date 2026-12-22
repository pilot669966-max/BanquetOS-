import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Хранение конфигурации Supabase и кода кухни (Этап 5).
/// Приоритет: пользовательские значения из flutter_secure_storage,
/// затем значения из --dart-define и .env (если файл доступен).
class KeysService {
  KeysService._();

  static final KeysService instance = KeysService._();

  static const _kSupabaseUrl = 'supabase_url';
  static const _kSupabaseKey = 'supabase_anon_key';
  static const _kKitchenCode = 'kitchen_code';
  static const _kSyncWorkerUrl = 'sync_worker_url';

  static const _defaultWorkerBaseUrl =
      'https://banquetos.pilot669966.workers.dev';

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );

  String? _supabaseUrl;
  String? _supabaseKey;
  String? _kitchenCode;
  String? _syncWorkerUrl;
  bool _loaded = false;

  /// Ограничение времени на чтение secure storage при запуске.
  static const _initTimeout = Duration(seconds: 3);

  /// Чтение пользовательских значений из защищенного хранилища.
  /// При зависании/ошибке хранилища не блокируем запуск дольше таймаута:
  /// остаёмся в безопасном состоянии «ключи из хранилища недоступны».
  Future<void> init() async {
    if (_loaded) return;
    try {
      final values = await Future.wait<String?>([
        _storage.read(key: _kSupabaseUrl),
        _storage.read(key: _kSupabaseKey),
        _storage.read(key: _kKitchenCode),
        _storage.read(key: _kSyncWorkerUrl),
      ]).timeout(_initTimeout);
      _supabaseUrl = values[0];
      _supabaseKey = values[1];
      _kitchenCode = values[2];
      _syncWorkerUrl = values[3];
    } on TimeoutException {
      debugPrint('[KeysService] init: таймаут чтения secure storage');
    } catch (e) {
      // Хранилище недоступно (тесты/эмулятор) — работаем на --dart-define/.env.
      debugPrint('[KeysService] init: ошибка чтения secure storage: $e');
    }
    _loaded = true;
  }

  /// Значение из .env; пустые строки и пробелы игнорируются.
  String? _fromEnv(String name) {
    if (!dotenv.isInitialized) return null;
    final value = dotenv.env[name]?.trim();
    return (value == null || value.isEmpty) ? null : value;
  }

  /// Значение из --dart-define (компилируемая конфигурация без .env).
  String? _fromDefine(String name) {
    final value = switch (name) {
      'SUPABASE_URL' => const String.fromEnvironment('SUPABASE_URL'),
      'SUPABASE_ANON_KEY' => const String.fromEnvironment('SUPABASE_ANON_KEY'),
      'WORKER_URL' => const String.fromEnvironment('WORKER_URL'),
      'SYNC_WORKER_URL' => const String.fromEnvironment('SYNC_WORKER_URL'),
      _ => '',
    }.trim();
    return value.isEmpty ? null : value;
  }

  // ---------- Supabase ----------

  String? get supabaseUrl {
    final raw = _nonEmpty(_supabaseUrl) ??
        _fromDefine('SUPABASE_URL') ??
        _fromEnv('SUPABASE_URL');
    return raw == null ? null : _normalizeUrl(raw);
  }

  /// Базовый URL воркера: secure storage → --dart-define WORKER_URL → .env WORKER_URL
  /// → legacy SYNC_WORKER_URL (--dart-define/.env) → дефолт.
  String get workerBaseUrl {
    final raw = _nonEmpty(_syncWorkerUrl) ??
        _fromDefine('WORKER_URL') ??
        _fromEnv('WORKER_URL') ??
        _fromDefine('SYNC_WORKER_URL') ??
        _fromEnv('SYNC_WORKER_URL') ??
        _defaultWorkerBaseUrl;
    return _normalizeUrl(raw);
  }

  /// Алиас для синхронизации (совместимость с `sync_service.dart`).
  String get syncWorkerUrl => workerBaseUrl;

  /// Обрезает пробелы, добавляет https:// при отсутствии схемы и убирает
  /// завершающие «/».
  static String _normalizeUrl(String raw) {
    var url = raw.trim();
    // Типичная опечатка: потерянная «h» в https://.
    if (url.startsWith('ttps://')) url = 'h$url';
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'https://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  String? get supabaseKey =>
      _nonEmpty(_supabaseKey) ??
      _fromDefine('SUPABASE_ANON_KEY') ??
      _fromEnv('SUPABASE_ANON_KEY');

  bool get hasSupabase => supabaseUrl != null && supabaseKey != null;

  // ---------- Код кухни ----------

  /// Общий код кухни — id строки в таблице chef_sync_data.
  String get kitchenCode => _nonEmpty(_kitchenCode) ?? '';

  Future<void> setKitchenCode(String value) async {
    final code = value.trim();
    await _storage.write(key: _kKitchenCode, value: code);
    _kitchenCode = code;
  }

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}