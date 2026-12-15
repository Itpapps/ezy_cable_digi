import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/config/app_config.dart';
import '../../core/widgets/logo_loader.dart';

/// One "label : value" line of a shared receipt.
class ReceiptPdfRow {
  final String label;
  final String value;
  const ReceiptPdfRow(this.label, this.value);
}

/// A titled block of rows ("Customer details", "Bill summary", ...).
/// [shaded] draws alternate rows on a light background instead of divider lines.
class ReceiptPdfSection {
  final String title;
  final List<ReceiptPdfRow> rows;
  final bool shaded;
  const ReceiptPdfSection(this.title, this.rows, {this.shaded = false});
}

/// Shared-receipt PDF in the "Design A - Brand header" layout (A5): a blue
/// header with the app logo, name, receipt title and the headline amount,
/// then the sections, a blue total bar and a footer.
///
/// Used by every Share button that sends a receipt PDF:
///   • receipt after a payment        (receipt_preview_screen.dart)
///   • payment history detail         (payment_history_screen.dart)
///   • invoice history                (invoice_history_screen.dart)
class ReceiptPdfBuilder {
  ReceiptPdfBuilder._();

  static const _blue = PdfColor.fromInt(0xFF0D47A1);
  static const _blueLight = PdfColor.fromInt(0xFFBBD3F5);
  static const _ink = PdfColor.fromInt(0xFF1B2333);
  static const _muted = PdfColor.fromInt(0xFF6B7385);
  static const _line = PdfColor.fromInt(0xFFE1E6EF);
  static const _soft = PdfColor.fromInt(0xFFF3F6FC);
  static const _green = PdfColor.fromInt(0xFF1E7E34);
  static const _greenBg = PdfColor.fromInt(0xFFE6F4EA);
  static const _side = 24.0;

  /// "Rs. 120.00" for an amount, "-" when empty. The built-in PDF fonts have
  /// no ₹ glyph, so "Rs." is used.
  static String rs(Object? v) {
    if (v == null) return '-';
    if (v is num) return 'Rs. ${v.toStringAsFixed(2)}';
    final s = v.toString().trim();
    return s.isEmpty ? '-' : 'Rs. $s';
  }

  /// "-" for an empty value so a row never looks broken.
  static String text(String? v) {
    final s = (v ?? '').trim();
    return s.isEmpty ? '-' : s;
  }

  static String get _brand {
    try {
      return AppConfig.instance.appName;
    } catch (_) {
      return 'Magik Digi';
    }
  }

