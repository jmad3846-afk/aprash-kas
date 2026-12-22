import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'report_date.dart';

class PdfService {
  static const _navy = PdfColor.fromInt(0xff1B2E44);
  static const _teal = PdfColor.fromInt(0xff0F766E);
  static const _tealBg = PdfColor.fromInt(0xffE6F4EE);
  static const _tealBorder = PdfColor.fromInt(0xffA7D7C5);
  static const _amber = PdfColor.fromInt(0xffB45309);
  static const _amberAccent = PdfColor.fromInt(0xffD97706);
  static const _amberBg = PdfColor.fromInt(0xffFEF3C7);
  static const _amberBorder = PdfColor.fromInt(0xffFCD34D);
  static const _slate = PdfColor.fromInt(0xff526478);
  static const _ink = PdfColor.fromInt(0xff1E293B);
  static const _muted = PdfColor.fromInt(0xff64748B);
  static const _line = PdfColor.fromInt(0xffDCE4EC);
  static const _lineStrong = PdfColor.fromInt(0xffCBD5E1);
  static const _surface = PdfColor.fromInt(0xffF8FAFC);
  static const _surfaceAlt = PdfColor.fromInt(0xffF1F5F9);
  static const double _statementWidth = 550;
  // Visual table order in pdf.Table is left-to-right; RTL statement columns
  // place cumulative balance on the leftmost side and date/time on the rightmost.
  static const List<double> _statementColumnWidths = <double>[
    60, // الرصيد التراكمي (leftmost)
    58, // دائن (له)
    58, // مدين (عليه)
    48, // النوع
    202, // البيان والبنود
    62, // رقم الحركة
    62, // التاريخ والوقت (rightmost)
  ];

  static Future<pw.Font> _font() async =>
      pw.Font.ttf(await rootBundle.load('assets/fonts/Arial.ttf'));
  static final _fallback = [pw.Font.helvetica()];

