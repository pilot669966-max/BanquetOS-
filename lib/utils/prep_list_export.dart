import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/app_settings.dart';
import '../models/banquet_order.dart';
import 'banquet_estimate.dart' show buildCompanyTextHeader;
import 'formatters.dart';
import 'prep_list.dart';

bool _isSupportedImageSignature(Uint8List bytes) {
  bool startsWith(List<int> sig) {
    if (bytes.length < sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (bytes[i] != sig[i]) return false;
    }
    return true;
  }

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

/// Текст чек-листа заготовок для кухни (Telegram / WhatsApp).
/// Не содержит цен, наценок и контактов заказчика.
String buildPrepListText(
  BanquetOrder order, {
  PrepListSummary? summary,
  AppSettings? settings,
}) {
  final data = summary ?? buildPrepListSummary(order);
  final b = StringBuffer();
  for (final line in buildCompanyTextHeader(settings)) {
    b.writeln(line);
  }
  b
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
  AppSettings? settings,
}) async {
  final regular =
      pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
  final bold =
      pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
  final base =
      pw.TextStyle(font: regular, fontSize: 11, color: PdfColors.blueGrey900);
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
