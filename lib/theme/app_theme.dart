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

/// Семантические токены темы для светлой и тёмной схем.
/// Доступ: `AppThemeColors.of(context)` (или `Theme.of(context).extension`).
@immutable
class AppThemeColors extends ThemeExtension<AppThemeColors> {
  const AppThemeColors({
    required this.background,
    required this.card,
    required this.cardBorder,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.accentWarm,
    required this.danger,
    required this.onAccent,
    required this.badgeNewBg,
    required this.badgeNewText,
    required this.badgeAgreedBg,
    required this.badgeAgreedText,
    required this.badgeContractBg,
    required this.badgeContractText,
    required this.badgePrepayBg,
    required this.badgePrepayText,
    required this.badgeEstimateBg,
    required this.badgeEstimateText,
    required this.badgeArchiveBg,
    required this.badgeArchiveText,
    required this.categoryMeatBg,
    required this.categoryMeatText,
    required this.categoryVegBg,
    required this.categoryVegText,
    required this.categoryFishBg,
    required this.categoryFishText,
    required this.categoryDairyBg,
    required this.categoryDairyText,
    required this.categoryGroceryBg,
    required this.categoryGroceryText,
  });

  final Color background;
  final Color card;
  final Color cardBorder;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color accentWarm;
  final Color danger;
  final Color onAccent;

  final Color badgeNewBg;
  final Color badgeNewText;
  final Color badgeAgreedBg;
  final Color badgeAgreedText;
  final Color badgeContractBg;
  final Color badgeContractText;
  final Color badgePrepayBg;
  final Color badgePrepayText;
  final Color badgeEstimateBg;
  final Color badgeEstimateText;
  final Color badgeArchiveBg;
  final Color badgeArchiveText;

  final Color categoryMeatBg;
  final Color categoryMeatText;
  final Color categoryVegBg;
  final Color categoryVegText;
  final Color categoryFishBg;
  final Color categoryFishText;
  final Color categoryDairyBg;
  final Color categoryDairyText;
  final Color categoryGroceryBg;
  final Color categoryGroceryText;

  /// Светлая схема — значения исходной палитры [AppColors].
  static const AppThemeColors light = AppThemeColors(
    background: AppColors.background,
    card: AppColors.card,
    cardBorder: AppColors.cardBorder,
    textPrimary: AppColors.textPrimary,
    textSecondary: AppColors.textSecondary,
    accent: AppColors.accent,
    accentWarm: AppColors.accentWarm,
    danger: AppColors.danger,
    onAccent: AppColors.card,
    badgeNewBg: AppColors.badgeNewBg,
    badgeNewText: AppColors.badgeNewText,
    badgeAgreedBg: AppColors.badgeAgreedBg,
    badgeAgreedText: AppColors.badgeAgreedText,
    badgeContractBg: AppColors.badgeContractBg,
    badgeContractText: AppColors.badgeContractText,
    badgePrepayBg: AppColors.badgePrepayBg,
    badgePrepayText: AppColors.badgePrepayText,
    badgeEstimateBg: AppColors.badgeEstimateBg,
    badgeEstimateText: AppColors.badgeEstimateText,
    badgeArchiveBg: AppColors.badgeArchiveBg,
    badgeArchiveText: AppColors.badgeArchiveText,
    categoryMeatBg: AppColors.categoryMeatBg,
    categoryMeatText: AppColors.categoryMeatText,
    categoryVegBg: AppColors.categoryVegBg,
    categoryVegText: AppColors.categoryVegText,
    categoryFishBg: AppColors.categoryFishBg,
    categoryFishText: AppColors.categoryFishText,
    categoryDairyBg: AppColors.categoryDairyBg,
    categoryDairyText: AppColors.categoryDairyText,
    categoryGroceryBg: AppColors.categoryGroceryBg,
    categoryGroceryText: AppColors.categoryGroceryText,
  );

