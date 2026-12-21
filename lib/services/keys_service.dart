import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Хранение ключей API и кода кухни (Этап 5).
/// Приоритет: пользовательские значения из flutter_secure_storage,
/// затем значения из .env (asset, работает в собранном APK).
class KeysService {
  KeysService._();

  static final KeysService instance = KeysService._();

  static const _kGeminiKey = 'gemini_api_key';
  static const _kSupabaseUrl = 'supabase_url';
  static const _kSupabaseKey = 'supabase_anon_key';
  static const _kKitchenCode = 'kitchen_code';

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );

  String? _geminiKey;
  String? _supabaseUrl;
  String? _supabaseKey;
  String? _kitchenCode;
  bool _loaded = false;

  /// Чтение пользовательских ключей из защищенного хранилища.
  Future<void> init() async {
    if (_loaded) return;
    try {
      _geminiKey = await _storage.read(key: _kGeminiKey);
      _supabaseUrl = await _storage.read(key: _kSupabaseUrl);
      _supabaseKey = await _storage.read(key: _kSupabaseKey);
      _kitchenCode = await _storage.read(key: _kKitchenCode);
    } catch (_) {
      // Хранилище недоступно (тесты/эмулятор) — работаем на значениях .env.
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
      _ => '',
    }.trim();
    return value.isEmpty ? null : value;
  }

  // ---------- Gemini ----------

  String? get geminiKey =>
      _nonEmpty(_geminiKey) ?? _fromEnv('GEMINI_API_KEY');

  bool get hasGeminiKey => geminiKey != null;

  /// true — ключ задан пользователем, false — взят из .env.
  bool get geminiKeyIsCustom => _nonEmpty(_geminiKey) != null;

  Future<void> setGeminiKey(String? value) async {
    final key = _nonEmpty(value);
    if (key == null) {
      await _storage.delete(key: _kGeminiKey);
    } else {
      await _storage.write(key: _kGeminiKey, value: key);
    }
    _geminiKey = key;
  }

  // ---------- Supabase ----------

  String? get supabaseUrl {
    final raw = _nonEmpty(_supabaseUrl) ??
        _fromDefine('SUPABASE_URL') ??
        _fromEnv('SUPABASE_URL');
    if (raw == null) return null;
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