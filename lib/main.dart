import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart' show SystemChrome, SystemUiOverlayStyle;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'data/database_service.dart';
import 'screens/auth_gate.dart';
import 'screens/main_screen.dart';
import 'services/auth_service.dart';
import 'services/keys_service.dart';
import 'services/sync_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Тёмные иконки статус-бара поверх светлого фона на всех экранах.
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle.dark.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: AppColors.card,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );
  final error = await _initApp();
  if (error != null) {
    runApp(_StartupErrorApp(initialError: error));
    return;
  }
  runApp(const ChefBookApp());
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

class ChefBookApp extends StatelessWidget {
  const ChefBookApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BanquetOS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // Светлый фон приложения: тёмные иконки статус-бара на всех экранах,
      // в том числе поверх баннера триала и экрана входа.
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: AppColors.card,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
        child: child ?? const SizedBox.shrink(),
      ),
      home: const AuthGate(child: MainScreen()),
    );
  }
}