  /// Тёмная схема: приглушённые тёмно-зелёные поверхности и светлый текст.
  static const AppThemeColors dark = AppThemeColors(
    background: Color(0xFF0F1613),
    card: Color(0xFF18211D),
    cardBorder: Color(0xFF2B3832),
    textPrimary: Color(0xFFE7EFEA),
    textSecondary: Color(0xFF98A9A1),
    accent: Color(0xFF3CCF97),
    accentWarm: Color(0xFFF0A24A),
    danger: Color(0xFFF87171),
    onAccent: Color(0xFF06130E),
    badgeNewBg: Color(0xFF1C3040),
    badgeNewText: Color(0xFF9CCBE9),
    badgeAgreedBg: Color(0xFF3B2F18),
    badgeAgreedText: Color(0xFFF3CB80),
    badgeContractBg: Color(0xFF2B2647),
    badgeContractText: Color(0xFFC6B8F7),
    badgePrepayBg: Color(0xFF1F8F65),
    badgePrepayText: Color(0xFFFFFFFF),
    badgeEstimateBg: Color(0xFF3C2619),
    badgeEstimateText: Color(0xFFF2B58C),
    badgeArchiveBg: Color(0xFF242C29),
    badgeArchiveText: Color(0xFFBCC9C3),
    categoryMeatBg: Color(0xFF3A2229),
    categoryMeatText: Color(0xFFF2A8BA),
    categoryVegBg: Color(0xFF1C3529),
    categoryVegText: Color(0xFF8FDCB8),
    categoryFishBg: Color(0xFF1B313E),
    categoryFishText: Color(0xFF96CDEB),
    categoryDairyBg: Color(0xFF3A3219),
    categoryDairyText: Color(0xFFEBD187),
    categoryGroceryBg: Color(0xFF25302B),
    categoryGroceryText: Color(0xFFB6C7BF),
  );

  static AppThemeColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppThemeColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  AppThemeColors copyWith({
    Color? background,
    Color? card,
    Color? cardBorder,
    Color? textPrimary,
    Color? textSecondary,
    Color? accent,
    Color? accentWarm,
    Color? danger,
    Color? onAccent,
    Color? badgeNewBg,
    Color? badgeNewText,
    Color? badgeAgreedBg,
    Color? badgeAgreedText,
    Color? badgeContractBg,
    Color? badgeContractText,
    Color? badgePrepayBg,
    Color? badgePrepayText,
    Color? badgeEstimateBg,
    Color? badgeEstimateText,
    Color? badgeArchiveBg,
    Color? badgeArchiveText,
    Color? categoryMeatBg,
    Color? categoryMeatText,
    Color? categoryVegBg,
    Color? categoryVegText,
    Color? categoryFishBg,
    Color? categoryFishText,
    Color? categoryDairyBg,
    Color? categoryDairyText,
    Color? categoryGroceryBg,
    Color? categoryGroceryText,
  }) {
    return AppThemeColors(
      background: background ?? this.background,
      card: card ?? this.card,
      cardBorder: cardBorder ?? this.cardBorder,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      accent: accent ?? this.accent,
      accentWarm: accentWarm ?? this.accentWarm,
      danger: danger ?? this.danger,
      onAccent: onAccent ?? this.onAccent,
      badgeNewBg: badgeNewBg ?? this.badgeNewBg,
      badgeNewText: badgeNewText ?? this.badgeNewText,
      badgeAgreedBg: badgeAgreedBg ?? this.badgeAgreedBg,
      badgeAgreedText: badgeAgreedText ?? this.badgeAgreedText,
      badgeContractBg: badgeContractBg ?? this.badgeContractBg,
      badgeContractText: badgeContractText ?? this.badgeContractText,
      badgePrepayBg: badgePrepayBg ?? this.badgePrepayBg,
      badgePrepayText: badgePrepayText ?? this.badgePrepayText,
      badgeEstimateBg: badgeEstimateBg ?? this.badgeEstimateBg,
      badgeEstimateText: badgeEstimateText ?? this.badgeEstimateText,
      badgeArchiveBg: badgeArchiveBg ?? this.badgeArchiveBg,
      badgeArchiveText: badgeArchiveText ?? this.badgeArchiveText,
      categoryMeatBg: categoryMeatBg ?? this.categoryMeatBg,
      categoryMeatText: categoryMeatText ?? this.categoryMeatText,
      categoryVegBg: categoryVegBg ?? this.categoryVegBg,
      categoryVegText: categoryVegText ?? this.categoryVegText,
      categoryFishBg: categoryFishBg ?? this.categoryFishBg,
      categoryFishText: categoryFishText ?? this.categoryFishText,
      categoryDairyBg: categoryDairyBg ?? this.categoryDairyBg,
      categoryDairyText: categoryDairyText ?? this.categoryDairyText,
      categoryGroceryBg: categoryGroceryBg ?? this.categoryGroceryBg,
      categoryGroceryText: categoryGroceryText ?? this.categoryGroceryText,
    );
  }

