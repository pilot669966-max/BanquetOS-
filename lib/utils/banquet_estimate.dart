import '../models/app_settings.dart';
import '../models/banquet_order.dart';
import 'formatters.dart';

/// Шапка компании для текстовых документов: название, адрес, контакты.
/// Пустые поля пропускаются; если данных нет — возвращает пустой список.
List<String> buildCompanyTextHeader(AppSettings? settings) {
  if (settings == null) return const [];
  final lines = <String>[];
  final name = settings.companyName.trim();
  final address = settings.companyAddress.trim();
  final phone = settings.companyPhone.trim();
  final email = settings.companyEmail.trim();
  final contacts = [phone, email].where((part) => part.isNotEmpty).join(' · ');

  if (name.isNotEmpty) lines.add(name);
  if (address.isNotEmpty) lines.add(address);
  if (contacts.isNotEmpty) lines.add(contacts);
  if (lines.isNotEmpty) lines.add('');
  return lines;
}

/// Аккуратный текст сметы банкета для заказчика (WhatsApp / Telegram).
///
/// Перечень блюд с порциями, ценой за порцию и суммой позиции,
/// итоговая стоимость банкета и общий вес.
String buildBanquetEstimateText(
  BanquetOrder order, {
  AppSettings? settings,
}) {
  final b = StringBuffer();
  for (final line in buildCompanyTextHeader(settings)) {
    b.writeln(line);
  }
  b
    ..writeln('КОММЕРЧЕСКОЕ ПРЕДЛОЖЕНИЕ (СМЕТА БАНКЕТА)')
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

  // Расходы и логистика: клиенту показываем только продажную цену,
  // себестоимость в коммерческое предложение не попадает.
  if (order.extraExpenses.isNotEmpty) {
    b
      ..writeln()
      ..writeln('Дополнительные услуги и логистика:');
    for (var i = 0; i < order.extraExpenses.length; i++) {
      final expense = order.extraExpenses[i];
      final title = expense.title.trim().isEmpty
          ? expense.category.label
          : expense.title.trim();
      b.writeln(
        '${i + 1}. $title (${expense.category.label}) — '
        '${AppFormats.money(expense.clientPrice)}',
      );
    }
  }

  // В клиентском документе только продажные цены: себестоимость, наценка,
  // брутто и внутренние заметки сюда не попадают.
  b
    ..writeln()
    ..writeln('Итого по банкету: ${AppFormats.money(order.totalAmount)}')
    ..writeln('Общий вес: ${AppFormats.kg(order.totalWeightKg)}')
    ..writeln('Предоплата: ${AppFormats.money(order.prepaymentSum)}')
    ..writeln('Остаток к доплате: ${AppFormats.money(order.remainder)}');

  return b.toString();
}
