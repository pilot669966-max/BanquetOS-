import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../models/banquet_order.dart';
import 'app_text_styles.dart';

/// Дизайн-система BanquetOS (SPEC.md, раздел 2).
/// Чистый высококонтрастный минимализм для работы на кухне одной рукой.
class AppColors {
  AppColors._();

  // Палитра
  static const Color background = Color(0xFFF4F7F5); // неконтрастный светло-зелёный фон
  static const Color card = Color(0xFFFFFFFF); // карточки — чисто белые
  static const Color cardBorder = Color(0xFFE5ECE8); // тонкая рамка карточек
  static const Color textPrimary = Color(0xFF18221E); // глубокий графит
  static const Color textSecondary = Color(0xFF5C6B64); // приглушённый серо-зелёный
  static const Color accent = Color(0xFF118A5D); // фирменный зелёный — главный акцент
  static const Color accentWarm = Color(0xFFD97706); // тёплый терракотовый — доп. акцент
  static const Color danger = Color(0xFFDC2626); // ошибки / отмена

  // Семантика статусов заказа
  static const Color badgeNewBg = Color(0xFFE7F0F6);
  static const Color badgeNewText = Color(0xFF3E6178);
  static const Color badgeAgreedBg = Color(0xFFFFF2D9);
  static const Color badgeAgreedText = Color(0xFF946110);
  static const Color badgeContractBg = Color(0xFFEDEAFB);
  static const Color badgeContractText = Color(0xFF5B4B9A);
  static const Color badgePrepayBg = Color(0xFF118A5D);
  static const Color badgePrepayText = Color(0xFFFFFFFF);
  static const Color badgeEstimateBg = Color(0xFFFDEEE2);
  static const Color badgeEstimateText = Color(0xFFA85A2A);
  static const Color badgeArchiveBg = Color(0xFFE9ECEA);
  static const Color badgeArchiveText = Color(0xFF3A4441);

  // Пастельные бейджи категорий
  static const Color categoryMeatBg = Color(0xFFFBE7EC);
  static const Color categoryMeatText = Color(0xFF8C2840);
  static const Color categoryVegBg = Color(0xFFE2F4EB);
  static const Color categoryVegText = Color(0xFF1E6B4B);
  static const Color categoryFishBg = Color(0xFFE2F1FA);
  static const Color categoryFishText = Color(0xFF1F6287);
  static const Color categoryDairyBg = Color(0xFFFFF6DA);
  static const Color categoryDairyText = Color(0xFF876410);
  static const Color categoryGroceryBg = Color(0xFFECF1EE);
  static const Color categoryGroceryText = Color(0xFF46584F);
}

/// Минимальная высота зон нажатия по SPEC (кнопки, строки списков).
const double kMinTouchTarget = 48.0;

/// Скругления по визуальному стандарту (AGENTS.md, раздел 4).
const double kRadiusButton = 12.0;
const double kRadiusCard = 14.0;
const double kRadiusBadge = 6.0;

/// Тонкая обводка 1px.
const BorderSide kCardBorderSide = BorderSide(color: AppColors.cardBorder, width: 1);

/// Сверхлёгкая тень карточек.
const List<BoxShadow> kCardShadow = [
  BoxShadow(
    color: Color(0x0A000000), // чёрный с прозрачностью 4%
    blurRadius: 12,
    offset: Offset(0, 4),
  ),
];

/// Декорация только с тенью (для Material-карточек со скруглением).
BoxDecoration cardShadowDecoration({double radius = kRadiusCard}) => BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      boxShadow: kCardShadow,
    );

/// Стандартная декорация карточки: белый фон, обводка 1px, мягкая тень.
BoxDecoration cardDecoration({double radius = kRadiusCard}) => BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(radius),
      border: Border.fromBorderSide(kCardBorderSide),
      boxShadow: kCardShadow,
    );

class AppTheme {
  AppTheme._();

  /// Табулярные цифры: столбцы сумм BYN, граммовок и КБЖУ не «прыгают».
  static const List<FontFeature> tabularFigures = AppTextStyles.tabularFigures;

  /// Стиль для чисел (суммы, граммовки, КБЖУ): JetBrains Mono + табличные цифры.
  static TextStyle number(TextStyle base, {bool bold = false}) {
    return base.copyWith(
      fontFamily: 'JetBrainsMono',
      fontWeight: bold ? FontWeight.w700 : base.fontWeight,
      fontFeatures: tabularFigures,
    );
  }

