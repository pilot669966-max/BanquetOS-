import 'package:flutter_test/flutter_test.dart';
import 'package:chef_book/models/auth_models.dart';
import 'package:chef_book/screens/auth/replace_device_dialog.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('успешная замена закрывает диалог и возвращает true',
      (tester) async {
    var calls = 0;
    Future<bool>? resultFuture;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () {
                  resultFuture = showReplaceDeviceDialog(
                    context,
                    email: 'cook@example.com',
                    onConfirm: () async {
                      calls++;
                      return const AuthResult.ok();
                    },
                  );
                },
                child: const Text('Открыть'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Достигнут лимит устройств. Заменить другое устройство на это?',
      ),
      findsOneWidget,
    );
    expect(find.text('cook@example.com'), findsOneWidget);

    await tester.tap(find.text('Заменить устройство'));
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(await resultFuture!, isTrue);
    expect(find.text('Заменить устройство'), findsNothing);
  });

  testWidgets('ошибка показывает сообщение и оставляет диалог открытым',
      (tester) async {
    var calls = 0;
    Future<bool>? resultFuture;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () {
                  resultFuture = showReplaceDeviceDialog(
                    context,
                    email: 'cook@example.com',
                    onConfirm: () async {
                      calls++;
                      return const AuthResult.fail('Сервер недоступен');
                    },
                  );
                },
                child: const Text('Открыть'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Заменить устройство'));
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(find.text('Сервер недоступен'), findsOneWidget);
    expect(find.text('Заменить устройство'), findsOneWidget);

    // После ошибки можно повторить попытку или отменить.
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(await resultFuture!, isFalse);
  });

  testWidgets('Отмена возвращает false и не вызывает onConfirm',
      (tester) async {
    var calls = 0;
    Future<bool>? resultFuture;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () {
                  resultFuture = showReplaceDeviceDialog(
                    context,
                    email: 'cook@example.com',
                    onConfirm: () async {
                      calls++;
                      return const AuthResult.ok();
                    },
                  );
                },
                child: const Text('Открыть'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();

    expect(calls, 0);
    expect(await resultFuture!, isFalse);
    expect(find.text('Заменить устройство'), findsNothing);
  });
}
