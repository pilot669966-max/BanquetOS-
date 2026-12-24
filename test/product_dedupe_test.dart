import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/models/product.dart';
import 'package:chef_book/models/recipe.dart';
import 'package:chef_book/models/scan_results.dart';
import 'package:chef_book/utils/product_dedupe.dart';
import 'package:chef_book/widgets/scan_items_preview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = DatabaseService.instance;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('chefbook_dedupe_test');
    await db.init(path: dir.path);
  });

  setUp(() async {
    await db.clearAllData();
  });

  EditedScanItem row({
    required String name,
    required double price,
    ProductUnit unit = ProductUnit.kilogram,
    PriceBase? priceBase,
    double? unitWeightGrams,
  }) {
    final base = priceBase ??
        (unit == ProductUnit.piece ? PriceBase.perUnit : PriceBase.perKg);
    return EditedScanItem(
      source: ScannedItem(name: name, unit: unit),
      name: name,
      price: price,
      priceBase: base,
      unitWeightGrams: unitWeightGrams,
    );
  }

  test('разные цены не создают дубль: обновляется цена существующей записи',
      () async {
    await db.saveProduct(
      Product(id: 'p1', name: 'Мука пшеничная', price: 10),
    );

    final result = await saveScannedItems([
      row(name: 'МУКА ПШЕНИЧНАЯ', price: 12.5),
    ]);

    expect(result, (1, 0));
    final products = db.getProducts();
    expect(products, hasLength(1));
    expect(products.single.id, 'p1');
    expect(products.single.price, 12.5);
  });

  test('нормализация пунктуации и канонического имени', () {
    expect(
      normalizeProductCanonicalName('Сахар-песок'),
      normalizeProductCanonicalName('сахар песок'),
    );
    expect(
      DatabaseService.normalizeForMatch('Куриное филе (охлажд.)'),
      DatabaseService.normalizeForMatch('куриное филе'),
    );
    final existing = Product(id: 's1', name: 'Сахар-песок', price: 3);
    final match = findProductByIdentity('Сахар песок', [existing]);
    expect(match?.kind, ProductIdentityKind.canonicalName);
    expect(match?.product.id, 's1');
  });

  test('fuzzy-совпадение при score >= 0.85 объединяется однозначно', () {
    final existing = Product(id: 'potato', name: 'Картофель', price: 2);
    final match = findProductByIdentity('Картофель молодой', [existing]);
    expect(match, isNotNull);
    expect(match!.kind, ProductIdentityKind.fuzzy);
    expect(match.score, greaterThanOrEqualTo(0.85));
    expect(match.product.id, 'potato');
  });

  test('неоднозначный fuzzy не объединяется', () {
    final products = [
      Product(id: 'a', name: 'Курица бройлер'),
      Product(id: 'b', name: 'Курица домашняя'),
    ];
    expect(findProductByIdentity('Курица', products), isNull);

    final ambiguous = findProductByIdentity(
      'Курица',
      [products.first],
    );
    expect(ambiguous, isNotNull);
  });

  test('цена 0 не затирает существующую цену', () async {
    await db.saveProduct(Product(id: 'p1', name: 'Соль', price: 1.25));

    final result = await saveScannedItems([row(name: 'соль', price: 0)]);

    expect(result, (1, 0));
    expect(db.getProduct('p1')!.price, 1.25);
  });

  test('эталонный ref_* обновляет цену и сохраняет ручные брутто/нетто',
      () async {
    await db.saveProduct(Product(
      id: 'ref_egg',
      name: 'Яйцо куриное',
      unit: ProductUnit.piece,
      priceBase: PriceBase.perUnit,
      grossWeight: 60,
      nettoWeight: 52,
      price: 0,
    ));

    final result = await saveScannedItems([
      row(
        name: 'Яйцо куриное',
        price: 0.35,
        unit: ProductUnit.piece,
        priceBase: PriceBase.perUnit,
        unitWeightGrams: 65,
      ),
    ]);

    expect(result, (1, 0));
    final product = db.getProduct('ref_egg')!;
    expect(product.price, 0.35);
    expect(product.priceBase, PriceBase.perUnit);
    expect(product.grossWeight, 60);
    expect(product.nettoWeight, 52);
    expect(db.getProducts(), hasLength(1));
  });

  test('слияние дублей переназначает ссылки и скрывает поглощённую запись',
      () async {
    await db.saveProduct(Product(
      id: 'primary',
      name: 'Куриное филе (охлажд.)',
      price: 15,
      grossWeight: 1100,
      nettoWeight: 1000,
    ));
    await db.saveProduct(Product(id: 'dup', name: 'Куриное филе', price: 0));
    await db.saveRecipe(Recipe(
      id: 'r1',
      name: 'Блюдо',
      category: 'Горячее',
      ingredients: [
        RecipeIngredient(
          productId: 'dup',
          productName: 'Куриное филе',
          nettoGrams: 100,
        ),
      ],
      yieldGrams: 100,
      salePrice: 10,
    ));
    await db.saveIngredientAlias('филе курицы', 'dup');

    final merged = await db.mergeDuplicateProducts('primary', ['dup']);

    expect(merged, 1);
    expect(db.getProduct('dup'), isNull);
    expect(db.getProduct('primary')!.price, 15);
    expect(db.getRecipe('r1')!.ingredients.single.productId, 'primary');
    expect(db.getRecipe('r1')!.ingredients.single.productName,
        'Куриное филе (охлажд.)');
    expect(db.getIngredientAlias('филе курицы'), 'primary');
  });

  test('findDuplicateProductGroups находит группы по каноническому и fuzzy',
      () {
    final groups = findDuplicateProductGroups([
      Product(id: 'a', name: 'Куриное филе (охлажд.)'),
      Product(id: 'b', name: 'куриное филе'),
      Product(id: 'c', name: 'Картофель'),
      Product(id: 'd', name: 'Картофель молодой'),
    ]);
    expect(groups, hasLength(2));
    expect(findDuplicateProductGroups([
      Product(id: 'a', name: 'Соль'),
      Product(id: 'b', name: 'Сахар'),
    ]), isEmpty);
  });
}
