import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/app_settings.dart';
import '../models/banquet_order.dart';
import '../models/product.dart';
import '../models/recipe.dart';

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
  static const String _settingsKey = 'app_settings';

  late final Box<Map> _products;
  late final Box<Map> _recipes;
  late final Box<Map> _orders;
  late final Box<Map> _settings;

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
    _initialized = true;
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