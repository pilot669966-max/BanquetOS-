import 'dart:async';
import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/app_settings.dart';
import 'package:chef_book/models/auth_models.dart';
import 'package:chef_book/screens/auth/auth_screen.dart';
import 'package:chef_book/screens/auth_gate.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/theme/app_theme.dart';
import 'package:chef_book/widgets/auth_status_card.dart';
import 'package:chef_book/widgets/delete_account_dialog.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAuthService extends AuthService {
  _FakeAuthService(
    AuthStatus status, {
    this.deleteHandler,
  }) : super(storage: const FlutterSecureStorage()) {
    statusNotifier.value = status;
  }

  final Future<DeleteAccountResult> Function(String password)? deleteHandler;
  final List<String> deletePasswords = [];
  int deleteCalls = 0;

  @override
  bool get isReady => true;

  @override
  Future<void> init() async {}

  @override
  Future<DeleteAccountResult> deleteAccount({required String password}) {
    deleteCalls++;
    deletePasswords.add(password);
    final handler = deleteHandler;
    if (handler != null) return handler(password);
    statusNotifier.value = const AuthStatus(
      state: AuthAccessState.unauthenticated,
    );
    return Future.value(const DeleteAccountResult.ok());
  }
}

const _authenticatedStatus = AuthStatus(
  state: AuthAccessState.authenticated,
  userEmail: 'chef@example.com',
  isOffline: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_delete_test');
    await DatabaseService.instance.init(path: dir.path, inMemory: true);
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await DatabaseService.instance.clearAllData();
  });

  /// Свежий оркестратор на тест: изолирует состояние от синглтона и
  /// не зависит от реального secure storage/сети в шагах очистки ключей.
  LocalWipeOrchestrator testOrchestrator() => LocalWipeOrchestrator(
        clearKeys: () async => true,
        resetEntitlement: () async {},
      );

  Widget cardApp(
    AuthService service, {
    Future<void> Function()? clearLocalData,
  }) {
    return MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: AuthStatusCard(
            service: service,
            clearLocalData: clearLocalData,
            orchestrator: testOrchestrator(),
          ),
        ),
      ),
    );
  }

  Future<void> openDialogAndFill(
    WidgetTester tester, {
    String password = 'secret',
    String confirm = DeleteAccountDialog.confirmPhrase,
  }) async {
    await tester.tap(find.byKey(const Key('delete_account_button')));
    await tester.pumpAndSettle();
    expect(find.byType(DeleteAccountDialog), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('delete_account_password')),
      password,
    );
    await tester.enterText(
      find.byKey(const Key('delete_account_confirm')),
      confirm,
    );
    await tester.pump();
  }

  testWidgets('диалог: кнопка подтверждения активна только с паролем и фразой',
      (tester) async {
    final fake = _FakeAuthService(_authenticatedStatus);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: DeleteAccountDialog(service: fake)),
      ),
    );
    await tester.pumpAndSettle();

    ElevatedButton submit() => tester.widget<ElevatedButton>(
          find.byKey(const Key('delete_account_submit')),
        );
    final passwordField = find.byKey(const Key('delete_account_password'));
    final confirmField = find.byKey(const Key('delete_account_confirm'));

    expect(submit().onPressed, isNull);

    await tester.enterText(passwordField, 'secret');
    await tester.pump();
    expect(submit().onPressed, isNull, reason: 'нет фразы подтверждения');

    await tester.enterText(confirmField, 'удалить');
    await tester.pump();
    expect(submit().onPressed, isNull, reason: 'фраза не совпадает');

    await tester.enterText(confirmField, DeleteAccountDialog.confirmPhrase);
    await tester.pump();
    expect(submit().onPressed, isNotNull);

    await tester.enterText(passwordField, '   ');
    await tester.pump();
    expect(submit().onPressed, isNull, reason: 'пустой пароль');
  });

  testWidgets(
      'успешный сценарий: диалог, сброс сессии, очистка БД и snackbar',
      (tester) async {
    await DatabaseService.instance.saveSettings(
      AppSettings(syncEnabled: true, baseMarkupPercent: 180),
    );
    expect(DatabaseService.instance.getSettings().syncEnabled, isTrue);

    final completer = Completer<DeleteAccountResult>();
    late _FakeAuthService fake;
    fake = _FakeAuthService(
      _authenticatedStatus,
      deleteHandler: (_) async {
        final result = await completer.future;
        if (result.success) {
          fake.statusNotifier.value = const AuthStatus(
            state: AuthAccessState.unauthenticated,
          );
        }
        return result;
      },
    );
    await tester.pumpWidget(cardApp(fake));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('delete_account_button')), findsOneWidget);
    await openDialogAndFill(tester);

    expect(find.textContaining('необратимо'), findsOneWidget);
    expect(find.textContaining('бухгалтерских записях'), findsOneWidget);

    await tester.tap(find.byKey(const Key('delete_account_submit')));
    await tester.pump();

    // Пока сервер не ответил: индикатор и локальные данные ещё не тронуты.
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester
          .widget<ElevatedButton>(
            find.byKey(const Key('delete_account_submit')),
          )
          .onPressed,
      isNull,
    );
    expect(DatabaseService.instance.getSettings().syncEnabled, isTrue);

    completer.complete(const DeleteAccountResult.ok());
    await tester.pumpAndSettle();

    expect(fake.deleteCalls, 1);
    expect(fake.deletePasswords.single, 'secret');
    expect(find.byType(DeleteAccountDialog), findsNothing);
    expect(DatabaseService.instance.getSettings().syncEnabled, isFalse);
    expect(DatabaseService.instance.getSettings().baseMarkupPercent, 250);
    expect(
      find.text('Аккаунт удалён. Локальные данные очищены'),
      findsOneWidget,
    );
  });

  testWidgets('ошибка сервера показывается в диалоге и БД не очищается',
      (tester) async {
    await DatabaseService.instance.saveSettings(
      AppSettings(syncEnabled: true),
    );
    final fake = _FakeAuthService(
      _authenticatedStatus,
      deleteHandler: (_) async => const DeleteAccountResult.fail(
        'Неверный пароль. Проверьте пароль и попробуйте снова.',
        errorCode: 'INVALID_CREDENTIALS',
      ),
    );
    await tester.pumpWidget(cardApp(fake));
    await tester.pumpAndSettle();
    await openDialogAndFill(tester, password: 'wrong');

    await tester.tap(find.byKey(const Key('delete_account_submit')));
    await tester.pumpAndSettle();

    expect(find.byType(DeleteAccountDialog), findsOneWidget);
    expect(find.textContaining('Неверный пароль'), findsOneWidget);
    expect(fake.deleteCalls, 1);
    expect(DatabaseService.instance.getSettings().syncEnabled, isTrue);
    expect(find.textContaining('Аккаунт удалён'), findsNothing);

    // После ошибки можно повторить: кнопка снова активна.
    expect(
      tester
          .widget<ElevatedButton>(
            find.byKey(const Key('delete_account_submit')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('ошибка очистки Hive: сообщение, что локальные данные не удалены',
      (tester) async {
    final fake = _FakeAuthService(_authenticatedStatus);
    await tester.pumpWidget(
      cardApp(
        fake,
        clearLocalData: () async => throw StateError('disk error'),
      ),
    );
    await tester.pumpAndSettle();
    await openDialogAndFill(tester);

    await tester.tap(find.byKey(const Key('delete_account_submit')));
    await tester.pumpAndSettle();

    expect(find.byType(DeleteAccountDialog), findsNothing);
    expect(find.textContaining('Облачный аккаунт удалён'), findsOneWidget);
    expect(find.textContaining('вручную'), findsOneWidget);
  });

  testWidgets('AuthGate после удаления показывает AuthScreen', (tester) async {
    final fake = _FakeAuthService(_authenticatedStatus);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AuthGate(
          service: fake,
          enableEntitlementGate: false,
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AuthStatusCard(
                service: fake,
                orchestrator: testOrchestrator(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsNothing);

    await openDialogAndFill(tester);
    await tester.tap(find.byKey(const Key('delete_account_submit')));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.textContaining('Аккаунт удалён'), findsOneWidget);
  });
}
