import 'dart:convert';
import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/inventory_item.dart';
import 'package:chef_book/models/stock_movement.dart';
import 'package:chef_book/services/backup_export_service.dart';
import 'package:chef_book/services/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = DatabaseService.instance;

  setUpAll(() async {
    final dir =
        await Directory.systemTemp.createTemp('chefbook_stock_movement_test');
    await db.init(path: dir.path);
  });

  setUp(() async {
    await db.clearAllData();
  });

  InventoryItem item({String id = 'i1', double quantity = 0}) => InventoryItem(
        id: id,
        productId: 'p1',
        name: 'Мука',
        quantity: quantity,
      );

  StockMovement movement({
    String id = 'm1',
    String itemId = 'i1',
    StockMovementType type = StockMovementType.income,
    double quantity = 1,
  }) =>
      StockMovement(
        id: id,
        itemId: itemId,
        type: type,
        quantity: quantity,
      );

  test('приход увеличивает остаток, расход и списание уменьшают', () async {
    await db.saveInventoryItem(item());
    expect(db.getInventoryItem('i1')!.quantity, 0);

    final afterIncome =
        await db.saveStockMovement(movement(quantity: 10));
    expect(afterIncome.quantity, 10);
    expect(db.getInventoryItem('i1')!.quantity, 10);

    final afterExpense = await db.saveStockMovement(
      movement(
        id: 'm2',
        type: StockMovementType.expense,
        quantity: 2.5,
      ),
    );
    expect(afterExpense.quantity, 7.5);

    final afterWriteOff = await db.saveStockMovement(
      movement(
        id: 'm3',
        type: StockMovementType.writeOff,
        quantity: 1.5,
      ),
    );
    expect(afterWriteOff.quantity, 6);
    expect(db.getInventoryItem('i1')!.quantity, 6);

    final movements = db.getStockMovements(itemId: 'i1');
    expect(movements, hasLength(3));
    expect(
      movements.map((m) => m.type).toSet(),
      {
        StockMovementType.income,
        StockMovementType.expense,
        StockMovementType.writeOff,
      },
    );
  });

  test('отрицательный остаток запрещён: расход/списание отклоняются', () async {
    await db.saveInventoryItem(item(quantity: 5));

    await expectLater(
      db.saveStockMovement(
        movement(id: 'm1', type: StockMovementType.expense, quantity: 6),
      ),
      throwsA(isA<InsufficientStockException>()),
    );
    expect(db.getInventoryItem('i1')!.quantity, 5);
    expect(db.getStockMovements(), isEmpty);

    await expectLater(
      db.saveStockMovement(
        movement(id: 'm2', type: StockMovementType.writeOff, quantity: 5.01),
      ),
      throwsA(isA<InsufficientStockException>()),
    );
    expect(db.getInventoryItem('i1')!.quantity, 5);
    expect(db.getStockMovements(), isEmpty);

    // Расход ровно на весь остаток допустим и даёт 0, а не отрицательное.
    final updated = await db.saveStockMovement(
      movement(id: 'm3', type: StockMovementType.expense, quantity: 5),
    );
    expect(updated.quantity, 0);
    expect(db.getInventoryItem('i1')!.quantity, 0);
  });

  test('движение с нулевым количеством, неизвестной позицией или дублем id отклоняется',
      () async {
    await db.saveInventoryItem(item(quantity: 3));

    await expectLater(
      db.saveStockMovement(movement(quantity: 0)),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      db.saveStockMovement(movement(id: 'm2', itemId: 'missing', quantity: 1)),
      throwsA(isA<StateError>()),
    );

    await db.saveStockMovement(movement(id: 'm1', quantity: 2));
    expect(db.getInventoryItem('i1')!.quantity, 5);

    await expectLater(
      db.saveStockMovement(movement(id: 'm1', quantity: 2)),
      throwsA(isA<StateError>()),
    );
    expect(db.getInventoryItem('i1')!.quantity, 5);
    expect(db.getStockMovements(), hasLength(1));
  });

  test('tombstone позиции: скрывается из выборок, попадает в экспорт и восстанавливается',
      () async {
    await db.saveInventoryItem(item(quantity: 4));

    await db.deleteInventoryItem('i1');
    expect(db.getInventoryItem('i1'), isNull);
    expect(db.getInventoryItems(), isEmpty);

    final exported = db.exportAll()['inventoryItems'] as List;
    expect(exported, hasLength(1));
    expect((exported.single as Map)['id'], 'i1');
    expect((exported.single as Map)['deletedAt'], isNotNull);

    // Повторное сохранение живой позиции с тем же id снимает tombstone.
    await db.saveInventoryItem(item(quantity: 7));
    expect(db.getInventoryItem('i1')!.quantity, 7);
  });

  test('tombstone движения откатывает остаток и экспортируется в дельту', () async {
    await db.saveInventoryItem(item());
    await db.saveStockMovement(movement(id: 'm1', quantity: 10));

    await db.deleteStockMovement('m1');
    expect(db.getStockMovements(), isEmpty);
    expect(db.getInventoryItem('i1')!.quantity, 0);

    final delta = db.exportDelta(since: DateTime.utc(2000));
    final movements = delta['stockMovements'] as List;
    expect(movements, hasLength(1));
    expect((movements.single as Map)['deletedAt'], isNotNull);

    // Расход можно удалить и вернуть остаток обратно.
    await db.saveStockMovement(movement(id: 'm2', quantity: 5));
    await db.saveStockMovement(
      movement(id: 'm3', type: StockMovementType.expense, quantity: 2),
    );
    expect(db.getInventoryItem('i1')!.quantity, 3);
    await db.deleteStockMovement('m3');
    expect(db.getInventoryItem('i1')!.quantity, 5);
  });

  test('приход нельзя удалить, если остаток уже израсходован', () async {
    await db.saveInventoryItem(item());
    await db.saveStockMovement(movement(id: 'm1', quantity: 10));
    await db.saveStockMovement(
      movement(id: 'm2', type: StockMovementType.expense, quantity: 7),
    );

    await expectLater(
      db.deleteStockMovement('m1'),
      throwsA(isA<InsufficientStockException>()),
    );
    expect(db.getInventoryItem('i1')!.quantity, 3);
    expect(db.getStockMovements(), hasLength(2));
  });

  test('exportAll/mergeAll переносят позиции, движения и tombstone-ы', () async {
    await db.saveInventoryItem(item());
    await db.saveStockMovement(movement(id: 'm1', quantity: 8));

    final backup = db.exportAll();
    expect(backup['inventoryItems'], hasLength(1));
    expect(backup['stockMovements'], hasLength(1));

    await db.clearAllData();
    expect(db.getInventoryItems(), isEmpty);
    expect(db.getStockMovements(), isEmpty);

    final applied = await db.mergeAll(backup, respectPurgeMarkers: false);
    expect(applied, greaterThan(0));
    expect(db.getInventoryItem('i1')!.quantity, 8);
    expect(db.getStockMovements(), hasLength(1));

    // Повторное слияние того же бэкапа ничего не меняет (LWW).
    expect(await db.mergeAll(backup, respectPurgeMarkers: false), 0);

    // Более новый tombstone удаляет живую запись при слиянии.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await db.deleteStockMovement('m1');
    await db.deleteInventoryItem('i1');
    final tombstoneBackup = db.exportAll();
    final tombstoneItem = (tombstoneBackup['inventoryItems'] as List).single
        as Map;
    final tombstoneMovement =
        (tombstoneBackup['stockMovements'] as List).single as Map;
    expect(tombstoneItem['deletedAt'], isNotNull);
    expect(tombstoneMovement['deletedAt'], isNotNull);

    await db.clearAllData();
    await db.mergeAll(backup, respectPurgeMarkers: false);
    await db.mergeAll(tombstoneBackup, respectPurgeMarkers: false);
    expect(db.getInventoryItem('i1'), isNull);
    expect(db.getStockMovements(), isEmpty);
  });

  test('старый бэкап без складских полей не ломает слияние и не затирает склад',
      () async {
    await db.saveInventoryItem(item());
    await db.saveStockMovement(movement(id: 'm1', quantity: 6));

    final legacyBackup = <String, dynamic>{
      'products': <dynamic>[],
      'recipes': <dynamic>[],
      'orders': <dynamic>[],
      'menu_templates': <dynamic>[],
      'ingredient_aliases': <dynamic>[],
      'priceHistory': <dynamic>[],
    };

    expect(await db.mergeAll(legacyBackup), 0);
    expect(db.getInventoryItem('i1')!.quantity, 6);
    expect(db.getStockMovements(), hasLength(1));

    // Экспорт всегда содержит складские коллекции (пустые списки допустимы).
    await db.clearAllData();
    final exported = db.exportAll();
    expect(exported['inventoryItems'], isEmpty);
    expect(exported['stockMovements'], isEmpty);
  });

  test('tombstone не возвращается getInventoryItem и не мешает повторному приходу',
      () async {
    await db.saveInventoryItem(item(quantity: 3));
    await db.saveStockMovement(movement(id: 'm1', quantity: 2));
    expect(db.getInventoryItem('i1')!.quantity, 5);

    await db.deleteInventoryItem('i1');
    expect(db.getInventoryItem('i1'), isNull);
    expect(db.getInventoryItems(), isEmpty);

    // Повторное создание живой позиции с тем же id снимает tombstone,
    // после чего приход снова увеличивает остаток.
    await db.saveInventoryItem(item(quantity: 5));
    expect(db.getInventoryItem('i1')!.quantity, 5);
    final after = await db.saveStockMovement(
      movement(id: 'm2', quantity: 4),
    );
    expect(after.quantity, 9);
    expect(db.getInventoryItem('i1')!.quantity, 9);

    final exported = db.exportDelta();
    final itemEntry = (exported['inventoryItems'] as List).single as Map;
    expect(itemEntry['deletedAt'], isNull);
  });

  test('синхронизация включает склад, но не роли и аудит', () {
    final keys = SyncService.syncListKeysForTest;
    expect(
      keys,
      containsAll([
        'products',
        'recipes',
        'orders',
        'menu_templates',
        'ingredient_aliases',
        'priceHistory',
        'inventoryItems',
        'stockMovements',
      ]),
    );
    expect(keys, isNot(contains('audit_log')));
    expect(keys, isNot(contains('auditLog')));
    expect(keys, isNot(contains('role_service_state_v1')));
  });

  test('дельта синхронизации содержит склад и определяется как изменение',
      () async {
    await db.saveInventoryItem(item());
    await db.saveStockMovement(movement(id: 'm1', quantity: 4));

    final delta = db.exportDelta(since: DateTime.utc(2000));
    expect(delta['inventoryItems'], hasLength(1));
    expect(delta['stockMovements'], hasLength(1));
    expect(
      (delta['inventoryItems'] as List).single,
      containsPair('id', 'i1'),
    );
    expect(
      (delta['stockMovements'] as List).single,
      containsPair('id', 'm1'),
    );

    expect(
      SyncService.deltaHasChangesForTest(<String, dynamic>{
        'products': <dynamic>[],
        'inventoryItems': [
          {'id': 'i1'},
        ],
        'stockMovements': <dynamic>[],
      }),
      isTrue,
    );
    expect(
      SyncService.deltaHasChangesForTest(<String, dynamic>{
        'products': <dynamic>[],
        'stockMovements': [
          {'id': 'm1'},
        ],
        'inventoryItems': <dynamic>[],
      }),
      isTrue,
    );
    expect(
      SyncService.deltaHasChangesForTest(<String, dynamic>{
        'products': <dynamic>[],
        'inventoryItems': <dynamic>[],
        'stockMovements': <dynamic>[],
      }),
      isFalse,
    );

    final future = DateTime.now().toUtc().add(const Duration(minutes: 1));
    final futureDelta = db.exportDelta(since: future);
    expect(futureDelta['inventoryItems'], isEmpty);
    expect(futureDelta['stockMovements'], isEmpty);
  });

  test('LWW-слияние синхронизации переносит склад и не теряет прочие коллекции',
      () {
    const t1 = '2026-01-01T00:00:00.000Z';
    const t2 = '2026-01-02T00:00:00.000Z';
    final server = <String, dynamic>{
      'products': [
        {'id': 'p1', 'name': 'Старый', 'updatedAt': t1},
      ],
      'inventoryItems': [
        {
          'id': 'i1',
          'productId': 'p1',
          'name': 'Мука',
          'quantity': 5,
          'updatedAt': t1,
        },
      ],
      'stockMovements': [
        {
          'id': 'm1',
          'itemId': 'i1',
          'type': 'income',
          'quantity': 5,
          'date': t1,
          'updatedAt': t1,
        },
      ],
    };
    final local = <String, dynamic>{
      'products': [
        {'id': 'p2', 'name': 'Новый', 'updatedAt': t2},
      ],
      'inventoryItems': [
        {
          'id': 'i1',
          'productId': 'p1',
          'name': 'Мука',
          'quantity': 7,
          'updatedAt': t2,
        },
      ],
      'stockMovements': [
        {
          'id': 'm2',
          'itemId': 'i1',
          'type': 'expense',
          'quantity': 2,
          'date': t2,
          'updatedAt': t2,
        },
      ],
    };

    final merged = SyncService.mergePayloadsForTest(server, local);
    final items = merged['inventoryItems'] as List;
    expect(items, hasLength(1));
    expect((items.single as Map)['quantity'], 7);
    final movementIds =
        (merged['stockMovements'] as List).map((e) => (e as Map)['id']).toSet();
    expect(movementIds, {'m1', 'm2'});
    final productIds =
        (merged['products'] as List).map((e) => (e as Map)['id']).toSet();
    expect(productIds, {'p1', 'p2'});
    expect(merged.containsKey('audit_log'), isFalse);
    expect(merged.containsKey('role_service_state_v1'), isFalse);
  });

  test('лимит payload усекает склад и историю цен, не блокируя остальные данные',
      () {
    final big = 'x' * 600000;
    const oldTs = '2026-01-01T00:00:00.000Z';
    const newTs = '2026-01-02T00:00:00.000Z';
    Map<String, dynamic> entry(String id, String ts) => {
          'id': id,
          'productId': 'p1',
          'itemId': 'i1',
          'type': 'income',
          'name': big,
          'quantity': 1,
          'updatedAt': ts,
        };
    final delta = <String, dynamic>{
      'products': [
        {'id': 'p1', 'name': 'Мука', 'updatedAt': newTs},
      ],
      'settings': {'updatedAt': newTs},
      'priceHistory': [entry('phOld', oldTs), entry('phNew', newTs)],
      'inventoryItems': [entry('iOld', oldTs), entry('iNew', newTs)],
      'stockMovements': [entry('mOld', oldTs), entry('mNew', newTs)],
    };

    final limited = SyncService.limitSyncPayloadForTest(delta);
    final encodedSize = utf8.encode(jsonEncode(limited)).length;
    expect(encodedSize, lessThanOrEqualTo(SyncService.maxSyncPayloadBytesForTest));

    // Остальные коллекции и настройки не затронуты усечением.
    expect(
      ((limited['products'] as List).single as Map)['id'],
      'p1',
    );
    expect(limited['settings'], isA<Map>());

    // Каждая большая коллекция присутствует, усечена до самых свежих записей.
    expect(
      (limited['priceHistory'] as List).map((e) => (e as Map)['id']).toList(),
      ['phNew'],
    );
    expect(
      (limited['inventoryItems'] as List).map((e) => (e as Map)['id']).toList(),
      ['iNew'],
    );
    expect(
      (limited['stockMovements'] as List)
          .map((e) => (e as Map)['id'])
          .toList(),
      ['mNew'],
    );
  });

  test('бэкап учитывает складские коллекции и совместим со старыми копиями',
      () async {
    // Обязательные ключи валидации старых бэкапов не расширяются,
    // новые коллекции учитываются отдельным списком в counts.
    expect(
      backupCollectionKeys,
      ['products', 'recipes', 'orders', 'menu_templates', 'ingredient_aliases'],
    );
    expect(
      backupOptionalCollectionKeys,
      containsAll(['priceHistory', 'inventoryItems', 'stockMovements']),
    );
    await db.saveInventoryItem(item());
    await db.saveStockMovement(movement(id: 'm1', quantity: 2));

    final backup = buildBackupPayload(
      db.exportAll(),
      now: DateTime.utc(2026, 1, 1),
    );
    final meta = backup['_meta'] as Map;
    final counts = meta['counts'] as Map;
    expect(counts['inventoryItems'], 1);
    expect(counts['stockMovements'], 1);
    expect(counts['priceHistory'], 0);

    await db.clearAllData();
    await db.mergeAll(backup, respectPurgeMarkers: false);
    expect(db.getInventoryItem('i1')!.quantity, 2);
    expect(db.getStockMovements(), hasLength(1));

    // Старый бэкап без складских полей остаётся совместимым.
    final legacy = buildBackupPayload(<String, dynamic>{
      'products': <dynamic>[],
      'recipes': <dynamic>[],
      'orders': <dynamic>[],
      'menu_templates': <dynamic>[],
      'ingredient_aliases': <dynamic>[],
    });
    final legacyCounts = (legacy['_meta'] as Map)['counts'] as Map;
    expect(legacyCounts['inventoryItems'], 0);
    expect(legacyCounts['stockMovements'], 0);
    // Валидация импорта (как в BackupExportControls) проходит: все
    // обязательные коллекции присутствуют списками.
    for (final key in backupCollectionKeys) {
      expect(legacy[key], isA<List>());
    }
    expect(await db.mergeAll(legacy, respectPurgeMarkers: false), 0);
    expect(db.getInventoryItem('i1')!.quantity, 2);
  });

  test('clearInventoryData мягко очищает позиции и движения', () async {
    await db.saveInventoryItem(item());
    await db.saveStockMovement(movement(id: 'm1', quantity: 3));

    final cleared = await db.clearInventoryData();
    expect(cleared, 2);
    expect(db.getInventoryItems(), isEmpty);
    expect(db.getStockMovements(), isEmpty);

    final backup = db.exportAll();
    expect(backup['inventoryItems'], hasLength(1));
    expect(backup['stockMovements'], hasLength(1));
    expect(
      ((backup['inventoryItems'] as List).single as Map)['deletedAt'],
      isNotNull,
    );
    expect(
      ((backup['stockMovements'] as List).single as Map)['deletedAt'],
      isNotNull,
    );
  });
}
