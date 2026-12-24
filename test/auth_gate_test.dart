import 'dart:async';
import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/auth_models.dart';
import 'package:chef_book/screens/auth/auth_screen.dart';
import 'package:chef_book/screens/auth_gate.dart';
import 'package:chef_book/screens/main_screen.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/theme/app_theme.dart';
import 'package:chef_book/widgets/auth_status_card.dart';
import 'package:chef_book/widgets/clock_tampered_banner.dart';
import 'package:chef_book/widgets/trial_banner.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Фейковый сервис без сети и хранилища: UI-тесты только проверяют гейтинг.
class _FakeAuthService extends AuthService {
  _FakeAuthService(
    AuthStatus status, {
    this.startupResult = StartupSessionResult.none,
  }) : super(storage: const FlutterSecureStorage()) {
    statusNotifier.value = status;
  }

  @override
  bool get isReady => true;

  @override
  Future<void> init() async {}

  StartupSessionResult startupResult;
  Future<StartupSessionResult> Function()? onRestoreSession;
  int restoreCalls = 0;
  int signOutCalls = 0;
  final List<bool> signInRememberMe = [];
  final List<bool> signUpRememberMe = [];

  @override
  Future<StartupSessionResult> restoreSession() {
    restoreCalls++;
    final handler = onRestoreSession;
    if (handler != null) return handler();
    return Future.value(startupResult);
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    statusNotifier.value = const AuthStatus(
      state: AuthAccessState.unauthenticated,
    );
  }

  Future<AuthResult> Function(String email, String password)? onSignUp;
  Future<AuthResult> Function(String email, String password)? onSignIn;
  Future<AuthResult> Function(String email)? onResend;
  Future<AuthResult> Function(String email)? onResetPassword;
  final List<String> resendCalls = [];
  final List<String> resetCalls = [];

  @override
  Future<AuthResult> signUp(
    String email,
    String password, {
    bool rememberMe = true,
  }) async {
    signUpRememberMe.add(rememberMe);
    final handler = onSignUp;
    if (handler == null) {
      return super.signUp(email, password, rememberMe: rememberMe);
    }
    return handler(email, password);
  }

  @override
  Future<AuthResult> signIn(
    String email,
    String password, {
    bool rememberMe = true,
  }) async {
    signInRememberMe.add(rememberMe);
    final handler = onSignIn;
    if (handler == null) {
      return super.signIn(email, password, rememberMe: rememberMe);
    }
    return handler(email, password);
  }

  @override
  Future<AuthResult> resendConfirmation(String email) async {
    resendCalls.add(email);
    final handler = onResend;
    if (handler == null) return const AuthResult.ok('Письмо отправлено повторно');
    return handler(email);
  }

  @override
  Future<AuthResult> requestPasswordReset(String email) async {
    resetCalls.add(email);
    final handler = onResetPassword;
    if (handler == null) {
      return const AuthResult.ok(
        'Если этот email зарегистрирован, мы отправили письмо для сброса '
        'пароля. Проверьте почту, в том числе папку «Спам».',
      );
    }
    return handler(email);
  }
}

/// Простейший экран со своим состоянием: проверяет, что AuthGate не
/// пересоздаёт основной экран при смене статуса доступа и баннеров.
class _StateProbe extends StatefulWidget {
  const _StateProbe();

  @override
  State<_StateProbe> createState() => _StateProbeState();
}

class _StateProbeState extends State<_StateProbe> {
  int counter = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => setState(() => counter++),
          child: Text('probe $counter'),
        ),
      ),
    );
  }
}