  static Color _lerp(Color a, Color b, double t) =>
      Color.lerp(a, b, t) ?? (t < 0.5 ? a : b);

  @override
  AppThemeColors lerp(ThemeExtension<AppThemeColors>? other, double t) {
    if (other is! AppThemeColors) return this;
    return AppThemeColors(
      background: _lerp(background, other.background, t),
      card: _lerp(card, other.card, t),
      cardBorder: _lerp(cardBorder, other.cardBorder, t),
      textPrimary: _lerp(textPrimary, other.textPrimary, t),
      textSecondary: _lerp(textSecondary, other.textSecondary, t),
      accent: _lerp(accent, other.accent, t),
      accentWarm: _lerp(accentWarm, other.accentWarm, t),
      danger: _lerp(danger, other.danger, t),
      onAccent: _lerp(onAccent, other.onAccent, t),
      badgeNewBg: _lerp(badgeNewBg, other.badgeNewBg, t),
      badgeNewText: _lerp(badgeNewText, other.badgeNewText, t),
      badgeAgreedBg: _lerp(badgeAgreedBg, other.badgeAgreedBg, t),
      badgeAgreedText: _lerp(badgeAgreedText, other.badgeAgreedText, t),
      badgeContractBg: _lerp(badgeContractBg, other.badgeContractBg, t),
      badgeContractText: _lerp(badgeContractText, other.badgeContractText, t),
      badgePrepayBg: _lerp(badgePrepayBg, other.badgePrepayBg, t),
      badgePrepayText: _lerp(badgePrepayText, other.badgePrepayText, t),
      badgeEstimateBg: _lerp(badgeEstimateBg, other.badgeEstimateBg, t),
      badgeEstimateText: _lerp(badgeEstimateText, other.badgeEstimateText, t),
      badgeArchiveBg: _lerp(badgeArchiveBg, other.badgeArchiveBg, t),
      badgeArchiveText: _lerp(badgeArchiveText, other.badgeArchiveText, t),
      categoryMeatBg: _lerp(categoryMeatBg, other.categoryMeatBg, t),
      categoryMeatText: _lerp(categoryMeatText, other.categoryMeatText, t),
      categoryVegBg: _lerp(categoryVegBg, other.categoryVegBg, t),
      categoryVegText: _lerp(categoryVegText, other.categoryVegText, t),
      categoryFishBg: _lerp(categoryFishBg, other.categoryFishBg, t),
      categoryFishText: _lerp(categoryFishText, other.categoryFishText, t),
      categoryDairyBg: _lerp(categoryDairyBg, other.categoryDairyBg, t),
      categoryDairyText: _lerp(categoryDairyText, other.categoryDairyText, t),
      categoryGroceryBg: _lerp(categoryGroceryBg, other.categoryGroceryBg, t),
      categoryGroceryText:
          _lerp(categoryGroceryText, other.categoryGroceryText, t),
    );
  }
}

