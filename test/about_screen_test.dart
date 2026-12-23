import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/screens/about_screen.dart';
import 'package:chef_book/screens/settings_screen.dart';
import 'package:chef_book/utils/app_links.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_about_test');
    await DatabaseService.instance.init(path: dir.path);
  });

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('AboutScreen показывает версию, ссылки и контакт поддержки',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: AboutScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text(AppLinks.appName), findsOneWidget);
    expect(find.text('Версия $kAppVersion (сборка $kAppBuildNumber)'),
        findsOneWidget);
    expect(find.text(AppLinks.privacyPolicyLabel), findsOneWidget);
    expect(find.text(AppLinks.privacyPolicyUrl), findsOneWidget);
    expect(find.text(AppLinks.termsOfUseLabel), findsOneWidget);
    expect(find.text(AppLinks.termsOfUseUrl), findsOneWidget);
    expect(find.text(AppLinks.supportEmail), findsOneWidget);
    expect(find.text('Скопировать'), findsNWidgets(3));
    expect(find.text('Поделиться'), findsNWidgets(3));
  });

  testWidgets('переход в «О приложении» из настроек', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: SettingsScreen()),
    );
    await tester.pumpAndSettle();

    final tile = find.text('О приложении');
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tile, findsOneWidget);

    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(find.byType(AboutScreen), findsOneWidget);
    expect(find.text('Версия $kAppVersion (сборка $kAppBuildNumber)'),
        findsOneWidget);
  });

  testWidgets('узкий экран 320x568: вёрстка AboutScreen без overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: AboutScreen()),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
