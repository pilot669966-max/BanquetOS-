import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/app_settings.dart';
import '../models/banquet_order.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import 'reference_products.dart';
import 'waste_norms.dart';

/// Локальная офлайн-база данных на Hive (файловое хранилище).
/// Модели хранятся как JSON-карты, ключ записи — id модели.
/// ChangeNotifier уведомляет UI об изменениях данных.
class DatabaseService extends ChangeNotifier {
  DatabaseService._();

  static final DatabaseService instance = DatabaseService._();

  static const String productsBox = 'products';
  static const String recipesBox = 'recipes';
  static const String ordersBox = 'orders';
  static const String settingsBox = 'settings';
  static const String ingredientAliasesBox = 'ingredient_aliases';
  static const String _settingsKey = 'app_settings';

  Box<Map>? _products;
  Box<Map>? _recipes;
  Box<Map>? _orders;
  Box<Map>? _settings;
  Box<String>? _ingredientAliases;

  Box<Map> get _productsBox =>
      _products ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _recipesBox =>
      _recipes ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _ordersBox =>
      _orders ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _settingsBox =>
      _settings ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<String> get _ingredientAliasesBox => _ingredientAliases ??
      (throw StateError('Локальная база данных не инициализирована'));

  bool _initialized = false;
  bool get isInitialized => _initialized;

  /// Инициализация БД. [path] — каталог для Hive (используется в тестах);
  /// без него файлы хранятся в documents-каталоге приложения (path_provider).
  Future<void> init({String? path}) async {
    if (_initialized) return;
    if (path != null) {
      Hive.init(path);
    } else {
      await Hive.initFlutter('chefbook_db');
    }
    final opened = <Box<dynamic>>[];
    try {
      final products = await Hive.openBox<Map>(productsBox);
      opened.add(products);
      _products = products;
      final recipes = await Hive.openBox<Map>(recipesBox);
      opened.add(recipes);
      _recipes = recipes;
      final orders = await Hive.openBox<Map>(ordersBox);
      opened.add(orders);
      _orders = orders;
      final settings = await Hive.openBox<Map>(settingsBox);
      opened.add(settings);
      _settings = settings;
      final aliases = await Hive.openBox<String>(ingredientAliasesBox);
      opened.add(aliases);
      _ingredientAliases = aliases;
      // Сезонные нормы отходов из ассета: загружаем один раз до первого
      // обращения Product.wastePercentFor / wasteFactorFor.
      await WasteNorms().init();
      await _seedReferenceProducts();
      _initialized = true;
    } catch (_) {
      _initialized = false;
      _products = null;
      _recipes = null;
      _orders = null;
      _settings = null;
      _ingredientAliases = null;
      await _closeBoxes(opened);
      rethrow;
    }
  }

  /// Безопасно закрывает открытые боксы и сбрасывает состояние,
  /// чтобы БД можно было инициализировать повторно.
  Future<void> close() async {
    final boxes = <Box<dynamic>>[
      ?_products,
      ?_recipes,
      ?_orders,
      ?_settings,
      ?_ingredientAliases,
    ];
    _initialized = false;
    _products = null;
    _recipes = null;
    _orders = null;
    _settings = null;
    _ingredientAliases = null;
    await _closeBoxes(boxes);
  }

  Future<void> _closeBoxes(Iterable<Box<dynamic>> boxes) async {
    for (final box in boxes) {
      try {
        await box.close();
      } catch (_) {
        // Ошибку закрытия одного бокса не даём сорвать очистку остальных.
      }
    }
  }

  Map<String, dynamic>? _toStringMap(Object? raw) {
    if (raw is! Map) return null;
    final result = <String, dynamic>{};
    for (final entry in raw.entries) {
      if (entry.key is! String) return null;
      result[entry.key as String] = entry.value;
    }
    return result;
  }

  T? _tryParse<T>(Object? raw, T Function(Map<String, dynamic>) fromJson) {
    final map = _toStringMap(raw);
    if (map == null) return null;
    try {
      return fromJson(map);
    } catch (_) {
      return null;
    }
  }

