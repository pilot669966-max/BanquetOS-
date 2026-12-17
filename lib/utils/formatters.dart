import 'package:intl/intl.dart';

/// Форматирование по SPEC: валюта BYN, даты ДД.ММ.ГГГГ, русский язык.
class AppFormats {
  AppFormats._();

  static final NumberFormat _money = NumberFormat('#,##0.00', 'ru_RU');
  static final NumberFormat _weight = NumberFormat('#,##0.###', 'ru_RU');
  static final DateFormat _date = DateFormat('dd.MM.yyyy');

  /// Сумма в BYN, например «1 234,50 BYN».
  static String money(num value) => '${_money.format(value)} BYN';

  /// Вес в кг, например «12,5 кг».
  static String kg(num value) => '${_weight.format(value)} кг';

  /// Вес в г, например «250 г».
  static String grams(num value) => '${_weight.format(value)} г';

  /// Дата в формате ДД.ММ.ГГГГ.
  static String date(DateTime value) => _date.format(value);
}

/// Генерация уникальных id для записей локальной БД.
String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);