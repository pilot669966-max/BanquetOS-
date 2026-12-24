import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/app_settings.dart';
import '../models/audit_log_entry.dart';
import '../models/banquet_order.dart';
import '../models/inventory_item.dart';
import '../models/menu_template.dart';
import '../models/price_history_entry.dart';
import '../models/product.dart';
import '../models/recipe.dart';
import '../models/stock_movement.dart';
import '../services/audit_log_service.dart';
import '../utils/product_dedupe.dart' as dedupe;
import '../utils/recipe_resolver.dart';
import 'reference_products.dart';
import 'waste_norms.dart';

/// Исключение при попытке расхода/списания больше текущего остатка.
/// Отрицательные остатки не допускаются: операция отклоняется целиком.
class InsufficientStockException implements Exception {
  const InsufficientStockException({
    required this.itemId,
    required this.available,
    required this.requested,
  });

  final String itemId;
  final double available;
  final double requested;

  @override
  String toString() =>
      'Недостаточно остатка для позиции "$itemId": '
      'доступно $available, запрошено $requested';
}

/// Локальная офлайн-база данных на Hive (файловое хранилище).
/// Модели хранятся как JSON-карты, ключ записи — id модели.
/// ChangeNotifier уведомляет UI об изменениях данных.
class DatabaseService extends ChangeNotifier {
  DatabaseService._();

  static final DatabaseService instance = DatabaseService._();

  static const String productsBox = 'products';
  static const String recipesBox = 'recipes';
  static const String ordersBox = 'orders';
  static const String menuTemplatesBox = 'menu_templates';
  static const String settingsBox = 'settings';
  static const String ingredientAliasesBox = 'ingredient_aliases';
  static const String priceHistoryBox = 'price_history';
  static const String inventoryItemsBox = 'inventory_items';
  static const String stockMovementsBox = 'stock_movements';
  static const String auditLogBox = 'audit_log';
  static const String _settingsKey = 'app_settings';
  static const String _syncCursorKey = 'sync_cursor_v1';
  static const String _purgedTombstonesKey = 'purged_tombstones_v1';
  static const String _waterPurchaseMigrationKey =
      'migration_water_excluded_v1';

  Box<Map>? _products;
  Box<Map>? _recipes;
  Box<Map>? _orders;
  Box<Map>? _menuTemplates;
  Box<Map>? _settings;
  Box<String>? _ingredientAliases;
  Box<Map>? _priceHistory;
  Box<Map>? _inventoryItems;
  Box<Map>? _stockMovements;
  Box<Map>? _auditLog;

  Box<Map> get _productsBox =>
      _products ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _recipesBox =>
      _recipes ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _ordersBox =>
      _orders ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _menuTemplatesBox =>
      _menuTemplates ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _settingsBox =>
      _settings ?? (throw StateError('Локальная база данных не инициализирована'));
  Box<String> get _ingredientAliasesBox => _ingredientAliases ??
      (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _priceHistoryBox => _priceHistory ??
      (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _inventoryItemsBox => _inventoryItems ??
      (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _stockMovementsBox => _stockMovements ??
      (throw StateError('Локальная база данных не инициализирована'));
  Box<Map> get _auditLogBox =>
      _auditLog ?? (throw StateError('Локальная база данных не инициализирована'));

  bool _initialized = false;
  bool get isInitialized => _initialized;

  Future<Box<E>> _openBox<E>(String name, bool inMemory) {
    // В виджет-тестах файловый ввод-вывод не завершается внутри fake async,
    // поэтому используем in-memory бэкенд Hive.
    return inMemory
        ? Hive.openBox<E>(name, bytes: Uint8List(0))
        : Hive.openBox<E>(name);
  }

  /// Инициализация БД. [path] — каталог для Hive (используется в тестах);
  /// без него файлы хранятся в documents-каталоге приложения (path_provider).
  Future<void> init({String? path, bool inMemory = false}) async {
    if (_initialized) return;
    if (path != null) {
      Hive.init(path);
    } else {
      await Hive.initFlutter('chefbook_db');
    }
    final opened = <Box<dynamic>>[];
    try {
      final products = await _openBox<Map>(productsBox, inMemory);
      opened.add(products);
      _products = products;
      final recipes = await _openBox<Map>(recipesBox, inMemory);
      opened.add(recipes);
      _recipes = recipes;
      final orders = await _openBox<Map>(ordersBox, inMemory);
      opened.add(orders);
      _orders = orders;
      final menuTemplates = await _openBox<Map>(menuTemplatesBox, inMemory);
      opened.add(menuTemplates);
      _menuTemplates = menuTemplates;
      final settings = await _openBox<Map>(settingsBox, inMemory);
      opened.add(settings);
      _settings = settings;
      final aliases =
          await _openBox<String>(ingredientAliasesBox, inMemory);
      opened.add(aliases);
      _ingredientAliases = aliases;
      final priceHistory = await _openBox<Map>(priceHistoryBox, inMemory);
      opened.add(priceHistory);
      _priceHistory = priceHistory;
      final inventoryItems =
          await _openBox<Map>(inventoryItemsBox, inMemory);
      opened.add(inventoryItems);
      _inventoryItems = inventoryItems;
      final stockMovements =
          await _openBox<Map>(stockMovementsBox, inMemory);
      opened.add(stockMovements);
      _stockMovements = stockMovements;
      final auditLog = await _openBox<Map>(auditLogBox, inMemory);
      opened.add(auditLog);
      _auditLog = auditLog;
      // Сезонные нормы отходов из ассета: загружаем один раз до первого
      // обращения Product.wastePercentFor / wasteFactorFor.
      await WasteNorms().init();
      await _seedReferenceProducts();
      await _migrateWaterPurchaseFlags();
      await _normalizeStoredTimestamps();
      await _normalizeStoredAliasTimestamps();
      // Очистка старых tombstone отложена до подтверждённой синхронизации:
      // до неё нельзя терять удаления, которые ещё не ушли в облако.
      _initialized = true;
    } catch (_) {
      _initialized = false;
      _products = null;
      _recipes = null;
      _orders = null;
      _menuTemplates = null;
      _settings = null;
      _ingredientAliases = null;
      _priceHistory = null;
      _inventoryItems = null;
      _stockMovements = null;
      _auditLog = null;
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
      ?_menuTemplates,
      ?_settings,
      ?_ingredientAliases,
      ?_priceHistory,
      ?_inventoryItems,
      ?_stockMovements,
      ?_auditLog,
    ];
    _initialized = false;
    _products = null;
    _recipes = null;
    _orders = null;
    _menuTemplates = null;
    _settings = null;
    _ingredientAliases = null;
    _priceHistory = null;
    _inventoryItems = null;
    _stockMovements = null;
    _auditLog = null;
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

  /// Полностью очищает локальные пользовательские данные (после удаления
  /// аккаунта): все коллекции и настройки. Настройки возвращаются к значениям
  /// по умолчанию (`syncEnabled == false`). При ошибке частичной очистки
  /// уведомляет слушателей и пробрасывает ошибку, чтобы UI сообщил пользователю.
  Future<void> clearAllData() => _synchronized(() async {
        final boxes = <String, Box<dynamic>>{
          'products': _productsBox,
          'recipes': _recipesBox,
          'orders': _ordersBox,
          'menu_templates': _menuTemplatesBox,
          'ingredient_aliases': _ingredientAliasesBox,
          'price_history': _priceHistoryBox,
          'inventory_items': _inventoryItemsBox,
          'stock_movements': _stockMovementsBox,
          'audit_log': _auditLogBox,
          'settings': _settingsBox,
        };
        final failed = <String>[];
        Object? firstError;
        StackTrace? firstStack;
        for (final entry in boxes.entries) {
          try {
            await entry.value.clear();
          } catch (e, st) {
            failed.add(entry.key);
            firstError ??= e;
            firstStack ??= st;
          }
        }
        if (failed.isNotEmpty) {
          notifyListeners();
          Error.throwWithStackTrace(
            StateError(
              'Не удалось очистить локальные данные '
              '(${failed.join(', ')}): $firstError',
            ),
            firstStack ?? StackTrace.current,
          );
        }
        notifyListeners();
      });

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
    // Tombstone — мягко удалённая запись для синхронизации; в UI не видна.
    if (_isDeletedJson(map)) return null;
    try {
      return fromJson(map);
    } catch (e) {
      // Повреждённую запись не скрываем молча: оставляем след в логах.
      debugPrint('DatabaseService: повреждённая запись пропущена: $e');
      return null;
    }
  }

  /// Нормализует дату изменения/удаления к UTC (старые локальные значения
  /// без часового пояса корректно переводятся в UTC).
  static DateTime? parseUtcDate(Object? value) {
    if (value is DateTime) return value.toUtc();
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.round(), isUtc: true);
    }
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      return DateTime.tryParse(trimmed)?.toUtc();
    }
    return null;
  }

  static String _nowUtcIso() => DateTime.now().toUtc().toIso8601String();

  /// Признак tombstone-записи (мягкое удаление для синхронизации).
  static bool _isDeletedJson(Map<String, dynamic> json) {
    final raw = json['deletedAt'];
    return raw != null && raw.toString().isNotEmpty;
  }

  bool _isDeletedRaw(Object? raw) {
    final map = _toStringMap(raw);
    return map != null && _isDeletedJson(map);
  }

  /// Актуальная метка записи для LWW: для tombstone — deletedAt/updatedAt.
  static DateTime? _recordTimestamp(Map<String, dynamic> json) {
    final deleted = parseUtcDate(json['deletedAt']);
    final updated = parseUtcDate(json['updatedAt']);
    if (deleted != null && updated != null) {
      return deleted.isAfter(updated) ? deleted : updated;
    }
    return deleted ?? updated;
  }

  static bool _includedInDelta(DateTime? cutoff, DateTime? timestamp) =>
      cutoff == null || timestamp == null || !timestamp.isBefore(cutoff);

  /// Очередь критических операций записи/слияния: исключает гонки между
  /// mergeAll и локальными сохранениями.
  bool _lockBusy = false;
  final List<Completer<void>> _lockWaiters = [];

