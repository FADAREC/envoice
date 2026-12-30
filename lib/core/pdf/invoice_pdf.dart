import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../db/app_database.dart';
import '../utils/money.dart';

PdfColor _parseAccent(String? hex) {
  if (hex == null || hex.isEmpty) return PdfColor.fromInt(0xFF111111);
  var h = hex.trim();
  if (h.startsWith('#')) h = h.substring(1);
  if (h.length == 6) h = 'FF$h';
  final value = int.tryParse(h, radix: 16);
  if (value == null) return PdfColor.fromInt(0xFF111111);
  return PdfColor.fromInt(value);
}

/// Client-facing status (never internal jargon like SENT).
String clientFacingStatus(Invoice invoice) {
  final status = AppDatabase.effectiveStatus(invoice);
  final balance = invoice.total - invoice.amountPaid;
  final paid = balance <= 0.001;

  if (status == 'voided') return 'Voided';
  if (status == 'draft') return 'Draft';
  if (paid || status == 'paid') return 'Paid';

  if (status == 'partial') {
    if (invoice.dueDate != null) {
      final days = invoice.dueDate!.difference(DateTime.now()).inDays;
      if (days < 0) {
        return 'Partially paid · ${-days} day${-days == 1 ? '' : 's'} overdue';
      }
      if (days == 0) return 'Partially paid · due today';
      return 'Partially paid · due in $days day${days == 1 ? '' : 's'}';
    }
    return 'Partially paid';
  }

  if (status == 'overdue' && invoice.dueDate != null) {
    final days = DateTime.now().difference(invoice.dueDate!).inDays;
    return 'Unpaid · $days day${days == 1 ? '' : 's'} overdue';
  }

  if (invoice.dueDate != null) {
    final days = invoice.dueDate!.difference(DateTime.now()).inDays;
    if (days < 0) {
      return 'Unpaid · ${-days} day${-days == 1 ? '' : 's'} overdue';
    }
    if (days == 0) return 'Unpaid · due today';
    return 'Unpaid · due in $days day${days == 1 ? '' : 's'}';
  }
  return 'Unpaid';
}

/// Unified date: 6 Oct 2026 (avoids day/month confusion).
String fmtDate(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

/// One bank row for Pay-to (from snapshot JSON or live profile).
class _BankLine {
  final String bankName;
  final String accountName;
  final String accountNumber;

  const _BankLine({
    required this.bankName,
    required this.accountName,
    required this.accountNumber,
  });
}

List<_BankLine> _resolveBanks(Invoice invoice, BusinessProfile? business) {
  final raw = invoice.payToSnapshot;
  if (raw != null && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final out = <_BankLine>[];
        for (final e in decoded) {
          if (e is! Map) continue;
          final name = (e['bankName'] ?? '').toString().trim();
          final accName = (e['accountName'] ?? '').toString().trim();
          final number = (e['accountNumber'] ?? '').toString().trim();
          if (name.isEmpty && number.isEmpty) continue;
          out.add(_BankLine(
            bankName: name,
            accountName: accName,
            accountNumber: number,
          ));
        }
        if (out.isNotEmpty) return out;
      }
    } catch (_) {
      // Fall through to live profile fields.
    }
  }

  final name = business?.bankName?.trim() ?? '';
  final accName = business?.bankAccountName?.trim() ?? '';
  final number = business?.bankAccountNumber?.trim() ?? '';
  if (name.isEmpty && number.isEmpty) return const [];
  return [
    _BankLine(bankName: name, accountName: accName, accountNumber: number),
  ];
}

