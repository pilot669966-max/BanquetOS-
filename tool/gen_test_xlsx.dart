import 'dart:io';

import 'package:excel/excel.dart';

/// Временный скрипт: генерирует тестовую XLSX-накладную для e2e-проверки импорта.
void main() {
  final excel = Excel.createExcel();
  final sheet = excel['Накладная'];

  void addRow(List<String> values) {
    sheet.appendRow(values.map<CellValue?>((v) => TextCellValue(v)).toList());
  }

  addRow(['Накладная № 2026-12-22/4 от 22.12.2026']);
  addRow(['Поставщик: ООО «Евроопт-Логистика»']);
  addRow([]);
  addRow(['Товар', 'Ед.изм.', 'Количество', 'Цена, BYN', 'Сумма, BYN']);
  addRow(['Молоко 3,2% 1 л', 'шт', '24', '2,49', '59,76']);
  addRow(['Куриное филе охл.', 'кг', '12,5', '12,42', '155,25']);
  addRow(['Помидоры черри', 'кг', '4', '17,40', '69,60']);
  addRow(['Сыр Моцарелла', 'кг', '3', '41,00', '123,00']);
  addRow(['Масло оливковое 500 мл', 'шт', '6', '21,50', '129,00']);
  addRow(['Базилик свежий', 'кг', '0,5', '70,00', '35,00']);
  addRow(['Хлеб багет 300 г', 'шт', '20', '3,45', '69,00']);
  addRow(['Салат Романо', 'кг', '5', '22,80', '114,00']);
  addRow(['Пармезан 12 мес.', 'кг', '2', '78,50', '157,00']);
  addRow([]);
  addRow(['', '', '', 'ИТОГО', '911,61']);

  final bytes = excel.encode();
  if (bytes == null) {
    stderr.writeln('Не удалось закодировать XLSX');
    exit(1);
  }
  final out = File(
    '${Directory.systemTemp.path}/opencode/test_files/invoice.xlsx',
  );
  out.writeAsBytesSync(bytes);
  stdout.writeln('OK ${out.path} (${bytes.length} байт)');
}
