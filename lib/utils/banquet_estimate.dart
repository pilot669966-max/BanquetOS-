import '../models/banquet_order.dart';
import 'formatters.dart';

/// Аккуратный текст сметы банкета для заказчика (WhatsApp / Telegram).
///
/// Перечень блюд с порциями, ценой за порцию и суммой позиции,
/// итоговая стоимость банкета и общий вес.
String buildBanquetEstimateText(BanquetOrder order) {
  final b = StringBuffer()
    ..writeln('СМЕТА БАНКЕТА')
    ..writeln('Заказчик: ${order.customer}')
    ..writeln('Дата: ${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}')
    ..writeln();

  if (order.dishes.isEmpty) {
    b.writeln('Смета пуста — блюда не добавлены.');
  } else {
    for (var i = 0; i < order.dishes.length; i++) {
      final dish = order.dishes[i];
      final name = dish.dishName.trim().isEmpty ? 'Блюдо без названия' : dish.dishName.trim();
      final portions = AppFormats.number(dish.portions, decimals: 3);
      b.writeln(
        '${i + 1}. $name — $portions порц. × ${AppFormats.money(dish.pricePerPortion)} '
        '= ${AppFormats.money(dish.total)}',
      );
    }
  }

  b
    ..writeln()
    ..writeln('Итого по банкету: ${AppFormats.money(order.totalAmount)}')
    ..writeln('Общий вес: ${AppFormats.kg(order.totalWeightKg)}');

  return b.toString();
}
