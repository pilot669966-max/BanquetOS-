import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/screens/sync_section.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/services/sync_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixedNow = DateTime.utc(2026, 12, 20, 12);

  const supabaseUrl = 'https://example.supabase.co';
  const supabaseKey = 'anon-key';

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_sync_section_test');
    await DatabaseService.instance.init(path: dir.path);
  });

  setUp(() async {
    // Сбрасываем настройку между тестами: синглтон БД живёт всё время тестов.
    FlutterSecureStorage.setMockInitialValues({});
    final db = DatabaseService.instance;
    final settings = db.getSettings()..syncEnabled = false;
    await db.saveSettings(settings);
  });

  AuthService createAuth() => AuthService(
        storage: const FlutterSecureStorage(),
        now: () => fixedNow,
        supabaseUrl: supabaseUrl,
        supabaseKey: supabaseKey,
      );

  SyncService createSync(AuthService auth) {
    final sync = SyncService(
      auth: auth,
      supabaseUrl: supabaseUrl,
      supabaseKey: supabaseKey,
    );
    addTearDown(sync.dispose);
    return sync;
  }

  Future<void> pumpSection(
    WidgetTester tester, {
    required AuthService auth,
    required SyncService sync,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SyncSection(auth: auth, sync: sync),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  OutlinedButton buttonWithLabel(WidgetTester tester, String label) {
    final finder = find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
    );
    expect(finder, findsOneWidget);
    return tester.widget<OutlinedButton>(finder);
  }

  testWidgets('без входа: нет кода кухни, подсказка про вход, кнопки disabled',
      (tester) async {
    final auth = createAuth();
    await auth.init();
    final sync = createSync(auth);
    await pumpSection(tester, auth: auth, sync: sync);

    expect(auth.isLoggedIn, isFalse);
    expect(find.text('Общий код кухни'), findsNothing);
    expect(
      find.text(
        'Войдите в аккаунт в карточке «Аккаунт», чтобы включить синхронизацию',
      ),
      findsOneWidget,
    );
    expect(buttonWithLabel(tester, 'В облако').onPressed, isNull);
    expect(buttonWithLabel(tester, 'Из облака').onPressed, isNull);

    final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(tile.value, isFalse);
    expect(tile.onChanged, isNotNull);

    // Тап по переключателю без входа: настройка не меняется, показывается snack.
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(DatabaseService.instance.getSettings().syncEnabled, isFalse);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(
      find.text('Войдите в аккаунт, чтобы включить синхронизацию'),
      findsOneWidget,
    );
  });

  testWidgets('с сессией: email аккаунта, кнопки активны, подсказки про вход нет',
      (tester) async {
    const email = 'chef@example.com';
    FlutterSecureStorage.setMockInitialValues({
      'auth_session_token': 'test-access-token',
      'auth_user_email': email,
      'auth_user_id': 'user-123',
      'auth_token_expires_at':
          fixedNow.add(const Duration(hours: 1)).toIso8601String(),
    });
    final auth = createAuth();
    await auth.init();
    final sync = createSync(auth);
    await pumpSection(tester, auth: auth, sync: sync);

    expect(auth.isLoggedIn, isTrue);
    expect(
      find.text('Синхронизация привязана к аккаунту: $email'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Войдите в аккаунт в карточке «Аккаунт», чтобы включить синхронизацию',
      ),
      findsNothing,
    );
    expect(find.text('Общий код кухни'), findsNothing);
    expect(sync.busy, isFalse);
    expect(buttonWithLabel(tester, 'В облако').onPressed, isNotNull);
    expect(buttonWithLabel(tester, 'Из облака').onPressed, isNotNull);
  });

  testWidgets('экспорт JSON: диалог с именем файла и пояснением, отмена закрывает',
      (tester) async {
    final auth = createAuth();
    await auth.init();
    final sync = createSync(auth);
    await pumpSection(tester, auth: auth, sync: sync);

    await tester.tap(find.text('Экспорт JSON'));
    await tester.pumpAndSettle();

    expect(find.text('Экспорт резервной копии'), findsOneWidget);
    expect(find.textContaining('banquetos_backup_'), findsOneWidget);
    expect(find.textContaining('.json'), findsOneWidget);
    expect(find.textContaining('Поделиться'), findsOneWidget);
    expect(find.textContaining('кеше приложения'), findsOneWidget);
    expect(find.text('Экспортировать'), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();

    expect(find.text('Экспорт резервной копии'), findsNothing);
    expect(find.text('Не удалось создать резервную копию'), findsNothing);
  });

  testWidgets('узкий экран 320x568: вёрстка без overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Без входа (длинная подсказка).
    final authOut = createAuth();
    await authOut.init();
    final syncOut = createSync(authOut);
    await pumpSection(tester, auth: authOut, sync: syncOut);
    expect(tester.takeException(), isNull);

    // С сессией (статус с email и активные кнопки).
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    FlutterSecureStorage.setMockInitialValues({
      'auth_session_token': 'test-access-token',
      'auth_user_email': 'chef@example.com',
      'auth_user_id': 'user-123',
      'auth_token_expires_at':
          fixedNow.add(const Duration(hours: 1)).toIso8601String(),
    });
    final authIn = createAuth();
    await authIn.init();
    final syncIn = createSync(authIn);
    await pumpSection(tester, auth: authIn, sync: syncIn);
    expect(tester.takeException(), isNull);
    expect(find.text('Синхронизация привязана к аккаунту: chef@example.com'), findsOneWidget);
  });
}