  Future<T> _synchronized<T>(Future<T> Function() action) async {
    if (_lockBusy) {
      final waiter = Completer<void>();
      _lockWaiters.add(waiter);
      await waiter.future;
    } else {
      _lockBusy = true;
    }
    try {
      return await action();
    } finally {
      if (_lockWaiters.isNotEmpty) {
        // Следующий ожидающий получает блокировку без повторного захвата.
        _lockWaiters.removeAt(0).complete();
      } else {
        _lockBusy = false;
      }
    }
  }

  /// Разбирает запись алиаса из Hive. Старый формат — просто productId,
  /// новый — JSON с productId/updatedAt/deletedAt (tombstone).
  Map<String, dynamic> _parseAliasEntry(String key, Object? raw) {
    String? productId;
    DateTime? updatedAt;
    DateTime? deletedAt;
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('{')) {
        try {
          final decoded = jsonDecode(trimmed);
          final map = _toStringMap(decoded);
          if (map != null) {
            final pid = map['productId'] ?? map['product_id'];
            if (pid is String && pid.isNotEmpty) productId = pid;
            updatedAt = parseUtcDate(map['updatedAt']);
            deletedAt = parseUtcDate(map['deletedAt']);
          }
        } catch (e) {
          debugPrint('DatabaseService: повреждённый алиас "$key": $e');
        }
      } else if (trimmed.isNotEmpty) {
        productId = trimmed;
      }
    } else if (raw is Map) {
      final map = _toStringMap(raw);
      if (map != null) {
        final pid = map['productId'] ?? map['product_id'];
        if (pid is String && pid.isNotEmpty) productId = pid;
        updatedAt = parseUtcDate(map['updatedAt']);
        deletedAt = parseUtcDate(map['deletedAt']);
      }
    }
    return <String, dynamic>{
      'id': key,
      'productId': ?productId,
      if (updatedAt != null) 'updatedAt': updatedAt.toIso8601String(),
      if (deletedAt != null) 'deletedAt': deletedAt.toIso8601String(),
    };
  }

  String _encodeAliasEntry(Map<String, dynamic> entry) {
    final normalized = <String, dynamic>{
      if (entry['productId'] is String) 'productId': entry['productId'],
      if (parseUtcDate(entry['updatedAt']) != null)
        'updatedAt': parseUtcDate(entry['updatedAt'])!.toIso8601String(),
      if (parseUtcDate(entry['deletedAt']) != null)
        'deletedAt': parseUtcDate(entry['deletedAt'])!.toIso8601String(),
    };
    return jsonEncode(normalized);
  }

  static DateTime? _aliasTimestamp(Map<String, dynamic> entry) {
    final deleted = parseUtcDate(entry['deletedAt']);
    final updated = parseUtcDate(entry['updatedAt']);
    if (deleted != null && updated != null) {
      return deleted.isAfter(updated) ? deleted : updated;
    }
    return deleted ?? updated;
  }

  static bool _isAliasDeleted(Map<String, dynamic> entry) =>
      entry['deletedAt'] != null;

  Map<String, dynamic> _loadPurgeMarkers() {
    final raw = _settingsBox.get(_purgedTombstonesKey);
    return _toStringMap(raw) ?? <String, dynamic>{};
  }

  /// Проверяет, был ли tombstone очищен раньше, чем пришла живая запись.
  /// Нужно, чтобы старый экспорт/устройство не воскресили удалённую запись.
  bool _isPurgedNewer(String storageKey, String id, DateTime? remoteTs) {
    final markers = _loadPurgeMarkers();
    final marker = parseUtcDate(markers['$storageKey:$id']);
    if (marker == null) return false;
    if (remoteTs == null) return true;
    return !remoteTs.isAfter(marker);
  }

  /// LWW-правило: более новая метка побеждает; при равенстве tombstone
  /// приоритетнее живой записи, иначе сохраняется локальная версия.
  static bool _shouldApplyRemote({
    required DateTime? localTs,
    required bool localDeleted,
    required DateTime? remoteTs,
    required bool remoteDeleted,
  }) {
    if (remoteTs != null) {
      if (localTs == null) return true;
      if (remoteTs.isAfter(localTs)) return true;
      if (remoteTs.isBefore(localTs)) return false;
      return remoteDeleted && !localDeleted;
    }
    if (localTs != null) return false;
    if (remoteDeleted != localDeleted) return remoteDeleted;
    return false;
  }

  Map<String, dynamic>? _exportSingleRecord<T extends Object>(
    Object? key,
    Object? rawValue,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    final raw = _toStringMap(rawValue);
    if (raw == null) {
      debugPrint('DatabaseService: повреждённая запись "$key" не экспортирована');
      return null;
    }
    final id = raw['id'] is String && (raw['id'] as String).isNotEmpty
        ? raw['id'] as String
        : key.toString();
    if (_isDeletedJson(raw)) {
      final ts = _recordTimestamp(raw);
      final tombstone = Map<String, dynamic>.from(raw);
      tombstone['id'] = id;
      final deletedAt = parseUtcDate(raw['deletedAt']);
      tombstone['deletedAt'] =
          (deletedAt ?? ts)?.toIso8601String() ?? raw['deletedAt'];
      final updatedAt = parseUtcDate(raw['updatedAt']) ?? ts;
      if (updatedAt != null) {
        tombstone['updatedAt'] = updatedAt.toIso8601String();
      }
      return tombstone;
    }
    try {
      final parsed = fromJson(raw);
      final rawJson = (parsed as dynamic).toJson();
      final json = Map<String, dynamic>.from(rawJson as Map);
      json['id'] = id;
      final updatedAt = parseUtcDate(raw['updatedAt']);
      if (updatedAt != null) {
        json['updatedAt'] = updatedAt.toIso8601String();
      }
      return json;
    } catch (e) {
      debugPrint('DatabaseService: повреждённая запись "$key" пропущена: $e');
      return null;
    }
  }

  List<Map<String, dynamic>> _exportBoxRecords<T extends Object>(
    Box<Map> box,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    final result = <Map<String, dynamic>>[];
    for (final key in box.keys) {
      final exported = _exportSingleRecord(
        key,
        box.get(key),
        fromJson,
      );
      if (exported != null) result.add(exported);
    }
    return result;
  }

  List<Map<String, dynamic>> _exportBoxDelta<T extends Object>(
    Box<Map> box,
    T Function(Map<String, dynamic>) fromJson,
    DateTime? cutoff,
  ) {
    if (cutoff == null) return _exportBoxRecords(box, fromJson);
    final result = <Map<String, dynamic>>[];
    for (final key in box.keys) {
      final raw = _toStringMap(box.get(key));
      if (raw == null) continue;
      if (!_includedInDelta(cutoff, _recordTimestamp(raw))) continue;
      final exported = _exportSingleRecord(key, raw, fromJson);
      if (exported != null) result.add(exported);
    }
    return result;
  }

  List<Map<String, dynamic>> _exportAliasRecords() {
    final result = <Map<String, dynamic>>[];
    for (final key in _ingredientAliasesBox.keys) {
      final entry = _parseAliasEntry(
        key.toString(),
        _ingredientAliasesBox.get(key),
      );
      result.add(entry);
    }
    return result;
  }

  List<Map<String, dynamic>> _exportAliasDelta(DateTime? cutoff) {
    final all = _exportAliasRecords();
    if (cutoff == null) return all;
    return all
        .where((entry) =>
            _includedInDelta(cutoff, _aliasTimestamp(entry)))
        .toList();
  }

  DateTime? getSyncCursor() {
    final raw = _toStringMap(_settingsBox.get(_syncCursorKey));
    return parseUtcDate(raw?['at']);
  }

  /// Курсор синхронизации хранится локально и не участвует в экспорте.
  Future<void> saveSyncCursor(DateTime cursor) => _synchronized(() async {
        await _settingsBox.put(_syncCursorKey, {
          'at': cursor.toUtc().toIso8601String(),
        });
      });

  /// Есть ли локальные пользовательские данные (для первичной выгрузки).
  bool hasLocalData() {
    bool hasLive(Box<Map> box) =>
        box.values.any((raw) => !_isDeletedRaw(raw));
    if (hasLive(_productsBox) ||
        hasLive(_recipesBox) ||
        hasLive(_ordersBox) ||
        hasLive(_menuTemplatesBox) ||
        hasLive(_priceHistoryBox) ||
        hasLive(_inventoryItemsBox) ||
        hasLive(_stockMovementsBox)) {
      return true;
    }
    for (final key in _ingredientAliasesBox.keys) {
      final entry = _parseAliasEntry(
        key.toString(),
        _ingredientAliasesBox.get(key),
      );
      if (!_isAliasDeleted(entry)) return true;
    }
    return getSettings().updatedAt != null;
  }

  /// Нормализует старые локальные `updatedAt`/`deletedAt` в UTC ISO-8601.
  Future<void> _normalizeStoredTimestamps() async {
    Future<void> normalizeBox(Box<Map> box) async {
      final updates = <String, Map>{};
      final nowIso = _nowUtcIso();
      for (final key in box.keys) {
        if (key is! String) continue;
        final raw = box.get(key);
        final map = _toStringMap(raw);
        if (map == null) continue;
        var changed = false;
        for (final field in const ['updatedAt', 'deletedAt']) {
          final value = map[field];
          if (value == null || (value is String && value.trim().isEmpty)) {
            continue;
          }
          final normalized = parseUtcDate(value)?.toIso8601String();
          if (normalized == null) continue;
          if (value != normalized) {
            map[field] = normalized;
            changed = true;
          }
        }
        if (!_isDeletedJson(map) && parseUtcDate(map['updatedAt']) == null) {
          map['updatedAt'] = nowIso;
          changed = true;
        }
        if (changed) updates[key] = map;
      }
      if (updates.isNotEmpty) await box.putAll(updates);
    }

    await normalizeBox(_productsBox);
    await normalizeBox(_recipesBox);
    await normalizeBox(_ordersBox);
    await normalizeBox(_menuTemplatesBox);
    await normalizeBox(_priceHistoryBox);
    await normalizeBox(_inventoryItemsBox);
    await normalizeBox(_stockMovementsBox);
    await normalizeBox(_auditLogBox);
    final settingsRaw = _toStringMap(_settingsBox.get(_settingsKey));
    if (settingsRaw != null) {
      final updated = parseUtcDate(settingsRaw['updatedAt']);
      final lastSync = parseUtcDate(settingsRaw['lastSyncAt']);
      if (updated != null &&
          settingsRaw['updatedAt'] != updated.toIso8601String()) {
        settingsRaw['updatedAt'] = updated.toIso8601String();
      }
      if (lastSync != null &&
          settingsRaw['lastSyncAt'] != lastSync.toIso8601String()) {
        settingsRaw['lastSyncAt'] = lastSync.toIso8601String();
      }
      await _settingsBox.put(_settingsKey, settingsRaw);
    }
  }

  /// Нормализует метки времени в сохранённых alias-записях (B11).
  Future<void> _normalizeStoredAliasTimestamps() async {
    final updates = <String, String>{};
    for (final key in _ingredientAliasesBox.keys) {
      final raw = _ingredientAliasesBox.get(key);
      if (raw == null) continue;
      final entry = _parseAliasEntry(key.toString(), raw);
      final hasTimestamp =
          entry['updatedAt'] != null || entry['deletedAt'] != null;
      if (!hasTimestamp) continue;
      final encoded = _encodeAliasEntry(entry);
      if (encoded != raw) updates[key.toString()] = encoded;
    }
    if (updates.isNotEmpty) await _ingredientAliasesBox.putAll(updates);
  }

  /// Удаляет старые tombstone-записи, которые уже не нужны для синхронизации.
  /// Перед удалением сохраняет маркер очистки, чтобы старые устройства
  /// не могли воскресить удалённую запись повторным merge.
  /// Вызывать только после подтверждённой успешной синхронизации.
  Future<int> cleanupOldTombstones({
    Duration retention = const Duration(days: 30),
    DateTime? now,
  }) =>
      _synchronized(() async {
        final cutoff =
            (now ?? DateTime.now().toUtc()).toUtc().subtract(retention);
        var removed = 0;
        final markers = _loadPurgeMarkers();
        var markersChanged = false;
        Future<void> cleanBox(Box<Map> box, String storageKey) async {
          final keys = <String>[];
          for (final key in box.keys) {
            if (key is! String) continue;
            final raw = box.get(key);
            final map = _toStringMap(raw);
            if (map == null || !_isDeletedJson(map)) continue;
            final deletedAt = _recordTimestamp(map);
            if (deletedAt != null && deletedAt.isBefore(cutoff)) {
              keys.add(key);
            }
          }
          for (final key in keys) {
            final map = _toStringMap(box.get(key));
            final deletedAt =
                _recordTimestamp(map ?? const <String, dynamic>{}) ?? cutoff;
            final markerKey = '$storageKey:$key';
            final existing = parseUtcDate(markers[markerKey]);
            if (existing == null || deletedAt.isAfter(existing)) {
              markers[markerKey] = deletedAt.toUtc().toIso8601String();
              markersChanged = true;
            }
            await box.delete(key);
            removed++;
          }
        }

        await cleanBox(_productsBox, productsBox);
        await cleanBox(_recipesBox, recipesBox);
        await cleanBox(_ordersBox, ordersBox);
        await cleanBox(_menuTemplatesBox, menuTemplatesBox);
        await cleanBox(_priceHistoryBox, priceHistoryBox);
        await cleanBox(_inventoryItemsBox, inventoryItemsBox);
        await cleanBox(_stockMovementsBox, stockMovementsBox);
        await cleanBox(_auditLogBox, auditLogBox);
        final aliasKeys = <String>[];
        for (final key in _ingredientAliasesBox.keys) {
          final raw = _ingredientAliasesBox.get(key);
          if (raw == null) continue;
          final entry = _parseAliasEntry(key.toString(), raw);
          final deletedAt = parseUtcDate(entry['deletedAt']);
          if (deletedAt != null && deletedAt.isBefore(cutoff)) {
            aliasKeys.add(key.toString());
          }
        }
        for (final key in aliasKeys) {
          final raw = _ingredientAliasesBox.get(key);
          final entry = _parseAliasEntry(key, raw);
          final deletedAt = parseUtcDate(entry['deletedAt']) ?? cutoff;
          final markerKey = '$ingredientAliasesBox:$key';
          final existing = parseUtcDate(markers[markerKey]);
          if (existing == null || deletedAt.isAfter(existing)) {
            markers[markerKey] = deletedAt.toUtc().toIso8601String();
            markersChanged = true;
          }
          await _ingredientAliasesBox.delete(key);
          removed++;
        }
        if (markersChanged) {
          await _settingsBox.put(_purgedTombstonesKey, markers);
        }
        return removed;
      });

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

  /// Одноразово исключает из закупки ранее созданные продукты «Вода»,
  /// «Вода питьевая», у которых ещё не был выставлен флаг исключения.
  Future<void> _migrateWaterPurchaseFlags() async {
    if (_settingsBox.get(_waterPurchaseMigrationKey) != null) return;
    final updates = <String, Map>{};
    for (final key in _productsBox.keys) {
      if (key is! String) continue;
      final raw = _toStringMap(_productsBox.get(key));
      if (raw == null) continue;
      final name = raw['name'];
      if (name is! String) continue;
      final normalized = name.trim().toLowerCase();
      if (normalized != 'вода' && normalized != 'вода питьевая') continue;
      if (raw['isExcludedFromPurchase'] == true) continue;
      raw['isExcludedFromPurchase'] = true;
      updates[key] = raw;
    }
    if (updates.isNotEmpty) await _productsBox.putAll(updates);
    await _settingsBox.put(_waterPurchaseMigrationKey, {'done': true});
  }

  // ---------- Журнал аудита ----------

  /// Записывает запись журнала и применяет жёсткий лимит [maxEntries].
  /// Не использует `_synchronized`, чтобы безопасно вызываться из уже
  /// захваченных критических секций (saveProduct, deleteOrder и т.д.).
  Future<void> appendAuditLogEntry(
    AuditLogEntry entry, {
    int maxEntries = AuditLogService.maxEntries,
  }) async {
    final box = _auditLogBox;
    await box.put(entry.id, _touch(entry.toJson()));
    if (maxEntries <= 0 || box.length <= maxEntries) return;

    final records = <({String key, DateTime date, bool deleted})>[];
    for (final key in box.keys) {
      if (key is! String) continue;
      final parsed = _tryParse(box.get(key), AuditLogEntry.fromJson);
      records.add((
        key: key,
        date: parsed?.date ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        deleted: parsed?.isDeleted ?? true,
      ));
    }
    // Сначала вытесняем старые tombstone-ы, затем самые старые живые записи.
    records.sort((a, b) {
      if (a.deleted != b.deleted) return a.deleted ? -1 : 1;
      return a.date.compareTo(b.date);
    });
    var overflow = box.length - maxEntries;
    final toDelete = <String>[];
    for (final record in records) {
      if (overflow <= 0) break;
      toDelete.add(record.key);
      overflow--;
    }
    if (toDelete.isNotEmpty) await box.deleteAll(toDelete);
  }

  /// Все записи журнала (включая tombstone-ы), новые сверху.
  List<AuditLogEntry> loadAuditLogEntries() {
    final result = <AuditLogEntry>[];
    for (final raw in _auditLogBox.values) {
      final entry = _tryParse(raw, AuditLogEntry.fromJson);
      if (entry != null) result.add(entry);
    }
    result.sort((a, b) {
      final byDate = b.date.compareTo(a.date);
      if (byDate != 0) return byDate;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return result;
  }

  /// Мягкое удаление записи журнала (tombstone).
  Future<void> tombstoneAuditLogEntry(String id) async {
    final box = _auditLogBox;
    if (!box.containsKey(id)) return;
    await box.put(id, _tombstone(id));
  }

  /// Полная очистка локального журнала аудита.
  Future<void> clearAuditLog() => _synchronized(() async {
        await _auditLogBox.clear();
        notifyListeners();
      });

  /// Безопасная запись в журнал: ошибки аудита не прерывают основную операцию.
  Future<void> _logAudit({
    required AuditActionType type,
    required String description,
    Map<String, String>? metadata,
  }) async {
    try {
      await AuditLogService.instance.log(
        type: type,
        description: description,
        metadata: metadata,
      );
    } catch (_) {
      // Журнал вспомогательный — игнорируем любые ошибки логирования.
    }
  }

  // ---------- История цен ----------

  /// История изменений цены продукта (без tombstone), новые сверху.
  List<PriceHistoryEntry> getPriceHistory(String productId) {
    final normalizedId = productId.trim();
    final result = <PriceHistoryEntry>[];
    for (final raw in _priceHistoryBox.values) {
      final entry = _tryParse(raw, PriceHistoryEntry.fromJson);
      if (entry != null &&
          !entry.isDeleted &&
          entry.productId == normalizedId) {
        result.add(entry);
      }
    }
    result.sort((a, b) {
      final byDate = b.date.compareTo(a.date);
      if (byDate != 0) return byDate;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return result;
  }

  Future<void> addPriceHistoryEntry(PriceHistoryEntry entry) =>
      addPriceHistoryEntries([entry]);

  /// Пакетное добавление записей истории одним `putAll`.
  Future<void> addPriceHistoryEntries(
    Iterable<PriceHistoryEntry> entries,
  ) async {
    final toPut = <String, Map>{};
    for (final entry in entries) {
      final json = _touch(entry.toJson());
      json.remove('deletedAt');
      toPut[entry.id] = json;
    }
    if (toPut.isEmpty) return;
    await _synchronized(() async {
      await _priceHistoryBox.putAll(toPut);
      notifyListeners();
    });
  }

  /// Мягкое удаление записи истории (tombstone для синхронизации).
  Future<void> deletePriceHistoryEntry(String id) => _synchronized(() async {
        if (!_priceHistoryBox.containsKey(id)) return;
        await _priceHistoryBox.put(id, _tombstone(id));
        notifyListeners();
      });

  /// Мягкая очистка истории цен (всей или по продукту) с tombstone-ами,
  /// чтобы удаление распространилось на другие устройства. Возвращает число
  /// затронутых записей.
  Future<int> clearPriceHistory({String? productId}) => _synchronized(() async {
        final targetProduct = productId?.trim();
        final tombstones = <String, Map>{};
        for (final key in _priceHistoryBox.keys) {
          if (key is! String) continue;
          final raw = _toStringMap(_priceHistoryBox.get(key));
          if (raw == null || _isDeletedJson(raw)) continue;
          if (targetProduct != null) {
            final owner = raw['productId'];
            if (owner is! String || owner.trim() != targetProduct) continue;
          }
          tombstones[key] = _tombstone(key);
        }
        if (tombstones.isEmpty) return 0;
        await _priceHistoryBox.putAll(tombstones);
        notifyListeners();
        return tombstones.length;
      });

  /// Прямая запись записей истории цен в бокс без повторного захвата
  /// критической секции и без `notifyListeners`. Используется внутри уже
  /// захваченной секции `_synchronized` (saveProduct/saveProducts), чтобы
  /// избежать deadlock при повторном входе в блокировку.
  Future<void> _writePriceHistoryEntries(
    Iterable<PriceHistoryEntry> entries,
  ) async {
    final toPut = <String, Map>{};
    for (final entry in entries) {
      final json = _touch(entry.toJson());
      json.remove('deletedAt');
      toPut[entry.id] = json;
    }
    if (toPut.isEmpty) return;
    await _priceHistoryBox.putAll(toPut);
  }

  /// Точность сравнения цен: разница меньше 0.001 BYN (0,1 копейки)
  /// считается шумом и не порождает запись истории.
  static bool _pricesDiffer(double a, double b) {
    final delta = (a - b).abs();
    return delta.isFinite && delta > 0.001;
  }

  /// Собирает запись истории цены для сохранённого продукта, если цена
  /// реально изменилась. Возвращает null, когда запись не нужна: продукт
  /// новый (нет старой записи), новая цена нулевая/некорректная либо цена
  /// и база не изменились.
  PriceHistoryEntry? _buildPriceHistoryEntry(
    Product? old,
    Product next, {
    required String source,
    String? supplier,
  }) {
    if (old == null) return null;
    final newPrice = next.price;
    if (!newPrice.isFinite || newPrice <= 0) return null;
    final oldPrice = old.price;
    final baseChanged = old.priceBase != next.priceBase;
    if (!baseChanged && !_pricesDiffer(oldPrice, newPrice)) return null;
    return PriceHistoryEntry(
      productId: next.id,
      date: DateTime.now().toUtc(),
      oldPrice: oldPrice,
      newPrice: newPrice,
      priceBase: next.priceBase,
      unit: next.unit,
      source: source,
      supplier: supplier,
    );
  }

  // ---------- Склад ----------

  List<InventoryItem> getInventoryItems() {
    final result = <InventoryItem>[];
    for (final raw in _inventoryItemsBox.values) {
      final item = _tryParse(raw, InventoryItem.fromJson);
      if (item != null && !item.isDeleted) result.add(item);
    }
    return result
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Живая позиция склада по id; tombstone возвращает null, чтобы UI
  /// создавал/восстанавливал позицию, а не работал с удалённой записью.
  InventoryItem? getInventoryItem(String id) => _findLiveInventoryItemOrNull(id);

  /// Создаёт или обновляет позицию склада. Tombstone с тем же id
  /// перезаписывается живой записью (восстановление).
  Future<void> saveInventoryItem(InventoryItem item) => _synchronized(() async {
        final json = _touch(item.toJson());
        json.remove('deletedAt');
        await _inventoryItemsBox.put(item.id, json);
        notifyListeners();
      });

  /// Мягкое удаление позиции склада (tombstone для синхронизации).
  Future<void> deleteInventoryItem(String id) => _synchronized(() async {
        if (!_inventoryItemsBox.containsKey(id)) return;
        await _inventoryItemsBox.put(id, _tombstone(id));
        notifyListeners();
      });

  /// Живые движения склада (опционально по позиции), новые сверху.
  List<StockMovement> getStockMovements({String? itemId}) {
    final target = itemId?.trim();
    final result = <StockMovement>[];
    for (final raw in _stockMovementsBox.values) {
      final movement = _tryParse(raw, StockMovement.fromJson);
      if (movement == null || movement.isDeleted) continue;
      if (target != null && movement.itemId != target) continue;
      result.add(movement);
    }
    result.sort((a, b) {
      final byDate = b.date.compareTo(a.date);
      if (byDate != 0) return byDate;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return result;
  }

  /// Атомарно сохраняет движение и пересчитывает остаток позиции в одной
  /// критической секции. Отрицательный остаток не допускается: при нехватке
  /// выбрасывается [InsufficientStockException], ни движение, ни остаток
  /// не изменяются. Возвращает обновлённую позицию склада.
  Future<InventoryItem> saveStockMovement(StockMovement movement) =>
      _synchronized(() async {
        if (!movement.quantity.isFinite || movement.quantity <= 0) {
          throw ArgumentError.value(
            movement.quantity,
            'quantity',
            'Количество движения должно быть больше нуля',
          );
        }
        if (_stockMovementsBox.containsKey(movement.id)) {
          throw StateError('Движение склада с id "${movement.id}" уже существует');
        }
        final item = _findLiveInventoryItem(movement.itemId);
        final double nextQuantity;
        switch (movement.type) {
          case StockMovementType.income:
            nextQuantity = item.quantity + movement.quantity;
          case StockMovementType.expense:
          case StockMovementType.writeOff:
            if (movement.quantity > item.quantity + 1e-9) {
              throw InsufficientStockException(
                itemId: item.id,
                available: item.quantity,
                requested: movement.quantity,
              );
            }
            nextQuantity =
                (item.quantity - movement.quantity).clamp(0.0, double.infinity).toDouble();
        }
        final nextItem = item.copyWith(
          quantity: nextQuantity,
          updatedAt: DateTime.now().toUtc(),
        );
        final movementJson = _touch(movement.toJson());
        movementJson.remove('deletedAt');
        final nextItemJson = _touch(nextItem.toJson());
        final previousMovement = _stockMovementsBox.get(movement.id);
        final previousItem = _inventoryItemsBox.get(nextItem.id);
        try {
          await _stockMovementsBox.put(movement.id, movementJson);
          await _inventoryItemsBox.put(nextItem.id, nextItemJson);
        } catch (writeError, stackTrace) {
          // Откатываем оба бокса, чтобы не оставить движение без остатка
          // или остаток без движения.
          final rollbackErrors = <String>[];
          rollbackErrors.addAll(await _restore(
            _stockMovementsBox,
            <String, Map?>{movement.id: previousMovement},
          ));
          rollbackErrors.addAll(await _restore(
            _inventoryItemsBox,
            <String, Map?>{nextItem.id: previousItem},
          ));
          if (rollbackErrors.isEmpty) {
            Error.throwWithStackTrace(writeError, stackTrace);
          }
          for (final error in rollbackErrors) {
            debugPrint('DatabaseService.saveStockMovement: ошибка отката: $error');
          }
          Error.throwWithStackTrace(
            StateError(
              'Ошибка записи движения склада: $writeError. '
              'Частичный откат не выполнен: ${rollbackErrors.join('; ')}',
            ),
            stackTrace,
          );
        }
        final itemName = item.name.trim().isEmpty ? item.id : item.name.trim();
        await _logAudit(
          type: AuditActionType.stockMovement,
          description:
              '${movement.type.label}: «$itemName» ${movement.quantity} '
              '(остаток ${nextQuantity.toStringAsFixed(2)})',
          metadata: {
            'movementId': movement.id,
            'itemId': item.id,
            'type': movement.type.name,
            'quantity': '${movement.quantity}',
            'remaining': nextQuantity.toStringAsFixed(2),
          },
        );
        notifyListeners();
        return nextItem;
      });

  /// Мягко удаляет движение (tombstone) и атомарно откатывает его влияние
  /// на остаток позиции. Приход нельзя удалить, если остаток уже израсходован
  /// (иначе остаток стал бы отрицательным).
  Future<void> deleteStockMovement(String id) => _synchronized(() async {
        final raw = _stockMovementsBox.get(id);
        if (raw == null) return;
        final movement = _tryParse(raw, StockMovement.fromJson);
        if (movement == null || movement.isDeleted) return;
        InventoryItem? nextItem;
        final item = _findLiveInventoryItemOrNull(movement.itemId);
        if (item != null) {
          final double nextQuantity;
          switch (movement.type) {
            case StockMovementType.income:
              if (movement.quantity > item.quantity + 1e-9) {
                throw InsufficientStockException(
                  itemId: item.id,
                  available: item.quantity,
                  requested: movement.quantity,
                );
              }
              nextQuantity = (item.quantity - movement.quantity)
                  .clamp(0.0, double.infinity)
                  .toDouble();
            case StockMovementType.expense:
            case StockMovementType.writeOff:
              nextQuantity = item.quantity + movement.quantity;
          }
          nextItem = item.copyWith(
            quantity: nextQuantity,
            updatedAt: DateTime.now().toUtc(),
          );
        }
        final previousMovement = _stockMovementsBox.get(id);
        final previousItem =
            nextItem == null ? null : _inventoryItemsBox.get(nextItem.id);
        try {
          await _stockMovementsBox.put(id, _tombstone(id));
          if (nextItem != null) {
            await _inventoryItemsBox.put(
              nextItem.id,
              _touch(nextItem.toJson()),
            );
          }
        } catch (writeError, stackTrace) {
          // Откатываем tombstone и остаток вместе, чтобы не осталось
          // частичного состояния.
          final rollbackErrors = <String>[];
          rollbackErrors.addAll(await _restore(
            _stockMovementsBox,
            <String, Map?>{id: previousMovement},
          ));
          if (nextItem != null) {
            rollbackErrors.addAll(await _restore(
              _inventoryItemsBox,
              <String, Map?>{nextItem.id: previousItem},
            ));
          }
          if (rollbackErrors.isEmpty) {
            Error.throwWithStackTrace(writeError, stackTrace);
          }
          for (final error in rollbackErrors) {
            debugPrint(
              'DatabaseService.deleteStockMovement: ошибка отката: $error',
            );
          }
          Error.throwWithStackTrace(
            StateError(
              'Ошибка удаления движения склада: $writeError. '
              'Частичный откат не выполнен: ${rollbackErrors.join('; ')}',
            ),
            stackTrace,
          );
        }
        final itemName =
            (item?.name.trim().isNotEmpty ?? false) ? item!.name.trim() : movement.itemId;
        await _logAudit(
          type: AuditActionType.stockDelete,
          description:
              'Удалено движение (${movement.type.label}) по «$itemName» '
              '${movement.quantity}',
          metadata: {
            'movementId': id,
            'itemId': movement.itemId,
            'type': movement.type.name,
          },
        );
        notifyListeners();
      });

  /// Мягко очищает все позиции склада и движения (tombstone-ы для синхронизации).
  /// Возвращает число затронутых записей.
  Future<int> clearInventoryData() => _synchronized(() async {
        final tombstones = <String, Map>{};
        for (final key in _inventoryItemsBox.keys) {
          if (key is! String) continue;
          final raw = _toStringMap(_inventoryItemsBox.get(key));
          if (raw == null || _isDeletedJson(raw)) continue;
          tombstones[key] = _tombstone(key);
        }
        if (tombstones.isNotEmpty) {
          await _inventoryItemsBox.putAll(tombstones);
        }
        final movementTombstones = <String, Map>{};
        for (final key in _stockMovementsBox.keys) {
          if (key is! String) continue;
          final raw = _toStringMap(_stockMovementsBox.get(key));
          if (raw == null || _isDeletedJson(raw)) continue;
          movementTombstones[key] = _tombstone(key);
        }
        if (movementTombstones.isNotEmpty) {
          await _stockMovementsBox.putAll(movementTombstones);
        }
        final count = tombstones.length + movementTombstones.length;
        if (count > 0) notifyListeners();
        return count;
      });

  InventoryItem _findLiveInventoryItem(String id) {
    final item = _findLiveInventoryItemOrNull(id);
    if (item == null) {
      throw StateError('Позиция склада "$id" не найдена');
    }
    return item;
  }

  InventoryItem? _findLiveInventoryItemOrNull(String id) {
    final raw = _inventoryItemsBox.get(id);
    if (raw == null) return null;
    final item = _tryParse(raw, InventoryItem.fromJson);
    return item != null && !item.isDeleted ? item : null;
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

  /// Проставляет актуальную UTC-метку изменения перед записью в Hive.
  static Map<String, dynamic> _touch(Map<String, dynamic> json) {
    json['updatedAt'] = _nowUtcIso();
    return json;
  }

  /// Tombstone-запись для синхронизации удаления между устройствами.
  static Map<String, dynamic> _tombstone(String id) {
    final now = _nowUtcIso();
    return <String, dynamic>{
      'id': id,
      'updatedAt': now,
      'deletedAt': now,
    };
  }

  Future<void> saveProduct(
    Product product, {
    String source = 'manual',
    String? supplier,
  }) =>
      _synchronized(() async {
        final old = getProduct(product.id);
        final oldPrice = old?.pricePerKgGross;
        await _productsBox.put(product.id, _touch(product.toJson()));
        if (oldPrice != null) {
          await _flagRecipesForPriceReview({product.id: oldPrice});
        }
        final history = _buildPriceHistoryEntry(
          old,
          product,
          source: source,
          supplier: supplier,
        );
        if (history != null) {
          await _writePriceHistoryEntries([history]);
        }
        await _logProductSave(old, product, history);
        notifyListeners();
      });

  /// Логирует создание/изменение продукта и изменение цены в журнал аудита.
  Future<void> _logProductSave(
    Product? old,
    Product next,
    PriceHistoryEntry? history,
  ) async {
    final name = next.name.trim().isEmpty ? next.id : next.name.trim();
    if (old == null) {
      await _logAudit(
        type: AuditActionType.productCreate,
        description: 'Добавлен продукт «$name»',
        metadata: {'productId': next.id},
      );
      return;
    }
    if (history != null) {
      final oldPrice = history.oldPrice.toStringAsFixed(2);
      final newPrice = history.newPrice.toStringAsFixed(2);
      await _logAudit(
        type: AuditActionType.priceChange,
        description:
            'Изменена цена «$name»: $oldPrice → $newPrice BYN/кг',
        metadata: {
          'productId': next.id,
          'oldPrice': oldPrice,
          'newPrice': newPrice,
        },
      );
      return;
    }
    await _logAudit(
      type: AuditActionType.productUpdate,
      description: 'Изменён продукт «$name»',
      metadata: {'productId': next.id},
    );
  }

  /// Пакетное сохранение продуктов одним `putAll` (быстро для сотен позиций).
  Future<void> saveProducts(
    List<Product> products, {
    String source = 'manual',
    String? supplier,
  }) async {
    if (products.isEmpty) return;
    await _synchronized(() async {
      final oldPrices = <String, double>{};
      final oldProducts = <String, Product>{};
      final toPut = <String, Map>{};
      for (final product in products) {
        final old = getProduct(product.id);
        if (old != null) {
          oldPrices[product.id] = old.pricePerKgGross;
          oldProducts[product.id] = old;
        }
        toPut[product.id] = _touch(product.toJson());
      }
      await _productsBox.putAll(toPut);
      if (oldPrices.isNotEmpty) {
        await _flagRecipesForPriceReview(oldPrices);
      }
      final history = <PriceHistoryEntry>[];
      for (final product in products) {
        final entry = _buildPriceHistoryEntry(
          oldProducts[product.id],
          product,
          source: source,
          supplier: supplier,
        );
        if (entry != null) history.add(entry);
      }
      await _writePriceHistoryEntries(history);
      if (products.length == 1) {
        final product = products.first;
        final entry = history.isEmpty ? null : history.first;
        await _logProductSave(oldProducts[product.id], product, entry);
      } else {
        final createdCount = products
            .where((product) => !oldProducts.containsKey(product.id))
            .length;
        final updatedCount = products.length - createdCount;
        await _logAudit(
          type: history.isNotEmpty
              ? AuditActionType.priceChange
              : AuditActionType.productUpdate,
          description: history.isNotEmpty
              ? 'Массовое сохранение продуктов: ${products.length}, '
                  'изменено цен: ${history.length}'
              : 'Массовое сохранение продуктов: ${products.length} '
                  '(новых: $createdCount, изменено: $updatedCount)',
          metadata: {
            'total': '${products.length}',
            'created': '$createdCount',
            'priceChanges': '${history.length}',
            'source': source,
          },
        );
      }
      notifyListeners();
    });
  }

  /// Помечает рецепты флагом пересмотра, если выросла цена входящего
  /// продукта (с учётом вложенных полуфабрикатов) и нарушен порог фудкоста
  /// либо чувствительности к скачку цены.
  Future<int> _flagRecipesForPriceReview(
    Map<String, double> oldEffectivePrices,
  ) async {
    final settings = getSettings();
    if (!settings.foodCostAlertEnabled) return 0;
    final products = {for (final p in getProducts()) p.id: p};
    final priceJumps = <String, double>{};
    for (final entry in oldEffectivePrices.entries) {
      final product = products[entry.key];
      if (product == null) continue;
      final oldPrice = entry.value;
      final newPrice = product.pricePerKgGross;
      if (!newPrice.isFinite || !oldPrice.isFinite || newPrice <= oldPrice) {
        continue;
      }
      if (oldPrice <= 0) {
        if (newPrice > 0) priceJumps[entry.key] = double.infinity;
      } else {
        priceJumps[entry.key] = (newPrice - oldPrice) / oldPrice * 100;
      }
    }
    if (priceJumps.isEmpty) return 0;

    final allRecipes = getRecipes();
    if (allRecipes.isEmpty) return 0;
    final recipesMap = {for (final r in allRecipes) r.id: r};
    final now = DateTime.now();
    final sensitivity = settings.priceJumpSensitivityPercent.isFinite
        ? settings.priceJumpSensitivityPercent
        : 10.0;
    final maxFoodCost = settings.maxFoodCostPercent.isFinite
        ? settings.maxFoodCostPercent
        : 35.0;
    final toPut = <String, Map>{};
    var flagged = 0;
    for (final recipe in allRecipes) {
      final affectedProductIds = <String>{};
      for (final ing in recipe.ingredients) {
        if (!ing.isSubRecipe) {
          final productId = ing.productId;
          if (productId != null && priceJumps.containsKey(productId)) {
            affectedProductIds.add(productId);
          }
          continue;
        }
        // Подорожал полуфабрикат или продукт внутри него.
        final sub = recipesMap[ing.subRecipeId];
        if (sub == null) continue;
        for (final item in resolveRecipeIngredients(sub, recipesMap)) {
          if (priceJumps.containsKey(item.productId)) {
            affectedProductIds.add(item.productId);
          }
        }
      }
      if (affectedProductIds.isEmpty) continue;
      if (recipe.needsPriceReview) {
        flagged++;
        continue;
      }
      final criticalJump = affectedProductIds
          .any((productId) => priceJumps[productId]! >= sensitivity);
      final cost = recipeCostPerPortion(recipe, recipesMap, products, now);
      final sale = recipe.salePrice;
      final foodCost = sale.isFinite && sale > 0
          ? cost / sale * 100
          : (cost > 0 ? double.infinity : 0.0);
      if (!criticalJump && !(foodCost > maxFoodCost)) continue;
      final marked = recipe.copyWith(needsPriceReview: true);
      toPut[marked.id] = _touch(marked.toJson());
      flagged++;
    }
    if (toPut.isNotEmpty) {
      await _recipesBox.putAll(toPut);
    }
    return flagged;
  }

  /// Количество рецептов, требующих пересмотра продажной цены.
  int countRecipesNeedingReview() =>
      getRecipes().where((r) => r.needsPriceReview).length;

  /// Пересчитывает продажные цены рецептов по текущей наценке и снимает
  /// флаг пересмотра. [recipeIds] ограничивает список конкретными рецептами.
  Future<int> recalcRecipesForPriceReview({Iterable<String>? recipeIds}) =>
      _synchronized(() async {
        final settings = getSettings();
        final products = {for (final p in getProducts()) p.id: p};
        final allRecipes = getRecipes();
        final recipesMap = {for (final r in allRecipes) r.id: r};
        final ids = recipeIds?.toSet();
        final now = DateTime.now();
        final toPut = <String, Map>{};
        var updated = 0;
        for (final recipe in allRecipes) {
          if (!recipe.needsPriceReview) continue;
          if (ids != null && !ids.contains(recipe.id)) continue;
          final cost = recipeCostPerPortion(recipe, recipesMap, products, now);
          final rawMarkup =
              recipe.markupPercentOverride ?? settings.markupFor(recipe.category);
          final markup = rawMarkup.isFinite ? rawMarkup : 0.0;
          final sale = cost * (1 + markup / 100);
          final rounded = sale.isFinite
              ? (sale * 100).roundToDouble() / 100
              : 0.0;
          final updatedRecipe = recipe.copyWith(
            salePrice: rounded,
            needsPriceReview: false,
          );
          toPut[updatedRecipe.id] = _touch(updatedRecipe.toJson());
          updated++;
        }
        if (toPut.isNotEmpty) {
          await _recipesBox.putAll(toPut);
          notifyListeners();
        }
        return updated;
      });

  Future<void> deleteProduct(String id) => _synchronized(() async {
        if (!_productsBox.containsKey(id)) return;
        final product = getProduct(id);
        await _productsBox.put(id, _tombstone(id));
        final name = (product?.name.trim().isNotEmpty ?? false)
            ? product!.name.trim()
            : id;
        await _logAudit(
          type: AuditActionType.productDelete,
          description: 'Удалён продукт «$name»',
          metadata: {'productId': id},
        );
        notifyListeners();
      });

  /// Слияние накопленных дублей продуктов в [primaryId].
  /// Ссылки рецептов и алиасов переназначаются на основную запись,
  /// поглощённые продукты помечаются tombstone. Возвращает число слияний.
  Future<int> mergeDuplicateProducts(
    String primaryId,
    Iterable<String> duplicateIds,
  ) =>
      _synchronized(() async {
        final primary = getProduct(primaryId);
        if (primary == null) return 0;
        final dupIds = <String>{
          for (final id in duplicateIds)
            if (id != primaryId && getProduct(id) != null) id,
        };
        if (dupIds.isEmpty) return 0;

        final absorbed = <Product>[
          for (final id in dupIds) getProduct(id)!,
        ];
        absorbed.sort((a, b) => a.createdAt.compareTo(b.createdAt));

        // Основная запись сохраняет id и ручные брутто/нетто.
        // Цену берём у основной, либо у первого поглощённого с валидной ценой.
        var merged = primary;
        if (!(merged.price.isFinite && merged.price > 0)) {
          for (final dup in absorbed) {
            if (dup.price.isFinite && dup.price > 0) {
              merged = merged.copyWith(
                price: dup.price,
                priceBase: dup.priceBase,
              );
              break;
            }
          }
        }

        final oldPrice = <double>[
          if (primary.pricePerKgGross > 0) primary.pricePerKgGross,
          for (final dup in absorbed)
            if (dup.pricePerKgGross > 0) dup.pricePerKgGross,
        ].fold<double>(double.infinity, (min, v) => v < min ? v : min);

        // Переназначаем ингредиенты рецептов.
        final recipePuts = <String, Map>{};
        for (final recipe in getRecipes()) {
          var changed = false;
          final ingredients = <RecipeIngredient>[];
          for (final ing in recipe.ingredients) {
            final productId = ing.productId;
            if (productId != null && dupIds.contains(productId)) {
              changed = true;
              ingredients.add(RecipeIngredient(
                productId: primaryId,
                subRecipeId: ing.subRecipeId,
                productName: merged.name,
                nettoGrams: ing.nettoGrams,
                rawName: ing.rawName,
                needsClarification: ing.needsClarification,
                candidates: ing.candidates,
              ));
            } else {
              ingredients.add(ing);
            }
          }
          if (changed) {
            final updated = recipe.copyWith(ingredients: ingredients);
            recipePuts[updated.id] = _touch(updated.toJson());
          }
        }

        // Переназначаем алиасы ингредиентов.
        final aliasPuts = <String, String>{};
        final now = _nowUtcIso();
        for (final key in _ingredientAliasesBox.keys) {
          final entry = _parseAliasEntry(
            key.toString(),
            _ingredientAliasesBox.get(key),
          );
          if (_isAliasDeleted(entry)) continue;
          final productId = entry['productId'];
          if (productId is String && dupIds.contains(productId)) {
            aliasPuts[key.toString()] = _encodeAliasEntry({
              'productId': primaryId,
              'updatedAt': now,
            });
          }
        }

        await _productsBox.put(primaryId, _touch(merged.toJson()));
        if (recipePuts.isNotEmpty) await _recipesBox.putAll(recipePuts);
        if (aliasPuts.isNotEmpty) await _ingredientAliasesBox.putAll(aliasPuts);
        for (final id in dupIds) {
          await _productsBox.put(id, _tombstone(id));
        }
        if (oldPrice.isFinite) {
          await _flagRecipesForPriceReview({primaryId: oldPrice});
        }
        final absorbedNames = absorbed
            .map((item) => item.name.trim().isEmpty ? item.id : item.name.trim())
            .take(5)
            .join(', ');
        await _logAudit(
          type: AuditActionType.productMerge,
          description:
              'Объединены дубли в «${merged.name.trim()}»: $absorbedNames',
          metadata: {
            'primaryId': primaryId,
            'duplicates': '${dupIds.length}',
            'duplicateIds': dupIds.join(','),
          },
        );
        notifyListeners();
        return dupIds.length;
      });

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

  Future<void> saveRecipe(Recipe recipe) => _synchronized(() async {
        await _recipesBox.put(recipe.id, _touch(recipe.toJson()));
        notifyListeners();
      });

  Future<void> deleteRecipe(String id) => _synchronized(() async {
        if (!_recipesBox.containsKey(id)) return;
        if (_isDeletedRaw(_recipesBox.get(id))) return;
        // Блокируем удаление при наличии ссылок, чтобы вложенные расчёты
        // не пропускали полуфабрикат молча.
        final dependentRecipes = getRecipes()
            .where((r) =>
                r.id != id &&
                r.ingredients.any((ing) => ing.subRecipeId == id))
            .map((r) => '«${r.name}»')
            .toList();
        final dependentOrders = getOrders()
            .where((o) => o.dishes.any((d) => d.recipeId == id))
            .map((o) => o.customer.trim().isNotEmpty
                ? '«${o.customer.trim()}»'
                : '№${o.id}')
            .toList();
        final dependentTemplates = getMenuTemplates()
            .where((t) => t.items.any((item) => item.recipeId == id))
            .map((t) => '«${t.name}»')
            .toList();
        if (dependentRecipes.isNotEmpty ||
            dependentOrders.isNotEmpty ||
            dependentTemplates.isNotEmpty) {
          final usages = <String>[
            if (dependentRecipes.isNotEmpty)
              'рецептах: ${dependentRecipes.join(', ')}',
            if (dependentOrders.isNotEmpty)
              'заказах: ${dependentOrders.join(', ')}',
            if (dependentTemplates.isNotEmpty)
              'шаблонах меню: ${dependentTemplates.join(', ')}',
          ];
          final name = getRecipe(id)?.name ?? id;
          throw StateError(
            'Нельзя удалить рецепт «$name»: он используется в '
            '${usages.join('; ')}',
          );
        }
        await _recipesBox.put(id, _tombstone(id));
        notifyListeners();
      });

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

  Future<void> saveOrder(BanquetOrder order) => _synchronized(() async {
        await _ordersBox.put(order.id, _touch(order.toJson()));
        notifyListeners();
      });

  Future<void> deleteOrder(String id) => _synchronized(() async {
        if (!_ordersBox.containsKey(id)) return;
        final order = getOrder(id);
        await _ordersBox.put(id, _tombstone(id));
        final customer = order?.customer.trim() ?? '';
        final label = customer.isNotEmpty ? '«$customer»' : '№$id';
        await _logAudit(
          type: AuditActionType.orderDelete,
          description: 'Удалён заказ $label',
          metadata: {'orderId': id, if (customer.isNotEmpty) 'customer': customer},
        );
        notifyListeners();
      });

  // ---------- Шаблоны меню ----------

  List<MenuTemplate> getMenuTemplates() {
    final result = <MenuTemplate>[];
    for (final raw in _menuTemplatesBox.values) {
      final template = _tryParse(raw, MenuTemplate.fromJson);
      if (template != null) result.add(template);
    }
    return result
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  MenuTemplate? getMenuTemplate(String id) {
    final raw = _menuTemplatesBox.get(id);
    return raw == null ? null : _tryParse(raw, MenuTemplate.fromJson);
  }

  Future<void> saveMenuTemplate(MenuTemplate template) =>
      _synchronized(() async {
        await _menuTemplatesBox.put(template.id, _touch(template.toJson()));
        notifyListeners();
      });

  Future<void> deleteMenuTemplate(String id) => _synchronized(() async {
        if (!_menuTemplatesBox.containsKey(id)) return;
        await _menuTemplatesBox.put(id, _tombstone(id));
        notifyListeners();
      });

  // ---------- Настройки ----------

  AppSettings getSettings() {
    final raw = _settingsBox.get(_settingsKey);
    if (raw == null) return AppSettings();
    return _tryParse(raw, AppSettings.fromJson) ?? AppSettings();
  }

  /// Сохраняет настройки. [touch] = false используется для служебных
  /// обновлений (например, `lastSyncAt`), не меняющих пользовательский `updatedAt`.
  Future<void> saveSettings(AppSettings settings, {bool touch = true}) =>
      _synchronized(() async {
        if (touch) {
          settings.updatedAt = DateTime.now().toUtc();
        }
        await _settingsBox.put(_settingsKey, settings.toJson());
        notifyListeners();
      });

  /// Полный экспорт данных (бэкап/облако). Tombstone-и и алиасы входят.
  /// [includeLocalOnly] = false (по умолчанию) исключает локальные настройки
  /// устройства (`syncEnabled`), чтобы они не разъезжались между устройствами.
  Map<String, dynamic> exportAll({bool includeLocalOnly = false}) => {
        'products':
            _exportBoxRecords(_productsBox, Product.fromJson),
        'recipes': _exportBoxRecords(_recipesBox, Recipe.fromJson),
        'orders': _exportBoxRecords(_ordersBox, BanquetOrder.fromJson),
        'menu_templates':
            _exportBoxRecords(_menuTemplatesBox, MenuTemplate.fromJson),
        'ingredient_aliases': _exportAliasRecords(),
        'priceHistory':
            _exportBoxRecords(_priceHistoryBox, PriceHistoryEntry.fromJson),
        'inventoryItems': _exportBoxRecords(
          _inventoryItemsBox,
          InventoryItem.fromJson,
        ),
        'stockMovements': _exportBoxRecords(
          _stockMovementsBox,
          StockMovement.fromJson,
        ),
        'settings': getSettings().toJson(includeLocalOnly: includeLocalOnly),
      };

  /// Дельта для облачной синхронизации: изменённые с [since] записи
  /// (включая tombstone-и и алиасы). При `since == null` — все данные.
  Map<String, dynamic> exportDelta({
    DateTime? since,
    bool includeLocalOnly = false,
  }) {
    final cutoff = since?.toUtc();
    final settings = getSettings();
    final settingsChanged = _includedInDelta(cutoff, settings.updatedAt);
    return <String, dynamic>{
      'products': _exportBoxDelta(_productsBox, Product.fromJson, cutoff),
      'recipes': _exportBoxDelta(_recipesBox, Recipe.fromJson, cutoff),
      'orders': _exportBoxDelta(_ordersBox, BanquetOrder.fromJson, cutoff),
      'menu_templates': _exportBoxDelta(
        _menuTemplatesBox,
        MenuTemplate.fromJson,
        cutoff,
      ),
      'ingredient_aliases': _exportAliasDelta(cutoff),
      'priceHistory':
          _exportBoxDelta(_priceHistoryBox, PriceHistoryEntry.fromJson, cutoff),
      'inventoryItems': _exportBoxDelta(
        _inventoryItemsBox,
        InventoryItem.fromJson,
        cutoff,
      ),
      'stockMovements': _exportBoxDelta(
        _stockMovementsBox,
        StockMovement.fromJson,
        cutoff,
      ),
      if (settingsChanged)
        'settings': settings.toJson(includeLocalOnly: includeLocalOnly),
    };
  }

  /// Нормализация названия для сопоставления продуктов (регистр, ё/е, пробелы).
  static String normalizeName(String name) =>
      dedupe.normalizeProductDedupeName(name);

  /// Нормализация для сопоставления ингредиентов: регистр, ё/е, пробелы,
  /// снятие скобочных уточнений «(охлажд.)» и шумовых эпитетов состояния.
  static String normalizeForMatch(String name) =>
      dedupe.normalizeProductCanonicalName(name);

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

  /// Единый каскад идентичности продукта: точное имя → каноническое имя →
  /// fuzzy (`score >= 0.85` и однозначный отрыв). Цена — не часть ключа.
  dedupe.ProductIdentityMatch? matchProductByIdentity(
    String name, {
    Iterable<Product>? products,
  }) =>
      dedupe.findProductByIdentity(name, products ?? getProducts());

  /// Продукт базы, соответствующий [name] по единому каскаду идентичности.
  Product? findProductByIdentity(
    String name, {
    Iterable<Product>? products,
  }) =>
      matchProductByIdentity(name, products: products)?.product;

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
  /// Tombstone-алиасы (удалённые) не возвращаются.
  String? getIngredientAlias(String normalizedRawName) {
    final raw = _ingredientAliasesBox.get(normalizedRawName);
    if (raw == null) return null;
    final entry = _parseAliasEntry(normalizedRawName, raw);
    if (_isAliasDeleted(entry)) return null;
    final productId = entry['productId'];
    return productId is String && productId.isNotEmpty ? productId : null;
  }

  Future<void> saveIngredientAlias(
    String normalizedRawName,
    String productId,
  ) =>
      _synchronized(() async {
        final entry = <String, dynamic>{
          'productId': productId,
          'updatedAt': _nowUtcIso(),
        };
        await _ingredientAliasesBox.put(
          normalizedRawName,
          _encodeAliasEntry(entry),
        );
        notifyListeners();
      });

  /// Мягкое удаление алиаса (tombstone для синхронизации).
  Future<void> deleteIngredientAlias(String normalizedRawName) =>
      _synchronized(() async {
        if (!_ingredientAliasesBox.containsKey(normalizedRawName)) return;
        final now = _nowUtcIso();
        await _ingredientAliasesBox.put(
          normalizedRawName,
          _encodeAliasEntry({'updatedAt': now, 'deletedAt': now}),
        );
        notifyListeners();
      });

  /// Слияние данных из облака/резервной копии: запись применяется,
  /// если ее нет локально или удаленная версия новее (по updatedAt).
  /// Возвращает количество примененных записей.
  /// [respectPurgeMarkers] = false используется при восстановлении бэкапа:
  /// purge-маркеры не должны блокировать возврат записей из JSON-копии.
  Future<int> mergeAll(
    Map<String, dynamic> data, {
    bool respectPurgeMarkers = true,
  }) =>
      _synchronized(
        () => _mergeAllLocked(
          data,
          respectPurgeMarkers: respectPurgeMarkers,
        ),
      );

  Future<int> _mergeAllLocked(
    Map<String, dynamic> data, {
    bool respectPurgeMarkers = true,
  }) async {
    // Файл бэкапа несёт `_meta`: для него игнорируем purge-маркеры, даже
    // если вызывающий код не передал флаг явно.
    final isBackupRestore = data['_meta'] is Map;
    final checkPurgedMarkers = respectPurgeMarkers && !isBackupRestore;
    final productsBox = _productsBox;
    final recipesBox = _recipesBox;
    final ordersBox = _ordersBox;
    final menuTemplatesBox = _menuTemplatesBox;
    final settingsBox = _settingsBox;
    final aliasesBox = _ingredientAliasesBox;
    final priceHistoryBox = _priceHistoryBox;
    final inventoryItemsBox = _inventoryItemsBox;
    final stockMovementsBox = _stockMovementsBox;
    final productPuts = _collectMerges<Product>(
      productsBox,
      productsBox.name,
      data['products'],
      Product.fromJson,
      (product) => product.toJson(),
      respectPurgeMarkers: checkPurgedMarkers,
    );
    final recipePuts = _collectMerges<Recipe>(
      recipesBox,
      recipesBox.name,
      data['recipes'],
      Recipe.fromJson,
      (recipe) => recipe.toJson(),
      respectPurgeMarkers: checkPurgedMarkers,
    );
    final orderPuts = _collectMerges<BanquetOrder>(
      ordersBox,
      ordersBox.name,
      data['orders'],
      BanquetOrder.fromJson,
      (order) => order.toJson(),
      respectPurgeMarkers: checkPurgedMarkers,
    );
    final menuTemplatePuts = _collectMerges<MenuTemplate>(
      menuTemplatesBox,
      menuTemplatesBox.name,
      data['menu_templates'],
      MenuTemplate.fromJson,
      (template) => template.toJson(),
      respectPurgeMarkers: checkPurgedMarkers,
    );
    final aliasPuts = _collectAliasMerges(
      aliasesBox,
      data['ingredient_aliases'],
      respectPurgeMarkers: checkPurgedMarkers,
    );
    final priceHistoryPuts = _collectMerges<PriceHistoryEntry>(
      priceHistoryBox,
      priceHistoryBox.name,
      data['priceHistory'],
      PriceHistoryEntry.fromJson,
      (entry) => entry.toJson(),
      respectPurgeMarkers: checkPurgedMarkers,
    );
    final inventoryItemPuts = _collectMerges<InventoryItem>(
      inventoryItemsBox,
      inventoryItemsBox.name,
      data['inventoryItems'] ?? data['inventory_items'],
      InventoryItem.fromJson,
      (item) => item.toJson(),
      respectPurgeMarkers: checkPurgedMarkers,
    );
    final stockMovementPuts = _collectMerges<StockMovement>(
      stockMovementsBox,
      stockMovementsBox.name,
      data['stockMovements'] ?? data['stock_movements'],
      StockMovement.fromJson,
      (movement) => movement.toJson(),
      respectPurgeMarkers: checkPurgedMarkers,
    );

    Map<String, dynamic>? settingsPut;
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
              ..foodCostAlertEnabled = remote.foodCostAlertEnabled
              ..maxFoodCostPercent = remote.maxFoodCostPercent
              ..priceJumpSensitivityPercent =
                  remote.priceJumpSensitivityPercent
              ..foodCostAlertMode = remote.foodCostAlertMode
              // syncEnabled — локальная настройка устройства, не из облака.
              ..updatedAt = remoteUpdated;
            // Списки категорий из старого облачного payload не затирают локальные.
            if (remoteJson['recipeCategories'] is List) {
              merged.recipeCategories = List.of(remote.recipeCategories);
            }
            if (remoteJson['productCategories'] is List) {
              merged.productCategories = List.of(remote.productCategories);
            }
            // Поля брендирования из старых бэкапов без этих ключей
            // не затирают локальные данные компании.
            if (remoteJson.containsKey('companyName')) {
              merged.companyName = remote.companyName;
            }
            if (remoteJson.containsKey('companyAddress')) {
              merged.companyAddress = remote.companyAddress;
            }
            if (remoteJson.containsKey('companyPhone')) {
              merged.companyPhone = remote.companyPhone;
            }
            if (remoteJson.containsKey('companyEmail')) {
              merged.companyEmail = remote.companyEmail;
            }
            if (remoteJson.containsKey('companyLogoBase64')) {
              merged.companyLogoBase64 = remote.companyLogoBase64;
            }
            // Совпадающие настройки не считаем применённой записью.
            if (jsonEncode(merged.toJson()) != jsonEncode(local.toJson())) {
              settingsPut = merged.toJson();
            }
          } else if (merged.lastSyncAt != localSync) {
            settingsPut = merged.toJson();
          }
        }
      }
    }

    final applied = productPuts.length +
        recipePuts.length +
        orderPuts.length +
        menuTemplatePuts.length +
        aliasPuts.length +
        priceHistoryPuts.length +
        inventoryItemPuts.length +
        stockMovementPuts.length +
        (settingsPut != null ? 1 : 0);
    if (applied == 0) return 0;

    final productSnapshots = _snapshot(productsBox, productPuts.keys);
    final recipeSnapshots = _snapshot(recipesBox, recipePuts.keys);
    final orderSnapshots = _snapshot(ordersBox, orderPuts.keys);
    final menuTemplateSnapshots =
        _snapshot(menuTemplatesBox, menuTemplatePuts.keys);
    final aliasSnapshots = _snapshotAliases(aliasesBox, aliasPuts.keys);
    final priceHistorySnapshots =
        _snapshot(priceHistoryBox, priceHistoryPuts.keys);
    final inventoryItemSnapshots =
        _snapshot(inventoryItemsBox, inventoryItemPuts.keys);
    final stockMovementSnapshots =
        _snapshot(stockMovementsBox, stockMovementPuts.keys);
    final settingsSnapshots = settingsPut == null
        ? const <String, Map?>{}
        : _snapshot(settingsBox, const [_settingsKey]);
    try {
      if (productPuts.isNotEmpty) await productsBox.putAll(productPuts);
      if (recipePuts.isNotEmpty) await recipesBox.putAll(recipePuts);
      if (orderPuts.isNotEmpty) await ordersBox.putAll(orderPuts);
      if (menuTemplatePuts.isNotEmpty) {
        await menuTemplatesBox.putAll(menuTemplatePuts);
      }
      if (aliasPuts.isNotEmpty) await aliasesBox.putAll(aliasPuts);
      if (priceHistoryPuts.isNotEmpty) {
        await priceHistoryBox.putAll(priceHistoryPuts);
      }
      if (inventoryItemPuts.isNotEmpty) {
        await inventoryItemsBox.putAll(inventoryItemPuts);
      }
      if (stockMovementPuts.isNotEmpty) {
        await stockMovementsBox.putAll(stockMovementPuts);
      }
      if (settingsPut != null) {
        await settingsBox.put(_settingsKey, settingsPut);
      }
    } catch (writeError, stackTrace) {
      // Откатываем уже применённые изменения, чтобы не оставлять
      // частично слитые данные. Ошибки отката не скрываем.
      final rollbackErrors = <String>[];
      rollbackErrors.addAll(await _restore(productsBox, productSnapshots));
      rollbackErrors.addAll(await _restore(recipesBox, recipeSnapshots));
      rollbackErrors.addAll(await _restore(ordersBox, orderSnapshots));
      rollbackErrors.addAll(
        await _restore(menuTemplatesBox, menuTemplateSnapshots),
      );
      rollbackErrors.addAll(await _restoreAliases(aliasesBox, aliasSnapshots));
      rollbackErrors.addAll(
        await _restore(priceHistoryBox, priceHistorySnapshots),
      );
      rollbackErrors.addAll(
        await _restore(inventoryItemsBox, inventoryItemSnapshots),
      );
      rollbackErrors.addAll(
        await _restore(stockMovementsBox, stockMovementSnapshots),
      );
      rollbackErrors.addAll(await _restore(settingsBox, settingsSnapshots));
      if (rollbackErrors.isEmpty) {
        Error.throwWithStackTrace(writeError, stackTrace);
      }
      for (final error in rollbackErrors) {
        debugPrint('DatabaseService.mergeAll: ошибка отката: $error');
      }
      Error.throwWithStackTrace(
        StateError(
          'Ошибка записи при слиянии: $writeError. '
          'Частичный откат не выполнен: ${rollbackErrors.join('; ')}',
        ),
        stackTrace,
      );
    }

    notifyListeners();
    return applied;
  }

  Map<String, Map> _collectMerges<T extends Object>(
    Box<Map> box,
    String storageKey,
    Object? records,
    T Function(Map<String, dynamic>) fromJson,
    Map<String, dynamic> Function(T) toJson, {
    bool respectPurgeMarkers = true,
  }) {
    final toPut = <String, Map>{};
    if (records is! List) return toPut;
    for (final raw in records) {
      final source = _toStringMap(raw);
      if (source == null) continue;
      final idRaw = source['id'];
      if (idRaw is! String || idRaw.trim().isEmpty) continue;
      final id = idRaw;
      final remoteDeleted = _isDeletedJson(source);
      final Map<String, dynamic> record;
      if (remoteDeleted) {
        // Tombstone применяем без разбора моделью: важны id и метки времени.
        final deletedAt = parseUtcDate(source['deletedAt']) ??
            parseUtcDate(source['updatedAt']);
        final updatedAt =
            parseUtcDate(source['updatedAt']) ?? deletedAt;
        if (deletedAt == null && updatedAt == null) continue;
        record = <String, dynamic>{
          'id': id,
          'updatedAt': (updatedAt ?? deletedAt)!.toUtc().toIso8601String(),
          'deletedAt': (deletedAt ?? updatedAt)!.toUtc().toIso8601String(),
        };
      } else {
        final T parsed;
        try {
          // Валидируем и нормализуем запись моделью до сохранения,
          // сырой JSON (включая NaN/Infinity) в БД не пишем.
          parsed = fromJson(source);
        } catch (e) {
          debugPrint('DatabaseService: повреждённая запись "$id": $e');
          continue;
        }
        record = toJson(parsed);
        final updatedAt = parseUtcDate(source['updatedAt']);
        if (updatedAt != null) {
          record['updatedAt'] = updatedAt.toUtc().toIso8601String();
        } else {
          record.remove('updatedAt');
        }
      }

      final remoteTs = _recordTimestamp(record);
      final localRaw = box.get(id);
      final localMap = localRaw == null ? null : _toStringMap(localRaw);
      if (localMap != null) {
        final shouldApply = _shouldApplyRemote(
          localTs: _recordTimestamp(localMap),
          localDeleted: _isDeletedJson(localMap),
          remoteTs: remoteTs,
          remoteDeleted: remoteDeleted,
        );
        if (!shouldApply) continue;
      } else if (respectPurgeMarkers &&
          _isPurgedNewer(storageKey, id, remoteTs)) {
        // Tombstone уже очищен — старые данные не должны воскрешать запись.
        continue;
      }
      toPut[id] = record;
    }
    return toPut;
  }

  Map<String, String> _collectAliasMerges(
    Box<String> box,
    Object? records, {
    bool respectPurgeMarkers = true,
  }) {
    final toPut = <String, String>{};
    if (records is! List) return toPut;
    for (final raw in records) {
      final source = _toStringMap(raw);
      if (source == null) continue;
      final keyRaw = source['id'];
      if (keyRaw is! String || keyRaw.trim().isEmpty) continue;
      final key = keyRaw;
      final deleted = _isAliasDeleted(source);
      final productId = source['productId'];
      if (!deleted && (productId is! String || productId.isEmpty)) continue;
      final ts = _aliasTimestamp(source);
      final deletedAt =
          parseUtcDate(source['deletedAt']) ?? (deleted ? ts : null);
      if (deleted && deletedAt == null) continue;

      final localRaw = box.get(key);
      if (localRaw != null) {
        final localEntry = _parseAliasEntry(key, localRaw);
        final shouldApply = _shouldApplyRemote(
          localTs: _aliasTimestamp(localEntry),
          localDeleted: _isAliasDeleted(localEntry),
          remoteTs: ts,
          remoteDeleted: deleted,
        );
        if (!shouldApply) continue;
      } else if (respectPurgeMarkers &&
          _isPurgedNewer(ingredientAliasesBox, key, ts)) {
        continue;
      }

      final normalized = <String, dynamic>{
        if (!deleted) 'productId': productId,
        if (ts != null) 'updatedAt': ts.toUtc().toIso8601String(),
        if (deleted) 'deletedAt': deletedAt!.toUtc().toIso8601String(),
      };
      toPut[key] = _encodeAliasEntry(normalized);
    }
    return toPut;
  }

  Map<String, Map?> _snapshot(Box<Map> box, Iterable<String> keys) {
    return <String, Map?>{
      for (final key in keys) key: box.get(key),
    };
  }

  Map<String, String?> _snapshotAliases(Box<String> box, Iterable<String> keys) {
    return <String, String?>{
      for (final key in keys) key: box.get(key),
    };
  }

  Future<List<String>> _restoreAliases(
    Box<String> box,
    Map<String, String?> snapshot,
  ) async {
    final errors = <String>[];
    for (final entry in snapshot.entries) {
      try {
        if (entry.value == null) {
          await box.delete(entry.key);
        } else {
          await box.put(entry.key, entry.value!);
        }
      } catch (error) {
        errors.add('${entry.key}: $error');
      }
    }
    return errors;
  }

  Future<List<String>> _restore(Box<Map> box, Map<String, Map?> snapshot) async {
    final errors = <String>[];
    for (final entry in snapshot.entries) {
      try {
        if (entry.value == null) {
          await box.delete(entry.key);
        } else {
          await box.put(entry.key, entry.value!);
        }
      } catch (error) {
        // Восстановление остальных записей важнее единичной ошибки,
        // но саму ошибку накапливаем для вызывающего кода.
        errors.add('${entry.key}: $error');
      }
    }
    return errors;
  }
}