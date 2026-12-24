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
    return _firstValidUrl([
      _nonEmpty(_supabaseUrl),
      _fromDefine('SUPABASE_URL'),
      _fromEnv('SUPABASE_URL'),
    ]);
  }

  /// Базовый URL воркера: secure storage → --dart-define WORKER_URL → .env WORKER_URL
  /// → legacy SYNC_WORKER_URL (--dart-define/.env) → дефолт.
  /// Некорректные значения пропускаются, итог всегда валидный http(s)-URL.
  String get workerBaseUrl {
    return _firstValidUrl([
          _nonEmpty(_syncWorkerUrl),
          _fromDefine('WORKER_URL'),
          _fromEnv('WORKER_URL'),
          _fromDefine('SYNC_WORKER_URL'),
          _fromEnv('SYNC_WORKER_URL'),
        ]) ??
        _normalizeUrl(_defaultWorkerBaseUrl)!;
  }

  /// Алиас для синхронизации (совместимость с `sync_service.dart`).
  String get syncWorkerUrl => workerBaseUrl;

  /// Возвращает первый валидный нормализованный URL из кандидатов.
  static String? _firstValidUrl(List<String?> candidates) {
    for (final candidate in candidates) {
      if (candidate == null) continue;
      final normalized = _normalizeUrl(candidate);
      if (normalized != null) return normalized;
    }
    return null;
  }

  /// Приводит URL к виду `scheme://host[:port][/path]` без завершающих «/».
  /// Поддерживаются только http/https; при некорректном значении — null.
  static String? _normalizeUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return null;
    // Типичная опечатка: потерянная «h» в https://.
    if (url.toLowerCase().startsWith('ttps://')) url = 'h$url';
    final lower = url.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      // Схема распознана.
    } else if (url.contains('://') ||
        lower.startsWith('http:/') ||
        lower.startsWith('https:/')) {
      // Неподдерживаемая схема (ftp://, ws://) или битая запись схемы.
      return null;
    } else {
      url = 'https://$url';
    }
    // Пробелы/управляющие символы внутри URL недопустимы.
    if (url.contains(RegExp(r'\s'))) return null;

    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    if (uri.hasQuery || uri.hasFragment) return null;
    if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) return null;

    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    // Хост нормализуем в нижний регистр, порт/путь сохраняем.
    return uri
        .replace(scheme: scheme, host: uri.host.toLowerCase(), path: path)
        .toString();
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

  // ---------- Очистка при logout/delete ----------

  /// Централизованная очистка чувствительных/сервисных ключей
  /// (`supabase_url`, `supabase_anon_key`, `kitchen_code`, `sync_worker_url`).
  /// Сбрасывает и память, и secure storage; при ошибке хранилища не бросает,
  /// а возвращает false, чтобы вызывающий код мог повторить очистку.
  Future<bool> clearSensitiveKeys() async {
    _supabaseUrl = null;
    _supabaseKey = null;
    _kitchenCode = null;
    _syncWorkerUrl = null;
    var success = true;
    for (final key in const [
      _kSupabaseUrl,
      _kSupabaseKey,
      _kKitchenCode,
      _kSyncWorkerUrl,
    ]) {
      try {
        await _storage.delete(key: key);
      } catch (e) {
        success = false;
        debugPrint('[KeysService] clearSensitiveKeys: ошибка удаления $key: $e');
      }
    }
    return success;
  }

  /// Псевдоним [clearSensitiveKeys] для сценариев полного локального wipe.
  Future<bool> clearAll() => clearSensitiveKeys();

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}