import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/app_settings.dart';
import '../models/banquet_order.dart';
import 'formatters.dart';

bool _isSupportedImageSignature(Uint8List bytes) {
  bool startsWith(List<int> sig) {
    if (bytes.length < sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (bytes[i] != sig[i]) return false;
    }
    return true;
  }

  // PNG, JPEG, GIF, WebP — форматы, которые понимает пакет pdf.
  if (startsWith(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return true;
  }
  if (startsWith(const [0xFF, 0xD8, 0xFF])) return true;
  if (startsWith(const [0x47, 0x49, 0x46, 0x38])) return true;
  if (bytes.length >= 12 &&
      startsWith(const [0x52, 0x49, 0x46, 0x46]) &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return true;
  }
  return false;
}

pw.MemoryImage? _decodeCompanyLogo(AppSettings? settings) {
  final sanitized = AppSettings.sanitizeCompanyLogo(settings?.companyLogoBase64);
  if (sanitized == null) return null;
  try {
    final bytes = base64Decode(sanitized);
    if (bytes.isEmpty || !_isSupportedImageSignature(bytes)) return null;
    return pw.MemoryImage(bytes);
  } catch (_) {
    return null;
  }
}

/// PDF сметы банкета для заказчика с кириллическим шрифтом Roboto
/// из assets/fonts/ (как в списке закупки).
Future<Uint8List> buildBanquetEstimatePdf(
  BanquetOrder order, {
  AppSettings? settings,
}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
  final base = pw.TextStyle(font: regular, fontSize: 11, color: PdfColors.blueGrey900);
  final secondary = base.copyWith(color: PdfColors.blueGrey600, fontSize: 10);
  final companyName = settings?.companyName.trim() ?? '';
  final companyAddress = settings?.companyAddress.trim() ?? '';
  final companyPhone = settings?.companyPhone.trim() ?? '';
  final companyEmail = settings?.companyEmail.trim() ?? '';
  final companyContacts = [companyPhone, companyEmail]
      .where((part) => part.isNotEmpty)
      .join(' · ');
  final companyLogo = _decodeCompanyLogo(settings);
  final hasCompanyHeader = companyLogo != null ||
      companyName.isNotEmpty ||
      companyAddress.isNotEmpty ||
      companyContacts.isNotEmpty;

  pw.Widget cell(
    String text, {
    bool header = false,
    bool boldText = false,
    PdfColor? bg,
    pw.Alignment align = pw.Alignment.centerLeft,
  }) {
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
        cell('Блюдо', header: true),
        cell('Порций', header: true, align: pw.Alignment.centerRight),
        cell('Цена за порц.', header: true, align: pw.Alignment.centerRight),
        cell('Сумма, BYN', header: true, align: pw.Alignment.centerRight),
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
          cell(AppFormats.money(order.dishes[i].pricePerPortion),
              align: pw.Alignment.centerRight),
          cell(AppFormats.money(order.dishes[i].total),
              align: pw.Alignment.centerRight),
        ],
      ),
  ];

  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (context) => [
        if (hasCompanyHeader)
          pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 10),
            margin: const pw.EdgeInsets.only(bottom: 10),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: PdfColors.blueGrey200, width: 0.5),
              ),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                if (companyLogo != null) ...[
                  pw.Image(
                    companyLogo,
                    width: 120,
                    height: 48,
                    fit: pw.BoxFit.contain,
                  ),
                  pw.SizedBox(width: 12),
                ],
                if (companyName.isNotEmpty ||
                    companyAddress.isNotEmpty ||
                    companyContacts.isNotEmpty)
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      mainAxisSize: pw.MainAxisSize.min,
                      children: [
                        if (companyName.isNotEmpty)
                          pw.Text(
                            companyName,
                            style: base.copyWith(font: bold, fontSize: 14),
                          ),
                        if (companyAddress.isNotEmpty)
                          pw.Text(
                            companyAddress,
                            style: secondary.copyWith(fontSize: 9.5),
                          ),
                        if (companyContacts.isNotEmpty)
                          pw.Text(
                            companyContacts,
                            style: secondary.copyWith(fontSize: 9.5),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        pw.Text(
          'Коммерческое предложение (смета банкета)',
          style: base.copyWith(font: bold, fontSize: 18),
        ),
        pw.SizedBox(height: 6),
        pw.Text('Заказчик: ${order.customer}', style: base.copyWith(fontSize: 12)),
        pw.Text(
          'Дата: ${AppFormats.date(order.eventDate)} · ${AppFormats.guests(order.guestCount)}',
          style: secondary,
        ),
        pw.SizedBox(height: 14),
        if (order.dishes.isEmpty)
          pw.Text('Смета пуста — блюда не добавлены.', style: secondary)
        else
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.blueGrey200, width: 0.5),
            columnWidths: const {
              0: pw.FixedColumnWidth(28),
              1: pw.FlexColumnWidth(),
              2: pw.FixedColumnWidth(55),
              3: pw.FixedColumnWidth(85),
              4: pw.FixedColumnWidth(85),
            },
            children: rows,
          ),
        if (order.extraExpenses.isNotEmpty) ...[
          pw.SizedBox(height: 12),
          pw.Text(
            'Дополнительные услуги и логистика',
            style: base.copyWith(font: bold, fontSize: 12),
          ),
          pw.SizedBox(height: 4),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.blueGrey200, width: 0.5),
            columnWidths: const {
              0: pw.FlexColumnWidth(),
              1: pw.FixedColumnWidth(120),
              2: pw.FixedColumnWidth(95),
            },
            children: [
              for (final expense in order.extraExpenses)
                pw.TableRow(
                  children: [
                    cell(expense.title.trim().isEmpty
                        ? expense.category.label
                        : expense.title.trim()),
                    cell(expense.category.label,
                        align: pw.Alignment.centerLeft),
                    cell(AppFormats.money(expense.clientPrice),
                        align: pw.Alignment.centerRight),
                  ],
                ),
            ],
          ),
        ],
        pw.SizedBox(height: 10),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                'Итого по банкету: ${AppFormats.money(order.totalAmount)}',
                style: base.copyWith(font: bold, fontSize: 14),
              ),
              pw.SizedBox(height: 2),
              pw.Text('Общий вес: ${AppFormats.kg(order.totalWeightKg)}', style: secondary),
              pw.SizedBox(height: 4),
              pw.Text('Предоплата: ${AppFormats.money(order.prepaymentSum)}', style: secondary),
              pw.SizedBox(height: 2),
              pw.Text(
                'Остаток к доплате: ${AppFormats.money(order.remainder)}',
                style: base.copyWith(font: bold, fontSize: 12),
              ),
            ],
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
