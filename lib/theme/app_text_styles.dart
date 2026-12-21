import 'package:material_ui/material_ui.dart';

/// Единые стили числовых значений BanquetOS.
/// Все цены, граммовки, порции и КБЖУ набраны JetBrains Mono
/// с табличными цифрами, чтобы колонки не «прыгали».
class AppTextStyles {
  AppTextStyles._();

  static const List<FontFeature> tabularFigures = [FontFeature.tabularFigures()];

  static const Color priceColor = Color(0xFF18221E);
  static const Color accentColor = Color(0xFF118A5D);
  static const Color metaColor = Color(0xFF5C6B64);

  /// Цены товаров и суммы блюд.
  static TextStyle get priceLarge => const TextStyle(
        fontFamily: 'JetBrainsMono',
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: priceColor,
        fontFeatures: tabularFigures,
      );

  /// Цена за нетто-кг и остаток к доплате.
  static TextStyle get priceAccent => const TextStyle(
        fontFamily: 'JetBrainsMono',
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: accentColor,
        fontFeatures: tabularFigures,
      );

  /// Граммовки, количество порций и показатели КБЖУ.
  static TextStyle get weightAndMacros => const TextStyle(
        fontFamily: 'JetBrainsMono',
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: metaColor,
        fontFeatures: tabularFigures,
      );
}