  DateTime? _parseDate(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  /// Сид эталонного справочника продуктов: добавляет недостающие записи
  /// (по id или каноническому названию), не дублируя уже имеющиеся.
  Future<void> _seedReferenceProducts() async {
    // Работает и при непустой базе: сверяем по id и каноническому названию,
    // существующие записи пользователя не перезаписываем.
    final existingNames = getProducts()
        .map((p) => normalizeForMatch(p.name))
        .toSet();
    for (final product in ReferenceProducts.all()) {
      final canonical = normalizeForMatch(product.name);
      final existingRaw = _productsBox.get(product.id);
      if (existingRaw != null) {
        // Дозаполняем категорию у ранее сохранённых эталонных продуктов,
        // если пользователь её ещё не задавал.
        final raw = _toStringMap(existingRaw);
        if (raw != null) {
          final rawCategory = raw['category'];
          final current =
              rawCategory is String ? rawCategory.trim() : '';
          if (current.isEmpty) {
            raw['category'] = product.category;
            await _productsBox.put(product.id, raw);
          }
        }
        continue;
      }
      if (existingNames.contains(canonical)) continue;
      await _productsBox.put(product.id, product.toJson());
      existingNames.add(canonical);
    }
  }

  // ---------- Продукты ----------

  List<Product> getProducts() {
    final result = <Product>[];
    for (final raw in _productsBox.values) {
      final product = _tryParse(raw, Product.fromJson);
      if (product != null) result.add(product);
    }
    return result
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Product? getProduct(String id) {
    final raw = _productsBox.get(id);
    return raw == null ? null : _tryParse(raw, Product.fromJson);
  }

  Future<void> saveProduct(Product product) async {
    await _productsBox.put(product.id, product.toJson());
    notifyListeners();
  }

  /// Пакетное сохранение продуктов одним `putAll` (быстро для сотен позиций).
  Future<void> saveProducts(List<Product> products) async {
    if (products.isEmpty) return;
    final toPut = <String, Map>{};
    for (final product in products) {
      toPut[product.id] = product.toJson();
    }
    await _productsBox.putAll(toPut);
    notifyListeners();
  }

  Future<void> deleteProduct(String id) async {
    await _productsBox.delete(id);
    notifyListeners();
  }

  // ---------- Управление категориями ----------

  /// Добавляет категорию продуктов (без дубликатов).
  Future<bool> addProductCategory(String name) async {
    final value = name.trim();
    if (value.isEmpty) return false;
    final settings = getSettings();
    final lower = value.toLowerCase();
    if (settings.productCategories.any((c) => c.toLowerCase() == lower)) {
      return false;
    }
    settings.productCategories = [...settings.productCategories, value];
    await saveSettings(settings);
    return true;
  }

  /// Удаляет категорию продуктов и переводит продукты в первую оставшуюся.
  Future<String?> removeProductCategory(String category) async {
    final settings = getSettings();
    if (settings.productCategories.length <= 1) return null;
    if (!settings.productCategories.contains(category)) return null;
    final remaining =
        settings.productCategories.where((c) => c != category).toList();
    if (remaining.isEmpty) return null;
    final target = remaining.first;
    settings.productCategories = remaining;

    final changed = <Product>[];
    for (final product in getProducts()) {
      if (product.category == category) {
        changed.add(product.copyWith(category: target));
      }
    }
    await saveSettings(settings);
    if (changed.isNotEmpty) await saveProducts(changed);
    return target;
  }

  /// Добавляет категорию блюд (без дубликатов).
  Future<bool> addRecipeCategory(String name) async {
    final value = name.trim();
    if (value.isEmpty) return false;
    final settings = getSettings();
    final lower = value.toLowerCase();
    if (settings.recipeCategories.any((c) => c.toLowerCase() == lower)) {
      return false;
    }
    settings.recipeCategories = [...settings.recipeCategories, value];
    await saveSettings(settings);
    return true;
  }

  /// Удаляет категорию блюд и переводит блюда в первую оставшуюся.
  Future<String?> removeRecipeCategory(String category) async {
    final settings = getSettings();
    if (settings.recipeCategories.length <= 1) return null;
    if (!settings.recipeCategories.contains(category)) return null;
    final remaining =
        settings.recipeCategories.where((c) => c != category).toList();
    if (remaining.isEmpty) return null;
    final target = remaining.first;
    settings.recipeCategories = remaining;

    // Наценка удалённой категории переносится на категорию-приёмник,
    // если у неё ещё нет собственной.
    final removedMarkup = settings.categoryMarkups.remove(category);
    if (removedMarkup != null &&
        !settings.categoryMarkups.containsKey(target)) {
      settings.categoryMarkups[target] = removedMarkup;
    }
    await saveSettings(settings);

    for (final recipe in getRecipes()) {
      if (recipe.category == category) {
        await saveRecipe(recipe.copyWith(category: target));
      }
    }
    return target;
  }

  // ---------- Рецепты / ТТК ----------

  List<Recipe> getRecipes() {
    final result = <Recipe>[];
    for (final raw in _recipesBox.values) {
      final recipe = _tryParse(raw, Recipe.fromJson);
      if (recipe != null) result.add(recipe);
    }
    return result
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Recipe? getRecipe(String id) {
    final raw = _recipesBox.get(id);
    return raw == null ? null : _tryParse(raw, Recipe.fromJson);
  }

  Future<void> saveRecipe(Recipe recipe) async {
    await _recipesBox.put(recipe.id, recipe.toJson());
    notifyListeners();
  }

  Future<void> deleteRecipe(String id) async {
    await _recipesBox.delete(id);
    notifyListeners();
  }

  // ---------- Банкетные заказы ----------

  List<BanquetOrder> getOrders() {
    final result = <BanquetOrder>[];
    for (final raw in _ordersBox.values) {
      final order = _tryParse(raw, BanquetOrder.fromJson);
      if (order != null) result.add(order);
    }
    return result..sort((a, b) => b.eventDate.compareTo(a.eventDate));
  }

  BanquetOrder? getOrder(String id) {
    final raw = _ordersBox.get(id);
    return raw == null ? null : _tryParse(raw, BanquetOrder.fromJson);
  }

  Future<void> saveOrder(BanquetOrder order) async {
    await _ordersBox.put(order.id, order.toJson());
    notifyListeners();
  }

  Future<void> deleteOrder(String id) async {
    await _ordersBox.delete(id);
    notifyListeners();
  }

  // ---------- Настройки ----------

  AppSettings getSettings() {
    final raw = _settingsBox.get(_settingsKey);
    if (raw == null) return AppSettings();
    return _tryParse(raw, AppSettings.fromJson) ?? AppSettings();
  }

  /// Сохраняет настройки. [touch] = false используется для служебных
  /// обновлений (например, `lastSyncAt`), не меняющих пользовательский `updatedAt`.
  Future<void> saveSettings(AppSettings settings, {bool touch = true}) async {
    if (touch) {
      settings.updatedAt = DateTime.now();
    }
    await _settingsBox.put(_settingsKey, settings.toJson());
    notifyListeners();
  }

  /// Полный экспорт данных для резервной копии в JSON и облачной синхронизации.
  Map<String, dynamic> exportAll() => {
        'products': getProducts().map((e) => e.toJson()).toList(),
        'recipes': getRecipes().map((e) => e.toJson()).toList(),
        'orders': getOrders().map((e) => e.toJson()).toList(),
        'settings': getSettings().toJson(),
      };

  /// Нормализация названия для сопоставления продуктов (регистр, ё/е, пробелы).
  static String normalizeName(String name) => name
      .toLowerCase()
      .replaceAll('ё', 'е')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');

  /// Шумовые эпитеты состояния, которые очищаются при сопоставлении
  /// ингредиентов с каноническими названиями (сырые/вареные/свежие/…).
  static const Set<String> _noiseEpithets = {
    'сырой', 'сырая', 'сырое', 'сырые',
    'вареный', 'вареная', 'вареное', 'вареные',
    'варёный', 'варёная', 'варёное', 'варёные',
    'свежий', 'свежая', 'свежее', 'свежие',
    'просеянный', 'просеянная', 'просеянное', 'просеянные',
    'охлажденный', 'охлажденная', 'охлажденное', 'охлажденные',
    'охлаждённый', 'охлаждённая', 'охлаждённое', 'охлаждённые',
    'крупный', 'крупная', 'крупное', 'крупные',
    'очищенный', 'очищенная', 'очищенное', 'очищенные',
  };

  /// Нормализация для сопоставления ингредиентов: регистр, ё/е, пробелы,
  /// снятие скобочных уточнений «(охлажд.)» и шумовых эпитетов состояния.
  static String normalizeForMatch(String name) {
    var text = name.toLowerCase().replaceAll('ё', 'е').trim();
    text = text.replaceAll(RegExp(r'\([^)]*\)'), ' ');
    text = text.replaceAll(RegExp(r'\s+'), ' ');
    final words = text.split(' ').where((w) => !_noiseEpithets.contains(w));
    return words.join(' ').trim();
  }

  /// Поиск продукта по названию (точное совпадение после нормализации).
  Product? findProductByName(String name) {
    final normalized = normalizeName(name);
    if (normalized.isEmpty) return null;
    for (final raw in _productsBox.values) {
      final product = _tryParse(raw, Product.fromJson);
      if (product != null && normalizeName(product.name) == normalized) {
        return product;
      }
    }
    return null;
  }

  /// Поиск продукта по каноническому названию ингредиента:
  /// с очисткой шумовых эпитетов и скобочных уточнений.
  Product? findProductByCanonicalName(String name) {
    final normalized = normalizeForMatch(name);
    if (normalized.isEmpty) return null;
    for (final raw in _productsBox.values) {
      final product = _tryParse(raw, Product.fromJson);
      if (product != null &&
          normalizeForMatch(product.name) == normalized) {
        return product;
      }
    }
    return null;
  }

  // ---------- Алиасы ингредиентов ----------

  /// Глобальный кэш однозначных синонимов: `normalized_raw_name -> product_id`.
  /// Омонимы сюда НЕ записываются (их привязка живёт только в рецепте).
  String? getIngredientAlias(String normalizedRawName) =>
      _ingredientAliasesBox.get(normalizedRawName);

  Future<void> saveIngredientAlias(String normalizedRawName, String productId) async {
    await _ingredientAliasesBox.put(normalizedRawName, productId);
  }

  /// Слияние данных из облака/резервной копии: запись применяется,
  /// если ее нет локально или удаленная версия новее (по updatedAt).
  /// Возвращает количество примененных записей.
  Future<int> mergeAll(Map<String, dynamic> data) async {
    final productPuts =
        _collectMerges(_productsBox, data['products'], Product.fromJson);
    final recipePuts =
        _collectMerges(_recipesBox, data['recipes'], Recipe.fromJson);
    final orderPuts =
        _collectMerges(_ordersBox, data['orders'], BanquetOrder.fromJson);

    Map<String, dynamic>? settingsPut;
    var settingsApplied = false;
    final remoteSettings = data['settings'];
    if (remoteSettings is Map) {
      final remoteJson = _toStringMap(remoteSettings);
      if (remoteJson != null) {
        final remote = _tryParse(remoteJson, AppSettings.fromJson);
        if (remote != null) {
          final local = getSettings();
          final remoteUpdated = remote.updatedAt;
          final localUpdated = local.updatedAt;
          final shouldApply = remoteUpdated != null
              ? (localUpdated == null ||
                  remoteUpdated.isAfter(localUpdated))
              : localUpdated == null;
          final merged = AppSettings.fromJson(local.toJson());
          // Время последней синхронизации не откатываем назад.
          final remoteSync = remote.lastSyncAt;
          final localSync = local.lastSyncAt;
          if (remoteSync != null &&
              (localSync == null || remoteSync.isAfter(localSync))) {
            merged.lastSyncAt = remoteSync;
          }
          if (shouldApply) {
            merged
              ..baseMarkupPercent = remote.baseMarkupPercent
              ..categoryMarkups = Map.of(remote.categoryMarkups)
              ..autoRecalcPrices = remote.autoRecalcPrices
              ..syncEnabled = remote.syncEnabled
              ..updatedAt = remoteUpdated;
            // Списки категорий из старого облачного payload не затирают локальные.
            if (remoteJson['recipeCategories'] is List) {
              merged.recipeCategories = List.of(remote.recipeCategories);
            }
            if (remoteJson['productCategories'] is List) {
              merged.productCategories = List.of(remote.productCategories);
            }
            settingsApplied = true;
            settingsPut = merged.toJson();
          } else if (merged.lastSyncAt != localSync) {
            settingsPut = merged.toJson();
          }
        }
      }
    }

    final applied = productPuts.length +
        recipePuts.length +
        orderPuts.length +
        (settingsApplied ? 1 : 0);
    if (applied == 0 && settingsPut == null) return 0;

    final productSnapshots = _snapshot(_productsBox, productPuts.keys);
    final recipeSnapshots = _snapshot(_recipesBox, recipePuts.keys);
    final orderSnapshots = _snapshot(_ordersBox, orderPuts.keys);
    final settingsSnapshots = settingsPut == null
        ? const <String, Map?>{}
        : _snapshot(_settingsBox, const [_settingsKey]);
    try {
      if (productPuts.isNotEmpty) await _productsBox.putAll(productPuts);
      if (recipePuts.isNotEmpty) await _recipesBox.putAll(recipePuts);
      if (orderPuts.isNotEmpty) await _ordersBox.putAll(orderPuts);
      if (settingsPut != null) {
        await _settingsBox.put(_settingsKey, settingsPut);
      }
    } catch (_) {
      // Откатываем уже применённые изменения, чтобы не оставлять
      // частично слитые данные.
      await _restore(_productsBox, productSnapshots);
      await _restore(_recipesBox, recipeSnapshots);
      await _restore(_ordersBox, orderSnapshots);
      await _restore(_settingsBox, settingsSnapshots);
      rethrow;
    }

    final totalApplied = applied + (settingsPut != null ? 1 : 0);
    if (totalApplied > 0) notifyListeners();
    return totalApplied;
  }

  Map<String, Map> _collectMerges<T>(
    Box<Map> box,
    Object? records,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    final toPut = <String, Map>{};
    if (records is! List) return toPut;
    for (final raw in records) {
      final json = _toStringMap(raw);
      if (json == null) continue;
      try {
        // Проверяем, что запись корректно разбирается моделью.
        fromJson(json);
      } catch (_) {
        continue;
      }
      final idRaw = json['id'];
      if (idRaw is! String || idRaw.trim().isEmpty) continue;
      final remoteUpdated = _parseDate(json['updatedAt']);
      final localRaw = box.get(idRaw);
      if (localRaw != null) {
        final localUpdated = _parseDate(localRaw['updatedAt']);
        if (remoteUpdated == null ||
            (localUpdated != null && !remoteUpdated.isAfter(localUpdated))) {
          continue;
        }
      }
      toPut[idRaw] = json;
    }
    return toPut;
  }

  Map<String, Map?> _snapshot(Box<Map> box, Iterable<String> keys) {
    return <String, Map?>{
      for (final key in keys) key: box.get(key),
    };
  }

  Future<void> _restore(Box<Map> box, Map<String, Map?> snapshot) async {
    for (final entry in snapshot.entries) {
      try {
        if (entry.value == null) {
          await box.delete(entry.key);
        } else {
          await box.put(entry.key, entry.value!);
        }
      } catch (_) {
        // Восстановление остальных записей важнее единичной ошибки.
      }
    }
  }
}