/// Client-facing invoice PDF — layout matched to the product template.
/// Bundled Noto Sans so naira and Nigerian diacritics render.
Future<Uint8List> buildInvoicePdf({
  required Invoice invoice,
  required Client client,
  required BusinessProfile? business,
  required List<InvoiceItem> items,
  required List<Payment> payments,
}) async {
  late final pw.Font regular;
  late final pw.Font bold;
  try {
    final regularData =
        await rootBundle.load('assets/fonts/NotoSans-Regular.ttf');
    final boldData = await rootBundle.load('assets/fonts/NotoSans-Bold.ttf');
    if (regularData.lengthInBytes < 1000 || boldData.lengthInBytes < 1000) {
      throw StateError('Font files are empty or truncated');
    }
    regular = pw.Font.ttf(regularData);
    bold = pw.Font.ttf(boldData);
  } catch (e) {
    throw StateError(
      'PDF fonts missing. Expected assets/fonts/NotoSans-Regular.ttf and '
      'NotoSans-Bold.ttf (static TTFs). Codemagic should fetch them on build. '
      'Original error: $e',
    );
  }

  final doc = pw.Document(
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
  );

  pw.ImageProvider? logo;
  if (business?.logoPath != null) {
    final file = File(business!.logoPath!);
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      if (bytes.isNotEmpty) logo = pw.MemoryImage(bytes);
    }
  }

  final companyName = business?.companyName ?? 'Your Business';
  final symbol = invoice.currencySymbol;
  final balance = invoice.total - invoice.amountPaid;
  final fullyPaid = balance <= 0.001;
  final hasPartial = invoice.amountPaid > 0.001 && !fullyPaid;
  final accent = _parseAccent(business?.accentColor);
  final banks = _resolveBanks(invoice, business);
  final hasBank = banks.isNotEmpty;

  // Template palette
  const panel = PdfColor.fromInt(0xFF1A1A1A);
  const panelText = PdfColor.fromInt(0xFFFFFFFF);
  const panelMuted = PdfColor.fromInt(0xFFB0B0B0);
  const ink = PdfColor.fromInt(0xFF111111);
  const muted = PdfColor.fromInt(0xFF6B6B6B);
  const line = PdfColor.fromInt(0xFFE5E5E5);
  const headerBg = PdfColor.fromInt(0xFF1A1A1A);
  const pageBg = PdfColor.fromInt(0xFFF5F5F5);

  final qrPayload =
      'Invoice ${invoice.number}\n${formatMoney(invoice.total, symbol: symbol)}'
      '${fullyPaid ? '\nPAID' : '\nBalance ${formatMoney(balance, symbol: symbol)}'}'
      '\nRef: ${invoice.number}';

  final clientLines = <String>[
    if (client.phone != null && client.phone!.trim().isNotEmpty) client.phone!,
    if (client.email != null && client.email!.trim().isNotEmpty) client.email!,
    if (client.addressLine1 != null && client.addressLine1!.trim().isNotEmpty)
      client.addressLine1!,
  ];

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 36),
      build: (context) => [
        // ── Top: dark panel + brand / INVOICE ─────────────────────────
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            // Left dark panel
            pw.Container(
              width: 200,
              decoration: const pw.BoxDecoration(
                color: panel,
                borderRadius: pw.BorderRadius.all(pw.Radius.circular(4)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  // QR
                  pw.Container(
                    color: PdfColors.white,
                    margin: const pw.EdgeInsets.fromLTRB(16, 16, 16, 0),
                    padding: const pw.EdgeInsets.all(8),
                    child: pw.BarcodeWidget(
                      barcode: pw.Barcode.qrCode(),
                      data: qrPayload,
                      width: 72,
                      height: 72,
                      drawText: false,
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.fromLTRB(16, 20, 16, 20),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        _panelLabel('Date'),
                        pw.SizedBox(height: 3),
                        pw.Text(
                          fmtDate(invoice.issueDate),
                          style: const pw.TextStyle(
                            fontSize: 10,
                            color: panelText,
                          ),
                        ),
                        pw.SizedBox(height: 14),
                        if (invoice.dueDate != null) ...[
                          _panelLabel('Due Date'),
                          pw.SizedBox(height: 3),
                          pw.Text(
                            fmtDate(invoice.dueDate!),
                            style: const pw.TextStyle(
                              fontSize: 10,
                              color: panelText,
                            ),
                          ),
                          pw.SizedBox(height: 14),
                        ],
                        pw.Container(
                          width: 24,
                          height: 1,
                          color: panelMuted,
                        ),
                        pw.SizedBox(height: 14),
                        _panelLabel('To'),
                        pw.SizedBox(height: 4),
                        pw.Text(
                          client.name,
                          style: pw.TextStyle(
                            fontSize: 11,
                            fontWeight: pw.FontWeight.bold,
                            color: panelText,
                          ),
                        ),
                        for (final line in clientLines)
                          pw.Padding(
                            padding: const pw.EdgeInsets.only(top: 2),
                            child: pw.Text(
                              line,
                              style: const pw.TextStyle(
                                fontSize: 9,
                                color: panelMuted,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            pw.SizedBox(width: 24),

            // Right: brand + INVOICE + meta chips
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      if (logo != null)
                        pw.Container(
                          width: 36,
                          height: 36,
                          margin: const pw.EdgeInsets.only(right: 10),
                          child: pw.Image(logo, fit: pw.BoxFit.contain),
                        )
                      else
                        pw.Container(
                          width: 28,
                          height: 28,
                          margin: const pw.EdgeInsets.only(right: 10),
                          decoration: pw.BoxDecoration(
                            shape: pw.BoxShape.circle,
                            border: pw.Border.all(color: ink, width: 1.5),
                          ),
                          child: pw.Center(
                            child: pw.Text(
                              companyName.isNotEmpty
                                  ? companyName[0].toUpperCase()
                                  : 'E',
                              style: pw.TextStyle(
                                fontSize: 12,
                                fontWeight: pw.FontWeight.bold,
                                color: ink,
                              ),
                            ),
                          ),
                        ),
                      pw.Expanded(
                        child: pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.start,
                          children: [
                            pw.Text(
                              companyName,
                              style: pw.TextStyle(
                                fontSize: 12,
                                fontWeight: pw.FontWeight.bold,
                                color: ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 20),
                  pw.Text(
                    'INVOICE',
                    style: pw.TextStyle(
                      fontSize: 32,
                      fontWeight: pw.FontWeight.bold,
                      color: ink,
                      letterSpacing: 1.5,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    clientFacingStatus(invoice),
                    style: const pw.TextStyle(fontSize: 9, color: muted),
                  ),
                  pw.SizedBox(height: 16),
                  // Account / Invoice number chips
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: pw.BoxDecoration(
                      color: pageBg,
                      borderRadius:
                          const pw.BorderRadius.all(pw.Radius.circular(4)),
                    ),
                    child: pw.Row(
                      children: [
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                'Invoice No',
                                style: const pw.TextStyle(
                                  fontSize: 8,
                                  color: muted,
                                ),
                              ),
                              pw.SizedBox(height: 2),
                              pw.Text(
                                invoice.number,
                                style: pw.TextStyle(
                                  fontSize: 11,
                                  fontWeight: pw.FontWeight.bold,
                                  color: ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                        pw.Container(
                          width: 1,
                          height: 28,
                          color: line,
                        ),
                        pw.SizedBox(width: 12),
                        pw.Expanded(
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                'Status',
                                style: const pw.TextStyle(
                                  fontSize: 8,
                                  color: muted,
                                ),
                              ),
                              pw.SizedBox(height: 2),
                              pw.Text(
                                fullyPaid
                                    ? 'PAID'
                                    : (hasPartial ? 'PARTIAL' : 'UNPAID'),
                                style: pw.TextStyle(
                                  fontSize: 11,
                                  fontWeight: pw.FontWeight.bold,
                                  color: fullyPaid
                                      ? PdfColor.fromInt(0xFF1B7A3D)
                                      : ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasBank && !fullyPaid) ...[
                    pw.SizedBox(height: 16),
                    pw.Text(
                      'Payment Method',
                      style: pw.TextStyle(
                        fontSize: 9,
                        fontWeight: pw.FontWeight.bold,
                        color: ink,
                      ),
                    ),
                    pw.Container(
                      margin: const pw.EdgeInsets.only(top: 4, bottom: 6),
                      width: 28,
                      height: 2,
                      color: ink,
                    ),
                    for (final b in banks) ...[
                      if (b.bankName.isNotEmpty)
                        pw.Text(
                          b.bankName,
                          style: const pw.TextStyle(fontSize: 10, color: ink),
                        ),
                      if (b.accountName.isNotEmpty)
                        pw.Text(
                          b.accountName,
                          style: const pw.TextStyle(fontSize: 9, color: muted),
                        ),
                      if (b.accountNumber.isNotEmpty)
                        pw.Text(
                          b.accountNumber,
                          style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            color: accent,
                          ),
                        ),
                      pw.SizedBox(height: 6),
                    ],
                    pw.Text(
                      'Use invoice ${invoice.number} as your payment reference.',
                      style: const pw.TextStyle(fontSize: 8, color: muted),
                    ),
                  ],
                  if (fullyPaid) ...[
                    pw.SizedBox(height: 16),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(
                          color: PdfColor.fromInt(0xFF1B7A3D),
                          width: 1.5,
                        ),
                        borderRadius:
                            const pw.BorderRadius.all(pw.Radius.circular(4)),
                      ),
                      child: pw.Text(
                        'PAID IN FULL',
                        style: pw.TextStyle(
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromInt(0xFF1B7A3D),
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),

        pw.SizedBox(height: 28),

        // ── Line items table ──────────────────────────────────────────
        pw.Container(
          color: headerBg,
          padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: pw.Row(
            children: [
              pw.Expanded(
                flex: 5,
                child: _tableHead('Item Description', light: true),
              ),
              pw.Expanded(
                flex: 2,
                child: _tableHead('Rate', light: true, align: pw.TextAlign.right),
              ),
              pw.Expanded(
                flex: 1,
                child: _tableHead('Unit', light: true, align: pw.TextAlign.right),
              ),
              pw.Expanded(
                flex: 2,
                child:
                    _tableHead('Subtotal', light: true, align: pw.TextAlign.right),
              ),
            ],
          ),
        ),

        for (var i = 0; i < items.length; i++)
          pw.Container(
            color: i.isOdd ? pageBg : PdfColors.white,
            padding:
                const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  flex: 5,
                  child: pw.Text(
                    items[i].description,
                    style: const pw.TextStyle(fontSize: 10, color: ink),
                  ),
                ),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatMoney(items[i].unitPrice, symbol: symbol),
                    style: const pw.TextStyle(fontSize: 10, color: ink),
                    textAlign: pw.TextAlign.right,
                  ),
                ),
                pw.Expanded(
                  flex: 1,
                  child: pw.Text(
                    _qty(items[i].quantity),
                    style: const pw.TextStyle(fontSize: 10, color: ink),
                    textAlign: pw.TextAlign.right,
                  ),
                ),
                pw.Expanded(
                  flex: 2,
                  child: pw.Text(
                    formatMoney(items[i].amount, symbol: symbol),
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                      color: ink,
                    ),
                    textAlign: pw.TextAlign.right,
                  ),
                ),
              ],
            ),
          ),

        pw.SizedBox(height: 8),
        pw.Container(height: 1, color: line),
        pw.SizedBox(height: 12),

        // ── Totals ────────────────────────────────────────────────────
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.SizedBox(
            width: 240,
            child: pw.Column(
              children: [
                _totalRow(
                  'Subtotal',
                  formatMoney(invoice.subtotal, symbol: symbol),
                ),
                if (invoice.discountAmount > 0)
                  _totalRow(
                    'Discount',
                    '- ${formatMoney(invoice.discountAmount, symbol: symbol)}',
                  ),
                if (invoice.vatAmount > 0)
                  _totalRow(
                    'Tax VAT (${invoice.vatRate}%)',
                    formatMoney(invoice.vatAmount, symbol: symbol),
                  ),
                pw.SizedBox(height: 4),
                pw.Container(height: 1, color: ink),
                pw.SizedBox(height: 6),
                _totalRow(
                  'Total',
                  formatMoney(invoice.total, symbol: symbol),
                  bold: true,
                  large: true,
                ),
                if (invoice.amountPaid > 0.001)
                  _totalRow(
                    'Paid',
                    formatMoney(invoice.amountPaid, symbol: symbol),
                  ),
                if (hasPartial)
                  _totalRow(
                    'Balance due',
                    formatMoney(balance, symbol: symbol),
                    bold: true,
                    accent: accent,
                  ),
              ],
            ),
          ),
        ),

        if (payments.isNotEmpty) ...[
          pw.SizedBox(height: 24),
          pw.Text(
            'PAYMENTS RECEIVED',
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              letterSpacing: 1.1,
              color: muted,
            ),
          ),
          pw.SizedBox(height: 6),
          for (final p in payments)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Text(
                '${fmtDate(p.paidAt)}  ·  ${formatMoney(p.amount, symbol: symbol)}'
                '${p.method != null ? '  ·  ${p.method}' : ''}'
                '${p.reference != null ? '  ·  ref ${p.reference}' : ''}',
                style: const pw.TextStyle(fontSize: 9, color: muted),
              ),
            ),
        ],

        // ── Footer ────────────────────────────────────────────────────
        pw.SizedBox(height: 36),
        pw.Container(height: 0.5, color: line),
        pw.SizedBox(height: 14),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Text(
                (invoice.notes != null && invoice.notes!.trim().isNotEmpty)
                    ? invoice.notes!
                    : (invoice.terms != null && invoice.terms!.trim().isNotEmpty)
                        ? invoice.terms!
                        : 'Thank you for your business.',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: muted,
                  lineSpacing: 2,
                ),
              ),
            ),
            pw.SizedBox(width: 24),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (business?.email != null &&
                    business!.email!.trim().isNotEmpty)
                  _footerContact('Mail', business.email!),
                if (business?.phone != null &&
                    business!.phone!.trim().isNotEmpty)
                  _footerContact('Tel', business.phone!),
                if (business?.addressLine1 != null &&
                    business!.addressLine1!.trim().isNotEmpty)
                  _footerContact('Loc', business.addressLine1!),
              ],
            ),
          ],
        ),
      ],
    ),
  );

  return doc.save();
}

