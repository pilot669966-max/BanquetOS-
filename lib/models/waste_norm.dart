/// Тип варианта обработки/сезонной нормы из справочника 1982 года.
enum WasteNormVariantType {
  /// Очищенный вариант (основной «нетто-результат»).
  cleaned,

  /// Неочищенный вариант (например, огурцы с кожицей).
  uncleaned,

  /// Молодой продукт (сезонная норма).
  young,

  /// Базовый/обычный вариант без явной очистки.
  base,

  /// Специальный вариант: на сок, с ботвой, для фарширования и т.п.
  special,
}

/// Модель сезонной нормы отходов и процента брутто/нетто (согласно сборнику норм 1982 года).
class WasteNorm {
  final String productName;
  final String processingVariant;
  final String periodDescription;
  final double wastePercent;
  final int startMonth;
  final int startDay;
  final int endMonth;
  final int endDay;
  final WasteNormVariantType variantType;

  /// Является ли вариант выбранным по умолчанию для продукта.
  final bool isDefault;

  const WasteNorm({
    required this.productName,
    required this.processingVariant,
    required this.periodDescription,
    required this.wastePercent,
    required this.startMonth,
    required this.startDay,
    required this.endMonth,
    required this.endDay,
    this.variantType = WasteNormVariantType.base,
    this.isDefault = true,
  });

  bool matchesDate(DateTime date) {
    // Превращаем дату в условный номер (месяц * 100 + день) для точного сравнения диапазонов,
    // включая переходы через Новый год (например, с 1 ноября по 31 марта).
    final m = date.month;
    final d = date.day;
    final target = m * 100 + d;
    final start = startMonth * 100 + startDay;
    final end = endMonth * 100 + endDay;

    if (start <= end) {
      return target >= start && target <= end;
    } else {
      // Диапазон захватывает переход через Новый год (например, с 1 ноября по 31 марта)
      return target >= start || target <= end;
    }
  }
}
