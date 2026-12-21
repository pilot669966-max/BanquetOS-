import 'dart:io';

import 'package:chef_book/data/database_service.dart';
import 'package:chef_book/data/waste_norms.dart';
import 'package:chef_book/models/scan_results.dart';
import 'package:chef_book/services/ingredient_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final source = await File(WasteNorms.assetPath).readAsString();
    WasteNorms().loadFromString(source);
    final dir = await Directory.systemTemp.createTemp('chefbook_fuzzy_match');
    await DatabaseService.instance.init(path: dir.path);
    WasteNorms().loadFromString(source);
  });

  test('«лук» и «свинина» автоматически связываются с товарами справочника', () async {
    final mapper = IngredientMapper.instance;

    final onion = await mapper.map(const NormalizedIngredient(
      rawName: 'лук',
      canonicalName: 'лук репчатый',
    ));
    expect(onion.product, isNotNull);
    expect(onion.product!.name.toLowerCase(), contains('лук'));
    expect(onion.needsClarification, isFalse);

    final pork = await mapper.map(const NormalizedIngredient(
      rawName: 'свинина',
      canonicalName: 'свинина',
    ));
    expect(pork.product, isNotNull);
    expect(pork.product!.name.toLowerCase(), contains('свинина'));
    expect(pork.needsClarification, isFalse);
  });

  test('опечатка 50–84% просит уточнение и предлагает кандидатов', () async {
    final mapping = await IngredientMapper.instance.map(
      const NormalizedIngredient(rawName: 'картошка'),
    );
    expect(mapping.product, isNull);
    expect(mapping.needsClarification, isTrue);
    expect(mapping.score, isNotNull);
    expect(mapping.score!, greaterThanOrEqualTo(0.50));
    expect(mapping.score!, lessThan(0.85));
    expect(
      mapping.candidates.any((p) => p.name.toLowerCase().contains('картоф')),
      isTrue,
    );
  });

  test('несвязанное название уходит в новый продукт без уточнения', () async {
    final mapping = await IngredientMapper.instance.map(
      const NormalizedIngredient(rawName: 'зефир маршмеллоу'),
    );
    expect(mapping.product, isNull);
    expect(mapping.needsClarification, isFalse);
  });
}
