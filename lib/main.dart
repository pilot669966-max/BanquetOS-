import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show SystemChrome, SystemUiOverlayStyle;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'data/database_service.dart';
import 'models/app_settings.dart';
import 'screens/auth_gate.dart';
import 'screens/main_screen.dart';
import 'services/auth_service.dart';
import 'services/keys_service.dart';
import 'services/sync_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final error = await _initApp();
  if (error != null) {
    runApp(_StartupErrorApp(initialError: error));
    return;
  }
  final mode = _themeModeFromSetting(
    DatabaseService.instance.getSettings().themeMode,
  );
  SystemChrome.setSystemUIOverlayStyle(
    AppTheme.systemOverlayStyle(_brightnessFor(mode)),
  );
  runApp(const ChefBookApp());
}

ThemeMode _themeModeFromSetting(String value) {
  switch (value) {
    case kThemeModeLight:
      return ThemeMode.light;
    case kThemeModeDark:
      return ThemeMode.dark;
    default:
      return ThemeMode.system;
  }
}

Brightness _brightnessFor(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.light:
      return Brightness.light;
    case ThemeMode.dark:
      return Brightness.dark;
    case ThemeMode.system:
      return WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }
}

/// Инициализация сервисов до запуска UI. Возвращает ошибку вместо падения.
Future<Object?> _initApp() async {
  // Локальная офлайн-БД (Hive) инициализируется до запуска UI.
  try {
    await DatabaseService.instance.init();
  } catch (e) {
    return e;
  }
  // Ключи Supabase: --dart-define + .env (если доступен; в APK не входит).
  // Ключ Gemini клиенту не передаётся — он хранится в Cloudflare Worker.
  try {
    await dotenv.load(fileName: '.env');
  } catch (_) {
    // Без .env приложение работает офлайн; ключи можно задать в настройках.
  }
  try {
    await KeysService.instance.init();
  } catch (e) {
    // Ошибка/таймаут хранилища ключей не должны блокировать запуск.
    debugPrint('[main] KeysService.init: $e');
  }
  try {
    // Авторизация/сессия/триал: читаем secure storage до запуска UI.
    await AuthService.instance.init();
    // Автосинхронизация с облаком (если включена в настройках).
    SyncService.instance.start();
  } catch (e) {
    return e;
  }
  return null;
}

class _StartupErrorApp extends StatefulWidget {
  const _StartupErrorApp({required this.initialError});

  final Object initialError;

  @override
  State<_StartupErrorApp> createState() => _StartupErrorAppState();
}

class _StartupErrorAppState extends State<_StartupErrorApp> {
  late Object _error = widget.initialError;
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    final error = await _initApp();
    if (!mounted) return;
    if (error == null) {
      runApp(const ChefBookApp());
      return;
    }
    setState(() {
      _error = error;
      _retrying = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BanquetOS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.storage_rounded, size: 56),
                  const SizedBox(height: 16),
                  const Text(
                    'Не удалось запустить приложение',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Локальная база данных недоступна. '
                    'Проверьте свободное место и повторите попытку.\n$_error',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  ElevatedButton(
                    onPressed: _retrying ? null : _retry,
                    child: Text(
                      _retrying ? 'Повторная попытка…' : 'Повторить',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ChefBookApp extends StatefulWidget {
  const ChefBookApp({super.key});

  @override
  State<ChefBookApp> createState() => _ChefBookAppState();
}

class _ChefBookAppState extends State<ChefBookApp> {
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    _themeMode = _readThemeMode();
    DatabaseService.instance.addListener(_onDatabaseChanged);
  }

  @override
  void dispose() {
    DatabaseService.instance.removeListener(_onDatabaseChanged);
    super.dispose();
  }

  ThemeMode _readThemeMode() {
    try {
      return _themeModeFromSetting(
        DatabaseService.instance.getSettings().themeMode,
      );
    } catch (_) {
      return ThemeMode.system;
    }
  }

  void _onDatabaseChanged() {
    if (!mounted) return;
    final mode = _readThemeMode();
    if (mode != _themeMode) {
      setState(() => _themeMode = mode);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BanquetOS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: _themeMode,
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // Иконки статус-бара и навбара подбираются по яркости активной темы.
      builder: (context, child) => Builder(
        builder: (context) {
          final brightness = Theme.of(context).brightness;
          final palette = AppThemeColors.of(context);
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: AppTheme.systemOverlayStyle(
              brightness,
              navigationBarColor: palette.card,
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
      ),
      home: const AuthGate(child: MainScreen()),
    );
  }
}