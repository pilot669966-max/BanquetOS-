import 'dart:convert';

import 'recipe.dart';

/// Максимальный размер логотипа компании (в байтах исходного изображения).
/// Ограничение не даёт раздувать Hive, экспорт бэкапа и payload синхронизации.
const int kCompanyLogoMaxBytes = 200 * 1024;

/// Режим реакции на рост цен: только подсветка в Кулинарной книге.
const String kFoodCostAlertModeHighlight = 'highlight';

/// Режим реакции на рост цен: предложить пересчёт после сохранения чека.
const String kFoodCostAlertModePromptOnScan = 'prompt_on_scan';

/// Тема оформления: как в системе (по умолчанию).
const String kThemeModeSystem = 'system';

/// Тема оформления: всегда светлая.
const String kThemeModeLight = 'light';

/// Тема оформления: всегда тёмная.
const String kThemeModeDark = 'dark';

/// Настройки приложения: калькулятор маржи, синхронизация (SPEC.md, экран 4).
class AppSettings {
  AppSettings({
    this.baseMarkupPercent = 250,
    Map<String, double>? categoryMarkups,
    List<String>? recipeCategories,
    List<String>? productCategories,
    this.autoRecalcPrices = true,
    this.foodCostAlertEnabled = true,
    this.maxFoodCostPercent = 35.0,
    this.priceJumpSensitivityPercent = 10.0,
    this.foodCostAlertMode = kFoodCostAlertModeHighlight,
    this.themeMode = kThemeModeSystem,
    this.syncEnabled = false,
    this.lastSyncAt,
    this.updatedAt,
    this.companyName = '',
    this.companyAddress = '',
    this.companyPhone = '',
    this.companyEmail = '',
    String? companyLogoBase64,
  })  : companyLogoBase64 = sanitizeCompanyLogo(companyLogoBase64),
        categoryMarkups = categoryMarkups ?? {},
        recipeCategories = recipeCategories == null
            ? List.of(kDefaultRecipeCategories)
            : _sanitizeCategories(recipeCategories, kDefaultRecipeCategories),
        productCategories = productCategories == null
            ? List.of(kDefaultProductCategories)
            : _sanitizeCategories(productCategories, kDefaultProductCategories);

  /// Стандартные категории продуктов (последняя — «Прочее»).
  static const List<String> kDefaultProductCategories = [
    'Мясо и птица',
    'Рыба и морепродукты',
    'Овощи и фрукты',
    'Молочные продукты',
    'Бакалея и крупы',
    'Масла и соусы',
    'Специи и зелень',
    'Прочее',
  ];

  /// Базовый процент наценки (%), например 250%.
  double baseMarkupPercent;

  /// Индивидуальные проценты наценки по категориям блюд.
  Map<String, double> categoryMarkups;

  /// Редактируемый список категорий блюд.
  List<String> recipeCategories;

  /// Редактируемый список категорий продуктов.
  List<String> productCategories;

  static List<String> _sanitizeCategories(
    Iterable<dynamic>? raw,
    List<String> fallback,
  ) {
    final result = <String>[];
    if (raw != null) {
      for (final item in raw) {
        if (item is! String) continue;
        final value = item.trim();
        if (value.isEmpty) continue;
        final lower = value.toLowerCase();
        if (result.any((e) => e.toLowerCase() == lower)) continue;
        result.add(value);
      }
    }
    return result.isEmpty ? List.of(fallback) : result;
  }

  /// Автоматически пересчитывать продажные цены во всех рецептах
  /// при изменении наценки.
  bool autoRecalcPrices;

  /// Контроль фудкоста при росте закупочных цен.
  bool foodCostAlertEnabled;

  /// Критический порог доли себестоимости в цене продажи, %.
  double maxFoodCostPercent;

  /// Порог срабатывания при скачке цены продукта, %.
  double priceJumpSensitivityPercent;

  /// Режим реакции: подсветка в книге или вопрос после сохранения чека.
  String foodCostAlertMode;

  /// Режим темы: системная, светлая или тёмная (локальная настройка устройства).
  String themeMode;

  /// Облачная синхронизация включена.
  bool syncEnabled;

  /// Время последней успешной синхронизации.
  DateTime? lastSyncAt;

  /// Время последнего пользовательского изменения настроек (для слияния).
  DateTime? updatedAt;

  /// Название компании для шапки документов.
  String companyName;

  /// Адрес компании для шапки документов.
  String companyAddress;

  /// Телефон компании для шапки документов.
  String companyPhone;

  /// Email компании для шапки документов.
  String companyEmail;

