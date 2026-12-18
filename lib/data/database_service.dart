import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/app_settings.dart';
import '../models/banquet_order.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import 'reference_products.dart';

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

  late final Box<Map> _products;
  late final Box<Map> _recipes;
  late final Box<Map> _orders;
  late final Box<Map> _settings;
  late final Box<String> _ingredientAliases;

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
    _products = await Hive.openBox<Map>(productsBox);
    _recipes = await Hive.openBox<Map>(recipesBox);
    _orders = await Hive.openBox<Map>(ordersBox);
    _settings = await Hive.openBox<Map>(settingsBox);
    _ingredientAliases = await Hive.openBox<String>(ingredientAliasesBox);
    await _seedReferenceProducts();
    _initialized = true;
  }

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
      if (_products.containsKey(product.id) || existingNames.contains(canonical)) {
        continue;
      }
      await _products.put(product.id, product.toJson());
      existingNames.add(canonical);
    }
  }

  // ---------- Продукты ----------

  List<Product> getProducts() {
    return _products.values
        .map((e) => Product.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Product? getProduct(String id) {
    final raw = _products.get(id);
    return raw == null ? null : Product.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<void> saveProduct(Product product) async {
    await _products.put(product.id, product.toJson());
    notifyListeners();
  }

  /// Пакетное сохранение продуктов одним `putAll` (быстро для сотен позиций).
  Future<void> saveProducts(List<Product> products) async {
    if (products.isEmpty) return;
    final toPut = <String, Map>{};
    for (final product in products) {
      toPut[product.id] = product.toJson();
    }
    await _products.putAll(toPut);
    notifyListeners();
  }

  Future<void> deleteProduct(String id) async {
    await _products.delete(id);
    notifyListeners();
  }

  // ---------- Рецепты / ТТК ----------

  List<Recipe> getRecipes() {
    return _recipes.values
        .map((e) => Recipe.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Recipe? getRecipe(String id) {
    final raw = _recipes.get(id);
    return raw == null ? null : Recipe.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<void> saveRecipe(Recipe recipe) async {
    await _recipes.put(recipe.id, recipe.toJson());
    notifyListeners();
  }

  Future<void> deleteRecipe(String id) async {
    await _recipes.delete(id);
    notifyListeners();
  }

  // ---------- Банкетные заказы ----------

  List<BanquetOrder> getOrders() {
    return _orders.values
        .map((e) => BanquetOrder.fromJson(Map<String, dynamic>.from(e)))
        .toList()
      ..sort((a, b) => b.eventDate.compareTo(a.eventDate));
  }

  BanquetOrder? getOrder(String id) {
    final raw = _orders.get(id);
    return raw == null ? null : BanquetOrder.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<void> saveOrder(BanquetOrder order) async {
    await _orders.put(order.id, order.toJson());
    notifyListeners();
  }

  Future<void> deleteOrder(String id) async {
    await _orders.delete(id);
    notifyListeners();
  }

  // ---------- Настройки ----------

  AppSettings getSettings() {
    final raw = _settings.get(_settingsKey);
    if (raw == null) return AppSettings();
    return AppSettings.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<void> saveSettings(AppSettings settings) async {
    await _settings.put(_settingsKey, settings.toJson());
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
    for (final raw in _products.values) {
      final product = Product.fromJson(Map<String, dynamic>.from(raw));
      if (normalizeName(product.name) == normalized) return product;
    }
    return null;
  }

  /// Поиск продукта по каноническому названию ингредиента:
  /// с очисткой шумовых эпитетов и скобочных уточнений.
  Product? findProductByCanonicalName(String name) {
    final normalized = normalizeForMatch(name);
    if (normalized.isEmpty) return null;
    for (final raw in _products.values) {
      final product = Product.fromJson(Map<String, dynamic>.from(raw));
      if (normalizeForMatch(product.name) == normalized) return product;
    }
    return null;
  }

  // ---------- Алиасы ингредиентов ----------

  /// Глобальный кэш однозначных синонимов: `normalized_raw_name -> product_id`.
  /// Омонимы сюда НЕ записываются (их привязка живёт только в рецепте).
  String? getIngredientAlias(String normalizedRawName) =>
      _ingredientAliases.get(normalizedRawName);

  Future<void> saveIngredientAlias(String normalizedRawName, String productId) async {
    await _ingredientAliases.put(normalizedRawName, productId);
  }

  /// Слияние данных из облака/резервной копии: запись применяется,
  /// если ее нет локально или удаленная версия новее (по updatedAt).
  /// Возвращает количество примененных записей.
  Future<int> mergeAll(Map<String, dynamic> data) async {
    var applied = 0;
    applied += _mergeBox(_products, data['products'], Product.fromJson);
    applied += _mergeBox(_recipes, data['recipes'], Recipe.fromJson);
    applied += _mergeBox(_orders, data['orders'], BanquetOrder.fromJson);

    final remoteSettings = data['settings'];
    if (remoteSettings is Map) {
      final settings = AppSettings.fromJson(Map<String, dynamic>.from(remoteSettings));
      final local = getSettings();
      // Время последней синхронизации не откатываем назад.
      final remoteSync = settings.lastSyncAt;
      final localSync = local.lastSyncAt;
      if (remoteSync != null && (localSync == null || remoteSync.isAfter(localSync))) {
        local.lastSyncAt = remoteSync;
      }
      local
        ..baseMarkupPercent = settings.baseMarkupPercent
        ..categoryMarkups = settings.categoryMarkups
        ..autoRecalcPrices = settings.autoRecalcPrices
        ..syncEnabled = settings.syncEnabled;
      await _settings.put(_settingsKey, local.toJson());
      applied++;
    }

    if (applied > 0) notifyListeners();
    return applied;
  }

  int _mergeBox<T>(
    Box<Map> box,
    dynamic records,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    if (records is! List) return 0;
    var applied = 0;
    final toPut = <String, Map>{};
    for (final raw in records) {
      if (raw is! Map) continue;
      final json = Map<String, dynamic>.from(raw);
      final id = json['id'] as String?;
      if (id == null || id.isEmpty) continue;
      final remoteUpdated = DateTime.tryParse(json['updatedAt'] as String? ?? '');
      final localRaw = box.get(id);
      if (localRaw != null) {
        final localUpdated =
            DateTime.tryParse(localRaw['updatedAt'] as String? ?? '');
        if (remoteUpdated == null ||
            (localUpdated != null && !remoteUpdated.isAfter(localUpdated))) {
          continue;
        }
      }
      // Проверяем, что запись корректно разбирается моделью.
      fromJson(json);
      toPut[id] = json;
      applied++;
    }
    if (toPut.isNotEmpty) box.putAll(toPut);
    return applied;
  }
}