  /// Итоговые суммы и ключевые показатели — жирные (w700), табулярные.
  static TextStyle total(BuildContext context) {
    return number(
      Theme.of(context).textTheme.titleMedium!,
      bold: true,
    );
  }

  /// Цвета пилюли-бейджа статуса заказа (мягкий фон + контрастный текст).
  static (Color bg, Color text) statusBadge(OrderStatus status) {
    switch (status) {
      case OrderStatus.newOrder:
        return (AppColors.badgeNewBg, AppColors.badgeNewText);
      case OrderStatus.menuAgreed:
        return (AppColors.badgeAgreedBg, AppColors.badgeAgreedText);
      case OrderStatus.contractSigning:
        return (AppColors.badgeContractBg, AppColors.badgeContractText);
      case OrderStatus.prepayment:
        return (AppColors.badgePrepayBg, AppColors.badgePrepayText);
      case OrderStatus.estimating:
        return (AppColors.badgeEstimateBg, AppColors.badgeEstimateText);
      case OrderStatus.archived:
        return (AppColors.badgeArchiveBg, AppColors.badgeArchiveText);
    }
  }

  /// Палитра пастельного бейджа категории (фон + цвет текста).
  static (Color bg, Color text) categoryBadge(String category) {
    final c = category.toLowerCase();
    bool has(List<String> keys) => keys.any(c.contains);
    if (has(['мяс', 'птиц', 'курин', 'свин', 'говяд', 'телят', 'баранин'])) {
      return (AppColors.categoryMeatBg, AppColors.categoryMeatText);
    }
    if (has(['овощ', 'зелен', 'фрукт', 'гриб', 'ягод', 'трав', 'салат'])) {
      return (AppColors.categoryVegBg, AppColors.categoryVegText);
    }
    if (has(['рыб', 'морепрод', 'икр', 'ракообр'])) {
      return (AppColors.categoryFishBg, AppColors.categoryFishText);
    }
    if (has(['молоч', 'сыр', 'творог', 'масл', 'сливк', 'сметан', 'яйц', 'кефир'])) {
      return (AppColors.categoryDairyBg, AppColors.categoryDairyText);
    }
    return (AppColors.categoryGroceryBg, AppColors.categoryGroceryText);
  }

