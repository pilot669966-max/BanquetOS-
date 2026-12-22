import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/banquet_order.dart';
import 'formatters.dart';
import 'prep_list.dart';

/// Текст чек-листа заготовок для кухни (Telegram / WhatsApp).
/// Не содержит цен, наценок и контактов заказчика.
String buildPrepListText(
  BanquetOrder order, {
  PrepListSummary? summary,
}) {
  final data = summary ?? buildPrepListSummary(order);
  final b = StringBuffer()
    ..writeln('ЧЕК-ЛИСТ ЗАГОТОВОК')
    ..writeln(
      'Дата: ${AppFormats.date(order.eventDate)} · '
      '${AppFormats.guests(order.guestCount)}',
    );

  void writeGroup(String title, List<PrepTaskItem> items) {
    if (items.isEmpty) return;
    b
      ..writeln()
      ..writeln('$title:');
    for (final item in items) {
      b.writeln('• ${item.title} — ${item.quantityLabel}');
    }
  }

  if (data.isEmpty) {
    b
      ..writeln()
      ..writeln('Задач нет: в заказе не добавлены блюда.');
  } else {
    writeGroup('ЗАГОТОВКИ (ЗА 24 Ч)', data.prepItems);
    for (final group in data.stationGroups) {
      writeGroup(group.title.toUpperCase(), group.items);
    }
  }
  if (data.missingRecipeDishes > 0) {
    b
      ..writeln()
      ..writeln(
        'Внимание: блюд без ТТК в книге: ${data.missingRecipeDishes} — '
        'они не попали в чек-лист.',
      );
  }
  return b.toString();
}

/// PDF чек-листа заготовок без цен и контактов заказчика.
Future<Uint8List> buildPrepListPdf(
  BanquetOrder order, {
  PrepListSummary? summary,
}) async {
  final regular =
      pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
  final bold =
      pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
  final base =
      pw.TextStyle(font: regular, fontSize: 11, color: PdfColors.blueGrey900);
  final secondary = base.copyWith(color: PdfColors.blueGrey600, fontSize: 10);

  pw.Widget cell(
    String text, {
    bool header = false,
    pw.Alignment align = pw.Alignment.centerLeft,
  }) {
    return pw.Container(
      alignment: align,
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

  pw.Widget groupBlock(String title, List<PrepTaskItem> items) {
    if (items.isEmpty) return pw.SizedBox();
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(height: 14),
        pw.Text(title, style: base.copyWith(font: bold, fontSize: 13)),
        pw.SizedBox(height: 6),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.blueGrey200, width: 0.5),
          columnWidths: const {
            0: pw.FlexColumnWidth(),
            1: pw.FixedColumnWidth(150),
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
              children: [
                cell('Задача', header: true),
                cell('Количество', header: true, align: pw.Alignment.centerRight),
              ],
            ),
            for (final item in items)
              pw.TableRow(
                children: [
                  cell(item.title),
                  cell(
                    item.quantityLabel,
                    align: pw.Alignment.centerRight,
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  final data = summary ?? buildPrepListSummary(order);
  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (context) => [
        pw.Text(
          'Чек-лист заготовок',
          style: base.copyWith(font: bold, fontSize: 18),
        ),
        pw.SizedBox(height: 6),
        pw.Text(
          'Дата: ${AppFormats.date(order.eventDate)} · '
          '${AppFormats.guests(order.guestCount)}',
          style: base.copyWith(fontSize: 12),
        ),
        if (data.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 16),
            child: pw.Text(
              'Задач нет: в заказе не добавлены блюда.',
              style: secondary,
            ),
          )
        else ...[
          groupBlock('Заготовки (за 24 ч)', data.prepItems),
          for (final group in data.stationGroups)
            groupBlock(group.title, group.items),
        ],
        if (data.missingRecipeDishes > 0) ...[
          pw.SizedBox(height: 10),
          pw.Text(
            'Внимание: блюд без ТТК в книге: ${data.missingRecipeDishes} — '
            'они не попали в чек-лист.',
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