void expectNoLegacyTexts() {
  expect(
    find.textContaining(RegExp('активир', caseSensitive: false)),
    findsNothing,
  );
  expect(
    find.textContaining(RegExp(r'(^|[^а-яёa-z])ключ', caseSensitive: false)),
    findsNothing,
  );
  expect(
    find.textContaining(RegExp('лиценз', caseSensitive: false)),
    findsNothing,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Hive во временном каталоге — как в widget_test.dart.
    final dir = await Directory.systemTemp.createTemp('chefbook_auth_gate_test');
    await DatabaseService.instance.init(path: dir.path);
  });

  Widget app(AuthService service) => MaterialApp(
        theme: AppTheme.light,
        home: AuthGate(service: service, enableEntitlementGate: false),
      );

  Widget cardApp(AuthService service) => MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: AuthStatusCard(service: service),
          ),
        ),
      );

  Widget authScreen(AuthService service) => MaterialApp(
        theme: AppTheme.light,
        home: AuthScreen(service: service),
      );

  Future<void> fillAndSubmitAuth(
    WidgetTester tester, {
    required String email,
    required String password,
    required bool register,
  }) async {
    if (register) {
      await tester.tap(find.text('Регистрация'));
      await tester.pumpAndSettle();
    }
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), email);
    await tester.enterText(fields.at(1), password);
    await tester.tap(find.widgetWithText(
      ElevatedButton,
      register ? 'Зарегистрироваться' : 'Войти',
    ));
    await tester.pumpAndSettle();
  }

  const pendingResult = AuthResult(
    success: true,
    errorMessage: 'Регистрация выполнена — подтвердите email по ссылке',
    emailConfirmationRequired: true,
  );

  testWidgets('trialActive: показывает баннер триала и MainScreen',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialActive, trialDaysLeft: 7),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(TrialBanner), findsOneWidget);
    expect(find.text('Осталось 7 дн.'), findsOneWidget);
    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
    expectNoLegacyTexts();
  });

  testWidgets('authenticated (онлайн): показывает MainScreen без баннера',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.authenticated,
        userEmail: 'chef@example.com',
        isOffline: false,
      ),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(TrialBanner), findsNothing);
    expect(find.byType(AuthScreen), findsNothing);
    expect(find.byType(ClockTamperedBanner), findsNothing);
  });

  testWidgets('authenticated (офлайн): показывает MainScreen без баннера',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.authenticated,
        userEmail: 'chef@example.com',
        isOffline: true,
      ),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(TrialBanner), findsNothing);
    expect(find.byType(AuthScreen), findsNothing);
  });

  testWidgets('trialExpired: блокирует приложение и показывает AuthScreen',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(MainScreen), findsNothing);
    expect(find.byType(TrialBanner), findsNothing);
    expectNoLegacyTexts();
  });

  testWidgets('unauthenticated: показывает AuthScreen', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.unauthenticated),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(MainScreen), findsNothing);
    expectNoLegacyTexts();
  });

  testWidgets('тап «Войти» на баннере открывает AuthScreen', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialActive, trialDaysLeft: 3),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    final loginButton = find.descendant(
      of: find.byType(TrialBanner),
      matching: find.text('Войти'),
    );
    expect(loginButton, findsOneWidget);

    await tester.tap(loginButton);
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expectNoLegacyTexts();
  });

  testWidgets('реактивно переключается при смене статуса после входа',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);

    service.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.authenticated,
      userEmail: 'chef@example.com',
    );
    await tester.pumpAndSettle();

    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
  });

  testWidgets(
      'состояние MainScreen сохраняется при переходах '
      'trialActive ↔ authenticated ↔ clockTampered', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialActive, trialDaysLeft: 5),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AuthGate(
          service: service,
          enableEntitlementGate: false,
          child: const _StateProbe(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('probe 0'));
    await tester.pump();
    expect(find.text('probe 1'), findsOneWidget);

    service.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.authenticated,
      userEmail: 'chef@example.com',
    );
    await tester.pumpAndSettle();
    expect(find.text('probe 1'), findsOneWidget);
    expect(find.byType(TrialBanner), findsNothing);

    service.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.authenticated,
      userEmail: 'chef@example.com',
      clockTampered: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('probe 1'), findsOneWidget);
    expect(find.byType(ClockTamperedBanner), findsOneWidget);

    service.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.trialActive,
      trialDaysLeft: 4,
      clockTampered: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('probe 1'), findsOneWidget);
    expect(find.byType(TrialBanner), findsOneWidget);
    expect(find.byType(ClockTamperedBanner), findsOneWidget);

    service.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.trialExpired,
    );
    await tester.pumpAndSettle();
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.text('probe 1'), findsNothing);
  });

  testWidgets('clockTampered: показывает предупреждение без кнопок активации',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.trialActive,
        trialDaysLeft: 5,
        clockTampered: true,
      ),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(ClockTamperedBanner), findsOneWidget);
    expect(find.textContaining('системного времени'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ClockTamperedBanner),
        matching: find.byType(TextButton),
      ),
      findsNothing,
    );
    expect(find.text('Ключ'), findsNothing);
    expect(find.byType(TrialBanner), findsOneWidget);
    expect(find.byType(MainScreen), findsOneWidget);
    expectNoLegacyTexts();
  });

  testWidgets('clockTampered + authenticated: доступен MainScreen',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.authenticated,
        userEmail: 'chef@example.com',
        clockTampered: true,
      ),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(ClockTamperedBanner), findsOneWidget);
    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
    expectNoLegacyTexts();
  });

  testWidgets('clockTampered + trialExpired: AuthScreen и баннер',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.trialExpired,
        clockTampered: true,
      ),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(ClockTamperedBanner), findsOneWidget);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(MainScreen), findsNothing);
    expectNoLegacyTexts();
  });

  testWidgets('AuthStatusCard: статус «Триал» и кнопка «Войти»',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialActive, trialDaysLeft: 3),
    );
    await tester.pumpWidget(cardApp(service));
    await tester.pumpAndSettle();

    expect(find.text('Аккаунт'), findsOneWidget);
    expect(find.text('Триал'), findsOneWidget);
    expect(find.text('Осталось 3 дн.'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Войти'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Выйти'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AuthStatusCard),
        matching: find.byType(OutlinedButton),
      ),
      findsOneWidget,
    );
    expectNoLegacyTexts();
  });

  testWidgets('AuthStatusCard: статус «Вход выполнен», email и «Выйти»',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.authenticated,
        userEmail: 'chef@example.com',
        isOffline: false,
      ),
    );
    await tester.pumpWidget(cardApp(service));
    await tester.pumpAndSettle();

    expect(find.text('Аккаунт'), findsOneWidget);
    expect(find.text('Вход выполнен'), findsOneWidget);
    expect(find.text('chef@example.com'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Выйти'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Войти'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AuthStatusCard),
        matching: find.byType(OutlinedButton),
      ),
      findsOneWidget,
    );
    expectNoLegacyTexts();
  });

  testWidgets('AuthStatusCard: статус «Офлайн-сессия», email и «Выйти»',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.authenticated,
        userEmail: 'chef@example.com',
        isOffline: true,
      ),
    );
    await tester.pumpWidget(cardApp(service));
    await tester.pumpAndSettle();

    expect(find.text('Офлайн-сессия'), findsOneWidget);
    expect(find.text('Вход выполнен'), findsNothing);
    expect(find.text('chef@example.com'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Выйти'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Войти'), findsNothing);
    expectNoLegacyTexts();
  });

  for (final state in [
    AuthAccessState.trialExpired,
    AuthAccessState.unauthenticated,
  ]) {
    testWidgets('AuthStatusCard: статус «Требуется вход» ($state)',
        (tester) async {
      final service = _FakeAuthService(AuthStatus(state: state));
      await tester.pumpWidget(cardApp(service));
      await tester.pumpAndSettle();

      expect(find.text('Требуется вход'), findsOneWidget);
      expect(find.textContaining('Войдите в аккаунт'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Войти'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Выйти'), findsNothing);
      expectNoLegacyTexts();
    });
  }

  testWidgets('AuthStatusCard: диалог выхода без лицензии', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.authenticated,
        userEmail: 'chef@example.com',
      ),
    );
    await tester.pumpWidget(cardApp(service));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Выйти'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Выйти из аккаунта?'), findsOneWidget);
    expect(find.textContaining('Сессия на этом устройстве'), findsOneWidget);
    expect(find.text('Отмена'), findsOneWidget);
    expectNoLegacyTexts();

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Выйти'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('AuthStatusCard: «Войти» открывает AuthScreen', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialActive, trialDaysLeft: 2),
    );
    await tester.pumpWidget(cardApp(service));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Войти'));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expectNoLegacyTexts();
  });

  testWidgets('320x568: баннер триала без overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialActive, trialDaysLeft: 14),
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(TrialBanner), findsOneWidget);
    expect(find.byType(MainScreen), findsOneWidget);
  });

  testWidgets(
      'AuthScreen: регистрация без сессии показывает постоянный блок '
      '«Подтвердите email»', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    service.onSignUp = (_, _) async => pendingResult;
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await fillAndSubmitAuth(
      tester,
      email: 'new@example.com',
      password: 'secret1',
      register: true,
    );

    expect(find.text('Подтвердите email'), findsOneWidget);
    expect(find.textContaining('new@example.com'), findsOneWidget);
    expect(find.textContaining('Если адрес новый'), findsOneWidget);
    expect(
      find.widgetWithText(ElevatedButton, 'Отправить письмо ещё раз'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(TextButton, 'Перейти ко входу'),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);

    // Блок постоянный: не исчезает со временем, как SnackBar.
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Подтвердите email'), findsOneWidget);
  });

  testWidgets(
      'AuthScreen: «Отправить письмо ещё раз» вызывает resendConfirmation',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    service.onSignUp = (_, _) async => pendingResult;
    final completer = Completer<AuthResult>();
    service.onResend = (_) => completer.future;
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await fillAndSubmitAuth(
      tester,
      email: 'new@example.com',
      password: 'secret1',
      register: true,
    );

    await tester.tap(
      find.widgetWithText(ElevatedButton, 'Отправить письмо ещё раз'),
    );
    await tester.pump();

    expect(service.resendCalls, ['new@example.com']);
    // Пока запрос в полёте, кнопка заблокирована.
    expect(
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
      isNull,
    );

    completer.complete(const AuthResult.ok('Письмо отправлено повторно'));
    await tester.pumpAndSettle();

    expect(find.text('Письмо отправлено повторно'), findsOneWidget);
    expect(
      find.widgetWithText(ElevatedButton, 'Отправить письмо ещё раз'),
      findsOneWidget,
    );
  });

  testWidgets(
      'AuthScreen: «Перейти ко входу» убирает блок ожидания и сохраняет email',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    service.onSignUp = (_, _) async => pendingResult;
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await fillAndSubmitAuth(
      tester,
      email: 'new@example.com',
      password: 'secret1',
      register: true,
    );
    expect(find.text('Подтвердите email'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Перейти ко входу'));
    await tester.pumpAndSettle();

    expect(find.text('Подтвердите email'), findsNothing);
    expect(find.widgetWithText(ElevatedButton, 'Войти'), findsOneWidget);
    final emailField =
        tester.widget<TextFormField>(find.byType(TextFormField).at(0));
    expect(emailField.controller?.text, 'new@example.com');
  });

  testWidgets(
      'AuthScreen: ошибка входа до подтверждения показывает сообщение '
      'про подтверждение email', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    service.onSignIn = (_, _) async => const AuthResult.fail(
          'Подтвердите email по ссылке из письма, затем войдите.',
        );
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await fillAndSubmitAuth(
      tester,
      email: 'new@example.com',
      password: 'secret1',
      register: false,
    );

    expect(
      find.text('Подтвердите email по ссылке из письма, затем войдите.'),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Подтвердите email'), findsNothing);
  });

  testWidgets(
      'AuthScreen: «Забыли пароль?» видна в режиме входа и отсутствует '
      'в режиме регистрации', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    expect(find.text('Забыли пароль?'), findsOneWidget);

    await tester.tap(find.text('Регистрация'));
    await tester.pumpAndSettle();

    expect(find.text('Забыли пароль?'), findsNothing);
    expectNoLegacyTexts();
  });

  testWidgets(
      'AuthScreen: пустой и некорректный email не отправляют запрос '
      'и показывают ошибку валидации', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Забыли пароль?'));
    await tester.pumpAndSettle();

    expect(find.text('Введите email'), findsOneWidget);
    expect(service.resetCalls, isEmpty);

    await tester.enterText(find.byType(TextFormField).at(0), 'bad-email');
    await tester.tap(find.widgetWithText(TextButton, 'Забыли пароль?'));
    await tester.pumpAndSettle();

    expect(find.text('Некорректный email'), findsOneWidget);
    expect(service.resetCalls, isEmpty);
  });

  testWidgets(
      'AuthScreen: сброс пароля валидирует только email, блокирует элементы '
      'в полёте и показывает постоянную карточку после успеха',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    final completer = Completer<AuthResult>();
    service.onResetPassword = (_) => completer.future;
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).at(0),
      '  user@example.com  ',
    );
    await tester.tap(find.widgetWithText(TextButton, 'Забыли пароль?'));
    await tester.pump();

    expect(service.resetCalls, ['user@example.com']);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Забыли пароль?'),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<ElevatedButton>(
            find.widgetWithText(ElevatedButton, 'Войти'),
          )
          .onPressed,
      isNull,
    );

    completer.complete(const AuthResult.ok(
      'Если этот email зарегистрирован, мы отправили письмо для сброса '
      'пароля. Проверьте почту, в том числе папку «Спам».',
    ));
    await tester.pumpAndSettle();

    expect(find.text('Проверьте почту'), findsOneWidget);
    expect(find.textContaining('Если этот email зарегистрирован'), findsOneWidget);
    expect(find.textContaining('user@example.com'), findsOneWidget);
    expect(find.textContaining('придумайте новый пароль'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    // Карточка постоянная: не исчезает со временем, как SnackBar.
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Проверьте почту'), findsOneWidget);
  });

  testWidgets(
      'AuthScreen: «Вернуться ко входу» убирает карточку сброса, оставляет '
      'режим входа и сохранённый email', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'user@example.com');
    await tester.tap(find.widgetWithText(TextButton, 'Забыли пароль?'));
    await tester.pumpAndSettle();
    expect(find.text('Проверьте почту'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Вернуться ко входу'));
    await tester.pumpAndSettle();

    expect(find.text('Проверьте почту'), findsNothing);
    expect(find.widgetWithText(ElevatedButton, 'Войти'), findsOneWidget);
    expect(find.text('Забыли пароль?'), findsOneWidget);
    final emailField =
        tester.widget<TextFormField>(find.byType(TextFormField).at(0));
    expect(emailField.controller?.text, 'user@example.com');
  });

  testWidgets(
      'AuthScreen: ошибка сброса пароля показывает SnackBar, карточка '
      'не появляется, элементы снова активны', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    service.onResetPassword = (_) async => const AuthResult.fail(
          'Письмо уже отправлялось недавно. Попробуйте отправить его чуть позже.',
        );
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'user@example.com');
    await tester.tap(find.widgetWithText(TextButton, 'Забыли пароль?'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Письмо уже отправлялось недавно. Попробуйте отправить его чуть позже.',
      ),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Проверьте почту'), findsNothing);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Забыли пароль?'),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<ElevatedButton>(
            find.widgetWithText(ElevatedButton, 'Войти'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets(
      'AuthGate: во время restoreSession показывает сплэш без AuthScreen',
      (tester) async {
    final completer = Completer<StartupSessionResult>();
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.unauthenticated),
    );
    service.onRestoreSession = () => completer.future;

    await tester.pumpWidget(app(service));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(AuthScreen), findsNothing);
    expect(service.restoreCalls, 1);

    completer.complete(StartupSessionResult.online);
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  for (final result in [
    StartupSessionResult.online,
    StartupSessionResult.offline,
  ]) {
    testWidgets('AuthGate: restoreSession $result → MainScreen',
        (tester) async {
      final service = _FakeAuthService(
        AuthStatus(
          state: AuthAccessState.authenticated,
          userEmail: 'chef@example.com',
          isOffline: result == StartupSessionResult.offline,
        ),
        startupResult: result,
      );
      await tester.pumpWidget(app(service));
      await tester.pumpAndSettle();

      expect(service.restoreCalls, 1);
      expect(find.byType(MainScreen), findsOneWidget);
      expect(find.byType(AuthScreen), findsNothing);
    });
  }

  testWidgets('AuthGate: expired → AuthScreen с сообщением', (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
      startupResult: StartupSessionResult.expired,
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.text('Сессия истекла. Войдите снова.'), findsOneWidget);
  });

  testWidgets('AuthGate: offlineExpired → AuthScreen с сообщением',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
      startupResult: StartupSessionResult.offlineExpired,
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expect(
      find.text('Нет подключения, срок сессии истёк. Войдите снова.'),
      findsOneWidget,
    );
  });

  testWidgets('AuthGate: deviceLimit → AuthScreen с сообщением',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
      startupResult: StartupSessionResult.deviceLimit,
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expect(
      find.text(
        'Устройство заменено или лимит устройств превышен. Войдите снова.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('AuthGate: notice сбрасывается после успешного входа',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
      startupResult: StartupSessionResult.expired,
    );
    await tester.pumpWidget(app(service));
    await tester.pumpAndSettle();
    expect(find.text('Сессия истекла. Войдите снова.'), findsOneWidget);

    service.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.authenticated,
      userEmail: 'chef@example.com',
    );
    await tester.pumpAndSettle();
    expect(find.byType(MainScreen), findsOneWidget);

    // Даём SnackBar исчезнуть и возвращаемся на экран входа.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    service.statusNotifier.value = const AuthStatus(
      state: AuthAccessState.trialExpired,
    );
    await tester.pumpAndSettle();

    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.text('Сессия истекла. Войдите снова.'), findsNothing);
  });

  testWidgets(
      'AuthScreen: «Запомнить меня» включён по умолчанию и передаётся в signIn',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    service.onSignIn = (_, _) async => const AuthResult.ok();
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    expect(find.text('Запомнить меня'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);

    await fillAndSubmitAuth(
      tester,
      email: 'chef@example.com',
      password: 'secret1',
      register: false,
    );

    expect(service.signInRememberMe, [true]);
  });

  testWidgets(
      'AuthScreen: переключатель «Запомнить меня» передаёт rememberMe: false',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    service.onSignIn = (_, _) async => const AuthResult.ok();
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Запомнить меня'));
    await tester.pump();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);

    await fillAndSubmitAuth(
      tester,
      email: 'chef@example.com',
      password: 'secret1',
      register: false,
    );

    expect(service.signInRememberMe, [false]);
  });

  testWidgets('AuthScreen: регистрация передаёт rememberMe в signUp',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(state: AuthAccessState.trialExpired),
    );
    service.onSignUp = (_, _) async => pendingResult;
    await tester.pumpWidget(authScreen(service));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Регистрация'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Запомнить меня'));
    await tester.pump();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'new@example.com');
    await tester.enterText(fields.at(1), 'secret1');
    await tester.tap(
      find.widgetWithText(ElevatedButton, 'Зарегистрироваться'),
    );
    await tester.pumpAndSettle();

    expect(service.signUpRememberMe, [false]);
  });

  testWidgets('AuthGate: выход из аккаунта возвращает на AuthScreen',
      (tester) async {
    final service = _FakeAuthService(
      const AuthStatus(
        state: AuthAccessState.authenticated,
        userEmail: 'chef@example.com',
      ),
      startupResult: StartupSessionResult.online,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AuthGate(
          service: service,
          enableEntitlementGate: false,
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AuthStatusCard(service: service),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(OutlinedButton, 'Выйти'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Выйти'),
      ),
    );
    await tester.pumpAndSettle();

    expect(service.signOutCalls, 1);
    expect(find.byType(AuthScreen), findsOneWidget);
    expect(find.byType(MainScreen), findsNothing);
  });
}
