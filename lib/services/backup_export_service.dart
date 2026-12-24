// Чистые функции формирования подписанного JSON-бэкапа BanquetOS.

const String backupAppName = 'BanquetOS';
const int backupFormatVersion = 1;

const List<String> backupCollectionKeys = [
  'products',
  'recipes',
  'orders',
  'menu_templates',
  'ingredient_aliases',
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
