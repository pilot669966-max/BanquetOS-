import 'package:material_ui/material_ui.dart';

import '../models/banquet_order.dart';

/// Дизайн-система BanquetOS (SPEC.md, раздел 2).
/// Чистый высококонтрастный минимализм для работы на кухне одной рукой.
class AppColors {
  AppColors._();

  // Палитра
  static const Color background = Color(0xFFF8F9FA); // теплый светло-серый фон экранов
  static const Color card = Color(0xFFFFFFFF); // карточки — чисто белые
  static const Color cardBorder = Color(0xFFE2E8F0); // легкая рамка карточек
  static const Color textPrimary = Color(0xFF1E293B); // глубокий графит
  static const Color textSecondary = Color(0xFF64748B); // приглушенный сланец
  static const Color accent = Color(0xFF059669); // изумрудный/шалфейный — главный акцент
  static const Color accentWarm = Color(0xFFD97706); // теплый терракотовый — доп. акцент
  static const Color danger = Color(0xFFDC2626); // ошибки / отмена

  // Мягкие фоны пилюль-бейджей статусов
  static const Color badgeNewBg = Color(0xFFE0F2FE);
  static const Color badgeNewText = Color(0xFF0369A1);
  static const Color badgeAgreedBg = Color(0xFFD1FAE5);
  static const Color badgeAgreedText = Color(0xFF047857);
  static const Color badgeContractBg = Color(0xFFFEF3C7);
  static const Color badgeContractText = Color(0xFFB45309);
  static const Color badgePrepayBg = Color(0xFFEDE9FE);
  static const Color badgePrepayText = Color(0xFF6D28D9);
  static const Color badgeEstimateBg = Color(0xFFFFEDD5);
  static const Color badgeEstimateText = Color(0xFFC2410C);
  static const Color badgeArchiveBg = Color(0xFFE2E8F0);
  static const Color badgeArchiveText = Color(0xFF64748B);
}

/// Минимальная высота зон нажатия по SPEC (кнопки, строки списков).
const double kMinTouchTarget = 48.0;

/// Скругления по визуальному стандарту (AGENTS.md, раздел 4).
const double kRadiusButton = 8.0;
const double kRadiusCard = 12.0;
const double kRadiusBadge = 6.0;

/// Тонкая обводка 1px вместо теней.
const BorderSide kCardBorderSide = BorderSide(color: AppColors.cardBorder, width: 1);

/// Стандартная декорация карточки: белый фон, обводка 1px, без тени.
BoxDecoration cardDecoration({double radius = kRadiusCard}) => BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(radius),
      border: Border.fromBorderSide(kCardBorderSide),
    );

class AppTheme {
  AppTheme._();

  /// Табулярные цифры: столбцы сумм BYN, граммовок и КБЖУ не «прыгают».
  static const List<FontFeature> tabularFigures = [FontFeature.tabularFigures()];

  /// Стиль для чисел (суммы, граммовки, КБЖУ) поверх базового стиля текста.
  static TextStyle number(TextStyle base, {bool bold = false}) {
    return base.copyWith(
      fontFeatures: tabularFigures,
      fontWeight: bold ? FontWeight.w700 : base.fontWeight,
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
    const textTheme = TextTheme(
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

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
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
        selectionColor: Color(0x33059669),
        selectionHandleColor: AppColors.accent,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Color(0x00000000),
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.card,
        elevation: 0,
        shadowColor: const Color(0x00000000),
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
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
        contentTextStyle: const TextStyle(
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
          minimumSize: const Size.fromHeight(kMinTouchTarget),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
          minimumSize: const Size.fromHeight(kMinTouchTarget),
          side: kCardBorderSide,
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(kRadiusButton),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.accent,
          minimumSize: const Size.fromHeight(kMinTouchTarget),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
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
        hintStyle: const TextStyle(color: AppColors.textSecondary),
        labelStyle: const TextStyle(color: AppColors.textSecondary),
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
        selectedLabelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        unselectedLabelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        elevation: 0,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.background,
        selectedColor: AppColors.accent,
        side: kCardBorderSide,
        labelStyle: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: const TextStyle(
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