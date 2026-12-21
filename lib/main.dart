import 'package:cupertino_ui/cupertino_ui.dart';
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
  // Локальная офлайн-БД (Hive) инициализируется до запуска UI.
  await DatabaseService.instance.init();
  // Ключи Gemini/Supabase: .env (asset) + пользовательские из secure storage.
  try {
    await dotenv.load(fileName: '.env');
  } catch (_) {
    // Без .env приложение работает офлайн; ключи можно задать в настройках.
  }
  await KeysService.instance.init();
  // Авторизация/сессия/триал: читаем secure storage до запуска UI.
  await AuthService.instance.init();
  // Автосинхронизация с облаком (если включена в настройках).
  SyncService.instance.start();
  runApp(const ChefBookApp());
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
      home: const AuthGate(child: MainScreen()),
    );
  }
}