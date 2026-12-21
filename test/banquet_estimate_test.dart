import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/screens/banquet_estimate_preview_screen.dart';
import 'package:chef_book/utils/banquet_estimate.dart';
import 'package:chef_book/utils/formatters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_banquet_test');
    await DatabaseService.instance.init(path: dir.path, inMemory: true);
  });
  BanquetOrder sampleOrder() => BanquetOrder(
        id: 'order-1',
        customer: 'ООО «Тест» (Иванов И.И.)',
        guestCount: 10,
        eventDate: DateTime(2026, 5, 1),
        dishes: [
          OrderDish(
            recipeId: 'r1',
            dishName: 'Салат «Цезарь»',
            yieldGrams: 150,
            portions: 10,
            pricePerPortion: 12.5,
          ),
          OrderDish(
            recipeId: 'r2',
            dishName: 'Борщ',
            yieldGrams: 250,
            portions: 10,
            pricePerPortion: 8,
          ),
        ],
      );

  test('текст сметы содержит заголовок, заказчика, блюда и итог', () {
    final order = sampleOrder();
    final text = buildBanquetEstimateText(order);

    expect(text, contains('СМЕТА БАНКЕТА'));
    expect(text, contains('ООО «Тест»'));
    expect(text, contains('Салат «Цезарь»'));
    expect(text, contains('Борщ'));
    expect(text, contains(AppFormats.money(12.5)));
    expect(text, contains(AppFormats.money(order.totalAmount)));
    expect(text, contains(AppFormats.kg(order.totalWeightKg)));
  });

  test('итог пересчитывается после изменения цены за порцию', () {
    final order = sampleOrder();
    final before = buildBanquetEstimateText(order);
    order.dishes.first.pricePerPortion = 20;
    final after = buildBanquetEstimateText(order);

    expect(after, isNot(before));
    expect(after, contains(AppFormats.money(20 * 10)));
    expect(after, contains(AppFormats.money(order.totalAmount)));
  });

  test('пустая смета не падает и помечается как пустая', () {
    final order = BanquetOrder(id: 'empty', customer: 'Без блюд');
    final text = buildBanquetEstimateText(order);

    expect(text, contains('Смета пуста'));
    expect(text, contains(AppFormats.money(0)));
  });

  testWidgets('ввод цены сохраняется с задержкой, последнее значение выигрывает',
      (tester) async {
    final order = sampleOrder();
    final db = DatabaseService.instance;
    // Hive пишет на диск через реальный async — в testWidgets нужен runAsync.
    await tester.runAsync(() => db.saveOrder(order));

    await tester.pumpWidget(
      const MaterialApp(
        home: BanquetEstimatePreviewScreen(orderId: 'order-1'),
      ),
    );
    await tester.pumpAndSettle();

    final priceField = find.byType(TextField).first;
    await tester.enterText(priceField, '25');
    await tester.pump(const Duration(milliseconds: 100));
    // До истечения debounce в хранилище ещё старое значение.
    expect(db.getOrder('order-1')!.dishes.first.pricePerPortion, 12.5);

    await tester.enterText(priceField, '40');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(db.getOrder('order-1')!.dishes.first.pricePerPortion, 40);
    expect(tester.widget<TextField>(priceField).controller?.text, '40');
  });

  testWidgets('отложенное сохранение сбрасывается при закрытии экрана',
      (tester) async {
    final order = sampleOrder();
    final db = DatabaseService.instance;
    await tester.runAsync(() => db.saveOrder(order));

    await tester.pumpWidget(
      const MaterialApp(
        home: BanquetEstimatePreviewScreen(orderId: 'order-1'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '55');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(db.getOrder('order-1')!.dishes.first.pricePerPortion, 55);
  });
}
