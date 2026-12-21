import 'package:flutter_test/flutter_test.dart';

import 'package:chef_book/utils/product_purchase_flags.dart';

void main() {
  group('isWaterProductName — точные названия воды', () {
    const waterNames = [
      'вода',
      'Вода',
      'ВОДА',
      'вода питьевая',
      'Вода питьевая',
      'питьевая вода',
      'Питьевая вода',
      '  вода  ',
      'вода\tпитьевая',
      'вода   питьевая ',
    ];

    for (final name in waterNames) {
      test('«$name» → вода', () {
        expect(isWaterProductName(name), isTrue);
      });
    }
  });

  group('isWaterProductName — посторонние названия', () {
    const otherNames = [
      '',
      '   ',
      'вода минеральная',
      'минеральная вода',
      'вода газированная',
      'вода с газом',
      'питьевая вода с лимоном',
      'вода питьевая негазированная',
      'водка',
      'молоко',
      'сахар',
      'соль',
      'перец чёрный',
      'вода1',
      'вод а',
    ];

    for (final name in otherNames) {
      test('«$name» → не вода', () {
        expect(isWaterProductName(name), isFalse);
      });
    }
  });

  group('normalizeProductName', () {
    test('trim, нижний регистр и схлопывание пробелов', () {
      expect(normalizeProductName('  Вода   Питьевая \t'), 'вода питьевая');
    });

    test('пустая строка остаётся пустой', () {
      expect(normalizeProductName('   '), '');
    });
  });
}
