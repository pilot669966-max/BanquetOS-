import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/banquet_order.dart';
import 'formatters.dart';
import 'kitchen_task.dart';

/// PDF задания для кухни с кириллическим шрифтом Roboto.
/// В документе нет цен, наценок и контактов заказчика.
Future<Uint8List> buildKitchenTaskPdf(
  BanquetOrder order, {
  KitchenTaskSummary? summary,
}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
  final base = pw.TextStyle(font: regular, fontSize: 11, color: PdfColors.blueGrey900);
  final secondary = base.copyWith(color: PdfColors.blueGrey600, fontSize: 10);

  pw.Widget cell(
    String text, {
    bool header = false,
    PdfColor? bg,
    pw.Alignment align = pw.Alignment.centerLeft,
  }) {
    return pw.Container(
      alignment: align,
      color: bg,
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: pw.Text(
        text,
        style: (header ? base.copyWith(font: bold) : base).copyWith(
          fontSize: header ? 10 : 11,
          color: header ? PdfColors.blueGrey800 : base.color,
        ),
      ),
    );
  }

  final data = summary ?? buildKitchenTaskSummary(order);
  final dishRows = <pw.TableRow>[
    pw.TableRow(
      decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
      children: [
        cell('№', header: true),
        cell('Блюдо', header: true),
        cell('Порций', header: true, align: pw.Alignment.centerRight),
        cell('Вес блюда', header: true, align: pw.Alignment.centerRight),
      ],
    ),
    for (var i = 0; i < order.dishes.length; i++)
      pw.TableRow(
        children: [
          cell('${i + 1}'),
          cell(order.dishes[i].dishName.trim().isEmpty
              ? 'Блюдо без названия'
              : order.dishes[i].dishName.trim()),
          cell(
            AppFormats.number(order.dishes[i].portions, decimals: 3),
            align: pw.Alignment.centerRight,
          ),
          cell(
            AppFormats.kg(order.dishes[i].totalWeightKg),
            align: pw.Alignment.centerRight,
          ),
        ],
      ),
  ];
  final ingredientRows = <pw.TableRow>[
    pw.TableRow(
      decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
      children: [
        cell('Ингредиент', header: true),
        cell('Количество (нетто)', header: true, align: pw.Alignment.centerRight),
      ],
    ),
    for (final line in data.ingredients)
      pw.TableRow(
        children: [
          cell(line.displayName),
          cell(line.quantityLabel, align: pw.Alignment.centerRight),
        ],
      ),
  ];

  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (context) => [
        pw.Text('Задание для кухни', style: base.copyWith(font: bold, fontSize: 18)),
        pw.SizedBox(height: 6),
        pw.Text(
          'Дата: ${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}',
          style: base.copyWith(fontSize: 12),
        ),
        pw.SizedBox(height: 14),
        if (order.dishes.isEmpty)
          pw.Text('Блюда не добавлены.', style: secondary)
        else ...[
          pw.Text('Блюда', style: base.copyWith(font: bold, fontSize: 13)),
          pw.SizedBox(height: 6),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.blueGrey200, width: 0.5),
            columnWidths: const {
              0: pw.FixedColumnWidth(28),
              1: pw.FlexColumnWidth(),
              2: pw.FixedColumnWidth(55),
              3: pw.FixedColumnWidth(85),
            },
            children: dishRows,
          ),
          pw.SizedBox(height: 8),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Общий вес банкета: ${AppFormats.kg(order.totalWeightKg)}',
              style: base.copyWith(font: bold, fontSize: 12),
            ),
          ),
        ],
        pw.SizedBox(height: 16),
        pw.Text('Раскладка ингредиентов (нетто)', style: base.copyWith(font: bold, fontSize: 13)),
        pw.SizedBox(height: 6),
        if (data.ingredients.isEmpty)
          pw.Text('Нет данных по ингредиентам.', style: secondary)
        else
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.blueGrey200, width: 0.5),
            columnWidths: const {
              0: pw.FlexColumnWidth(),
              1: pw.FixedColumnWidth(120),
            },
            children: ingredientRows,
          ),
        if (data.missingRecipeDishes > 0) ...[
          pw.SizedBox(height: 8),
          pw.Text(
            'Внимание: блюд без ТТК в книге: ${data.missingRecipeDishes} — их состав не учтён.',
            style: secondary,
          ),
        ],
      ],
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'BanquetOS · стр. ${context.pageNumber} из ${context.pagesCount}',
          style: secondary.copyWith(fontSize: 9),
        ),
      ),
    ),
  );
  return doc.save();
}