pw.Widget _panelLabel(String text) {
  return pw.Text(
    text,
    style: pw.TextStyle(
      fontSize: 8,
      fontWeight: pw.FontWeight.bold,
      color: const PdfColor.fromInt(0xFFB0B0B0),
    ),
  );
}

pw.Widget _tableHead(
  String text, {
  bool light = false,
  pw.TextAlign align = pw.TextAlign.left,
}) {
  return pw.Text(
    text,
    style: pw.TextStyle(
      fontSize: 8,
      fontWeight: pw.FontWeight.bold,
      color: light
          ? const PdfColor.fromInt(0xFFFFFFFF)
          : const PdfColor.fromInt(0xFF4A4A4A),
      letterSpacing: 0.3,
    ),
    textAlign: align,
  );
}

pw.Widget _footerContact(String label, String value) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 4),
    child: pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Text(
          '$label  ',
          style: pw.TextStyle(
            fontSize: 8,
            fontWeight: pw.FontWeight.bold,
            color: const PdfColor.fromInt(0xFF6B6B6B),
          ),
        ),
        pw.Text(
          value,
          style: const pw.TextStyle(
            fontSize: 8,
            color: PdfColor.fromInt(0xFF6B6B6B),
          ),
        ),
      ],
    ),
  );
}

pw.Widget _totalRow(
  String label,
  String value, {
  bool bold = false,
  bool large = false,
  PdfColor? accent,
}) {
  const ink = PdfColor.fromInt(0xFF111111);
  final color = accent ?? ink;
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 3),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            fontSize: large ? 12 : 10,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: ink,
          ),
        ),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: large ? 12 : 10,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: color,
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
