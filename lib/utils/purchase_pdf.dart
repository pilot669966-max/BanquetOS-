import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/banquet_order.dart';
import 'formatters.dart';
import 'purchase_list.dart';

/// PDF списка закупки с кириллическим шрифтом Roboto из assets/fonts/,
/// чтобы вместо русских букв не было квадратиков.
Future<Uint8List> buildPurchasePdf(BanquetOrder order, PurchaseList list) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
  final base = pw.TextStyle(font: regular, fontSize: 11, color: PdfColors.blueGrey900);
  final secondary = base.copyWith(color: PdfColors.blueGrey600, fontSize: 10);

  pw.Widget cell(String text, {bool header = false, bool boldText = false, PdfColor? bg, pw.Alignment align = pw.Alignment.centerLeft}) {
    return pw.Container(
      alignment: align,
      color: bg,
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: pw.Text(
        text,
        style: (header || boldText ? base.copyWith(font: bold) : base).copyWith(
          fontSize: header ? 10 : 11,
          color: header ? PdfColors.blueGrey800 : base.color,
        ),
      ),
    );
  }

  final rows = <pw.TableRow>[
    pw.TableRow(
      decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
      children: [
        cell('№', header: true),
        cell('Продукт', header: true),
        cell('Кол-во', header: true, align: pw.Alignment.centerRight),
        cell('Сумма, BYN', header: true, align: pw.Alignment.centerRight),
      ],
    ),
  ];
  var rowIndex = 0;
  for (final group in list.groups) {
    if (group.items.isEmpty) continue;
    rows.add(
      pw.TableRow(
        children: [
          cell('', boldText: true, bg: PdfColors.blueGrey100),
          cell(group.title, boldText: true, bg: PdfColors.blueGrey100),
          cell('', bg: PdfColors.blueGrey100),
          cell('', bg: PdfColors.blueGrey100),
        ],
      ),
    );
    for (final item in group.items) {
      rowIndex++;
      rows.add(
        pw.TableRow(
          children: [
            cell('$rowIndex'),
            cell(item.displayName),
            cell(item.quantityLabel, align: pw.Alignment.centerRight),
            cell(
              item.hasPrice ? AppFormats.money(item.cost) : 'цена не указана',
              align: pw.Alignment.centerRight,
            ),
          ],
        ),
      );
    }
  }

  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (context) => [
        pw.Text('Список закупки продуктов', style: base.copyWith(font: bold, fontSize: 18)),
        pw.SizedBox(height: 6),
        pw.Text('Заказчик: ${order.customer}', style: base.copyWith(fontSize: 12)),
        pw.Text(
          'Дата: ${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}',
          style: secondary,
        ),
        pw.SizedBox(height: 14),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.blueGrey200, width: 0.5),
          columnWidths: const {
            0: pw.FixedColumnWidth(28),
            1: pw.FlexColumnWidth(),
            2: pw.FixedColumnWidth(120),
            3: pw.FixedColumnWidth(95),
          },
          children: rows,
        ),
        pw.SizedBox(height: 10),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Итого: ${AppFormats.money(list.totalCost)}',
            style: base.copyWith(font: bold, fontSize: 14),
          ),
        ),
        if (list.noPriceCount > 0)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 8),
            child: pw.Text('Позиций без цены: ${list.noPriceCount} — уточните стоимость.', style: secondary),
          ),
        if (list.missingRecipeDishes > 0)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: pw.Text(
              'Внимание: блюд без ТТК в книге: ${list.missingRecipeDishes} — их ингредиенты не учтены.',
              style: secondary.copyWith(color: PdfColors.orange800),
            ),
          ),
        if (list.excludedSummary.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 8),
            child: pw.Text(
              'Базовые расходники (не включены в закуп): ${list.excludedSummary}',
              style: secondary.copyWith(fontSize: 9),
            ),
          ),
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