  static pw.TextStyle _ts(
    pw.Font font, {
    double size = 9,
    PdfColor color = _ink,
    bool bold = false,
    double? lineSpacing,
  }) =>
      pw.TextStyle(
        font: font,
        fontSize: size,
        color: color,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        letterSpacing: 0,
        lineSpacing: lineSpacing,
        fontFallback: _fallback,
      );
  static Future<List<pw.Widget>> _centerHeader(
      Map<String, Object?> center, pw.Font font) async {
    final configuredName = '${center['name'] ?? ''}'.trim();
    final title = configuredName.isEmpty ? 'إليون للمحاسبة' : configuredName;
    final lines = [
      for (final key in ['phone1', 'phone2', 'tax', 'services'])
        if ('${center[key] ?? ''}'.trim().isNotEmpty) '${center[key]}',
    ];
    pw.Widget? logo;
    final imageData = '${center['logo_data'] ?? ''}'.trim();
    final path = '${center['logo'] ?? ''}'.trim();
    if (imageData.isNotEmpty) {
      try {
        logo = pw.Image(pw.MemoryImage(base64Decode(imageData)),
            width: 58, height: 58, fit: pw.BoxFit.contain);
      } catch (_) {}
    } else if (path.isNotEmpty) {
      try {
        logo = pw.Image(pw.MemoryImage(await File(path).readAsBytes()),
            width: 58, height: 58, fit: pw.BoxFit.contain);
      } catch (_) {}
    }
    return [
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
        if (logo != null) ...[logo, pw.SizedBox(width: 12)],
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          pw.Text(title,
              style: pw.TextStyle(
                  font: font,
                  fontSize: 18,
                  fontWeight: pw.FontWeight.bold,
                  letterSpacing: 0,
                  fontFallback: _fallback)),
          if (lines.isNotEmpty)
            pw.Text(lines.join(' • '),
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                    font: font,
                    fontSize: 9,
                    letterSpacing: 0,
                    fontFallback: _fallback))
        ])
      ]),
      pw.SizedBox(height: 12),
    ];
  }

  static pw.Widget _centerFooter(Map<String, Object?> center, pw.Font font) =>
      pw.Container(
        alignment: pw.Alignment.center,
        padding: const pw.EdgeInsets.only(top: 5),
        decoration: const pw.BoxDecoration(
            border: pw.Border(
                top: pw.BorderSide(
                    color: PdfColor.fromInt(0xffDCE5EB), width: .5))),
        child: pw.Text(
            '${('${center['name'] ?? ''}').trim().isEmpty ? 'إليون للمحاسبة' : center['name']}  •  ${DateTime.now().toIso8601String().substring(0, 10)}',
            style: pw.TextStyle(
                font: font,
                fontSize: 8,
                color: PdfColors.grey700,
                letterSpacing: 0,
                fontFallback: _fallback)),
      );
  static Future<void> _showPreview(
      BuildContext context, Uint8List bytes, String filename, String title,
      {PdfPageFormat pageFormat = PdfPageFormat.a4}) async {
    final viewport = MediaQuery.sizeOf(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: (viewport.width - 32).clamp(0.0, 1100.0).toDouble(),
          height: (viewport.height - 32).clamp(0.0, 820.0).toDouble(),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          style: Theme.of(dialogContext).textTheme.titleLarge),
                    ),
                    IconButton(
                      tooltip: 'إغلاق المعاينة',
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: PdfPreview(
                  build: (_) async => bytes,
                  pdfFileName: filename,
                  initialPageFormat: pageFormat,
                  canChangePageFormat: false,
                  canChangeOrientation: false,
                  canDebug: false,
                  allowPrinting: true,
                  allowSharing: true,
                  maxPageWidth: 1100,
                  padding: const EdgeInsets.all(16),
                  onError: (context, error) => Center(
                    child: Text('تعذر عرض المعاينة: $error'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Future<Uint8List> buildStatementPdf(
    String person,
    List<Map<String, Object?>> rows, {
    int? personId,
    String personType = '',
    String personPhone = '',
    String personAddress = '',
    String personNotes = '',
    Map<String, Object?> center = const {},
    Map<int, List<Map<String, Object?>>> invoiceItems = const {},
  }) async {
    final doc = pw.Document();
    final font = await _font();
    final logo = await _loadCenterLogo(center);
    final computedRows = _computeStatementRows(rows);
    final totals = _statementTotals(rows);
    final generatedAt = DateTime.now();
    final generatedLabel =
        '${_dateLabel(generatedAt)}  ${_timeLabel(generatedAt)}';
    final centerName = _centerName(center);
    final dateSpan = _statementDateSpan(rows);
    final statementNumber =
        'ST-${generatedAt.year}-${(personId ?? rows.length).toString().padLeft(4, '0')}';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(22, 18, 22, 24),
        theme: pw.ThemeData.withFont(
          base: font,
          bold: font,
          italic: font,
          boldItalic: font,
          fontFallback: _fallback,
        ),
        textDirection: pw.TextDirection.rtl,
        header: (pdfContext) => pdfContext.pageNumber == 1
            ? pw.SizedBox.shrink()
            : _statementRunningHeader(
                centerName: centerName,
                person: person,
                statementNumber: statementNumber,
                pdfContext: pdfContext,
                font: font,
              ),
        footer: (pdfContext) => _statementFooter(
          centerName: centerName,
          pdfContext: pdfContext,
          font: font,
        ),
        build: (_) => [
          _statementTopAccentBar(),
          pw.SizedBox(height: 10),
          _statementHeaderBar(center, centerName, logo, font),
          pw.SizedBox(height: 10),
          pw.Container(height: .7, color: _lineStrong),
          pw.SizedBox(height: 10),
          _statementMetaSection(
            person: person,
            personType: personType,
            personPhone: personPhone,
            personAddress: personAddress,
            personNotes: personNotes,
            dateSpan: dateSpan,
            generatedLabel: generatedLabel,
            statementNumber: statementNumber,
            movementCount: rows.length,
            font: font,
          ),
          pw.SizedBox(height: 12),
          _statementKpiRow(totals, rows, font),
          pw.SizedBox(height: 12),
          _statementTable(rows, computedRows, invoiceItems, font),
          pw.SizedBox(height: 12),
          _statementBottomSummaryBar(totals, rows, font),
        ],
      ),
    );
    return doc.save();
  }

  static Future<void> showStatementPreview(
    BuildContext context,
    String person,
    List<Map<String, Object?>> rows, {
    int? personId,
    String personType = '',
    String personPhone = '',
    String personAddress = '',
    String personNotes = '',
    Map<String, Object?> center = const {},
    Map<int, List<Map<String, Object?>>> invoiceItems = const {},
  }) async {
    final bytes = await buildStatementPdf(
      person,
      rows,
      personId: personId,
      personType: personType,
      personPhone: personPhone,
      personAddress: personAddress,
      personNotes: personNotes,
      center: center,
      invoiceItems: invoiceItems,
    );
    if (!context.mounted) return;
    await _showPreview(
      context,
      bytes,
      'كشف-$person.pdf',
      'معاينة كشف الحساب • $person',
      pageFormat: PdfPageFormat.a4,
    );
  }

  static String _centerName(Map<String, Object?> center) {
    final configured = '${center['name'] ?? ''}'.trim();
    return configured.isEmpty ? 'إليون للمحاسبة' : configured;
  }

  static Future<pw.Widget?> _loadCenterLogo(Map<String, Object?> center) async {
    final imageData = '${center['logo_data'] ?? ''}'.trim();
    final path = '${center['logo'] ?? ''}'.trim();
    if (imageData.isNotEmpty) {
      try {
        return pw.Image(
          pw.MemoryImage(base64Decode(imageData)),
          width: 42,
          height: 42,
          fit: pw.BoxFit.contain,
        );
      } catch (_) {}
    } else if (path.isNotEmpty) {
      try {
        return pw.Image(
          pw.MemoryImage(await File(path).readAsBytes()),
          width: 42,
          height: 42,
          fit: pw.BoxFit.contain,
        );
      } catch (_) {}
    }
    return null;
  }

  static pw.Widget _statementTopAccentBar() => pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.SizedBox(
          width: _statementWidth,
          height: 4,
          child: pw.Row(
            children: [
              pw.Container(width: 145, height: 4, color: _amberAccent),
              pw.SizedBox(width: 5),
              pw.Expanded(child: pw.Container(height: 4, color: _teal)),
            ],
          ),
        ),
      );

  static pw.Widget _statementHeaderBar(
    Map<String, Object?> center,
    String centerName,
    pw.Widget? logo,
    pw.Font font,
  ) {
    final phone1 = '${center['phone1'] ?? ''}'.trim();
    final phone2 = '${center['phone2'] ?? ''}'.trim();
    final tax = '${center['tax'] ?? ''}'.trim();
    final services = '${center['services'] ?? ''}'.trim();
    final phones = [phone1, phone2].where((s) => s.isNotEmpty).join('  •  ');
    final infoLines = <String>[
      if (phones.isNotEmpty) phones,
      if (tax.isNotEmpty) 'الرقم الضريبي: $tax',
      if (services.isNotEmpty) services,
    ];

    final infoAlign = logo != null ? pw.TextAlign.right : pw.TextAlign.left;
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.SizedBox(
        width: _statementWidth,
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Expanded(
              flex: 5,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Text(
                    'كشف حساب تفصيلي',
                    textAlign: pw.TextAlign.right,
                    style: _ts(font, size: 20, color: _navy, bold: true),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              flex: 6,
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.end,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  if (logo != null) ...[
                    pw.Container(
                      padding: const pw.EdgeInsets.all(3),
                      decoration: pw.BoxDecoration(
                        color: PdfColors.white,
                        borderRadius: pw.BorderRadius.circular(5),
                        border: pw.Border.all(color: _line, width: .6),
                      ),
                      child: logo,
                    ),
                    pw.SizedBox(width: 10),
                  ],
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                      children: [
                        pw.Text(
                          centerName,
                          textAlign: infoAlign,
                          style:
                              _ts(font, size: 12.5, color: _navy, bold: true),
                        ),
                        if (phones.isNotEmpty) ...[
                          pw.SizedBox(height: 2),
                          pw.Directionality(
                            textDirection: pw.TextDirection.ltr,
                            child: pw.Text(
                              phones,
                              textAlign: infoAlign,
                              style: _ts(font, size: 7.8, color: _slate),
                            ),
                          ),
                        ],
                        for (final line
                            in infoLines.skip(phones.isNotEmpty ? 1 : 0)) ...[
                          pw.SizedBox(height: 1),
                          pw.Text(
                            line,
                            textAlign: infoAlign,
                            style: _ts(
                              font,
                              size: 7.8,
                              color: _slate,
                              lineSpacing: 1.35,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _statementMetaSection({
    required String person,
    required String personType,
    required String personPhone,
    required String personAddress,
    required String personNotes,
    required String? dateSpan,
    required String generatedLabel,
    required String statementNumber,
    required int movementCount,
    required pw.Font font,
  }) {
    final entityPrefix =
        personType.trim().isNotEmpty ? '${personType.trim()}: ' : 'الحساب: ';
    final contactParts = <String>[
      if (personPhone.trim().isNotEmpty) 'الهاتف: ${personPhone.trim()}',
      if (personAddress.trim().isNotEmpty) 'العنوان: ${personAddress.trim()}',
    ];

    pw.Widget metaLine(String label, String value, {bool ltrValue = false}) =>
        pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Row(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.Text(
                '$label: ',
                style: _ts(font, size: 8.5, color: _slate),
              ),
              pw.Directionality(
                textDirection:
                    ltrValue ? pw.TextDirection.ltr : pw.TextDirection.rtl,
                child: pw.Text(
                  value,
                  style: _ts(font, size: 8.5, color: _ink, bold: true),
                ),
              ),
            ],
          ),
        );

    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.SizedBox(
        width: _statementWidth,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(
              '$entityPrefix$person',
              textAlign: pw.TextAlign.right,
              style: _ts(font, size: 12, color: _navy, bold: true),
            ),
            if (contactParts.isNotEmpty) ...[
              pw.SizedBox(height: 2),
              pw.Text(
                contactParts.join('  •  '),
                textAlign: pw.TextAlign.right,
                style: _ts(font, size: 8.2, color: _slate),
              ),
            ],
            if (personNotes.trim().isNotEmpty) ...[
              pw.SizedBox(height: 2),
              pw.Text(
                'ملاحظات: ${personNotes.trim()}',
                textAlign: pw.TextAlign.right,
                style: _ts(font, size: 8, color: _muted),
              ),
            ],
            pw.SizedBox(height: 4),
            metaLine(
              'الفترة',
              dateSpan == null
                  ? 'كامل السجل حتى تاريخ الإصدار'
                  : '$dateSpan  (كامل السجل)',
            ),
            pw.SizedBox(height: 2),
            metaLine('تاريخ الإصدار', generatedLabel, ltrValue: true),
            pw.SizedBox(height: 2),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                metaLine('رقم الكشف', statementNumber, ltrValue: true),
                metaLine('عدد الحركات', '$movementCount'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static List<String> _displayCurrencies(
    Map<String, Map<String, double>> totals,
    List<Map<String, Object?>> rows, {
    bool includeBothBase = false,
  }) {
    final active = <String>{};
    for (final row in rows) {
      final currency = '${row['currency'] ?? 'SYP'}'.trim();
      if (currency.isNotEmpty) active.add(currency);
    }
    if (includeBothBase || active.isEmpty) {
      active.add('SYP');
      if (includeBothBase) active.add('USD');
    }
    return _orderedCurrencies(
      {
        for (final k in active)
          k: totals[k] ?? {'debit': 0, 'credit': 0, 'ending': 0}
      },
    );
  }

  static pw.Widget _statementKpiRow(
    Map<String, Map<String, double>> totals,
    List<Map<String, Object?>> rows,
    pw.Font font,
  ) {
    final openingCurrencies =
        _displayCurrencies(totals, rows, includeBothBase: true);
    final activeCurrencies = _displayCurrencies(totals, rows);

    pw.Widget kpiCard({
      required String title,
      required PdfColor headerBg,
      required PdfColor headerText,
      required PdfColor borderColor,
      required List<pw.Widget> bodyChildren,
    }) =>
        pw.Expanded(
          child: pw.Container(
            decoration: pw.BoxDecoration(
              color: PdfColors.white,
              borderRadius: pw.BorderRadius.circular(6),
              border: pw.Border.all(color: borderColor, width: .8),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Container(
                  padding:
                      const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: pw.BoxDecoration(
                    color: headerBg,
                    borderRadius: const pw.BorderRadius.only(
                      topLeft: pw.Radius.circular(5),
                      topRight: pw.Radius.circular(5),
                    ),
                  ),
                  child: pw.Text(
                    title,
                    textAlign: pw.TextAlign.center,
                    style: _ts(font, size: 9, color: headerText, bold: true),
                  ),
                ),
                pw.Container(
                  padding:
                      const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: bodyChildren,
                  ),
                ),
              ],
            ),
          ),
        );

    pw.Widget moneyLine(
      double value,
      String currency,
      PdfColor color, {
      double size = 9.5,
    }) =>
        pw.Directionality(
          textDirection: pw.TextDirection.ltr,
          child: pw.Text(
            _money(value, currency),
            textAlign: pw.TextAlign.center,
            style: _ts(font, size: size, color: color, bold: true),
          ),
        );

    final primaryEndingCurrency = activeCurrencies.first;
    final primaryEnding = totals[primaryEndingCurrency]?['ending'] ?? 0;

    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.SizedBox(
        width: _statementWidth,
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            kpiCard(
              title: 'الرصيد الافتتاحي',
              headerBg: _amberBg,
              headerText: _amber,
              borderColor: _amberBorder,
              bodyChildren: [
                for (var i = 0; i < openingCurrencies.length; i++) ...[
                  if (i > 0) pw.SizedBox(height: 3),
                  moneyLine(
                    0,
                    openingCurrencies[i],
                    i == 0 ? _amber : _ink,
                    size: 9.2,
                  ),
                ],
              ],
            ),
            pw.SizedBox(width: 8),
            kpiCard(
              title: 'إجمالي المدين',
              headerBg: _tealBg,
              headerText: _teal,
              borderColor: _tealBorder,
              bodyChildren: [
                for (var i = 0; i < activeCurrencies.length; i++) ...[
                  if (i > 0) pw.SizedBox(height: 3),
                  moneyLine(
                    totals[activeCurrencies[i]]?['debit'] ?? 0,
                    activeCurrencies[i],
                    _teal,
                    size: activeCurrencies.length > 1 ? 9 : 10,
                  ),
                ],
              ],
            ),
            pw.SizedBox(width: 8),
            kpiCard(
              title: 'إجمالي الدائن',
              headerBg: _surfaceAlt,
              headerText: _navy,
              borderColor: _lineStrong,
              bodyChildren: [
                for (var i = 0; i < activeCurrencies.length; i++) ...[
                  if (i > 0) pw.SizedBox(height: 3),
                  moneyLine(
                    totals[activeCurrencies[i]]?['credit'] ?? 0,
                    activeCurrencies[i],
                    _navy,
                    size: activeCurrencies.length > 1 ? 9 : 10,
                  ),
                ],
              ],
            ),
            pw.SizedBox(width: 8),
            kpiCard(
              title: 'الرصيد الختامي الحالي',
              headerBg: _navy,
              headerText: PdfColors.white,
              borderColor: _navy,
              bodyChildren: [
                for (var i = 0; i < activeCurrencies.length; i++) ...[
                  if (i > 0) pw.SizedBox(height: 3),
                  moneyLine(
                    totals[activeCurrencies[i]]?['ending'] ?? 0,
                    activeCurrencies[i],
                    _amberAccent,
                    size: activeCurrencies.length > 1 ? 9 : 10,
                  ),
                ],
                pw.SizedBox(height: 5),
                pw.Center(
                  child: pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                        horizontal: 7, vertical: 2),
                    decoration: pw.BoxDecoration(
                      color: _surface,
                      borderRadius: pw.BorderRadius.circular(3),
                      border: pw.Border.all(color: _lineStrong, width: .5),
                    ),
                    child: pw.Text(
                      activeCurrencies.length == 1
                          ? _balanceDirectionLabel(primaryEnding)
                          : 'حسب العملة',
                      textAlign: pw.TextAlign.center,
                      style: _ts(font, size: 7.2, color: _slate, bold: true),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _statementRunningHeader({
    required String centerName,
    required String person,
    required String statementNumber,
    required pw.Context pdfContext,
    required pw.Font font,
  }) =>
      pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 8),
        padding: const pw.EdgeInsets.only(bottom: 5),
        decoration: const pw.BoxDecoration(
          border:
              pw.Border(bottom: pw.BorderSide(color: _lineStrong, width: .7)),
        ),
        child: pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '$centerName  •  كشف حساب: $person ($statementNumber)',
                style: _ts(font, size: 8, color: _navy, bold: true),
              ),
              pw.Text(
                'صفحة ${pdfContext.pageNumber} من ${pdfContext.pagesCount}',
                style: _ts(font, size: 8, color: _muted),
              ),
            ],
          ),
        ),
      );

  static pw.Widget _statementFooter({
    required String centerName,
    required pw.Context pdfContext,
    required pw.Font font,
  }) =>
      pw.Container(
        margin: const pw.EdgeInsets.only(top: 6),
        padding: const pw.EdgeInsets.only(top: 6),
        decoration: const pw.BoxDecoration(
          border: pw.Border(top: pw.BorderSide(color: _lineStrong, width: .7)),
        ),
        child: pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'توقيع المحاسب والمراجعة / ختم الشركة',
                style: _ts(font, size: 8, color: _slate),
              ),
              pw.Text(
                'تم إنشاؤه عبر نظام $centerName  •  صفحة ${pdfContext.pageNumber} من ${pdfContext.pagesCount}',
                style: _ts(font, size: 8, color: _slate, bold: true),
              ),
            ],
          ),
        ),
      );

  static List<_ComputedStatementRow> _computeStatementRows(
    List<Map<String, Object?>> rows,
  ) {
    final balances = <String, double>{};
    return rows.map((r) {
      final currency = '${r['currency'] ?? 'SYP'}'.trim().isEmpty
          ? 'SYP'
          : '${r['currency']}'.trim();
      final signed = (r['balance_delta'] as num?)?.toDouble() ?? 0;
      final cumulative = (balances[currency] ?? 0) + signed;
      balances[currency] = cumulative;
      return _ComputedStatementRow(
        currency: currency,
        signedDelta: signed,
        cumulativeBalance: cumulative,
      );
    }).toList();
  }

  static Map<String, Map<String, double>> _statementTotals(
    List<Map<String, Object?>> rows,
  ) {
    final result = <String, Map<String, double>>{
      'SYP': {'debit': 0.0, 'credit': 0.0, 'ending': 0.0},
      'USD': {'debit': 0.0, 'credit': 0.0, 'ending': 0.0},
    };
    for (final row in rows) {
      final currency = '${row['currency'] ?? 'SYP'}'.trim().isEmpty
          ? 'SYP'
          : '${row['currency']}'.trim();
      final delta = (row['balance_delta'] as num?)?.toDouble() ?? 0;
      final bucket = result.putIfAbsent(
        currency,
        () => {'debit': 0.0, 'credit': 0.0, 'ending': 0.0},
      );
      if (delta > 0) bucket['debit'] = bucket['debit']! + delta;
      if (delta < 0) bucket['credit'] = bucket['credit']! + delta.abs();
      bucket['ending'] = bucket['ending']! + delta;
    }
    return result;
  }

  static List<String> _orderedCurrencies(
      Map<String, Map<String, double>> totals) {
    final ordered = <String>[
      if (totals.containsKey('SYP')) 'SYP',
      if (totals.containsKey('USD')) 'USD',
      for (final key in totals.keys)
        if (key != 'SYP' && key != 'USD') key,
    ];
    return ordered;
  }

  static String? _statementDateSpan(List<Map<String, Object?>> rows) {
    DateTime? firstDate;
    DateTime? lastDate;
    for (final row in rows) {
      final parsed = DateTime.tryParse('${row['created_at'] ?? ''}');
      if (parsed == null) continue;
      if (firstDate == null || parsed.isBefore(firstDate)) firstDate = parsed;
      if (lastDate == null || parsed.isAfter(lastDate)) lastDate = parsed;
    }
    if (firstDate == null || lastDate == null) return null;
    final from = _dateLabel(firstDate);
    final to = _dateLabel(lastDate);
    return from == to ? from : '$from  ->  $to';
  }

  static (String date, String time) _dateTimeParts(Object? value) {
    final date = DateTime.tryParse('${value ?? ''}');
    if (date == null) {
      final raw = '${value ?? '—'}'.trim();
      return (raw.isEmpty ? '—' : raw, '');
    }
    return (_dateLabel(date), _timeLabel(date));
  }

  static String _dateLabel(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static String _dateOnly(Object? value) {
    if (value is DateTime) return _dateLabel(value);
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return '—';
    final prefix = RegExp(r'^(\d{4}-\d{2}-\d{2})').firstMatch(raw)?.group(1);
    if (prefix != null) {
      final parsedPrefix = DateTime.tryParse(prefix);
      if (parsedPrefix != null) return _dateLabel(parsedPrefix);
    }
    final parsed = DateTime.tryParse(raw);
    return parsed == null ? '—' : _dateLabel(parsed);
  }

  static double _safeDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(
          '${value ?? ''}'.trim().replaceAll(',', ''),
        ) ??
        0;
  }

  static String _timeLabel(DateTime date) =>
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

  static String _formatNumber(
    num value, {
    int minDecimals = 2,
    int maxDecimals = 4,
  }) {
    final doubleVal = value.toDouble();
    final isNegative = doubleVal < -0.0000001;
    final absVal = doubleVal.abs();
    final fixed = absVal.toStringAsFixed(maxDecimals);
    final parts = fixed.split('.');
    final intDigits = parts[0];
    final decDigits = parts.length > 1 ? parts[1] : '';

    final buffer = StringBuffer();
    for (var i = 0; i < intDigits.length; i++) {
      final fromRight = intDigits.length - i;
      if (i > 0 && fromRight % 3 == 0) {
        buffer.write(',');
      }
      buffer.write(intDigits[i]);
    }

    var trimmedDec = decDigits;
    while (trimmedDec.length > minDecimals && trimmedDec.endsWith('0')) {
      trimmedDec = trimmedDec.substring(0, trimmedDec.length - 1);
    }

    final sign = isNegative ? '-' : '';
    return trimmedDec.isEmpty ? '$sign$buffer' : '$sign$buffer.$trimmedDec';
  }

  static String _money(double value, String currency) =>
      '${_formatNumber(value, minDecimals: 2, maxDecimals: 4)} $currency';

  static String _balanceDirectionLabel(double value) {
    if (value > 0.000001) return 'عليه (مدين)';
    if (value < -0.000001) return 'له (دائن)';
    return 'متوازن';
  }

  static String _walletLabel(String code) => switch (code) {
        'GENERAL_SYP' => 'عام • ليرة سورية',
        'GENERAL_USD' => 'عام • دولار',
        'SHAM_SYP' => 'شام كاش • ليرة سورية',
        'SHAM_USD' => 'شام كاش • دولار',
        _ => code,
      };

  static pw.Widget _movementBadgeLabel(String label, String value, pw.Font font,
          {bool strong = false}) =>
      pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Row(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.Text(
              '$label: ',
              style: _ts(font, size: 7.4, color: _slate),
            ),
            pw.Directionality(
              textDirection: pw.TextDirection.ltr,
              child: pw.Text(
                value,
                style: _ts(
                  font,
                  size: 7.6,
                  color: strong ? _navy : _ink,
                  bold: true,
                ),
              ),
            ),
          ],
        ),
      );

  static String _warehouseTypeLabel(Object? value) {
    final type = value is String ? value.trim() : '';
    return type.isEmpty ? '—' : type;
  }

  static pw.Widget _invoiceItemLine(
    Map<String, Object?> item,
    String currency,
    pw.Font font,
  ) {
    final warehouseType = _warehouseTypeLabel(item['warehouse_type']);
    final title = 'نوع المادة: $warehouseType';
    final unit = '${item['unit'] ?? 'لتر'}'.trim();
    final qty = _formatNumber((item['quantity'] as num?) ?? 0,
        minDecimals: 0, maxDecimals: 4);
    final unitPrice =
        _money(((item['unit_price'] as num?) ?? 0).toDouble(), currency);
    final lineTotal =
        _money(((item['line_total'] as num?) ?? 0).toDouble(), currency);

    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 3),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Text(
            '• $title',
            textAlign: pw.TextAlign.right,
            style: _ts(font, size: 7.8, color: _ink, bold: true),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.only(right: 8, top: 1),
            child: pw.Directionality(
              textDirection: pw.TextDirection.rtl,
              child: pw.Wrap(
                alignment: pw.WrapAlignment.start,
                crossAxisAlignment: pw.WrapCrossAlignment.center,
                spacing: 3,
                runSpacing: 2,
                children: [
                  pw.Directionality(
                    textDirection: pw.TextDirection.ltr,
                    child: pw.Text(qty,
                        style: _ts(font, size: 7.3, color: _slate)),
                  ),
                  pw.Text(unit, style: _ts(font, size: 7.3, color: _slate)),
                  pw.Directionality(
                    textDirection: pw.TextDirection.ltr,
                    child: pw.Text('x',
                        style: _ts(font, size: 7.3, color: _slate, bold: true)),
                  ),
                  pw.Directionality(
                    textDirection: pw.TextDirection.ltr,
                    child: pw.Text(unitPrice,
                        style: _ts(font, size: 7.3, color: _slate)),
                  ),
                  pw.Directionality(
                    textDirection: pw.TextDirection.ltr,
                    child: pw.Text('=',
                        style: _ts(font, size: 7.3, color: _slate)),
                  ),
                  pw.Directionality(
                    textDirection: pw.TextDirection.ltr,
                    child: pw.Text(
                      lineTotal,
                      style: _ts(font, size: 7.5, color: _navy, bold: true),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _movementDescription(
    Map<String, Object?> row,
    List<Map<String, Object?>> itemSlice,
    pw.Font font, {
    bool isContinuation = false,
  }) {
    final children = <pw.Widget>[];
    final currency = '${row['currency'] ?? 'SYP'}'.trim().isEmpty
        ? 'SYP'
        : '${row['currency']}'.trim();

    if (row['invoice_id'] != null) {
      final invoiceNote = ReportDate.cleanNoteTimestamps(row['notes']).trim();
      if (!isContinuation && invoiceNote.isNotEmpty) {
        children.add(pw.Text('ملاحظات: $invoiceNote', textAlign: pw.TextAlign.right,
            style: _ts(font, size: 8, color: _ink, lineSpacing: 1.4)));
        children.add(pw.SizedBox(height: 3));
      }
      if (isContinuation) {
        children.add(
          pw.Text(
            'تابع بنود الفاتورة رقم #${row['invoice_id']}',
            textAlign: pw.TextAlign.right,
            style: _ts(font, size: 7.6, color: _muted, bold: true),
          ),
        );
        children.add(pw.SizedBox(height: 3));
      }
      for (final item in itemSlice) {
        children.add(_invoiceItemLine(item, currency, font));
      }
      if (!isContinuation) {
        if (itemSlice.isNotEmpty) {
          children.add(pw.SizedBox(height: 2));
          children.add(pw.Container(height: .5, color: _line));
          children.add(pw.SizedBox(height: 3));
        }
        final total = ((row['invoice_total'] as num?) ?? 0).toDouble();
        final paid = ((row['invoice_paid'] as num?) ?? 0).toDouble();
        final remaining = ((row['invoice_remaining'] as num?) ?? 0).toDouble();
        final discount = ((row['invoice_discount'] as num?) ?? 0).toDouble();
        final summaryItems = <pw.Widget>[
          _movementBadgeLabel('إجمالي الفاتورة', _money(total, currency), font,
              strong: true),
          _movementBadgeLabel('المسدد', _money(paid, currency), font),
          _movementBadgeLabel('المتبقي', _money(remaining, currency), font,
              strong: remaining > 0),
          if (discount > 0)
            _movementBadgeLabel('الخصم', _money(discount, currency), font),
        ];
        children.add(
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Wrap(
              alignment: pw.WrapAlignment.start,
              spacing: 6,
              runSpacing: 2,
              children: summaryItems,
            ),
          ),
        );
        final paymentText = '${row['payment_details'] ?? ''}'.trim();
        if (paymentText.isNotEmpty) {
          for (final rawLine in paymentText.split('\n')) {
            final payment = rawLine.trim();
            if (payment.isEmpty) continue;
            final parts = payment.split(' • ');
            final wallet = _walletLabel(parts.first.trim());
            final detail = parts.skip(1).join(' • ').trim();
            children.add(pw.SizedBox(height: 2));
            children.add(
              pw.Container(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: pw.BoxDecoration(
                  color: _surfaceAlt,
                  borderRadius: pw.BorderRadius.circular(3),
                ),
                child: pw.Directionality(
                  textDirection: pw.TextDirection.rtl,
                  child: pw.Text(
                    detail.isEmpty ? wallet : '$wallet  •  $detail',
                    textAlign: pw.TextAlign.right,
                    style:
                        _ts(font, size: 7.2, color: _slate, lineSpacing: 1.3),
                  ),
                ),
              ),
            );
          }
        } else if (remaining <= 0.000001 && paid > 0) {
          children.add(pw.SizedBox(height: 2));
          children.add(
            pw.Text(
              'نقدي',
              textAlign: pw.TextAlign.right,
              style: _ts(font, size: 7.3, color: _muted),
            ),
          );
        }
      }
    } else if (row['voucher_id'] != null) {
      final originalCurrency = '${row['voucher_currency'] ?? currency}'.trim();
      final note = ReportDate.cleanNoteTimestamps(row['voucher_note']).trim();
      final extraNotes = ReportDate.cleanNoteTimestamps(row['notes']).trim();
      if (note.isNotEmpty) {
        children.add(
          pw.Text(
            note,
            textAlign: pw.TextAlign.right,
            style: _ts(font, size: 8, color: _ink, lineSpacing: 1.4),
          ),
        );
      }
      if (extraNotes.isNotEmpty) {
        children.add(pw.Text('ملاحظات: $extraNotes', textAlign: pw.TextAlign.right,
            style: _ts(font, size: 8, color: _ink, lineSpacing: 1.4)));
      }
      final amount = row['voucher_amount'] as num?;
      final rate = row['voucher_exchange_rate'] as num?;
      final voucherDetails = <pw.Widget>[
        if (amount != null && (rate != null || note.isEmpty))
          _movementBadgeLabel(
            'مبلغ السند',
            _money(amount.toDouble(), originalCurrency),
            font,
          ),
        if (rate != null) ...[
          _movementBadgeLabel(
            'سعر الصرف',
            _formatNumber(rate, minDecimals: 0, maxDecimals: 4),
            font,
          ),
          _movementBadgeLabel(
            'المعادل',
            _money(((row['amount'] as num?) ?? 0).toDouble(), currency),
            font,
            strong: true,
          ),
        ],
      ];
      if (voucherDetails.isNotEmpty) {
        if (note.isNotEmpty) children.add(pw.SizedBox(height: 3));
        children.add(
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Wrap(
              alignment: pw.WrapAlignment.start,
              spacing: 6,
              runSpacing: 2,
              children: voucherDetails,
            ),
          ),
        );
      }
      if (children.isEmpty) {
        children.add(
          pw.Text(
            '${row['kind'] ?? 'سند'}',
            textAlign: pw.TextAlign.right,
            style: _ts(font, size: 8, color: _slate),
          ),
        );
      }
    } else {
      final memo = '${row['memo'] ?? ''}'.trim();
      children.add(
        pw.Text(
          memo.isEmpty ? '—' : memo,
          textAlign: pw.TextAlign.right,
          style: _ts(font, size: 8, color: _ink, lineSpacing: 1.4),
        ),
      );
    }

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: children,
    );
  }

  static pw.Widget _kindBadge(String kind, pw.Font font) {
    final isVoucher = kind.contains('قبض') || kind.contains('دفع');
    final isReturn = kind.contains('مرتجع') || kind.contains('سماح');
    final isInvoice = kind.contains('بيع') || kind.contains('توريد');
    final bgColor = isReturn
        ? PdfColor.fromHex('#FEF2F2')
        : isVoucher
            ? _amberBg
            : isInvoice
                ? _tealBg
                : _surfaceAlt;
    final borderColor = isReturn
        ? PdfColor.fromHex('#FECACA')
        : isVoucher
            ? _amberBorder
            : isInvoice
                ? _tealBorder
                : _lineStrong;
    final textColor = isReturn
        ? PdfColor.fromHex('#B91C1C')
        : isVoucher
            ? _amber
            : isInvoice
                ? _teal
                : _slate;
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      decoration: pw.BoxDecoration(
        color: bgColor,
        borderRadius: pw.BorderRadius.circular(4),
        border: pw.Border.all(color: borderColor, width: .6),
      ),
      child: pw.Text(
        kind.isEmpty ? '—' : kind,
        textAlign: pw.TextAlign.center,
        style: _ts(font, size: 7.5, color: textColor, bold: true),
      ),
    );
  }

  static pw.Widget _statementTable(
    List<Map<String, Object?>> rows,
    List<_ComputedStatementRow> computedRows,
    Map<int, List<Map<String, Object?>>> items,
    pw.Font font,
  ) {
    pw.Widget headerCell(String title) => pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          alignment: pw.Alignment.center,
          child: pw.Text(
            title,
            textAlign: pw.TextAlign.center,
            style: _ts(font, size: 8.3, color: PdfColors.white, bold: true),
          ),
        );

    pw.Widget moneyCell(
      double? value,
      String currency,
      pw.Font font, {
      PdfColor color = _ink,
      bool bold = true,
    }) {
      if (value == null) {
        return pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 7),
          alignment: pw.Alignment.center,
          child: pw.Text('—',
              textAlign: pw.TextAlign.center,
              style: _ts(font, size: 8.5, color: _muted)),
        );
      }
      return pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        alignment: pw.Alignment.center,
        child: pw.Column(
          mainAxisSize: pw.MainAxisSize.min,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Directionality(
              textDirection: pw.TextDirection.ltr,
              child: pw.Text(
                _formatNumber(value, minDecimals: 2, maxDecimals: 4),
                textAlign: pw.TextAlign.center,
                style: _ts(font, size: 8, color: color, bold: bold),
              ),
            ),
            pw.Directionality(
              textDirection: pw.TextDirection.ltr,
              child: pw.Text(
                currency,
                textAlign: pw.TextAlign.center,
                style: _ts(font,
                    size: 7.2, color: bold ? color : _muted, bold: bold),
              ),
            ),
          ],
        ),
      );
    }

    String movementNumberLabel(Map<String, Object?> row) {
      if (row['invoice_id'] != null) return 'فاتورة رقم\n#${row['invoice_id']}';
      if (row['voucher_id'] != null) {
        final kind = '${row['kind'] ?? ''}'.trim();
        final prefix =
            kind.isEmpty || kind == 'ديون قديمة' ? 'سند' : 'سند $kind';
        return '$prefix\nرقم ${row['voucher_id']}';
      }
      return '—';
    }

    final tableRows = <pw.TableRow>[
      pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(color: _navy),
        verticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [
          headerCell('الرصيد\nالتراكمي'),
          headerCell('دائن (له)'),
          headerCell('مدين\n(عليه)'),
          headerCell('النوع'),
          headerCell('البيان والبنود'),
          headerCell('رقم الحركة'),
          headerCell('التاريخ\nوالوقت'),
        ],
      ),
    ];

    if (rows.isEmpty) {
      tableRows.add(
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: _surface),
          children: [
            for (var c = 0; c < 7; c++)
              c == 4
                  ? pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                          horizontal: 8, vertical: 18),
                      alignment: pw.Alignment.center,
                      child: pw.Text(
                        'لا توجد حركات مالية مسجلة لهذا الحساب حتى تاريخ الإصدار.',
                        textAlign: pw.TextAlign.center,
                        style: _ts(font, size: 8.8, color: _muted),
                      ),
                    )
                  : pw.SizedBox(height: 18),
          ],
        ),
      );
    } else {
      const maxItemsPerRow = 12;
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        final computed = computedRows[i];
        final rowBg = i.isOdd ? _surface : PdfColors.white;
        final (dateStr, timeStr) = _dateTimeParts(row['created_at']);
        final signed = computed.signedDelta;
        final currency = computed.currency;
        final cumulative = computed.cumulativeBalance;
        final invoiceId = row['invoice_id'];
        final allItems = invoiceId is int
            ? (items[invoiceId] ?? const <Map<String, Object?>>[])
            : const <Map<String, Object?>>[];

        final slices = <List<Map<String, Object?>>>[];
        if (allItems.length <= maxItemsPerRow) {
          slices.add(allItems);
        } else {
          for (var offset = 0;
              offset < allItems.length;
              offset += maxItemsPerRow) {
            final end = offset + maxItemsPerRow;
            slices.add(allItems.sublist(
                offset, end > allItems.length ? allItems.length : end));
          }
        }

        for (var sIdx = 0; sIdx < slices.length; sIdx++) {
          final isContinuation = sIdx > 0;
          tableRows.add(
            pw.TableRow(
              decoration: pw.BoxDecoration(color: rowBg),
              verticalAlignment: pw.TableCellVerticalAlignment.middle,
              children: [
                // 0: الرصيد التراكمي
                isContinuation
                    ? pw.SizedBox.shrink()
                    : moneyCell(cumulative, currency, font, color: _navy),
                // 1: دائن (له)
                isContinuation
                    ? pw.SizedBox.shrink()
                    : moneyCell(
                        signed < 0 ? -signed : null,
                        currency,
                        font,
                        color: _ink,
                        bold: false,
                      ),
                // 2: مدين (عليه)
                isContinuation
                    ? pw.SizedBox.shrink()
                    : moneyCell(
                        signed > 0 ? signed : null,
                        currency,
                        font,
                        color: _ink,
                        bold: false,
                      ),
                // 3: النوع
                isContinuation
                    ? pw.SizedBox.shrink()
                    : pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                            horizontal: 4, vertical: 7),
                        alignment: pw.Alignment.center,
                        child: _kindBadge('${row['kind'] ?? ''}', font),
                      ),
                // 4: البيان والبنود
                pw.Container(
                  padding:
                      const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 7),
                  alignment: pw.Alignment.centerRight,
                  child: _movementDescription(
                    row,
                    slices[sIdx],
                    font,
                    isContinuation: isContinuation,
                  ),
                ),
                // 5: رقم الحركة
                pw.Container(
                  padding:
                      const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 7),
                  alignment: pw.Alignment.center,
                  child: pw.Text(
                    isContinuation
                        ? 'تابع\n#$invoiceId'
                        : movementNumberLabel(row),
                    textAlign: pw.TextAlign.center,
                    style: _ts(
                      font,
                      size: 7.8,
                      color: isContinuation ? _muted : _navy,
                      bold: true,
                      lineSpacing: 1.3,
                    ),
                  ),
                ),
                // 6: التاريخ والوقت
                isContinuation
                    ? pw.SizedBox.shrink()
                    : pw.Container(
                        padding: const pw.EdgeInsets.symmetric(
                            horizontal: 4, vertical: 7),
                        alignment: pw.Alignment.center,
                        child: pw.Column(
                          mainAxisSize: pw.MainAxisSize.min,
                          crossAxisAlignment: pw.CrossAxisAlignment.center,
                          children: [
                            pw.Directionality(
                              textDirection: pw.TextDirection.ltr,
                              child: pw.Text(
                                dateStr,
                                textAlign: pw.TextAlign.center,
                                style: _ts(font,
                                    size: 7.6, color: _ink, bold: true),
                              ),
                            ),
                            if (timeStr.isNotEmpty) ...[
                              pw.SizedBox(height: 1),
                              pw.Directionality(
                                textDirection: pw.TextDirection.ltr,
                                child: pw.Text(
                                  timeStr,
                                  textAlign: pw.TextAlign.center,
                                  style: _ts(font, size: 7.2, color: _muted),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
              ],
            ),
          );
        }
      }
    }

    return pw.SizedBox(
      width: _statementWidth,
      child: pw.Table(
        border: pw.TableBorder.all(color: _lineStrong, width: .6),
        defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
        columnWidths: {
          for (var i = 0; i < _statementColumnWidths.length; i++)
            i: pw.FixedColumnWidth(_statementColumnWidths[i]),
        },
        children: tableRows,
      ),
    );
  }

  static pw.Widget _statementBottomSummaryBar(
    Map<String, Map<String, double>> totals,
    List<Map<String, Object?>> rows,
    pw.Font font,
  ) {
    final activeCurrencies = _displayCurrencies(totals, rows);

    pw.Widget summaryMetric(String label, String value, pw.Font font,
            {String? suffix}) =>
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Text(
                label,
                textAlign: pw.TextAlign.center,
                style: _ts(font, size: 8.5, color: _navy, bold: true),
              ),
              pw.SizedBox(height: 3),
              pw.Directionality(
                textDirection: pw.TextDirection.rtl,
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  children: [
                    pw.Directionality(
                      textDirection: pw.TextDirection.ltr,
                      child: pw.Text(
                        value,
                        style: _ts(font, size: 10, color: _navy, bold: true),
                      ),
                    ),
                    if (suffix != null) ...[
                      pw.SizedBox(width: 4),
                      pw.Text(
                        suffix,
                        style: _ts(font, size: 8.5, color: _ink, bold: true),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );

    return pw.Container(
      width: _statementWidth,
      decoration: pw.BoxDecoration(
        color: _surfaceAlt,
        borderRadius: pw.BorderRadius.circular(6),
        border: pw.Border.all(color: _lineStrong, width: .8),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Container(
            height: 6,
            decoration: const pw.BoxDecoration(
              color: _navy,
              borderRadius: pw.BorderRadius.only(
                topLeft: pw.Radius.circular(5),
                topRight: pw.Radius.circular(5),
              ),
            ),
          ),
          for (var i = 0; i < activeCurrencies.length; i++) ...[
            if (i > 0) pw.Container(height: .6, color: _lineStrong),
            pw.Padding(
              padding:
                  const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: pw.Directionality(
                textDirection: pw.TextDirection.rtl,
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    summaryMetric(
                      'مجموع مدين:',
                      _money(totals[activeCurrencies[i]]?['debit'] ?? 0,
                          activeCurrencies[i]),
                      font,
                    ),
                    pw.Container(width: .7, height: 24, color: _lineStrong),
                    summaryMetric(
                      'مجموع دائن:',
                      _money(totals[activeCurrencies[i]]?['credit'] ?? 0,
                          activeCurrencies[i]),
                      font,
                    ),
                    pw.Container(width: .7, height: 24, color: _lineStrong),
                    summaryMetric(
                      'صافي الرصيد الحالي:',
                      _money(totals[activeCurrencies[i]]?['ending'] ?? 0,
                          activeCurrencies[i]),
                      font,
                      suffix:
                          '(${_balanceDirectionLabel(totals[activeCurrencies[i]]?['ending'] ?? 0)})',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static Future<void> showMtnVehiclePreview(
      BuildContext context,
      Map<String, Object?> vehicle,
      Map<String, Object?> stats,
      List<Map<String, Object?>> jobs,
      List<Map<String, Object?>> refuels,
      List<Map<String, Object?>> stock,
      List<Map<String, Object?>> expenses,
      {Map<String, Object?> center = const {}}) async {
    final font = await _font(),
        doc = pw.Document(),
        header = await _centerHeader(center, font);
    final refuelsByJob = <int, List<Map<String, Object?>>>{};
    for (final refuel in refuels) {
      final jobId = refuel['job_id'];
      if (jobId is int) refuelsByJob.putIfAbsent(jobId, () => []).add(refuel);
    }
    String refuelsForJob(Object? jobId) {
      final linked = refuelsByJob[jobId] ?? const <Map<String, Object?>>[];
      if (linked.isEmpty) return '—';
      return linked
          .map((r) => '${r['refuel_date'] ?? ''} • ${r['quantity'] ?? 0}')
          .join('\n');
    }

    pw.Widget table(List<String> headers, List<List<Object?>> data) =>
        pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Table.fromTextArray(
              headers: headers,
              data: data,
              headerStyle: pw.TextStyle(
                  font: font,
                  fontSize: 8,
                  color: PdfColors.white,
                  fontWeight: pw.FontWeight.bold,
                  letterSpacing: 0,
                  fontFallback: _fallback),
              headerDecoration:
                  const pw.BoxDecoration(color: PdfColor.fromInt(0xff176B87)),
              cellStyle: pw.TextStyle(
                  font: font,
                  fontSize: 8,
                  letterSpacing: 0,
                  fontFallback: _fallback),
              cellAlignment: pw.Alignment.centerRight,
              border: pw.TableBorder(
                  horizontalInside: pw.BorderSide(
                      color: PdfColor.fromHex('#DCE5EB'), width: .5)),
            ));
    final weekday = (String value) {
      final day = DateTime.tryParse(value)?.weekday;
      return switch (day) {
        1 => 'الاثنين',
        2 => 'الثلاثاء',
        3 => 'الأربعاء',
        4 => 'الخميس',
        5 => 'الجمعة',
        6 => 'السبت',
        7 => 'الأحد',
        _ => ''
      };
    };
    doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        theme: pw.ThemeData.withFont(base: font),
        textDirection: pw.TextDirection.rtl,
        footer: (_) => _centerFooter(center, font),
        build: (_) => [
              ...header,
              pw.Text(
                  'تقرير السيارة • ${vehicle['name']} • ${vehicle['plate'] ?? ''}',
                  style: pw.TextStyle(
                      font: font,
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 0,
                      fontFallback: _fallback)),
              pw.Text(
                  'الموديل: ${vehicle['model'] ?? ''} • اللون: ${vehicle['color'] ?? ''} • ${vehicle['notes'] ?? ''}',
                  style: pw.TextStyle(
                      font: font,
                      fontSize: 9,
                      letterSpacing: 0,
                      fontFallback: _fallback)),
              pw.SizedBox(height: 8),
              table([
                'عدد الرحلات',
                'إجمالي كمية المهمة',
                'إجمالي الدبو',
                'مصاريف ل.س',
                'مصاريف USD',
                'نسبة آخر توزيع',
                'حصة آخر توزيع'
              ], [
                [
                  stats['trip_count'] ?? 0,
                  stats['task_total'] ?? 0,
                  stats['dabo_total'] ?? 0,
                  stats['expenses_syp'] ?? 0,
                  stats['expenses_usd'] ?? 0,
                  '${stats['last_ratio'] ?? 0}%',
                  '${stats['last_share'] ?? 0}'
                ]
              ]),
              pw.SizedBox(height: 12),
              pw.Text('سجلات المهمات',
                  style: pw.TextStyle(
                      font: font,
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 0,
                      fontFallback: _fallback)),
              table(
                  [
                    'التاريخ',
                    'اليوم',
                    'السائق',
                    'المعاون',
                    'كمية المهمة',
                    'كمية الدبو',
                    'التعبئة',
                    'المحاسبة'
                  ],
                  jobs
                      .map((j) => [
                            j['job_date'] ?? '',
                            weekday('${j['job_date']}'),
                            j['driver_name'] ?? '',
                            j['assistant_name'] ?? '',
                            j['task_qty'] ?? 0,
                            j['actual_dabol_qty'] ?? 0,
                            refuelsForJob(j['id']),
                            j['settled'] == 1 ? 'محاسَب' : 'غير محاسَب',
                          ])
                      .toList()),
              pw.SizedBox(height: 12),
              pw.Text('إيرادات المخزون المرتبطة بالمهمات',
                  style: pw.TextStyle(
                      font: font,
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 0,
                      fontFallback: _fallback)),
              table(
                  ['المهمة', 'المادة / المستودع', 'الكمية', 'التاريخ'],
                  stock
                      .map((x) => [
                            x['job_id'] ?? '',
                            '${x['product_name'] ?? ''} / ${x['warehouse_name'] ?? ''}',
                            x['quantity'] ?? 0,
                            x['created_at'] ?? ''
                          ])
                      .toList()),
              pw.SizedBox(height: 12),
              pw.Text('مصاريف السيارة',
                  style: pw.TextStyle(
                      font: font,
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 0,
                      fontFallback: _fallback)),
              table(
                  ['التاريخ', 'السبب', 'المبلغ', 'الصندوق'],
                  expenses
                      .map((x) => [
                            x['created_at'] ?? '',
                            x['memo'] ?? '',
                            '${x['amount'] ?? 0} ${x['currency'] ?? ''}',
                            x['cashbox'] ?? ''
                          ])
                      .toList()),
            ]));
    await _showPreview(
        context,
        await doc.save(),
        'تقرير-سيارة-${vehicle['name']}.pdf',
        'تقرير السيارة • ${vehicle['name']}');
  }

  static Future<void> showMtnBalancePreview(
    BuildContext context,
    List<Map<String, Object?>> movements,
    String from,
    String to, {
    Map<String, Object?> center = const {},
  }) async {
    final font = await _font();
    final doc = pw.Document();
    final header = await _centerHeader(center, font);
    final rows = movements.map((movement) {
      final type = '${movement['movement_type'] ?? ''}';
      final positive = type == 'topup' ||
          type == 'تعبئة رصيد' ||
          type == 'mtn_return' ||
          type == 'فاتورة إرجاع MTN';
      final amount = _safeDouble(movement['amount']);
      return <String>[
        _dateOnly(movement['occurred_at']),
        '${movement['driver_name'] ?? '—'} • ${movement['vehicle_name'] ?? '—'}',
        type,
        '${positive ? '+' : '-'}${amount.toStringAsFixed(2)} ${movement['currency'] ?? 'SYP'}',
        '${movement['notes'] ?? ''}',
      ];
    }).toList();
    double total(String currency) => movements.fold<double>(0, (sum, row) {
          if ('${row['currency']}' != currency) return sum;
          final type = '${row['movement_type'] ?? ''}';
          final amount = _safeDouble(row['amount']);
          return sum +
              ((type == 'topup' ||
                      type == 'تعبئة رصيد' ||
                      type == 'mtn_return' ||
                      type == 'فاتورة إرجاع MTN')
                  ? amount
                  : -amount);
        });
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: pw.TextDirection.rtl,
      theme: pw.ThemeData.withFont(base: font),
      header: (_) => pw.Column(children: [
        ...header,
        pw.Text('ام تي ان فواتير • تقرير الحركات',
            style: _ts(font, size: 15, bold: true)),
        pw.Text('من $from إلى $to', style: _ts(font, size: 10)),
      ]),
      footer: (_) => _centerFooter(center, font),
      build: (_) => [
        pw.SizedBox(height: 10),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceAround, children: [
          pw.Text('صافي رصيد التقرير: ${total('SYP').toStringAsFixed(2)} ل.س',
              style: _ts(font, bold: true)),
          pw.Text('${total('USD').toStringAsFixed(2)} USD',
              style: _ts(font, bold: true)),
        ]),
        pw.SizedBox(height: 12),
        pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Table.fromTextArray(
            headers: const [
              'التاريخ',
              'السائق • المركبة',
              'الحركة',
              'القيمة',
              'البيان'
            ],
            data: rows,
            headerStyle: pw.TextStyle(
                font: font,
                fontSize: 8,
                color: PdfColors.white,
                fontWeight: pw.FontWeight.bold,
                fontFallback: _fallback),
            headerDecoration:
                const pw.BoxDecoration(color: PdfColor.fromInt(0xff176B87)),
            cellStyle:
                pw.TextStyle(font: font, fontSize: 8, fontFallback: _fallback),
            cellAlignment: pw.Alignment.centerRight,
            border: pw.TableBorder.all(
                color: const PdfColor.fromInt(0xffDCE4EC), width: .4),
          ),
        ),
      ],
    ));
    await _showPreview(
        context, await doc.save(), 'mtn-$from-$to.pdf', 'تقرير حركات MTN');
  }

  static Future<void> showDistributionDriverPreview(
    BuildContext context,
    Map<String, Object?> driver,
    List<Map<String, Object?>> operations, {
    required String fromDate,
    required String toDate,
    String reportTitle = 'تقرير سائق التوزيع',
    Map<String, Object?> center = const {},
  }) async {
    final font = await _font();
    final doc = pw.Document();
    final header = await _centerHeader(center, font);
    double number(Object? value) => value is num
        ? value.toDouble()
        : double.tryParse('${value ?? ''}') ?? 0;
    final syp = operations
        .where((r) => r['currency'] == 'SYP')
        .fold<double>(0, (s, r) => s + number(r['amount']));
    final usd = operations
        .where((r) => r['currency'] == 'USD')
        .fold<double>(0, (s, r) => s + number(r['amount']));
    final liters =
        operations.fold<double>(0, (s, r) => s + number(r['quantity']));
    pw.Widget table(List<String> headers, List<List<Object?>> data) =>
        pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Table.fromTextArray(
            headers: headers,
            data: data,
            headerStyle: pw.TextStyle(
                font: font,
                fontSize: 8,
                color: PdfColors.white,
                fontWeight: pw.FontWeight.bold,
                fontFallback: _fallback),
            headerDecoration:
                const pw.BoxDecoration(color: PdfColor.fromInt(0xff176B87)),
            cellStyle:
                pw.TextStyle(font: font, fontSize: 8, fontFallback: _fallback),
            cellAlignment: pw.Alignment.centerRight,
            border: pw.TableBorder(
                horizontalInside: pw.BorderSide(
                    color: PdfColor.fromHex('#DCE5EB'), width: .5)),
          ),
        );
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      theme: pw.ThemeData.withFont(base: font),
      textDirection: pw.TextDirection.rtl,
      footer: (_) => _centerFooter(center, font),
      build: (_) => [
        ...header,
        pw.Text('$reportTitle • ${driver['name'] ?? ''}',
            style: pw.TextStyle(
                font: font,
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
                fontFallback: _fallback)),
        pw.Text(
            'المركبة: ${driver['vehicle_name'] ?? '—'} • من $fromDate إلى $toDate',
            style: pw.TextStyle(
                font: font, fontSize: 10, fontFallback: _fallback)),
        pw.SizedBox(height: 10),
        table([
          'عدد الحركات',
          'إجمالي ل.س',
          'إجمالي USD',
          'إجمالي اللترات'
        ], [
          [
            operations.length,
            syp.toStringAsFixed(2),
            usd.toStringAsFixed(2),
            liters.toStringAsFixed(3)
          ]
        ]),
        pw.SizedBox(height: 14),
        table(
            [
              'التاريخ',
              'من قام بالعملية',
              'الحركة',
              'المرجع',
              'المبلغ',
              'الكمية',
              'المستودع',
              'ملاحظات'
            ],
            operations
                .map((r) => [
                      r['occurred_at'] ?? '',
                      r['driver_name'] ?? '—',
                      r['operation_type'] ?? '',
                      r['reference'] ?? '',
                      '${r['amount'] ?? 0} ${r['currency'] ?? ''}',
                      r['quantity'] ?? 0,
                      r['warehouse_name'] ?? '—',
                      r['notes'] ?? ''
                    ])
                .toList()),
      ],
    ));
    await _showPreview(context, await doc.save(),
        'تقرير-سائق-${driver['name'] ?? 'توزيع'}.pdf', 'تقرير سائق التوزيع');
  }

  static Future<void> showDistributionVehiclePreview(
    BuildContext context,
    Map<String, Object?> vehicle,
    List<Map<String, Object?>> operations, {
    required String fromDate,
    required String toDate,
    Map<String, Object?> center = const {},
  }) async {
    final font = await _font();
    final doc = pw.Document();
    final header = await _centerHeader(center, font);
    final generatedAt = DateTime.now().toIso8601String().replaceFirst('T', ' ').substring(0, 19);

    double number(Object? value) {
      final parsed = value is num
          ? value.toDouble()
          : double.tryParse('${value ?? ''}'.trim().replaceAll(',', ''));
      return parsed != null && parsed.isFinite ? parsed : 0;
    }

    String dateText(Object? raw) {
      final value = '${raw ?? ''}'.trim();
      if (value.isEmpty) return '—';
      final parsed = DateTime.tryParse(value);
      if (parsed != null) {
        return '${parsed.year.toString().padLeft(4, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
      }
      final match = RegExp(r'^\s*(\d{4})[-/](\d{1,2})[-/](\d{1,2})')
          .firstMatch(value);
      if (match == null) return '—';
      final year = int.tryParse(match.group(1)!);
      final month = int.tryParse(match.group(2)!);
      final day = int.tryParse(match.group(3)!);
      if (year == null || month == null || day == null) return '—';
      return '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
    }

    String readableDetails(Object? raw) {
      final value = '${raw ?? ''}'.trim();
      if (value.isEmpty) return '';
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) {
          final summary = '${decoded['summary'] ?? ''}'.trim();
          if (summary.isNotEmpty) return summary;
          final items = decoded['items'];
          if (items is List) {
            final labels = items
                .whereType<Map>()
                .map((item) => '${item['name'] ?? item['item_name'] ?? ''}'.trim())
                .where((label) => label.isNotEmpty)
                .toList();
            if (labels.isNotEmpty) return labels.join('، ');
          }
        }
      } catch (_) {}
      return value;
    }

    final syp = operations
        .where((row) => '${row['currency'] ?? ''}'.toUpperCase() == 'SYP')
        .fold<double>(0, (sum, row) => sum + number(row['amount']));
    final usd = operations
        .where((row) => '${row['currency'] ?? ''}'.toUpperCase() == 'USD')
        .fold<double>(0, (sum, row) => sum + number(row['amount']));
    final quantity = operations.fold<double>(
        0, (sum, row) => sum + number(row['quantity']));

    pw.Widget metric(String label, String value, {bool emphasize = false}) =>
        pw.Expanded(
          child: pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: pw.BoxDecoration(
              color: emphasize ? _tealBg : _surface,
              border: pw.Border.all(
                  color: emphasize ? _tealBorder : _line, width: .7),
              borderRadius: pw.BorderRadius.circular(7),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(label, style: _ts(font, size: 8, color: _muted)),
                pw.SizedBox(height: 4),
                pw.Text(value,
                    style: _ts(font,
                        size: 12, color: _navy, bold: true)),
              ],
            ),
          ),
        );

    pw.Widget cell(String value,
        {bool bold = false, PdfColor color = _ink, bool centered = false}) =>
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          alignment: centered ? pw.Alignment.center : pw.Alignment.centerRight,
          child: pw.Text(value,
              textAlign: centered ? pw.TextAlign.center : pw.TextAlign.right,
              style: _ts(font, size: 8.5, color: color, bold: bold)),
        );

    final tableRows = <pw.TableRow>[
      pw.TableRow(
        decoration: const pw.BoxDecoration(color: _navy),
        children: [
          cell('التاريخ', bold: true, color: PdfColors.white, centered: true),
          cell('نوع الحركة / البيان', bold: true, color: PdfColors.white),
          cell('المنفّذ', bold: true, color: PdfColors.white),
          cell('الكمية / التفاصيل', bold: true, color: PdfColors.white),
          cell('القيمة / المبلغ', bold: true, color: PdfColors.white, centered: true),
        ],
      ),
      for (var index = 0; index < operations.length; index++)
        () {
          final row = operations[index];
          final currency = '${row['currency'] ?? ''}'.trim();
          final amount = number(row['amount']);
          final movement = <String>[
            '${row['operation_type'] ?? 'حركة'}'.trim(),
            if ('${row['reference'] ?? ''}'.trim().isNotEmpty)
              'المرجع: ${row['reference']}',
            if ('${row['warehouse_name'] ?? ''}'.trim().isNotEmpty)
              'المستودع: ${row['warehouse_name']}',
            if ('${row['notes'] ?? ''}'.trim().isNotEmpty)
              '${row['notes']}',
          ].join('\n');
          final details = <String>[
            if (number(row['quantity']) != 0)
              '${number(row['quantity']).toStringAsFixed(3)}',
            if (readableDetails(row['details_json']).isNotEmpty)
              readableDetails(row['details_json']),
            if (number(row['quantity']) == 0 &&
                '${row['warehouse_name'] ?? ''}'.trim().isNotEmpty)
              '${row['warehouse_name']}',
          ].join('\n');
          return pw.TableRow(
            decoration: pw.BoxDecoration(
              color: index.isEven ? PdfColors.white : _surface,
            ),
            children: [
              cell(dateText(row['occurred_at']), centered: true),
              cell(movement, bold: true),
              cell('${row['driver_name'] ?? '—'}'),
              cell(details.isEmpty ? '—' : details, centered: true),
              cell('${amount.toStringAsFixed(2)}${currency.isEmpty ? '' : ' $currency'}',
                  bold: true, color: amount < 0 ? _amber : _teal, centered: true),
            ],
          );
        }(),
    ];

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(30, 28, 30, 34),
      theme: pw.ThemeData.withFont(base: font),
      textDirection: pw.TextDirection.rtl,
      footer: (page) => pw.Container(
        padding: const pw.EdgeInsets.only(top: 7),
        decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: _line, width: .6))),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('تاريخ الإنشاء: $generatedAt',
                style: _ts(font, size: 7.5, color: _muted)),
            pw.Text('صفحة ${page.pageNumber} من ${page.pagesCount}',
                style: _ts(font, size: 7.5, color: _muted)),
          ],
        ),
      ),
      build: (_) => [
        ...header,
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: pw.BoxDecoration(
            color: _navy,
            border: const pw.Border(right: pw.BorderSide(color: _teal, width: 5)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('تقرير حركات سيارة التوزيع',
                        style: _ts(font,
                            size: 17, color: PdfColors.white, bold: true)),
                    pw.SizedBox(height: 4),
                    pw.Text(
                        'السيارة: ${vehicle['name'] ?? vehicle['vehicle_name'] ?? '—'}${'${vehicle['plate'] ?? ''}'.trim().isEmpty ? '' : ' • ${vehicle['plate']}'}',
                        style: _ts(font,
                            size: 10,
                            color: PdfColor.fromInt(0xffDDE7F0))),
                  ],
                ),
              ),
              pw.SizedBox(width: 14),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: pw.BoxDecoration(
                  color: PdfColor.fromInt(0xff30445A),
                  borderRadius: pw.BorderRadius.circular(6),
                ),
                child: pw.Text('الفترة: $fromDate — $toDate',
                    style: _ts(font, size: 9, color: PdfColors.white, bold: true)),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 13),
        pw.Row(children: [
          metric('عدد الحركات', '${operations.length}', emphasize: true),
          pw.SizedBox(width: 8),
          metric('إجمالي المبالغ • ليرة سورية', '${syp.toStringAsFixed(2)} SYP'),
          pw.SizedBox(width: 8),
          metric('إجمالي المبالغ • دولار', '${usd.toStringAsFixed(2)} USD'),
          pw.SizedBox(width: 8),
          metric('إجمالي الكميات', '${quantity.toStringAsFixed(3)}'),
        ]),
        pw.SizedBox(height: 15),
        pw.Table(
          columnWidths: const {
            0: pw.FixedColumnWidth(78),
            1: pw.FlexColumnWidth(2.2),
            2: pw.FlexColumnWidth(1.25),
            3: pw.FlexColumnWidth(1.35),
            4: pw.FixedColumnWidth(112),
          },
          border: pw.TableBorder(
            top: const pw.BorderSide(color: _lineStrong, width: .8),
            bottom: const pw.BorderSide(color: _lineStrong, width: .8),
            horizontalInside: const pw.BorderSide(color: _line, width: .55),
            verticalInside: const pw.BorderSide(color: _line, width: .4),
          ),
          children: tableRows,
        ),
        if (operations.isEmpty)
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(18),
            alignment: pw.Alignment.center,
            child: pw.Text('لا توجد حركات لهذه السيارة خلال الفترة المحددة',
                style: _ts(font, size: 10, color: _muted)),
          ),
      ],
    ));
    await _showPreview(context, await doc.save(),
        'تقرير-سيارة-توزيع-${vehicle['name'] ?? 'مركبة'}.pdf',
        'تقرير حركات سيارة التوزيع');
  }

  static Future<void> showDailyReportPreview(
    BuildContext context,
    Map<String, Object?> snapshot, {
    Map<String, Object?> center = const {},
  }) async {
    final font = await _font();
    final doc = pw.Document();
    final reportDate = '${snapshot['reportDate'] ?? ''}';
    final updatedAtText =
        '${snapshot['updatedAt'] ?? ''}'.replaceFirst('T', ' ').trim();
    final updatedAt = updatedAtText.isEmpty
        ? 'غير متوفر'
        : (updatedAtText.length <= 19
            ? updatedAtText
            : updatedAtText.substring(0, 19));
    final summary = Map<String, Object?>.from(
      snapshot['summary'] as Map? ?? const {},
    );
    final sections = Map<String, Object?>.from(
      snapshot['sections'] as Map? ?? const {},
    );
    const titles = <String, String>{
      'receipts': 'سندات القبض',
      'payments': 'سندات الدفع',
      'salesInvoices': 'فواتير البيع',
      'purchases': 'فواتير الشراء',
      'returns': 'المرتجعات',
      'allowances': 'السمح الممنوح والمكتسب',
      'mtnInvoices': 'فواتير MTN',
      'mtnRegular': 'حركات MTN العادي',
      'mtnReturns': 'مرتجعات MTN',
      'mtnExpenses': 'مصاريف MTN',
      'expenses': 'المصاريف',
      'revenues': 'الإيرادات',
      'cashMovements': 'حركات الصندوق',
      'profitWithdrawals': 'سحب الأرباح',
      'warehouseTransfers': 'نقل المستودعات',
      'shifts': 'الورديات وحركاتها',
      'cashboxes': 'ملخص الصناديق',
    };

    double safeNum(Object? value) {
      final n = value is num
          ? value
          : num.tryParse('${value ?? ''}'.replaceAll(',', '').trim());
      return n != null && n.isFinite ? n.toDouble() : 0;
    }

    pw.Widget tableFor(List<Map<String, Object?>> rows) {
      final tableRows = <pw.TableRow>[
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: _teal),
          children: [
            for (final label in ['المبلغ', 'الكمية', 'الطرف', 'البيان'])
              pw.Container(
                padding: const pw.EdgeInsets.all(5),
                alignment: pw.Alignment.center,
                child: pw.Text(label,
                    style: _ts(font,
                        size: 8.5, color: PdfColors.white, bold: true)),
              ),
          ],
        ),
      ];
      for (final row in rows) {
        tableRows.add(pw.TableRow(
          decoration: pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _line, width: .5)),
          ),
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(5),
              alignment: pw.Alignment.center,
              child: pw.Text(
                '${safeNum(row['amount']).toStringAsFixed(2)} ${row['currency'] ?? ''}',
                textAlign: pw.TextAlign.center,
                style: _ts(font, size: 8),
              ),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.all(5),
              alignment: pw.Alignment.center,
              child: pw.Text(
                row['quantity'] == null ? '—' : safeNum(row['quantity']).toStringAsFixed(3),
                textAlign: pw.TextAlign.center,
                style: _ts(font, size: 8),
              ),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.all(5),
              child: pw.Text('${row['party'] ?? '—'}',
                  textAlign: pw.TextAlign.right, style: _ts(font, size: 8)),
            ),
            pw.Container(
              padding: const pw.EdgeInsets.all(5),
              child: pw.Text(
                '${row['type'] ?? ''}${row['notes'] == null || '${row['notes']}'.isEmpty ? '' : ' — ${row['notes']}'}',
                textAlign: pw.TextAlign.right,
                style: _ts(font, size: 8),
              ),
            ),
          ],
        ));
      }
      return pw.Table(
        border: pw.TableBorder.all(color: _lineStrong, width: .6),
        columnWidths: const {
          0: pw.FixedColumnWidth(100),
          1: pw.FixedColumnWidth(58),
          2: pw.FixedColumnWidth(145),
          3: pw.FixedColumnWidth(247),
        },
        children: tableRows,
      );
    }

    final widgets = <pw.Widget>[
      pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: _teal,
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text('التقرير اليومي',
                      style: _ts(font,
                          size: 20, color: PdfColors.white, bold: true)),
                  pw.SizedBox(height: 3),
                  pw.Text('تاريخ التقرير: $reportDate',
                      style: _ts(font,
                          size: 9, color: PdfColors.white)),
                  pw.Text('آخر تحديث: $updatedAt',
                      style: _ts(font,
                          size: 8.5, color: PdfColors.white)),
                ],
              ),
            ),
            pw.SizedBox(height: 10),
            pw.Container(
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                color: _tealBg,
                border: pw.Border.all(color: _tealBorder),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
                children: [
                  pw.Text(
                    'عدد الحركات: ${summary['movementCount'] ?? 0}',
                    style: _ts(font, size: 9, bold: true),
                  ),
                  pw.Text(
                    'ل.س: ${safeNum(summary['totalSyp']).toStringAsFixed(2)}',
                    style: _ts(font, size: 9, bold: true),
                  ),
                  pw.Text(
                    'USD: ${safeNum(summary['totalUsd']).toStringAsFixed(2)}',
                    style: _ts(font, size: 9, bold: true),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 12),
          ],
        ),
      ),
    ];

    for (final entry in titles.entries) {
      final raw = sections[entry.key];
      final rows = raw is List
          ? raw
              .whereType<Map>()
              .map((row) => Map<String, Object?>.from(row))
              .toList()
          : <Map<String, Object?>>[];
      final totals = <String, double>{'SYP': 0, 'USD': 0};
      for (final row in rows) {
        final currency = '${row['currency'] ?? ''}';
        if (totals.containsKey(currency)) {
          totals[currency] = totals[currency]! + safeNum(row['amount']);
        }
      }
      widgets.add(pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              width: double.infinity,
              margin: const pw.EdgeInsets.only(bottom: 5),
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: const pw.BoxDecoration(color: _surfaceAlt),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(entry.value,
                      style: _ts(font, size: 11.5, color: _navy, bold: true)),
                  pw.Text(
                    '${rows.length} حركة • ${totals['SYP']!.toStringAsFixed(2)} ل.س • ${totals['USD']!.toStringAsFixed(2)} USD',
                    style: _ts(font, size: 8.5, color: _muted, bold: true),
                  ),
                ],
              ),
            ),
            rows.isEmpty
                ? pw.Container(
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.Text('لا توجد حركات في هذا القسم.',
                        style: _ts(font, size: 8.5, color: _muted)),
                  )
                : tableFor(rows),
            pw.SizedBox(height: 10),
          ],
        ),
      ));
    }

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(22, 18, 22, 24),
      theme: pw.ThemeData.withFont(
        base: font,
        bold: font,
        italic: font,
        boldItalic: font,
        fontFallback: _fallback,
      ),
      textDirection: pw.TextDirection.rtl,
      footer: (context) => pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Container(
          alignment: pw.Alignment.center,
          padding: const pw.EdgeInsets.only(top: 5),
          child: pw.Text(
            'التقرير اليومي • $reportDate • صفحة ${context.pageNumber}',
            style: _ts(font, size: 8, color: _muted),
          ),
        ),
      ),
      build: (_) => widgets,
    ));
    await _showPreview(
      context,
      await doc.save(),
      'التقرير_اليومي_$reportDate.pdf',
      'معاينة التقرير اليومي • $reportDate',
    );
  }

  static Future<void> showInvoicePreview(
    BuildContext context,
    Map<String, Object?> invoice,
    List<Map<String, Object?>> items, {
    Map<String, Object?> center = const {},
  }) async {
    final doc = pw.Document();
    final font = await _font();
    final centerHeader = await _centerHeader(center, font);
    final paymentRows =
        (invoice['payments'] as List?)?.cast<Map<String, Object?>>() ??
            const <Map<String, Object?>>[];
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        theme: pw.ThemeData.withFont(base: font),
        textDirection: pw.TextDirection.rtl,
        footer: (_) => _centerFooter(center, font),
        build: (_) => [
          ...centerHeader,
          pw.Text(
            'فاتورة ${invoice['kind']} رقم ${invoice['id']}',
            style: pw.TextStyle(
                font: font, fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            'الشخص: ${invoice['name']}  •  التاريخ: ${invoice['created_at']}',
            style: pw.TextStyle(
                font: font,
                fontSize: 10,
                color: PdfColors.grey700,
                letterSpacing: 0,
                fontFallback: _fallback),
          ),
          pw.SizedBox(height: 8),
          if (ReportDate.cleanNoteTimestamps(invoice['notes']).trim().isNotEmpty) ...[
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F5F7F9'), borderRadius: pw.BorderRadius.circular(4)),
              child: pw.Text('ملاحظات: ${ReportDate.cleanNoteTimestamps(invoice['notes'])}', textAlign: pw.TextAlign.right,
                  style: pw.TextStyle(font: font, fontSize: 10, fontFallback: _fallback)),
            ),
            pw.SizedBox(height: 8),
          ],
          pw.Container(
              padding:
                  const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: pw.BoxDecoration(
                  color: PdfColor.fromHex('#EEF4F7'),
                  borderRadius: pw.BorderRadius.circular(6)),
              child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('الحالة: ${invoice['payment'] ?? 'نقدي'}',
                        style: pw.TextStyle(
                            font: font,
                            fontSize: 10,
                            letterSpacing: 0,
                            fontFallback: _fallback)),
                    pw.Text(
                        'المدفوع: ${invoice['first_payment'] ?? 0} ${invoice['currency']} • المتبقي: ${(invoice['total'] as num) - ((invoice['first_payment'] as num?) ?? 0)} ${invoice['currency']}',
                        style: pw.TextStyle(
                            font: font,
                            fontSize: 10,
                            letterSpacing: 0,
                            fontFallback: _fallback))
                  ])),
          if (paymentRows.isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Text('تفاصيل الدفعة',
                style: pw.TextStyle(
                    font: font,
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                    letterSpacing: 0,
                    fontFallback: _fallback)),
            pw.Directionality(
                textDirection: pw.TextDirection.rtl,
                child: pw.Table.fromTextArray(
                  headers: [
                    'الصندوق',
                    'المدفوع بعملة الصندوق',
                    'المعادل بعملة الفاتورة',
                    'سعر الصرف'
                  ],
                  data: paymentRows.map((p) {
                    final wallet = '${p['wallet']}';
                    final label = switch (wallet) {
                      'GENERAL_SYP' => 'عام — ليرة سورية',
                      'GENERAL_USD' => 'عام — دولار',
                      'SHAM_SYP' => 'شام كاش — ليرة سورية',
                      'SHAM_USD' => 'شام كاش — دولار',
                      _ => wallet
                    };
                    final paidCurrency =
                        wallet.endsWith('_USD') ? 'USD' : 'SYP';
                    return [
                      label,
                      '${p['amount']} $paidCurrency',
                      '${p['invoice_amount']} ${invoice['currency']}',
                      p['exchange_rate'] ?? '—'
                    ];
                  }).toList(),
                  headerStyle: pw.TextStyle(
                      font: font,
                      fontSize: 9,
                      color: PdfColors.white,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 0,
                      fontFallback: _fallback),
                  headerDecoration: const pw.BoxDecoration(
                      color: PdfColor.fromInt(0xff176B87)),
                  cellStyle: pw.TextStyle(
                      font: font,
                      fontSize: 9,
                      letterSpacing: 0,
                      fontFallback: _fallback),
                  cellAlignment: pw.Alignment.centerRight,
                  border: pw.TableBorder(
                      horizontalInside: pw.BorderSide(
                          color: PdfColor.fromHex('#DCE5EB'), width: .5)),
                )),
          ],
          pw.SizedBox(height: 18),
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Table.fromTextArray(
              headers: [
                'الإجمالي',
                'السعر الإفرادي',
                'الكمية',
                'الوحدة',
                'نوع المادة',
                'م'
              ],
              data: items.toList().asMap().entries.map((entry) {
                final x = entry.value;
                return [
                  x['line_total'],
                  x['unit_price'],
                  x['quantity'],
                  x['unit'],
                  _warehouseTypeLabel(x['warehouse_type']),
                  entry.key + 1
                ];
              }).toList(),
              headerStyle: pw.TextStyle(
                  font: font,
                  fontSize: 10,
                  color: PdfColors.white,
                  fontWeight: pw.FontWeight.bold,
                  letterSpacing: 0,
                  fontFallback: _fallback),
              headerDecoration:
                  const pw.BoxDecoration(color: PdfColor.fromInt(0xff176B87)),
              cellStyle: pw.TextStyle(
                  font: font,
                  fontSize: 9,
                  letterSpacing: 0,
                  fontFallback: _fallback),
              cellAlignment: pw.Alignment.centerRight,
              border: pw.TableBorder(
                  horizontalInside: pw.BorderSide(
                      color: PdfColor.fromHex('#DCE5EB'), width: .5)),
            ),
          ),
          pw.SizedBox(height: 12),
          if ((invoice['discount'] as num? ?? 0) > 0)
            pw.Align(
                alignment: pw.Alignment.centerLeft,
                child: pw.Text(
                    'الخصم: ${invoice['discount']} ${invoice['currency']}',
                    style: pw.TextStyle(
                        font: font,
                        letterSpacing: 0,
                        fontFallback: _fallback))),
          pw.Container(
              alignment: pw.Alignment.centerLeft,
              padding: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(
                  color: PdfColor.fromHex('#123B5D'),
                  borderRadius: pw.BorderRadius.circular(7)),
              child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                        'الإجمالي: ${invoice['total']} ${invoice['currency']}',
                        style: pw.TextStyle(
                            font: font,
                            color: PdfColors.white,
                            fontSize: 15,
                            fontWeight: pw.FontWeight.bold,
                            letterSpacing: 0,
                            fontFallback: _fallback)),
                    if ((invoice['first_payment'] as num? ?? 0) > 0)
                      pw.Text(
                          'المتبقي: ${(invoice['total'] as num) - (invoice['first_payment'] as num)} ${invoice['currency']}',
                          style: pw.TextStyle(
                              font: font,
                              color: PdfColors.white,
                              fontSize: 11,
                              letterSpacing: 0,
                              fontFallback: _fallback)),
                  ])),
        ],
      ),
    );
    await _showPreview(context, await doc.save(), 'فاتورة-${invoice['id']}.pdf',
        'معاينة الفاتورة');
  }
}

class _ComputedStatementRow {
  const _ComputedStatementRow({
    required this.currency,
    required this.signedDelta,
    required this.cumulativeBalance,
  });

  final String currency;
  final double signedDelta;
  final double cumulativeBalance;
}
