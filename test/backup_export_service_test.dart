import 'dart:convert';
import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/services/backup_export_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('buildBackupFileName', () {
    test('формат с секундами и локальным временем', () {
      expect(
        buildBackupFileName(DateTime(2026, 12, 20, 9, 5, 7)),
        'banquetos_backup_2026-12-20_090507.json',
      );
      expect(
        buildBackupFileName(DateTime(2026, 1, 2, 23, 59, 59)),
        'banquetos_backup_2026-01-02_235959.json',
      );
    });
  });

  group('buildBackupPayload', () {
    test('добавляет _meta с версией, UTC-датой и counts', () {
      final now = DateTime.utc(2026, 12, 20, 12, 30, 45);
      final data = <String, dynamic>{
        'products': [
          {'id': 'p1'},
          {'id': 'p2'},
        ],
        'recipes': [
          {'id': 'r1'},
        ],
        'orders': [{'id': 'o1'}, {'id': 'o2'}, {'id': 'o3'}],
        'menu_templates': <dynamic>[],
        'ingredient_aliases': [
          {'name': 'лук', 'productId': 'p1'},
        ],
        'settings': {'baseMarkupPercent': 200},
      };

      final payload = buildBackupPayload(data, now: now);

      expect(payload['_meta'], {
        'app': 'BanquetOS',
        'formatVersion': 1,
        'exportedAt': '2026-12-20T12:30:45.000Z',
        'counts': {
          'products': 2,
          'recipes': 1,
          'orders': 3,
          'menu_templates': 0,
          'ingredient_aliases': 1,
          'priceHistory': 0,
          'inventoryItems': 0,
          'stockMovements': 0,
        },
        'includesLocalOnly': false,
      });
      expect(payload['settings'], {'baseMarkupPercent': 200});
    });

    test('не мутирует исходные данные', () {
      final data = <String, dynamic>{
        'products': [
          {'id': 'p1'},
        ],
        'settings': {'baseMarkupPercent': 200},
      };
      final snapshot = jsonEncode(data);

      final payload = buildBackupPayload(
        data,
        now: DateTime.utc(2026, 12, 20, 12),
      );

      expect(data.containsKey('_meta'), isFalse);
      expect(jsonEncode(data), snapshot);
      expect(identical(payload, data), isFalse);
      expect(payload['products'], data['products']);
    });

    test('parseBackupExportedAt читает дату и устойчив к мусору', () {
      final payload = buildBackupPayload({}, now: DateTime.utc(2026, 12, 20));
      expect(
        parseBackupExportedAt(payload),
        DateTime.utc(2026, 12, 20),
      );
      expect(parseBackupExportedAt({}), isNull);
      expect(parseBackupExportedAt({'_meta': 'bad'}), isNull);
      expect(parseBackupExportedAt({'_meta': {'exportedAt': 123}}), isNull);
      expect(parseBackupExportedAt({'_meta': {'exportedAt': 'bad'}}), isNull);
    });
  });

  group('mergeAll', () {
    setUpAll(() async {
      final dir =
          await Directory.systemTemp.createTemp('chefbook_backup_export_test');
      await DatabaseService.instance.init(path: dir.path);
    });

    test('игнорирует верхнеуровневый блок _meta', () async {
      final db = DatabaseService.instance;
      final payload = buildBackupPayload(
        db.exportAll(),
        now: DateTime.utc(2026, 12, 20, 12),
      );
      expect(payload['_meta'], isA<Map<String, dynamic>>());

      final applied = await db.mergeAll(payload);

      expect(applied, 0);
      // В свежей БД есть только справочные продукты, не пришедшие из _meta.
      expect(
        db.exportAll()['products'],
        everyElement(containsPair('id', startsWith('ref_'))),
      );
      expect(db.exportAll().containsKey('_meta'), isFalse);
    });
  });
}
