import 'dart:convert';
import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/price_history_entry.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/services/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = DatabaseService.instance;

  setUpAll(() async {
    final dir =
        await Directory.systemTemp.createTemp('chefbook_price_history_test');
    await db.init(path: dir.path);
  });

  setUp(() async {
    await db.clearAllData();
  });

  test('PriceHistoryEntry сериализуется и стабильно вычисляет id', () {
    final date = DateTime.utc(2026, 12, 20, 9, 30);
    final entry = PriceHistoryEntry(
      productId: 'p1',
      date: date,
      oldPrice: 10,
      newPrice: 12.5,
      priceBase: PriceBase.per100g,
      unit: ProductUnit.piece,
      source: 'scan',
      supplier: 'Рынок',
    );

    expect(entry.id, PriceHistoryEntry.idFor('p1', date));
    final restored = PriceHistoryEntry.fromJson(entry.toJson());
    expect(restored.id, entry.id);
    expect(restored.productId, 'p1');
    expect(restored.date, date);
    expect(restored.oldPrice, 10);
    expect(restored.newPrice, 12.5);
    expect(restored.priceBase, PriceBase.per100g);
    expect(restored.unit, ProductUnit.piece);
    expect(restored.source, 'scan');
    expect(restored.supplier, 'Рынок');
    expect(restored.isDeleted, isFalse);
  });

  test('saveProduct пишет историю только при реальном изменении цены', () async {
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 10));

    // Первичное создание продукта историю не порождает.
    expect(db.getPriceHistory('p1'), isEmpty);

    await db.saveProduct(
      Product(id: 'p1', name: 'Мука', price: 12.5),
      source: 'scan',
      supplier: 'Рынок',
    );

    final history = db.getPriceHistory('p1');
    expect(history, hasLength(1));
    final entry = history.single;
    expect(entry.productId, 'p1');
    expect(entry.oldPrice, 10);
    expect(entry.newPrice, 12.5);
    expect(entry.source, 'scan');
    expect(entry.supplier, 'Рынок');

    // Сохранение с той же ценой новую запись не добавляет.
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 12.5));
    expect(db.getPriceHistory('p1'), hasLength(1));
  });

  test('saveProducts пишет историю только изменившимся ценам', () async {
    await db.saveProducts([
      Product(id: 'p1', name: 'Мука', price: 10),
      Product(id: 'p2', name: 'Сахар', price: 5),
    ], source: 'import');
    expect(db.getPriceHistory('p1'), isEmpty);
    expect(db.getPriceHistory('p2'), isEmpty);

    await db.saveProducts([
      Product(id: 'p1', name: 'Мука', price: 11),
      Product(id: 'p2', name: 'Сахар', price: 5),
    ], source: 'import', supplier: 'ООО Поставщик');

    final p1History = db.getPriceHistory('p1');
    expect(p1History, hasLength(1));
    expect(p1History.single.oldPrice, 10);
    expect(p1History.single.newPrice, 11);
    expect(p1History.single.source, 'import');
    expect(p1History.single.supplier, 'ООО Поставщик');
    expect(db.getPriceHistory('p2'), isEmpty);
  });

  test('нулевая, отрицательная и NaN цена не пишут историю', () async {
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 10));

    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 0));
    expect(db.getPriceHistory('p1'), isEmpty);

    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: -3));
    expect(db.getPriceHistory('p1'), isEmpty);

    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: double.nan));
    expect(db.getPriceHistory('p1'), isEmpty);
  });

  test('бэкап без priceHistory читается и сохраняет локальную историю', () async {
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 10));
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 12));
    expect(db.getPriceHistory('p1'), hasLength(1));

    final oldBackup = <String, dynamic>{
      '_meta': {'app': 'BanquetOS', 'formatVersion': 1},
      'products': [
        {
          'id': 'p2',
          'name': 'Сахар',
          'price': 3.5,
          'priceBase': PriceBase.perKg.name,
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        },
      ],
      'recipes': <dynamic>[],
      'orders': <dynamic>[],
      'menu_templates': <dynamic>[],
      'ingredient_aliases': <dynamic>[],
    };

    final applied = await db.mergeAll(oldBackup);

    expect(applied, 1);
    expect(db.getProduct('p2')?.price, 3.5);
    final history = db.getPriceHistory('p1');
    expect(history, hasLength(1));
    expect(history.single.newPrice, 12);
    final exported =
        (db.exportAll()['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(exported, hasLength(1));
    expect(exported.single['productId'], 'p1');
  });

  test('exportAll и exportDelta включают priceHistory', () async {
    final startedAt = DateTime.now().toUtc();
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 10));
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 12));
    final entry = db.getPriceHistory('p1').single;

    final all = db.exportAll();
    expect(all.containsKey('priceHistory'), isTrue);
    final allHistory =
        (all['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(allHistory, hasLength(1));
    expect(allHistory.single['productId'], 'p1');
    expect(allHistory.single['oldPrice'], 10);
    expect(allHistory.single['newPrice'], 12);

    final delta = db.exportDelta(
      since: startedAt.subtract(const Duration(seconds: 1)),
    );
    final deltaHistory =
        (delta['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(deltaHistory, hasLength(1));
    expect(deltaHistory.single['id'], entry.id);

    final futureDelta = db.exportDelta(
      since: DateTime.now().toUtc().add(const Duration(minutes: 1)),
    );
    expect(futureDelta['priceHistory'], isEmpty);
  });

  test('удаление записи истории оставляет tombstone в export/delta', () async {
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 10));
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 12));
    final entry = db.getPriceHistory('p1').single;

    await db.deletePriceHistoryEntry(entry.id);

    expect(db.getPriceHistory('p1'), isEmpty);
    final exported =
        (db.exportAll()['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(exported, hasLength(1));
    expect(exported.single['id'], entry.id);
    expect(exported.single['deletedAt'], isNotNull);

    final delta = db.exportDelta(
      since: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
    );
    final deltaHistory =
        (delta['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(deltaHistory, hasLength(1));
    expect(deltaHistory.single['deletedAt'], isNotNull);
  });

  test('clearPriceHistory ставит tombstone и очищает по продукту', () async {
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 10));
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 12));
    await db.saveProduct(Product(id: 'p2', name: 'Сахар', price: 5));
    await db.saveProduct(Product(id: 'p2', name: 'Сахар', price: 6));

    final p1Entry = db.getPriceHistory('p1').single;
    final cleared = await db.clearPriceHistory(productId: 'p1');

    expect(cleared, 1);
    expect(db.getPriceHistory('p1'), isEmpty);
    expect(db.getPriceHistory('p2'), hasLength(1));

    var exported =
        (db.exportAll()['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(exported, hasLength(2));
    final p1Tombstone =
        exported.firstWhere((entry) => entry['id'] == p1Entry.id);
    expect(p1Tombstone['deletedAt'], isNotNull);
    final p2Live = exported.firstWhere((entry) => entry['productId'] == 'p2');
    expect(p2Live['deletedAt'], isNull);

    final clearedAll = await db.clearPriceHistory();
    expect(clearedAll, 1);
    expect(db.getPriceHistory('p2'), isEmpty);
    exported =
        (db.exportAll()['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(exported, hasLength(2));
    expect(exported.every((entry) => entry['deletedAt'] != null), isTrue);
  });

  test('mergeAll применяет tombstone и не воскрешает удалённую запись',
      () async {
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 10));
    await db.saveProduct(Product(id: 'p1', name: 'Мука', price: 12));
    final entry = db.getPriceHistory('p1').single;
    final future = DateTime.now().toUtc().add(const Duration(minutes: 5));

    final tombstone = PriceHistoryEntry(
      id: entry.id,
      productId: 'p1',
      date: entry.date,
      oldPrice: entry.oldPrice,
      newPrice: entry.newPrice,
      updatedAt: future,
      deletedAt: future,
    ).toJson();

    final applied = await db.mergeAll({
      'priceHistory': [tombstone],
    });
    expect(applied, 1);
    expect(db.getPriceHistory('p1'), isEmpty);
    final exported =
        (db.exportAll()['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(exported.single['id'], entry.id);
    expect(exported.single['deletedAt'], isNotNull);

    // Более старая живая запись не должна вернуть удалённую историю.
    final olderLive = PriceHistoryEntry(
      id: entry.id,
      productId: 'p1',
      date: entry.date,
      oldPrice: entry.oldPrice,
      newPrice: entry.newPrice,
      updatedAt: entry.date,
    ).toJson();
    final resurrected = await db.mergeAll({
      'priceHistory': [olderLive],
    });
    expect(resurrected, 0);
    expect(db.getPriceHistory('p1'), isEmpty);
  });

  test('лимит sync-payload усекает старую историю, не трогая остальное', () {
    final base = DateTime.utc(2026, 1, 1);
    const total = 15000;
    final history = <Map<String, dynamic>>[];
    for (var i = 0; i < total; i++) {
      final date = base.add(Duration(minutes: i));
      if (i == total - 1) {
        // Самая свежая запись — tombstone: удаления должны сохраняться.
        history.add({
          'id': 'p1:${date.toIso8601String()}',
          'productId': 'p1',
          'date': date.toIso8601String(),
          'oldPrice': 10.0,
          'newPrice': 12.0,
          'updatedAt': date.toIso8601String(),
          'deletedAt': date.toIso8601String(),
        });
      } else {
        history.add(PriceHistoryEntry(
          productId: 'p1',
          date: date,
          oldPrice: 10,
          newPrice: 12,
        ).toJson());
      }
    }
    final delta = <String, dynamic>{
      'products': [
        {'id': 'keep', 'name': 'Важный продукт'},
      ],
      'settings': {'language': 'ru'},
      'priceHistory': history,
    };
    expect(
      utf8.encode(jsonEncode(delta)).length,
      greaterThan(SyncService.maxSyncPayloadBytesForTest),
    );

    final limited = SyncService.limitSyncPayloadForTest(delta);
    final kept = (limited['priceHistory'] as List).cast<Map<String, dynamic>>();
    expect(kept, isNotEmpty);
    expect(kept.length, lessThan(total));
    expect(
      utf8.encode(jsonEncode(limited)).length,
      lessThanOrEqualTo(SyncService.maxSyncPayloadBytesForTest),
    );
    expect(limited['products'], delta['products']);
    expect(limited['settings'], delta['settings']);
    final newest = kept.firstWhere(
      (entry) => entry['id'] == history.last['id'],
    );
    expect(newest['deletedAt'], isNotNull);
    expect(
      kept.any((entry) => entry['id'] == history.first['id']),
      isFalse,
    );
  });
}
