import 'package:intl/intl.dart';

/// Форматирование по SPEC: валюта BYN, даты ДД.ММ.ГГГГ, русский язык.
class AppFormats {
  AppFormats._();

  static final NumberFormat _money = NumberFormat('#,##0.00', 'ru_RU');
  static final NumberFormat _weight = NumberFormat('#,##0.###', 'ru_RU');
  static final DateFormat _date = DateFormat('dd.MM.yyyy');

  static num _finite(num value) {
    if (value is double && !value.isFinite) return 0;
    return value;
  }

  /// Сумма в BYN, например «1 234,50 BYN».
  static String money(num value) => '${_money.format(_finite(value))} BYN';

  /// Вес в кг, например «12,5 кг».
  static String kg(num value) => '${_weight.format(_finite(value))} кг';

  /// Вес в г, например «250 г».
  static String grams(num value) => '${_weight.format(_finite(value))} г';

  /// Дата в формате ДД.ММ.ГГГГ.
  static String date(DateTime value) => _date.format(value);

  /// Число без лишних нулей, например «15,63».
  static String number(num value, {int decimals = 2}) {
    final text = _finite(value).toStringAsFixed(decimals);
    final trimmed = text.contains('.')
        ? text.replaceFirst(RegExp(r'\.?0+$'), '')
        : text;
    return trimmed.replaceAll('.', ',');
  }

  /// Процент, например «20%» или «12,5%».
  static String percent(num value, {int decimals = 1}) => '${number(value, decimals: decimals)}%';

  /// Склонение: 1 гость, 2 гостя, 5 гостей.
  static String guests(int n) {
    final mod10 = n % 10;
    final mod100 = n % 100;
    if (mod10 == 1 && mod100 != 11) return '$n гость';
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return '$n гостя';
    return '$n гостей';
  }
}

/// Парсинг числа из поля ввода: допускает запятую и точку как разделитель.
double? parseDecimal(String text) {
  final normalized = text.trim().replaceAll(',', '.').replaceAll(' ', '');
  if (normalized.isEmpty) return null;
  final value = double.tryParse(normalized);
  if (value == null || value.isNaN || value.isInfinite) return null;
  return value;
}

/// Генерация уникальных id для записей локальной БД.
String newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);