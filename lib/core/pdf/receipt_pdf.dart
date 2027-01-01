import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../db/app_database.dart';
import '../utils/money.dart';
import 'invoice_pdf.dart' show fmtDate, clientFacingStatus;

/// Narrow thermal receipt (58mm or 80mm). Share path stays on A4 [buildInvoicePdf].
Future<Uint8List> buildReceiptPdf({
  required Invoice invoice,
  required Client client,
  required BusinessProfile? business,
  required List<InvoiceItem> items,
  required List<Payment> payments,
  int widthMm = 80,
}) async {
  late final pw.Font regular;
  late final pw.Font bold;
  try {
    final regularData =
        await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
    final boldData = await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
    if (regularData.lengthInBytes < 1000 || boldData.lengthInBytes < 1000) {
      throw StateError('Font files empty');
    }
    regular = pw.Font.ttf(regularData);
    bold = pw.Font.ttf(boldData);
  } catch (e) {
    throw StateError(
      'PDF fonts missing (NotoSans Regular/Bold). Original: $e',
    );
  }

  final w = (widthMm == 58 ? 58.0 : 80.0) * PdfPageFormat.mm;
  final pageFormat = PdfPageFormat(
    w,
    200 * PdfPageFormat.mm,
    marginAll: 3 * PdfPageFormat.mm,
  );

  final symbol = invoice.currencySymbol;
  final balance = invoice.total - invoice.amountPaid;
  final fullyPaid = balance <= 0.001;
  final company = business?.companyName ?? 'Business';
  final banks = _banks(invoice, business);

  pw.ImageProvider? logo;
  if (business?.logoPath != null) {
    final f = File(business!.logoPath!);
    if (await f.exists()) {
      final b = await f.readAsBytes();
      if (b.isNotEmpty) logo = pw.MemoryImage(b);
    }
  }

  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
  );

  const ink = PdfColors.black;
  final muted = PdfColor.fromInt(0xFF333333);

  doc.addPage(
    pw.MultiPage(
      pageFormat: pageFormat,
      build: (context) => [
        if (logo != null)
          pw.Center(
            child: pw.Container(
              height: 28,
              child: pw.Image(logo, fit: pw.BoxFit.contain),
            ),
          ),
        if (logo != null) pw.SizedBox(height: 4),
        pw.Center(
          child: pw.Text(
            company,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              fontSize: 11,
              fontWeight: pw.FontWeight.bold,
              color: ink,
            ),
          ),
        ),
        if (business?.phone != null && business!.phone!.trim().isNotEmpty)
          pw.Center(
            child: pw.Text(
              business.phone!,
              style: pw.TextStyle(fontSize: 8, color: muted),
            ),
          ),
        pw.SizedBox(height: 6),
        pw.Divider(thickness: 0.8),
        pw.SizedBox(height: 4),
        pw.Text(
          'INVOICE ${invoice.number}',
          style: pw.TextStyle(
            fontSize: 10,
            fontWeight: pw.FontWeight.bold,
            color: ink,
          ),
        ),
        pw.Text(
          fmtDate(invoice.issueDate),
          style: pw.TextStyle(fontSize: 8, color: muted),
        ),
        pw.Text(
          clientFacingStatus(invoice),
          style: pw.TextStyle(fontSize: 8, color: muted),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          'To: ${client.name}',
          style: pw.TextStyle(fontSize: 9, color: ink),
        ),
        if (client.phone != null && client.phone!.trim().isNotEmpty)
          pw.Text(
            client.phone!,
            style: pw.TextStyle(fontSize: 8, color: muted),
          ),
        pw.SizedBox(height: 6),
        pw.Divider(thickness: 0.5),
        for (final it in items) ...[
          pw.SizedBox(height: 4),
          pw.Text(
            it.description,
            style: pw.TextStyle(fontSize: 9, color: ink),
          ),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '${_qty(it.quantity)} x ${formatMoney(it.unitPrice, symbol: symbol)}',
                style: pw.TextStyle(fontSize: 8, color: muted),
              ),
              pw.Text(
                formatMoney(it.amount, symbol: symbol),
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: ink,
                ),
              ),
            ],
          ),
        ],
        pw.SizedBox(height: 6),
        pw.Divider(thickness: 0.8),
        _row('Subtotal', formatMoney(invoice.subtotal, symbol: symbol)),
        if (invoice.discountAmount > 0)
          _row(
            'Discount',
            '- ${formatMoney(invoice.discountAmount, symbol: symbol)}',
          ),
        if (invoice.vatAmount > 0)
          _row(
            'VAT (${invoice.vatRate}%)',
            formatMoney(invoice.vatAmount, symbol: symbol),
          ),
        _row(
          'TOTAL',
          formatMoney(invoice.total, symbol: symbol),
          bold: true,
        ),
        if (invoice.amountPaid > 0.001)
          _row('Paid', formatMoney(invoice.amountPaid, symbol: symbol)),
        if (!fullyPaid && balance > 0.001)
          _row(
            'Balance',
            formatMoney(balance, symbol: symbol),
            bold: true,
          ),
        if (fullyPaid) ...[
          pw.SizedBox(height: 6),
          pw.Center(
            child: pw.Text(
              '*** PAID ***',
              style: pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                color: ink,
              ),
            ),
          ),
        ],
        if (!fullyPaid && banks.isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Text(
            'PAY TO',
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: muted,
            ),
          ),
          for (final b in banks) ...[
            if (b.$1.isNotEmpty)
              pw.Text(b.$1, style: pw.TextStyle(fontSize: 9, color: ink)),
            if (b.$2.isNotEmpty)
              pw.Text(b.$2, style: pw.TextStyle(fontSize: 8, color: muted)),
            if (b.$3.isNotEmpty)
              pw.Text(
                b.$3,
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                  color: ink,
                ),
              ),
          ],
          pw.SizedBox(height: 4),
          pw.Text(
            'Ref: ${invoice.number}',
            style: pw.TextStyle(fontSize: 8, color: muted),
          ),
        ],
        if (invoice.notes != null && invoice.notes!.trim().isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Text(
            invoice.notes!,
            style: pw.TextStyle(fontSize: 8, color: muted),
          ),
        ],
        pw.SizedBox(height: 10),
        pw.Center(
          child: pw.Text(
            'Thank you',
            style: pw.TextStyle(fontSize: 8, color: muted),
          ),
        ),
      ],
    ),
  );

  return doc.save();
}

pw.Widget _row(String label, String value, {bool bold = false}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(top: 2),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            fontSize: bold ? 10 : 8,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        ),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: bold ? 10 : 8,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        ),
      ],
    ),
  );
}

String _qty(double q) {
  if (q == q.roundToDouble()) return q.toInt().toString();
  return q.toStringAsFixed(2);
}

List<(String, String, String)> _banks(
  Invoice invoice,
  BusinessProfile? business,
) {
  final raw = invoice.payToSnapshot;
  if (raw != null && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final out = <(String, String, String)>[];
        for (final e in decoded) {
          if (e is! Map) continue;
          final n = (e['bankName'] ?? '').toString().trim();
          final a = (e['accountName'] ?? '').toString().trim();
          final num = (e['accountNumber'] ?? '').toString().trim();
          if (n.isEmpty && num.isEmpty) continue;
          out.add((n, a, num));
        }
        if (out.isNotEmpty) return out;
      }
    } catch (_) {}
  }
  final n = business?.bankName?.trim() ?? '';
  final a = business?.bankAccountName?.trim() ?? '';
  final num = business?.bankAccountNumber?.trim() ?? '';
  if (n.isEmpty && num.isEmpty) return const [];
  return [(n, a, num)];
}
