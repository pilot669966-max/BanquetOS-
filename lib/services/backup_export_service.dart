// Чистые функции формирования подписанного JSON-бэкапа BanquetOS.

const String backupAppName = 'BanquetOS';
const int backupFormatVersion = 1;

/// Обязательные коллекции бэкапа. Валидация импорта проверяет именно этот
/// список, поэтому он остаётся неизменным для совместимости со старыми
/// копиями, в которых ещё не было склада.
const List<String> backupCollectionKeys = [
  'products',
  'recipes',
  'orders',
  'menu_templates',
  'ingredient_aliases',
];

/// Коллекции, которые попадают в `_meta.counts` наравне с обязательными,
/// но могут отсутствовать в старых бэкапах (склад, история цен).
const List<String> backupOptionalCollectionKeys = [
  'priceHistory',
  'inventoryItems',
  'stockMovements',
];

/// Имя файла резервной копии по локальному времени устройства (с секундами).
String buildBackupFileName(DateTime now) {
  final local = now.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  final stamp = '${local.year.toString().padLeft(4, '0')}-'
      '${two(local.month)}-${two(local.day)}_'
      '${two(local.hour)}${two(local.minute)}${two(local.second)}';
  return 'banquetos_backup_$stamp.json';
}

/// Копия данных экспорта с верхнеуровневым блоком `_meta`.
/// Исходный [data] не мутируется; `_meta` игнорируется `DatabaseService.mergeAll`.
Map<String, dynamic> buildBackupPayload(
  Map<String, dynamic> data, {
  DateTime? now,
}) {
  final exportedAt = (now ?? DateTime.now()).toUtc().toIso8601String();
  final counts = <String, int>{
    for (final key in backupCollectionKeys) key: _collectionCount(data[key]),
    for (final key in backupOptionalCollectionKeys)
      key: _collectionCount(data[key]),
  };
  return <String, dynamic>{
    ...data,
    '_meta': <String, dynamic>{
      'app': backupAppName,
      'formatVersion': backupFormatVersion,
      'exportedAt': exportedAt,
      'counts': counts,
      'includesLocalOnly': false,
    },
  };
}

/// Дата экспорта из `_meta.exportedAt`, если блок присутствует и корректен.
DateTime? parseBackupExportedAt(Map<String, dynamic> data) {
  final meta = data['_meta'];
  if (meta is! Map) return null;
  final raw = meta['exportedAt'];
  if (raw is! String || raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}

int _collectionCount(Object? value) {
  if (value is List) return value.length;
  if (value is Map) return value.length;
  return 0;
}