  static Future<pw.MemoryImage?> _logo() async {
    try {
      final data = await rootBundle.load(LogoLoader.logoAsset);
      return pw.MemoryImage(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List> build({
    required String title,
    String reference = '',
    String dateText = '',
    required String headlineLabel,
    required String headlineValue,
    String? badge,
    List<String> headerLines = const [],
    required List<ReceiptPdfSection> sections,
    String? totalLabel,
    String? totalValue,
    List<String> footerLines = const [],
  }) async {
    final logo = await _logo();
    final doc = pw.Document();
    final header = headerLines.where((l) => l.trim().isNotEmpty).toList();
    final footer = footerLines.where((l) => l.trim().isNotEmpty).toList();

    doc.addPage(
      pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: PdfPageFormat.a5,
          margin: pw.EdgeInsets.zero,
          theme: pw.ThemeData.withFont(
            base: pw.Font.helvetica(),
            bold: pw.Font.helveticaBold(),
          ),
        ),
        footer: (_) => _footer(footer),
        build: (_) => [
          _brandHeader(
            logo: logo,
            title: title,
            reference: reference,
            dateText: dateText,
            headlineLabel: headlineLabel,
            headlineValue: headlineValue,
            badge: badge,
          ),
          if (header.isNotEmpty)
            _padded(
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 12),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    for (final l in header)
                      pw.Text(
                        l,
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(fontSize: 8.5, color: _muted),
                      ),
                  ],
                ),
              ),
            ),
          for (final s in sections) ..._section(s),
          if (totalLabel != null && totalValue != null)
            _padded(_totalBar(totalLabel, totalValue)),
        ],
      ),
    );
    return doc.save();
  }

  static pw.Widget _padded(pw.Widget child) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: _side),
    child: child,
  );

  static pw.Widget _brandHeader({
    required pw.MemoryImage? logo,
    required String title,
    required String reference,
    required String dateText,
    required String headlineLabel,
    required String headlineValue,
    required String? badge,
  }) {
    return pw.Container(
      color: _blue,
      padding: const pw.EdgeInsets.fromLTRB(_side, 20, _side, 16),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Container(
                width: 34,
                height: 34,
                padding: const pw.EdgeInsets.all(2),
                decoration: pw.BoxDecoration(
                  color: PdfColors.white,
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: logo == null
                    ? null
                    : pw.Image(logo, fit: pw.BoxFit.contain),
              ),
              pw.SizedBox(width: 10),
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 9),
                child: pw.Text(
                  _brand,
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 14,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.Spacer(),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    title,
                    style: pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  if (reference.trim().isNotEmpty)
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 3),
                      child: pw.Text(
                        reference,
                        style: const pw.TextStyle(
                          color: _blueLight,
                          fontSize: 8.5,
                        ),
                      ),
                    ),
                  if (dateText.trim().isNotEmpty)
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 2),
                      child: pw.Text(
                        dateText,
                        style: const pw.TextStyle(
                          color: _blueLight,
                          fontSize: 8,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    headlineLabel,
                    style: const pw.TextStyle(color: _blueLight, fontSize: 8.5),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(
                    headlineValue,
                    style: pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 17,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
              pw.Spacer(),
              if (badge != null && badge.trim().isNotEmpty)
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 4,
                  ),
                  decoration: pw.BoxDecoration(
                    color: _greenBg,
                    borderRadius: pw.BorderRadius.circular(9),
                  ),
                  child: pw.Text(
                    badge,
                    style: pw.TextStyle(
                      color: _green,
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static List<pw.Widget> _section(ReceiptPdfSection s) {
    if (s.rows.isEmpty) return const [];
    return [
      _padded(
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 16, bottom: 4),
          child: pw.Text(
            s.title.toUpperCase(),
            style: pw.TextStyle(
              color: _blue,
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
      ),
      for (var i = 0; i < s.rows.length; i++)
        _padded(
          _row(s.rows[i], shaded: s.shaded && i.isEven, divider: !s.shaded),
        ),
    ];
  }

  static pw.Widget _row(
    ReceiptPdfRow r, {
    required bool shaded,
    required bool divider,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4.5),
      decoration: pw.BoxDecoration(
        color: shaded ? _soft : null,
        border: divider
            ? const pw.Border(bottom: pw.BorderSide(color: _line, width: 0.5))
            : null,
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 110,
            child: pw.Text(
              r.label,
              style: const pw.TextStyle(color: _muted, fontSize: 9),
            ),
          ),
          pw.Expanded(
            child: pw.Text(
              r.value,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(
                color: _ink,
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _totalBar(String label, String value) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 12),
      padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: pw.BoxDecoration(
        color: _blue,
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Row(
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(
              color: PdfColors.white,
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.Spacer(),
          pw.Text(
            value,
            style: pw.TextStyle(
              color: PdfColors.white,
              fontSize: 10,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _footer(List<String> lines) {
    return pw.Padding(
      padding: const pw.EdgeInsets.fromLTRB(_side, 8, _side, 18),
      child: pw.Column(
        children: [
          pw.Divider(color: _line, thickness: 0.5, height: 8),
          for (final l in lines)
            pw.Text(
              l,
              textAlign: pw.TextAlign.center,
              style: const pw.TextStyle(color: _muted, fontSize: 8),
            ),
          pw.SizedBox(height: 2),
          pw.Text(
            'This is a computer-generated receipt.',
            style: const pw.TextStyle(color: _muted, fontSize: 7.5),
          ),
        ],
      ),
    );
  }
}
