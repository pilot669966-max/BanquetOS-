import 'dart:async';

import 'package:chef_book/models/auth_models.dart';
import 'package:chef_book/models/entitlement.dart';
import 'package:chef_book/screens/paywall_screen.dart';
import 'package:chef_book/services/auth_service.dart';
import 'package:chef_book/services/entitlement_service.dart';
import 'package:chef_book/utils/app_links.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAuthService extends AuthService {
  _FakeAuthService() : super(storage: const FlutterSecureStorage()) {
    statusNotifier.value = const AuthStatus(
      state: AuthAccessState.authenticated,
    );
  }

  int signOutCalls = 0;

  @override
  bool get isReady => true;

  @override
  String? get userEmail => 'chef@example.com';

  @override
  Future<void> init() async {}

  @override
  Future<void> signOut() async {
    signOutCalls++;
    statusNotifier.value = const AuthStatus(
      state: AuthAccessState.unauthenticated,
    );
  }
}

class _FakeEntitlementService extends EntitlementService {
  _FakeEntitlementService(AuthService auth)
      : super(auth: auth, storage: const FlutterSecureStorage());

  Future<EntitlementResult> Function(String key)? onActivate;
  int activateCalls = 0;

  @override
  Future<EntitlementResult> activate(String licenseKey) async {
    activateCalls++;
    final handler = onActivate;
    if (handler != null) return handler(licenseKey);
    const snap = EntitlementSnapshot(status: EntitlementStatus.active);
    stateNotifier.value = snap;
    return const EntitlementResult.ok(snap);
  }
}

const _activeSnap = EntitlementSnapshot(status: EntitlementStatus.active);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeAuthService auth;
  late _FakeEntitlementService entitlement;

  setUp(() {
    auth = _FakeAuthService();
    entitlement = _FakeEntitlementService(auth);
  });

  tearDown(() {
    entitlement.dispose();
  });

  Future<void> pumpPaywall(
    WidgetTester tester, {
    VoidCallback? onActivated,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PaywallScreen(
          service: entitlement,
          auth: auth,
          onActivated: onActivated,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('PaywallScreen: экран активации, ссылки и поддержка без цен',
      (tester) async {
    await pumpPaywall(tester);

    expect(find.text('Активация лицензии'), findsOneWidget);
    expect(find.byKey(const ValueKey('paywallKeyField')), findsOneWidget);
    expect(find.byKey(const ValueKey('paywallActivateButton')), findsOneWidget);
    expect(find.text('Аккаунт: chef@example.com'), findsOneWidget);
    expect(find.text(AppLinks.supportEmail), findsOneWidget);
    expect(find.text(AppLinks.privacyPolicyLabel), findsOneWidget);
    expect(find.text(AppLinks.termsOfUseLabel), findsOneWidget);
    // Модель M0 (B2B): никаких цен и покупок внутри приложения.
    expect(find.textContaining(RegExp(r'\$|₽|руб', caseSensitive: false)),
        findsNothing);
  });

  testWidgets('PaywallScreen: пустой ключ не отправляет запрос', (tester) async {
    await pumpPaywall(tester);

    await tester.tap(find.byKey(const ValueKey('paywallActivateButton')));
    await tester.pumpAndSettle();

    expect(entitlement.activateCalls, 0);
    expect(find.byKey(const ValueKey('paywallError')), findsOneWidget);
    expect(find.text('Введите ключ активации'), findsOneWidget);
  });

  testWidgets('PaywallScreen: состояние загрузки блокирует кнопку',
      (tester) async {
    final completer = Completer<EntitlementResult>();
    entitlement.onActivate = (_) => completer.future;
    await pumpPaywall(tester);

    await tester.enterText(
      find.byKey(const ValueKey('paywallKeyField')),
      'KEY-123',
    );
    await tester.tap(find.byKey(const ValueKey('paywallActivateButton')));
    await tester.pump();

    expect(entitlement.activateCalls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final button = tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('paywallActivateButton')),
    );
    expect(button.onPressed, isNull);

    completer.complete(const EntitlementResult.ok(_activeSnap));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('paywallSuccess')), findsOneWidget);
  });

  testWidgets('PaywallScreen: успешная активация вызывает onActivated',
      (tester) async {
    var activated = 0;
    await pumpPaywall(tester, onActivated: () => activated++);

    await tester.enterText(
      find.byKey(const ValueKey('paywallKeyField')),
      '  KEY-OK  ',
    );
    await tester.tap(find.byKey(const ValueKey('paywallActivateButton')));
    await tester.pumpAndSettle();

    expect(entitlement.activateCalls, 1);
    expect(activated, 1);
    expect(find.text('Ключ активирован. Доступ открыт.'), findsOneWidget);
    expect(find.byKey(const ValueKey('paywallError')), findsNothing);
  });

  testWidgets('PaywallScreen: ошибка активации показывает понятный текст',
      (tester) async {
    entitlement.onActivate = (_) async => const EntitlementResult.fail(
          'Ключ уже использован на другом устройстве',
          errorCode: 'KEY_ALREADY_USED',
        );
    await pumpPaywall(tester);

    await tester.enterText(
      find.byKey(const ValueKey('paywallKeyField')),
      'BAD-KEY',
    );
    await tester.tap(find.byKey(const ValueKey('paywallActivateButton')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('paywallError')), findsOneWidget);
    expect(find.text('Ключ уже использован на другом устройстве'),
        findsOneWidget);
  });

  testWidgets('PaywallScreen: выход из аккаунта вызывает signOut',
      (tester) async {
    await pumpPaywall(tester);

    final logout = find.byKey(const ValueKey('paywallLogoutButton'));
    await tester.ensureVisible(logout);
    await tester.tap(logout);
    await tester.pumpAndSettle();

    expect(auth.signOutCalls, 1);
  });

  testWidgets('PaywallScreen: кнопки копируют ссылки и email поддержки',
      (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await pumpPaywall(tester);
    for (final key in const [
      'paywallCopySupportButton',
      'paywallPrivacyButton',
      'paywallTermsButton',
    ]) {
      final button = find.byKey(ValueKey(key));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    expect(copied, [
      AppLinks.supportEmail,
      AppLinks.privacyPolicyUrl,
      AppLinks.termsOfUseUrl,
    ]);
  });

  testWidgets('PaywallScreen: узкий экран 320x568 без overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await pumpPaywall(tester);
    expect(tester.takeException(), isNull);
  });
}