  /// Логотип компании в base64 (с ограничением размера см. [kCompanyLogoMaxBytes]).
  String? companyLogoBase64;

  /// Проверяет и нормализует base64-логотип: некорректные данные и файлы
  /// больше лимита отбрасываются (graceful fallback без логотипа).
  static String? sanitizeCompanyLogo(dynamic raw) {
    if (raw is! String) return null;
    final value = raw.trim();
    if (value.isEmpty) return null;
    final maxBase64Length = ((kCompanyLogoMaxBytes * 4) ~/ 3) + 4;
    if (value.length > maxBase64Length) return null;
    try {
      final normalized = base64.normalize(value);
      final bytes = base64Decode(normalized);
      if (bytes.isEmpty || bytes.length > kCompanyLogoMaxBytes) return null;
      return normalized;
    } catch (_) {
      return null;
    }
  }

  /// Наценка (%) для категории: индивидуальная или базовая.
  double markupFor(String category) {
    final value = categoryMarkups[category] ?? baseMarkupPercent;
    return value.isFinite ? value : 0;
  }

  /// Продажная цена (BYN) из себестоимости и наценки (%).
  double salePriceFromCost(double cost, {String? category}) {
    final markup = category == null
        ? (baseMarkupPercent.isFinite ? baseMarkupPercent : 0.0)
        : markupFor(category);
    final safeCost = cost.isFinite ? cost : 0.0;
    final sale = safeCost * (1 + markup / 100);
    return sale.isFinite ? sale : 0;
  }

  /// Чистая маржа (BYN) = продажная цена - себестоимость.
  double marginFromCost(double cost, {String? category}) =>
      salePriceFromCost(cost, category: category) - cost;

  /// Food-cost (%) = себестоимость / продажная цена * 100.
  double foodCostPercent(double cost, {String? category}) {
    final sale = salePriceFromCost(cost, category: category);
    if (!sale.isFinite || sale <= 0) return 0;
    final safeCost = cost.isFinite ? cost : 0.0;
    final value = safeCost / sale * 100;
    return value.isFinite ? value : 0;
  }

  AppSettings copyWith({
    double? baseMarkupPercent,
    Map<String, double>? categoryMarkups,
    List<String>? recipeCategories,
    List<String>? productCategories,
    bool? autoRecalcPrices,
    bool? foodCostAlertEnabled,
    double? maxFoodCostPercent,
    double? priceJumpSensitivityPercent,
    String? foodCostAlertMode,
    String? themeMode,
    bool? syncEnabled,
    DateTime? lastSyncAt,
    DateTime? updatedAt,
    String? companyName,
    String? companyAddress,
    String? companyPhone,
    String? companyEmail,
    String? companyLogoBase64,
    bool clearCompanyLogo = false,
  }) {
    return AppSettings(
      baseMarkupPercent: baseMarkupPercent ?? this.baseMarkupPercent,
      categoryMarkups: categoryMarkups ?? this.categoryMarkups,
      recipeCategories: recipeCategories ?? this.recipeCategories,
      productCategories: productCategories ?? this.productCategories,
      autoRecalcPrices: autoRecalcPrices ?? this.autoRecalcPrices,
      foodCostAlertEnabled:
          foodCostAlertEnabled ?? this.foodCostAlertEnabled,
      maxFoodCostPercent: maxFoodCostPercent ?? this.maxFoodCostPercent,
      priceJumpSensitivityPercent:
          priceJumpSensitivityPercent ?? this.priceJumpSensitivityPercent,
      foodCostAlertMode: foodCostAlertMode ?? this.foodCostAlertMode,
      themeMode: themeMode ?? this.themeMode,
      syncEnabled: syncEnabled ?? this.syncEnabled,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      updatedAt: updatedAt ?? this.updatedAt,
      companyName: companyName ?? this.companyName,
      companyAddress: companyAddress ?? this.companyAddress,
      companyPhone: companyPhone ?? this.companyPhone,
      companyEmail: companyEmail ?? this.companyEmail,
      companyLogoBase64: clearCompanyLogo
          ? null
          : (companyLogoBase64 ?? this.companyLogoBase64),
    );
  }

