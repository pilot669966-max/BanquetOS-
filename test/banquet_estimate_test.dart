import 'package:chef_book/models/banquet_order.dart';
import 'package:chef_book/utils/banquet_estimate.dart';
import 'package:chef_book/utils/formatters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
}
