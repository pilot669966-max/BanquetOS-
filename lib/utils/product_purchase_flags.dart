/// Точные названия воды, которые при автосоздании продукта
/// сразу исключаются из списка закупки.
const Set<String> _waterProductNames = {
  'вода',
  'вода питьевая',
  'питьевая вода',
};

/// Нормализация названия: trim, нижний регистр, схлопывание пробелов.
String normalizeProductName(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Название ровно «вода», «вода питьевая» или «питьевая вода»
/// (без учёта регистра и лишних пробелов). Посторонние названия
/// вроде «вода минеральная» не срабатывают.
bool isWaterProductName(String name) =>
    _waterProductNames.contains(normalizeProductName(name));