  Map<String, dynamic> toJson({bool includeLocalOnly = true}) => {
        'baseMarkupPercent': baseMarkupPercent,
        'categoryMarkups':
            categoryMarkups.map((key, value) => MapEntry(key, value)),
        'recipeCategories': recipeCategories,
        'productCategories': productCategories,
        'autoRecalcPrices': autoRecalcPrices,
        'foodCostAlertEnabled': foodCostAlertEnabled,
        'maxFoodCostPercent': maxFoodCostPercent,
        'priceJumpSensitivityPercent': priceJumpSensitivityPercent,
        'foodCostAlertMode': foodCostAlertMode,
        // Локальные настройки устройства не попадают в облако/резервную копию.
        if (includeLocalOnly) 'themeMode': themeMode,
        if (includeLocalOnly) 'syncEnabled': syncEnabled,
        'lastSyncAt': lastSyncAt?.toUtc().toIso8601String(),
        'updatedAt': updatedAt?.toUtc().toIso8601String(),
        'companyName': companyName,
        'companyAddress': companyAddress,
        'companyPhone': companyPhone,
        'companyEmail': companyEmail,
        // Ключ присутствует всегда (null при очистке), чтобы удаление логотипа
        // синхронизировалось; старые бэкапы без ключа его не затирают.
        'companyLogoBase64': sanitizeCompanyLogo(companyLogoBase64),
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawMarkups = json['categoryMarkups'];
    final markups = <String, double>{};
    if (rawMarkups is Map) {
      rawMarkups.forEach((key, value) {
        if (value is num) {
          markups[normalizeRecipeCategory(key.toString())] = value.toDouble();
        }
      });
    }
    final rawRecipeCats = json['recipeCategories'];
    final rawProductCats = json['productCategories'];
    final rawBaseMarkup = json['baseMarkupPercent'];
    final rawAutoRecalc = json['autoRecalcPrices'];
    final rawAlertEnabled = json['foodCostAlertEnabled'];
    final rawMaxFoodCost = json['maxFoodCostPercent'];
    final rawPriceJump = json['priceJumpSensitivityPercent'];
    final rawAlertMode = json['foodCostAlertMode'];
    final rawThemeMode = json['themeMode'];
    final rawSyncEnabled = json['syncEnabled'];
    final rawLastSyncAt = json['lastSyncAt'];
    final rawUpdatedAt = json['updatedAt'];
    final rawCompanyName = json['companyName'];
    final rawCompanyAddress = json['companyAddress'];
    final rawCompanyPhone = json['companyPhone'];
    final rawCompanyEmail = json['companyEmail'];
    final rawCompanyLogo = json['companyLogoBase64'];
    return AppSettings(
      baseMarkupPercent:
          rawBaseMarkup is num ? rawBaseMarkup.toDouble() : 250,
      categoryMarkups: markups,
      recipeCategories: rawRecipeCats is List
          ? _sanitizeCategories(rawRecipeCats, kDefaultRecipeCategories)
          : null,
      productCategories: rawProductCats is List
          ? _sanitizeCategories(rawProductCats, kDefaultProductCategories)
          : null,
      autoRecalcPrices: rawAutoRecalc is bool ? rawAutoRecalc : true,
      foodCostAlertEnabled:
          rawAlertEnabled is bool ? rawAlertEnabled : true,
      maxFoodCostPercent: rawMaxFoodCost is num && rawMaxFoodCost.isFinite
          ? rawMaxFoodCost.toDouble()
          : 35.0,
      priceJumpSensitivityPercent: rawPriceJump is num && rawPriceJump.isFinite
          ? rawPriceJump.toDouble()
          : 10.0,
      foodCostAlertMode: rawAlertMode == kFoodCostAlertModePromptOnScan
          ? kFoodCostAlertModePromptOnScan
          : kFoodCostAlertModeHighlight,
      // Старые записи без поля темы читаются как системная тема.
      themeMode: rawThemeMode == kThemeModeLight
          ? kThemeModeLight
          : rawThemeMode == kThemeModeDark
              ? kThemeModeDark
              : kThemeModeSystem,
      syncEnabled: rawSyncEnabled is bool ? rawSyncEnabled : false,
      lastSyncAt: rawLastSyncAt is String
          ? DateTime.tryParse(rawLastSyncAt)?.toUtc()
          : null,
      updatedAt: rawUpdatedAt is String
          ? DateTime.tryParse(rawUpdatedAt)?.toUtc()
          : null,
      // Старые настройки/бэкапы без полей компании читаются с пустыми значениями.
      companyName: rawCompanyName is String ? rawCompanyName.trim() : '',
      companyAddress: rawCompanyAddress is String ? rawCompanyAddress.trim() : '',
      companyPhone: rawCompanyPhone is String ? rawCompanyPhone.trim() : '',
      companyEmail: rawCompanyEmail is String ? rawCompanyEmail.trim() : '',
      companyLogoBase64: sanitizeCompanyLogo(rawCompanyLogo),
    );
  }
}