/// Минимальная высота зон нажатия по SPEC (кнопки, строки списков).
const double kMinTouchTarget = 48.0;

/// Скругления по визуальному стандарту (AGENTS.md, раздел 4).
const double kRadiusButton = 12.0;
const double kRadiusCard = 14.0;
const double kRadiusBadge = 6.0;

/// Тонкая обводка 1px.
const BorderSide kCardBorderSide = BorderSide(color: AppColors.cardBorder, width: 1);

/// Правило теней: карточки плоские, без elevation и box-shadow,
/// с тонкой рамкой 1px (kCardBorderSide).
/// Декорация с рамкой/скруглением для обёртки Material-карточек без тени.
BoxDecoration cardShadowDecoration({double radius = kRadiusCard}) => BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
    );

/// Стандартная декорация карточки: фон темы, обводка 1px, без тени.
/// Без [context] используется светлая палитра (совместимость старых вызовов).
BoxDecoration cardDecoration({double radius = kRadiusCard, BuildContext? context}) {
  final c = context == null ? AppThemeColors.light : AppThemeColors.of(context);
  return BoxDecoration(
    color: c.card,
    borderRadius: BorderRadius.circular(radius),
    border: Border.fromBorderSide(
      BorderSide(color: c.cardBorder, width: 1),
    ),
  );
}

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
  static (Color bg, Color text) _statusBadgeColors(
    AppThemeColors c,
    OrderStatus status,
  ) {
    switch (status) {
      case OrderStatus.newOrder:
        return (c.badgeNewBg, c.badgeNewText);
      case OrderStatus.menuAgreed:
        return (c.badgeAgreedBg, c.badgeAgreedText);
      case OrderStatus.contractSigning:
        return (c.badgeContractBg, c.badgeContractText);
      case OrderStatus.prepayment:
        return (c.badgePrepayBg, c.badgePrepayText);
      case OrderStatus.estimating:
        return (c.badgeEstimateBg, c.badgeEstimateText);
      case OrderStatus.archived:
        return (c.badgeArchiveBg, c.badgeArchiveText);
    }
  }

  /// Светлая палитра статуса (совместимость для существующих вызовов).
  static (Color bg, Color text) statusBadge(OrderStatus status) =>
      _statusBadgeColors(AppThemeColors.light, status);

  /// Палитра статуса с учётом текущей темы.
  static (Color bg, Color text) statusBadgeFor(
    BuildContext context,
    OrderStatus status,
  ) =>
      _statusBadgeColors(AppThemeColors.of(context), status);

  /// Палитра пастельного бейджа категории (фон + цвет текста).
  static (Color bg, Color text) _categoryBadgeColors(
    AppThemeColors c,
    String category,
  ) {
    final value = category.toLowerCase();
    bool has(List<String> keys) => keys.any(value.contains);
    if (has(['мяс', 'птиц', 'курин', 'свин', 'говяд', 'телят', 'баранин'])) {
      return (c.categoryMeatBg, c.categoryMeatText);
    }
    if (has(['овощ', 'зелен', 'фрукт', 'гриб', 'ягод', 'трав', 'салат'])) {
      return (c.categoryVegBg, c.categoryVegText);
    }
    if (has(['рыб', 'морепрод', 'икр', 'ракообр'])) {
      return (c.categoryFishBg, c.categoryFishText);
    }
    if (has(['молоч', 'сыр', 'творог', 'масл', 'сливк', 'сметан', 'яйц', 'кефир'])) {
      return (c.categoryDairyBg, c.categoryDairyText);
    }
    return (c.categoryGroceryBg, c.categoryGroceryText);
  }

  /// Светлая палитра категории (совместимость для существующих вызовов).
  static (Color bg, Color text) categoryBadge(String category) =>
      _categoryBadgeColors(AppThemeColors.light, category);

  /// Палитра категории с учётом текущей темы.
  static (Color bg, Color text) categoryBadgeFor(
    BuildContext context,
    String category,
  ) =>
      _categoryBadgeColors(AppThemeColors.of(context), category);

  /// Пастельный бейдж категории продукта/рецепта.
  static Widget categoryBadgeWidget(String category, {BuildContext? context}) {
    final (bg, text) = context == null
        ? categoryBadge(category)
        : categoryBadgeFor(context, category);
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
  static Widget statusBadgeWidget(
    OrderStatus status, {
    String? label,
    BuildContext? context,
  }) {
    final (bg, text) = context == null
        ? statusBadge(status)
        : statusBadgeFor(context, status);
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

  /// Стиль системных оверлеев (status/navigation bar) под яркость темы.
  static SystemUiOverlayStyle systemOverlayStyle(
    Brightness brightness, {
    Color? navigationBarColor,
  }) {
    final isDark = brightness == Brightness.dark;
    final palette = isDark ? AppThemeColors.dark : AppThemeColors.light;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: navigationBarColor ?? palette.card,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
    );
  }

  static ThemeData get light =>
      _buildTheme(AppThemeColors.light, Brightness.light);

  static ThemeData get dark =>
      _buildTheme(AppThemeColors.dark, Brightness.dark);

  static ThemeData _buildTheme(AppThemeColors c, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    // Единая типографическая шкала: без кеглей меньше 12sp,
    // чтобы текст читался на кухне при ярком свете.
    final baseTextTheme = TextTheme(
      headlineSmall: TextStyle(
        fontSize: 24,
        height: 1.25,
        fontWeight: FontWeight.w700,
        color: c.textPrimary,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        height: 1.25,
        fontWeight: FontWeight.w700,
        color: c.textPrimary,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: c.textPrimary,
      ),
      titleSmall: TextStyle(
        fontSize: 14,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: c.textPrimary,
      ),
      bodyLarge: TextStyle(
        fontSize: 16,
        height: 1.4,
        color: c.textPrimary,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        height: 1.4,
        color: c.textPrimary,
      ),
      bodySmall: TextStyle(
        fontSize: 13,
        height: 1.35,
        color: c.textSecondary,
      ),
      labelLarge: TextStyle(
        fontSize: 15,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: c.onAccent,
      ),
      labelMedium: TextStyle(
        fontSize: 13,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: c.textPrimary,
      ),
      labelSmall: TextStyle(
        fontSize: 12,
        height: 1.2,
        fontWeight: FontWeight.w500,
        color: c.textSecondary,
      ),
    );

    final textTheme = baseTextTheme.apply(fontFamily: 'GolosText');
    final baseScheme =
        isDark ? const ColorScheme.dark() : const ColorScheme.light();
    final colorScheme = baseScheme.copyWith(
      primary: c.accent,
      onPrimary: c.onAccent,
      secondary: c.accentWarm,
      onSecondary: c.onAccent,
      surface: c.card,
      onSurface: c.textPrimary,
      onSurfaceVariant: c.textSecondary,
      error: c.danger,
      onError: isDark ? const Color(0xFF1A0707) : c.card,
      outline: c.cardBorder,
      outlineVariant: c.cardBorder,
      surfaceContainerLowest: c.card,
      surfaceContainerLow: c.card,
      surfaceContainer: c.card,
      surfaceContainerHigh: c.card,
      surfaceContainerHighest: c.card,
      surfaceTint: const Color(0x00000000),
      shadow: const Color(0x00000000),
      scrim: const Color(0x00000000),
    );
    final cardBorderSide = BorderSide(color: c.cardBorder, width: 1);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'GolosText',
      scaffoldBackgroundColor: c.background,
      colorScheme: colorScheme,
      extensions: [c],
      textTheme: textTheme,
      // Без теней: единое правило — плоские поверхности с тонкой рамкой.
      shadowColor: const Color(0x00000000),
      dividerColor: c.cardBorder,
      iconTheme: IconThemeData(color: c.textSecondary, size: 20),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.accent,
        selectionColor: c.accent.withValues(alpha: 0.20),
        selectionHandleColor: c.accent,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: c.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: const Color(0x00000000),
        centerTitle: false,
        systemOverlayStyle: systemOverlayStyle(brightness),
        titleTextStyle: TextStyle(
          fontFamily: 'GolosText',
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: c.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: c.card,
        elevation: 0,
        surfaceTintColor: const Color(0x00000000),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
          side: cardBorderSide,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.card,
        elevation: 0,
        surfaceTintColor: const Color(0x00000000),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        titleTextStyle: TextStyle(
          fontFamily: 'GolosText',
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: c.textPrimary,
        ),
        contentTextStyle: TextStyle(
          fontFamily: 'GolosText',
          fontSize: 14,
          height: 1.4,
          color: c.textPrimary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
          side: cardBorderSide,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.card,
        modalBackgroundColor: c.card,
        elevation: 0,
        modalElevation: 0,
        surfaceTintColor: const Color(0x00000000),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(kRadiusCard)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.card,
        elevation: 0,
        surfaceTintColor: const Color(0x00000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          side: cardBorderSide,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: c.cardBorder,
        thickness: 1,
        space: 1,
      ),
      // Крупные зоны нажатия: кнопки не ниже 48px, скругление 8px, без тени.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: c.onAccent,
          disabledBackgroundColor: c.cardBorder,
          disabledForegroundColor: c.textSecondary,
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
          foregroundColor: c.accent,
          backgroundColor: c.card,
          disabledForegroundColor: c.textSecondary,
          disabledBackgroundColor: c.card,
          minimumSize: const Size(0, kMinTouchTarget),
          side: cardBorderSide,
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
          foregroundColor: c.accent,
          disabledForegroundColor: c.textSecondary,
          minimumSize: const Size(0, kMinTouchTarget),
          textStyle: const TextStyle(
            fontFamily: 'GolosText',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(kRadiusButton)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.card,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        constraints: const BoxConstraints(minHeight: kMinTouchTarget),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: cardBorderSide,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: cardBorderSide,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: BorderSide(color: c.accent, width: 1),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: BorderSide(color: c.danger, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: BorderSide(color: c.danger, width: 1),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
          borderSide: BorderSide(
            color: c.cardBorder.withValues(alpha: 0.6),
            width: 1,
          ),
        ),
        hintStyle: TextStyle(
          fontFamily: 'GolosText',
          color: c.textSecondary,
        ),
        labelStyle: TextStyle(
          fontFamily: 'GolosText',
          color: c.textSecondary,
        ),
        errorStyle: TextStyle(
          fontFamily: 'GolosText',
          color: c.danger,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accent),
      // Компактные плотные строки списков, но не ниже 48px.
      listTileTheme: ListTileThemeData(
        minVerticalPadding: 4,
        minTileHeight: kMinTouchTarget,
        visualDensity: VisualDensity.compact,
        iconColor: c.textSecondary,
        textColor: c.textPrimary,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: c.card,
        selectedItemColor: c.accent,
        unselectedItemColor: c.textSecondary,
        type: BottomNavigationBarType.fixed,
        selectedLabelStyle: const TextStyle(
          fontFamily: 'GolosText',
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: const TextStyle(
          fontFamily: 'GolosText',
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        elevation: 0,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.background,
        selectedColor: c.accent,
        side: cardBorderSide,
        labelStyle: TextStyle(
          fontFamily: 'GolosText',
          color: c.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: 'GolosText',
          color: c.onAccent,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusBadge),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.textPrimary,
        contentTextStyle: TextStyle(
          fontFamily: 'GolosText',
          color: c.card,
          fontSize: 14,
          height: 1.3,
        ),
        actionTextColor: c.onAccent,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        insetPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(kRadiusButton)),
        ),
      ),
    );
  }
}