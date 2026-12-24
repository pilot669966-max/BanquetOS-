import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/screens/auth/auth_screen.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/services/sync_service.dart';
import 'package:chef_book/widgets/sync_onboarding_card.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Фейковый SyncService: управляет конфигурацией и считает вызовы syncNow.
class _FakeSyncService extends SyncService {
  _FakeSyncService({required AuthService auth})
      : super(
          auth: auth,
          supabaseUrl: 'https://example.supabase.co',
          supabaseKey: 'anon-key',
        );

  bool configured = true;
  int syncCalls = 0;
  bool? lastSilent;
  SyncResult result = const SyncResult(true, 'Данные сохранены в облаке');

  @override
  bool get isConfigured => configured;

  @override
  Future<SyncResult> syncNow({bool silent = false}) async {
    syncCalls++;
    lastSilent = silent;
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixedNow = DateTime.utc(2026, 12, 20, 12);

  setUpAll(() async {
    final dir =
        await Directory.systemTemp.createTemp('chefbook_onboarding_test');
    await DatabaseService.instance.init(path: dir.path, inMemory: true);
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    final db = DatabaseService.instance;
    final settings = db.getSettings()..syncEnabled = false;
    await db.saveSettings(settings, touch: false);
  });

  AuthService createAuth() => AuthService(
        storage: const FlutterSecureStorage(),
        now: () => fixedNow,
        supabaseUrl: 'https://example.supabase.co',
        supabaseKey: 'anon-key',
      );

  void mockLoggedInSession() {
    FlutterSecureStorage.setMockInitialValues({
      'auth_session_token': 'test-access-token',
      'auth_user_email': 'chef@example.com',
      'auth_user_id': 'user-123',
      'auth_token_expires_at':
          fixedNow.add(const Duration(hours: 1)).toIso8601String(),
    });
  }

  Future<void> pumpCard(
    WidgetTester tester, {
    required AuthService auth,
    required SyncService sync,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SyncOnboardingCard(auth: auth, sync: sync),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('без входа: подсказка про облако и переход на экран входа',
      (tester) async {
    final auth = createAuth();
    await auth.init();
    final sync = _FakeSyncService(auth: auth);
    addTearDown(sync.dispose);

    await pumpCard(tester, auth: auth, sync: sync);

    expect(
      find.textContaining('Данные хранятся только на этом устройстве'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('syncOnboardingLoginButton')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('syncOnboardingEnableButton')),
        findsNothing);

    await tester
        .tap(find.byKey(const ValueKey('syncOnboardingLoginButton')));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
  });

  testWidgets('после входа без синхронизации включает её и запускает syncNow',
      (tester) async {
    mockLoggedInSession();
    final auth = createAuth();
    await auth.init();
    final sync = _FakeSyncService(auth: auth);
    addTearDown(sync.dispose);

    await pumpCard(tester, auth: auth, sync: sync);

    expect(
      find.text(
        'Включите автосинхронизацию, чтобы копия сохранялась в облаке.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('syncOnboardingEnableButton')),
        findsOneWidget);

    await tester
        .tap(find.byKey(const ValueKey('syncOnboardingEnableButton')));
    await tester.pumpAndSettle();

    expect(DatabaseService.instance.getSettings().syncEnabled, isTrue);
    expect(sync.syncCalls, 1);
    expect(sync.lastSilent, isTrue);
    expect(find.text('Данные сохранены в облаке'), findsOneWidget);
    expect(find.byKey(const ValueKey('syncOnboardingEnableButton')),
        findsNothing);
  });

  testWidgets('без конфигурации Supabase: показывает понятное сообщение',
      (tester) async {
    mockLoggedInSession();
    final auth = createAuth();
    await auth.init();
    final sync = _FakeSyncService(auth: auth)..configured = false;
    addTearDown(sync.dispose);

    await pumpCard(tester, auth: auth, sync: sync);
    await tester
        .tap(find.byKey(const ValueKey('syncOnboardingEnableButton')));
    await tester.pumpAndSettle();

    expect(DatabaseService.instance.getSettings().syncEnabled, isFalse);
    expect(sync.syncCalls, 0);
    expect(find.textContaining('SUPABASE_URL'), findsOneWidget);
  });

  testWidgets('после входа с включённой синхронизацией карточка скрыта',
      (tester) async {
    mockLoggedInSession();
    final auth = createAuth();
    await auth.init();
    final db = DatabaseService.instance;
    await db.saveSettings(db.getSettings()..syncEnabled = true, touch: false);
    final sync = _FakeSyncService(auth: auth);
    addTearDown(sync.dispose);

    await pumpCard(tester, auth: auth, sync: sync);

    expect(find.text('Резервная копия в облаке'), findsNothing);
    expect(find.text('Сохраните данные в облаке'), findsNothing);
    expect(find.byKey(const ValueKey('syncOnboardingEnableButton')),
        findsNothing);
    expect(find.byKey(const ValueKey('syncOnboardingLoginButton')),
        findsNothing);
  });

  testWidgets('узкий экран 320x568: вёрстка без overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Без входа: длинная подсказка и кнопка «Войти».
    final authOut = createAuth();
    await authOut.init();
    final syncOut = _FakeSyncService(auth: authOut);
    addTearDown(syncOut.dispose);
    await pumpCard(tester, auth: authOut, sync: syncOut);
    expect(tester.takeException(), isNull);
    expect(find.text('Войти'), findsOneWidget);

    // После входа без синхронизации: длинная кнопка включения.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    mockLoggedInSession();
    final authIn = createAuth();
    await authIn.init();
    final syncIn = _FakeSyncService(auth: authIn);
    addTearDown(syncIn.dispose);
    await pumpCard(tester, auth: authIn, sync: syncIn);
    expect(tester.takeException(), isNull);
    expect(find.text('Включить синхронизацию'), findsOneWidget);
  });
}
