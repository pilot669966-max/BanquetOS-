import 'dart:convert';
import 'dart:typed_data';

import 'package:chef_book/utils/order_table_reader.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _buildXlsx() {
  final excel = Excel.createExcel();
  // Первый лист по умолчанию оставляем пустым — чтение должно его пропустить.
  final order = excel['Заказ'];
  order.cell(CellIndex.indexByString('A1')).value = TextCellValue('Блюдо');
  order.cell(CellIndex.indexByString('B1')).value = TextCellValue('Порции');
  order.cell(CellIndex.indexByString('C1')).value = TextCellValue('Цена');
  order.cell(CellIndex.indexByString('A2')).value = TextCellValue('Салат Цезарь');
  // B2 намеренно пустая ячейка.
  order.cell(CellIndex.indexByString('C2')).value = DoubleCellValue(25.5);
  order.cell(CellIndex.indexByString('A3')).value = TextCellValue('Борщ');
  order.cell(CellIndex.indexByString('B3')).value = IntCellValue(10);
  order.cell(CellIndex.indexByString('C3')).value = TextCellValue('12,5');

  final other = excel['Другой'];
  other.cell(CellIndex.indexByString('A1')).value =
      TextCellValue('Не должно попасть');

  final encoded = excel.encode();
  return Uint8List.fromList(encoded!);
}

/// Минимальное кодирование кириллицы в Windows-1251 для теста fallback.
Uint8List _encodeCp1251(String text) {
  final bytes = <int>[];
  for (final unit in text.codeUnits) {
    if (unit < 0x80) {
      bytes.add(unit);
    } else if (unit == 0x0401) {
      bytes.add(0xA8);
    } else if (unit == 0x0451) {
      bytes.add(0xB8);
    } else if (unit >= 0x0410 && unit <= 0x044F) {
      bytes.add(0xC0 + (unit - 0x0410));
    } else {
      bytes.add(0x3F);
    }
  }
  return Uint8List.fromList(bytes);
}

void main() {
  group('readOrderTable CSV', () {
    test('запятая и кириллица', () async {
      final bytes = Uint8List.fromList(
        utf8.encode('Блюдо,Порции,Цена\nСалат Цезарь,2,"25,5"\nБорщ,10,12'),
      );
      final data = await readOrderTable(bytes, 'order.csv');
      expect(
        data.text,
        'Блюдо\tПорции\tЦена\nСалат Цезарь\t2\t25,5\nБорщ\t10\t12',
      );
    });

    test('точка с запятой и кириллица', () async {
      final bytes = Uint8List.fromList(
        utf8.encode('Блюдо;Порции;Цена\nСалат Цезарь;2;25,5\nБорщ;10;12'),
      );
      final data = await readOrderTable(bytes, 'order.csv');
      expect(
        data.text,
        'Блюдо\tПорции\tЦена\nСалат Цезарь\t2\t25,5\nБорщ\t10\t12',
      );
    });

    test('табуляция', () async {
      final bytes = Uint8List.fromList(utf8.encode('Блюдо\tПорции\nБорщ\t10'));
      final data = await readOrderTable(bytes, 'order.csv');
      expect(data.text, 'Блюдо\tПорции\nБорщ\t10');
    });

    test('UTF-8 BOM и fallback Windows-1251', () async {
      final bom = Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('Блюдо;Цена\nБорщ;10'),
      ]);
      final fromUtf8 = await readOrderTable(bom, 'order.csv');
      expect(fromUtf8.text, 'Блюдо\tЦена\nБорщ\t10');

      final cp1251 = _encodeCp1251('Блюдо;Цена\nБорщ;10');
      final decoded = await readOrderTable(cp1251, 'order.csv');
      expect(decoded.text, 'Блюдо\tЦена\nБорщ\t10');
    });

    test('пустой файл и файл из пробелов — FormatException', () async {
      await expectLater(
        readOrderTable(Uint8List(0), 'empty.csv'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        readOrderTable(
          Uint8List.fromList(utf8.encode('  \n\r\n ; \n')),
          'blank.csv',
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('readOrderTable XLSX', () {
    test('объединяет все непустые листы, пустые ячейки и TSV', () async {
      final bytes = _buildXlsx();
      final data = await readOrderTable(bytes, 'order.xlsx');
      final lines = data.text.split('\n');
      expect(lines.first, 'Блюдо\tПорции\tЦена');
      expect(lines[1], 'Салат Цезарь\t\t25.5');
      expect(lines[2], 'Борщ\t10\t12,5');
      expect(data.text, contains('Не должно попасть'));
    });

    test('пустая книга — FormatException', () async {
      final excel = Excel.createExcel();
      final encoded = excel.encode();
      await expectLater(
        readOrderTable(Uint8List.fromList(encoded!), 'empty.xlsx'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('readOrderTable ошибки форматов', () {
    test('.xls — UnsupportedError', () async {
      final bytes = Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);
      await expectLater(
        readOrderTable(bytes, 'old.xls'),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('неподдерживаемое расширение — FormatException', () async {
      await expectLater(
        readOrderTable(Uint8List.fromList(utf8.encode('text')), 'order.txt'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