  /// Пастельный бейдж категории продукта/рецепта.
  static Widget categoryBadgeWidget(String category) {
    final (bg, text) = categoryBadge(category);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(kRadiusBadge),
      ),
      child: Text(
        category,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'GolosText',
          fontSize: 11.0,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: text,
        ),
      ),
    );
  }

  /// Виджет-пилюля статуса заказа.
  static Widget statusBadgeWidget(OrderStatus status, {String? label}) {
    final (bg, text) = statusBadge(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(kRadiusBadge),
      ),
      child: Text(
        label ?? status.label,
        style: TextStyle(
          fontFamily: 'GolosText',
          color: text,
          fontSize: 12,
          height: 1.2,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  static ThemeData get light {
    // Единая типографическая шкала: без кеглей меньше 12sp,
    // чтобы текст читался на кухне при ярком свете.
    const baseTextTheme = TextTheme(
      headlineSmall: TextStyle(
        fontSize: 24,
        height: 1.25,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        height: 1.25,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
      titleSmall: TextStyle(
        fontSize: 14,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
      bodyLarge: TextStyle(
        fontSize: 16,
        height: 1.4,
        color: AppColors.textPrimary,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        height: 1.4,
        color: AppColors.textPrimary,
      ),
      bodySmall: TextStyle(
        fontSize: 13,
        height: 1.35,
        color: AppColors.textSecondary,
      ),
      labelLarge: TextStyle(
        fontSize: 15,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: AppColors.card,
      ),
      labelMedium: TextStyle(
        fontSize: 13,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: AppColors.textPrimary,
      ),
      labelSmall: TextStyle(
        fontSize: 12,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: AppColors.textSecondary,
      ),
    );

    final textTheme = baseTextTheme.apply(fontFamily: 'GolosText');

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      fontFamily: 'GolosText',
      scaffoldBackgroundColor: AppColors.background,
      colorScheme: const ColorScheme.light(
        primary: AppColors.accent,
        onPrimary: AppColors.card,
        secondary: AppColors.accentWarm,
        onSecondary: AppColors.card,
        surface: AppColors.card,
        onSurface: AppColors.textPrimary,
        error: AppColors.danger,
        onError: AppColors.card,
        outline: AppColors.cardBorder,
      ),
      textTheme: textTheme,
      // Без теней: любые тени отключены на уровне темы.
      shadowColor: const Color(0x00000000),
      dividerColor: AppColors.cardBorder,
      iconTheme: const IconThemeData(color: AppColors.textSecondary, size: 20),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: AppColors.accent,
        selectionColor: Color(0x33118A5D),
        selectionHandleColor: AppColors.accent,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: const Color(0x00000000),
        centerTitle: false,
        systemOverlayStyle: SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: AppColors.card,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
        titleTextStyle: const TextStyle(
          fontFamily: 'GolosText',
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: Color(0xFF18221E),
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.card,
        elevation: 2,
        shadowColor: const Color(0x0A000000),
        surfaceTintColor: const Color(0x00000000),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
          side: kCardBorderSide,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.card,
        elevation: 0,
        surfaceTintColor: const Color(0x00000000),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        titleTextStyle: const TextStyle(
          fontFamily: 'GolosText',
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
        contentTextStyle: const TextStyle(
          fontFamily: 'GolosText',
          fontSize: 14,
          height: 1.4,
          color: AppColors.textPrimary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
          side: kCardBorderSide,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.card,
        modalBackgroundColor: AppColors.card,
        elevation: 0,
        modalElevation: 0,
        surfaceTintColor: Color(0x00000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusCard)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.card,
        elevation: 0,
        surfaceTintColor: const Color(0x00000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          side: kCardBorderSide,
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.cardBorder,
        thickness: 1,
        space: 1,
      ),
      // Крупные зоны нажатия: кнопки не ниже 48px, скругление 8px, без тени.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.card,
          minimumSize: const Size(0, kMinTouchTarget),
          textStyle: const TextStyle(
            fontFamily: 'GolosText',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadiusButton),
          ),
          elevation: 0,
          shadowColor: const Color(0x00000000),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.accent,
          backgroundColor: AppColors.card,
          minimumSize: const Size(0, kMinTouchTarget),
          side: kCardBorderSide,
          textStyle: const TextStyle(
            fontFamily: 'GolosText',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadiusButton),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.accent,
          minimumSize: const Size(0, kMinTouchTarget),
          textStyle: const TextStyle(
            fontFamily: 'GolosText',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.card,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(kRadiusButton)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.card,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        constraints: const BoxConstraints(minHeight: kMinTouchTarget),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: kCardBorderSide,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: kCardBorderSide,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: const BorderSide(color: AppColors.accent, width: 1),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: const BorderSide(color: AppColors.danger, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: const BorderSide(color: AppColors.danger, width: 1),
        ),
        hintStyle: const TextStyle(
          fontFamily: 'GolosText',
          color: AppColors.textSecondary,
        ),
        labelStyle: const TextStyle(
          fontFamily: 'GolosText',
          color: AppColors.textSecondary,
        ),
      ),
      // Компактные плотные строки списков, но не ниже 48px.
      listTileTheme: const ListTileThemeData(
        minVerticalPadding: 4,
        minTileHeight: kMinTouchTarget,
        visualDensity: VisualDensity.compact,
        iconColor: AppColors.textSecondary,
        textColor: AppColors.textPrimary,
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: AppColors.card,
        selectedItemColor: AppColors.accent,
        unselectedItemColor: AppColors.textSecondary,
        type: BottomNavigationBarType.fixed,
        selectedLabelStyle: TextStyle(
          fontFamily: 'GolosText',
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: TextStyle(
          fontFamily: 'GolosText',
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        elevation: 0,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.background,
        selectedColor: AppColors.accent,
        side: kCardBorderSide,
        labelStyle: const TextStyle(
          fontFamily: 'GolosText',
          color: AppColors.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: const TextStyle(
          fontFamily: 'GolosText',
          color: AppColors.card,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusBadge),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.textPrimary,
        contentTextStyle: TextStyle(
          fontFamily: 'GolosText',
          color: AppColors.card,
          fontSize: 14,
          height: 1.3,
        ),
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        insetPadding: EdgeInsets.fromLTRB(12, 0, 12, 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(kRadiusButton)),
        ),
      ),
    );
  }
}