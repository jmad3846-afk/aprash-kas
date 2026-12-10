import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class PdfService {
  static const _navy = PdfColor.fromInt(0xff24364B);
  static const _slate = PdfColor.fromInt(0xff53677D);
  static const _line = PdfColor.fromInt(0xffDCE3EA);
  static const _surface = PdfColor.fromInt(0xffF5F7F9);
  static Future<pw.Font> _font() async =>
      pw.Font.ttf(await rootBundle.load('assets/fonts/Arial.ttf'));
  static final _fallback = [pw.Font.helvetica()];
  static Future<List<pw.Widget>> _centerHeader(Map<String, Object?> center, pw.Font font) async {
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
      try { logo = pw.Image(pw.MemoryImage(base64Decode(imageData)), width: 58, height: 58, fit: pw.BoxFit.contain); } catch (_) {}
    } else if (path.isNotEmpty) {
      try { logo = pw.Image(pw.MemoryImage(await File(path).readAsBytes()), width: 58, height: 58, fit: pw.BoxFit.contain); } catch (_) {}
    }
    return [
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, children: [if (logo != null) ...[logo, pw.SizedBox(width: 12)], pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [pw.Text(title, style: pw.TextStyle(font: font, fontSize: 18, fontWeight: pw.FontWeight.bold, letterSpacing: 0, fontFallback: _fallback)), if (lines.isNotEmpty) pw.Text(lines.join(' • '), textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: 9, letterSpacing: 0, fontFallback: _fallback))])]),
      pw.SizedBox(height: 12),
    ];
  }
  static pw.Widget _centerFooter(Map<String,Object?> center,pw.Font font) => pw.Container(
    alignment: pw.Alignment.center,
    padding: const pw.EdgeInsets.only(top: 5),
    decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: PdfColor.fromInt(0xffDCE5EB), width: .5))),
    child: pw.Text('${('${center['name'] ?? ''}').trim().isEmpty ? 'إليون للمحاسبة' : center['name']}  •  ${DateTime.now().toIso8601String().substring(0,10)}',style:pw.TextStyle(font:font,fontSize:8,color:PdfColors.grey700,letterSpacing:0,fontFallback:_fallback)),
  );
  static Future<void> _showPreview(
    BuildContext context,
    Uint8List bytes,
    String filename,
    String title,
    {PdfPageFormat pageFormat = PdfPageFormat.a4}
  ) async {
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
                      child: Text(title, style: Theme.of(dialogContext).textTheme.titleLarge),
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

  static Future<void> showStatementPreview(
    BuildContext context,
    String person,
    List<Map<String, Object?>> rows,
    {String personType = '', Map<String, Object?> center = const {}, Map<int, List<Map<String, Object?>>> invoiceItems = const {},}
  ) async {
    final doc = pw.Document();
    final font = await _font();
    final centerHeader = await _centerHeader(center, font);
    final statementData = _statementRows(rows);
    final totals = _statementTotals(rows);
    final generatedAt = DateTime.now();
    final generatedLabel = '${_dateLabel(generatedAt)}  ${_timeLabel(generatedAt)}';
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.fromLTRB(32, 28, 32, 36),
        theme: pw.ThemeData.withFont(base: font),
        textDirection: pw.TextDirection.rtl,
        footer: (_) => _centerFooter(center,font),
        build: (_) => [
          ...centerHeader,
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(horizontal: 22, vertical: 20),
            decoration: pw.BoxDecoration(
              color: _navy,
              borderRadius: pw.BorderRadius.circular(9),
            ),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
              pw.Text('كشف حساب', textAlign: pw.TextAlign.right,
                  style: pw.TextStyle(font: font, fontSize: 25, color: PdfColors.white, fontWeight: pw.FontWeight.bold, letterSpacing: 0)),
              pw.SizedBox(height: 10),
              pw.Text(person, textAlign: pw.TextAlign.right,
                  style: pw.TextStyle(font: font, fontSize: 18, color: PdfColors.white, fontWeight: pw.FontWeight.bold, letterSpacing: 0)),
              if (personType.trim().isNotEmpty) ...[
                pw.SizedBox(height: 3),
                pw.Text('نوع الحساب: $personType', textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(font: font, fontSize: 11, color: PdfColor.fromHex('#E1E8EF'), letterSpacing: 0)),
              ],
              pw.SizedBox(height: 10),
              pw.Directionality(textDirection: pw.TextDirection.rtl, child: pw.Row(children: [
                pw.Expanded(child: pw.Text('الفترة: كامل السجل حتى تاريخ الإصدار', textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(font: font, fontSize: 10, color: PdfColor.fromHex('#D5DEE8'), letterSpacing: 0))),
                pw.SizedBox(width: 18),
                pw.Text('تاريخ الإصدار: ', style: pw.TextStyle(font: font, fontSize: 10, color: PdfColor.fromHex('#D5DEE8'), letterSpacing: 0)),
                pw.Directionality(textDirection: pw.TextDirection.ltr, child: pw.Text(generatedLabel,
                    style: pw.TextStyle(font: font, fontSize: 10, color: PdfColor.fromHex('#D5DEE8'), letterSpacing: 0))),
              ])),
            ]),
          ),
          pw.SizedBox(height: 12),
          ..._statementContent(rows, statementData, invoiceItems, font),
          pw.SizedBox(height: 14),
          pw.Text('ملخص الأرصدة والإحصائيات', textAlign: pw.TextAlign.right,
              style: pw.TextStyle(font: font, fontSize: 16, fontWeight: pw.FontWeight.bold, color: _navy, letterSpacing: 0)),
          pw.SizedBox(height: 6),
          for (final currency in ['SYP', 'USD']) ...[
            _currencySummaryCard(currency, totals[currency]!, font),
            pw.SizedBox(height: 6),
          ],
        ],
      ),
    );
    await _showPreview(context, await doc.save(), 'كشف-$person.pdf', 'معاينة كشف الحساب • $person', pageFormat: PdfPageFormat.a4.landscape);
  }

  static List<List<Object?>> _statementRows(List<Map<String, Object?>> rows) {
    final balances = <String, double>{};
    return rows.map((r) {
      final currency = '${r['currency'] ?? 'SYP'}';
      final signed = (r['balance_delta'] as num?)?.toDouble() ?? 0;
      final cumulative = (balances[currency] ?? 0) + signed;
      balances[currency] = cumulative;
      return [_dateTimeLabel(r['created_at']), r['kind'] ?? '', r['memo'] ?? '', signed > 0 ? signed : '', signed < 0 ? -signed : '', '${cumulative.toStringAsFixed(2)} $currency'];
    }).toList();
  }

  static Map<String, Map<String, double>> _statementTotals(List<Map<String, Object?>> rows) {
    final result = {
      'SYP': {'debit': 0.0, 'credit': 0.0, 'ending': 0.0},
      'USD': {'debit': 0.0, 'credit': 0.0, 'ending': 0.0},
    };
    for (final row in rows) {
      final currency = '${row['currency'] ?? 'SYP'}';
      final delta = (row['balance_delta'] as num?)?.toDouble() ?? 0;
      final bucket = result.putIfAbsent(currency, () => {'debit': 0.0, 'credit': 0.0, 'ending': 0.0});
      if (delta > 0) bucket['debit'] = bucket['debit']! + delta;
      if (delta < 0) bucket['credit'] = bucket['credit']! + delta.abs();
      bucket['ending'] = bucket['ending']! + delta;
    }
    return result;
  }

  static String _dateTimeLabel(Object? value) {
    final date = DateTime.tryParse('${value ?? ''}');
    if (date == null) return '${value ?? '—'}';
    return '${_dateLabel(date)}\n${_timeLabel(date)}';
  }

  static String _dateLabel(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static String _timeLabel(DateTime date) =>
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

  static String _money(double value, String currency) =>
      '${value.toStringAsFixed(2)} $currency';

  static String _walletLabel(String code) => switch (code) {
        'GENERAL_SYP' => 'عام • ليرة سورية',
        'GENERAL_USD' => 'عام • دولار',
        'SHAM_SYP' => 'شام كاش • ليرة سورية',
        'SHAM_USD' => 'شام كاش • دولار',
        _ => code,
      };

  static pw.Widget _detailPill(String label, Object? value, pw.Font font,
          {bool strong = false}) =>
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: pw.BoxDecoration(
          color: strong ? PdfColor.fromHex('#E7EDF3') : PdfColors.white,
          borderRadius: pw.BorderRadius.circular(5),
          border: pw.Border.all(color: _line, width: .6),
        ),
        child: pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
            pw.Text('$label  ', style: pw.TextStyle(font: font, fontSize: 8, color: _slate, letterSpacing: 0)),
            pw.Directionality(
              textDirection: pw.TextDirection.ltr,
              child: pw.Text('$value', style: pw.TextStyle(font: font, fontSize: 9, fontWeight: pw.FontWeight.bold, color: _navy, letterSpacing: 0)),
            ),
          ]),
        ),
      );

  static pw.Widget _movementDescription(Map<String, Object?> row, pw.Font font) {
    final children = <pw.Widget>[];
    if (row['invoice_id'] != null) {
      children.add(pw.Text('فاتورة رقم ${row['invoice_id']}', textAlign: pw.TextAlign.right,
          style: pw.TextStyle(font: font, fontSize: 10, fontWeight: pw.FontWeight.bold, color: _navy, letterSpacing: 0)));
      children.add(pw.SizedBox(height: 5));
      final currency = '${row['currency'] ?? 'SYP'}';
      final total = ((row['invoice_total'] as num?) ?? 0).toDouble();
      final paid = ((row['invoice_paid'] as num?) ?? 0).toDouble();
      final remaining = ((row['invoice_remaining'] as num?) ?? 0).toDouble();
      final pills = <pw.Widget>[
        _detailPill('الإجمالي', _money(total, currency), font),
        _detailPill('المسدد', _money(paid, currency), font),
        _detailPill('المتبقي', _money(remaining, currency), font, strong: true),
      ];
      final discount = ((row['invoice_discount'] as num?) ?? 0).toDouble();
      if (discount > 0) pills.add(_detailPill('الخصم', _money(discount, currency), font));
      children.add(pw.Wrap(alignment: pw.WrapAlignment.end, spacing: 5, runSpacing: 4, children: pills));
      final paymentText = '${row['payment_details'] ?? ''}'.trim();
      if (paymentText.isNotEmpty) {
        for (final payment in paymentText.split('\n')) {
          final parts = payment.split(' • ');
          final wallet = _walletLabel(parts.first);
          final detail = parts.skip(1).join(' • ');
          children.add(pw.SizedBox(height: 4));
          children.add(pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            decoration: pw.BoxDecoration(color: _surface, borderRadius: pw.BorderRadius.circular(4)),
            child: pw.Directionality(textDirection: pw.TextDirection.rtl,
              child: pw.Text('$wallet  •  $detail', textAlign: pw.TextAlign.right,
                style: pw.TextStyle(font: font, fontSize: 8, color: _slate, letterSpacing: 0))),
          ));
        }
      }
    } else if (row['voucher_id'] != null) {
      children.add(pw.Text('سند رقم ${row['voucher_id']}', textAlign: pw.TextAlign.right,
          style: pw.TextStyle(font: font, fontSize: 10, fontWeight: pw.FontWeight.bold, color: _navy, letterSpacing: 0)));
      final note = '${row['voucher_note'] ?? ''}'.trim();
      if (note.isNotEmpty) {
        children.add(pw.SizedBox(height: 4));
        children.add(pw.Text(note, textAlign: pw.TextAlign.right,
            style: pw.TextStyle(font: font, fontSize: 9, color: _slate, letterSpacing: 0)));
      }
      final amount = row['voucher_amount'] as num?;
      final originalCurrency = '${row['voucher_currency'] ?? row['currency'] ?? 'SYP'}';
      if (amount != null) {
        children.add(pw.SizedBox(height: 5));
        children.add(_detailPill('مبلغ السند', _money(amount.toDouble(), originalCurrency), font));
      }
      final rate = row['voucher_exchange_rate'] as num?;
      if (rate != null) {
        children.add(pw.SizedBox(height: 4));
        children.add(_detailPill('سعر الصرف', rate, font));
        children.add(pw.SizedBox(height: 4));
        children.add(_detailPill('المعادل', _money(((row['amount'] as num?) ?? 0).toDouble(), '${row['currency'] ?? 'SYP'}'), font, strong: true));
      }
    } else {
      final memo = '${row['memo'] ?? ''}'.trim();
      if (memo.isNotEmpty) children.add(pw.Text(memo, textAlign: pw.TextAlign.right,
          style: pw.TextStyle(font: font, fontSize: 9, color: _slate, letterSpacing: 0)));
    }
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: children);
  }

  static pw.Widget _kindBadge(String kind, pw.Font font) {
    final color = kind.contains('مرتجع')
        ? PdfColor.fromHex('#F7EFE3')
        : kind.contains('بيع') || kind.contains('توريد')
            ? PdfColor.fromHex('#E8F2ED')
            : PdfColor.fromHex('#E9EEF4');
    final textColor = kind.contains('مرتجع')
        ? PdfColor.fromHex('#8B6130')
        : kind.contains('بيع') || kind.contains('توريد')
            ? PdfColor.fromHex('#35664E')
            : _navy;
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: pw.BoxDecoration(color: color, borderRadius: pw.BorderRadius.circular(5)),
      child: pw.Text(kind, textAlign: pw.TextAlign.center,
          style: pw.TextStyle(font: font, fontSize: 9, color: textColor, fontWeight: pw.FontWeight.bold, letterSpacing: 0)),
    );
  }

  static pw.Widget _currencySummaryCard(String currency, Map<String, double> totals, pw.Font font) {
    final label = currency == 'SYP' ? 'ليرة سورية • SYP' : 'دولار أمريكي • USD';
    pw.Widget metric(String title, double value, {bool strong = false}) => pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 7),
        decoration: pw.BoxDecoration(
          color: strong ? PdfColor.fromHex('#E7F1F4') : PdfColors.white,
          borderRadius: pw.BorderRadius.circular(5),
          border: pw.Border.all(color: PdfColor.fromHex('#D9E4EA'), width: .6),
        ),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(title, textAlign: pw.TextAlign.right, style: pw.TextStyle(font: font, fontSize: 8, color: PdfColor.fromHex('#526575'), letterSpacing: 0)),
          pw.SizedBox(height: 3),
          pw.Directionality(textDirection: pw.TextDirection.ltr,
            child: pw.Text(_money(value, currency), textAlign: pw.TextAlign.right,
              style: pw.TextStyle(font: font, fontSize: strong ? 11 : 9, fontWeight: pw.FontWeight.bold, color: strong ? PdfColor.fromHex('#123B5D') : PdfColors.black, letterSpacing: 0))),
        ]),
      ),
    );
    return pw.Container(
      padding: const pw.EdgeInsets.all(7),
      decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F4F7F9'), borderRadius: pw.BorderRadius.circular(8)),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Text(label, textAlign: pw.TextAlign.right, style: pw.TextStyle(font: font, fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#123B5D'), letterSpacing: 0)),
        pw.SizedBox(height: 6),
        pw.Row(children: [
          metric('الرصيد الافتتاحي', 0), pw.SizedBox(width: 5),
          metric('إجمالي المدين (عليه)', totals['debit'] ?? 0), pw.SizedBox(width: 5),
          metric('إجمالي الدائن (له)', totals['credit'] ?? 0), pw.SizedBox(width: 5),
          metric('الرصيد النهائي', totals['ending'] ?? 0, strong: true),
        ]),
      ]),
    );
  }

  static List<pw.Widget> _statementContent(List<Map<String,Object?>> rows, List<List<Object?>> data, Map<int,List<Map<String,Object?>>> items, pw.Font font) {
    // Landscape gives descriptions and invoice item names room to wrap without
    // squeezing the amount and running balance columns.
    const mainWidths = <double>[84, 72, 270, 82, 82, 142];
    const detailWidths = <double>[260, 80, 80, 150, 150];
    pw.Widget cells(List<Object?> values, List<double> widths, {bool header = false, bool detail = false, int rowIndex = 0, Map<String, Object?>? movement}) =>
        pw.Container(
          width: widths.fold<double>(0, (sum, width) => sum + width),
          decoration: pw.BoxDecoration(
            color: header ? (detail ? _slate : _navy) : null,
            border: pw.Border(bottom: pw.BorderSide(color: PdfColor.fromHex('#DCE5EB'), width: .5)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < widths.length; index++)
                pw.Container(
                  width: widths[index],
                  padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 7),
                  decoration: !header && !detail && rowIndex.isOdd
                      ? pw.BoxDecoration(color: _surface)
                      : null,
                  child: index == 1 && !header && !detail
                      ? _kindBadge('${values[index] ?? ''}', font)
                      : index == 2 && !header && !detail && movement != null
                          ? _movementDescription(movement, font)
                          : index == 1 && !header && detail
                      ? pw.Container(
                          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                          decoration: pw.BoxDecoration(color: PdfColor.fromHex('#E7F1F4'), borderRadius: pw.BorderRadius.circular(4)),
                          child: pw.Text('${values[index] ?? ''}', textAlign: pw.TextAlign.right,
                              style: pw.TextStyle(font: font, fontSize: 9, color: PdfColor.fromHex('#176B87'), fontWeight: pw.FontWeight.bold, letterSpacing: 0, fontFallback: _fallback)),
                        )
                      : pw.Directionality(
                          textDirection: (!header && ((detail && index >= 2) || (!detail && (index == 0 || index >= 3))))
                              ? pw.TextDirection.ltr
                              : pw.TextDirection.rtl,
                          child: pw.Text(
                          index < values.length ? '${values[index] ?? ''}' : '',
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                            font: font,
                            fontSize: header ? (detail ? 10 : 11) : 9,
                            color: header ? PdfColors.white : PdfColors.black,
                            fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
                            letterSpacing: 0,
                            fontFallback: _fallback,
                          ),
                          ),
                        ),
                  ),
            ],
          ),
        );
    return [
      pw.Directionality(textDirection: pw.TextDirection.rtl, child: cells(const ['التاريخ والوقت', 'النوع', 'البيان والتفاصيل', 'مدين (عليه)', 'دائن (له)', 'الرصيد التراكمي'], mainWidths, header: true)),
      for(var i=0;i<rows.length;i++)...[
        pw.Directionality(textDirection: pw.TextDirection.rtl, child: cells(data[i], mainWidths, rowIndex: i, movement: rows[i])),
        if(rows[i]['invoice_id']!=null)...[
          pw.SizedBox(height:3),
          pw.Text('بنود الفاتورة رقم ${rows[i]['invoice_id']}',style:pw.TextStyle(font:font,fontSize:8,fontWeight:pw.FontWeight.bold,letterSpacing:0,fontFallback:_fallback)),
          pw.Directionality(textDirection: pw.TextDirection.rtl, child: pw.Column(children: [
            cells(const ['المادة / المستودع', 'الوحدة', 'الكمية', 'السعر الإفرادي', 'الإجمالي'], detailWidths, header: true, detail: true),
            for (final item in items[rows[i]['invoice_id']] ?? const <Map<String, Object?>>[])
              cells(['${item['name'] ?? ''}${'${item['warehouse'] ?? ''}'.isEmpty ? '' : ' / ${item['warehouse']}'}', item['unit'], item['quantity'], item['unit_price'], item['line_total']], detailWidths, detail: true),
          ])),
        ],
        pw.SizedBox(height:4),
      ],
    ];
  }

  static pw.Widget _summaryCard(String label, String value, pw.Font font, {required double width}) => pw.Container(width: width, padding: const pw.EdgeInsets.all(10), decoration: pw.BoxDecoration(color: PdfColor.fromHex('#EEF4F7'), borderRadius: pw.BorderRadius.circular(6)), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [pw.Text(label, style: pw.TextStyle(font: font, fontSize: 9, color: PdfColor.fromHex('#526575')), maxLines: 1), pw.SizedBox(height: 4), pw.Text(value, style: pw.TextStyle(font: font, fontSize: 13, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#123B5D')))]));

  static Future<void> showMtnVehiclePreview(BuildContext context,Map<String,Object?> vehicle,Map<String,Object?> stats,List<Map<String,Object?>> jobs,List<Map<String,Object?>> refuels,List<Map<String,Object?>> stock,List<Map<String,Object?>> expenses,{Map<String,Object?> center=const{}}) async {
    final font=await _font(),doc=pw.Document(),header=await _centerHeader(center,font);
    final refuelsByJob=<int,List<Map<String,Object?>>>{};
    for(final refuel in refuels){
      final jobId=refuel['job_id'];
      if(jobId is int)refuelsByJob.putIfAbsent(jobId,()=>[]).add(refuel);
    }
    String refuelsForJob(Object? jobId){
      final linked=refuelsByJob[jobId]??const <Map<String,Object?>>[];
      if(linked.isEmpty)return '—';
      return linked.map((r)=>'${r['refuel_date']??''} • ${r['quantity']??0}').join('\n');
    }
    pw.Widget table(List<String> headers,List<List<Object?>> data)=>pw.Directionality(textDirection:pw.TextDirection.rtl,child:pw.Table.fromTextArray(
      headers:headers,data:data,headerStyle:pw.TextStyle(font:font,fontSize:8,color:PdfColors.white,fontWeight:pw.FontWeight.bold,letterSpacing:0,fontFallback:_fallback),headerDecoration:const pw.BoxDecoration(color:PdfColor.fromInt(0xff176B87)),cellStyle:pw.TextStyle(font:font,fontSize:8,letterSpacing:0,fontFallback:_fallback),cellAlignment:pw.Alignment.centerRight,border:pw.TableBorder(horizontalInside:pw.BorderSide(color:PdfColor.fromHex('#DCE5EB'),width:.5)),
    ));
    final weekday=(String value){final day=DateTime.tryParse(value)?.weekday;return switch(day){1=>'الاثنين',2=>'الثلاثاء',3=>'الأربعاء',4=>'الخميس',5=>'الجمعة',6=>'السبت',7=>'الأحد',_=>''};};
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,theme:pw.ThemeData.withFont(base:font),textDirection:pw.TextDirection.rtl,footer:(_)=>_centerFooter(center,font),build:(_)=>[
      ...header,
      pw.Text('تقرير السيارة • ${vehicle['name']} • ${vehicle['plate']??''}',style:pw.TextStyle(font:font,fontSize:18,fontWeight:pw.FontWeight.bold,letterSpacing:0,fontFallback:_fallback)),
      pw.Text('الموديل: ${vehicle['model']??''} • اللون: ${vehicle['color']??''} • ${vehicle['notes']??''}',style:pw.TextStyle(font:font,fontSize:9,letterSpacing:0,fontFallback:_fallback)),
      pw.SizedBox(height:8),
      table(['عدد الرحلات','إجمالي كمية المهمة','إجمالي الدبو','مصاريف ل.س','مصاريف USD','نسبة آخر توزيع','حصة آخر توزيع'],[[stats['trip_count']??0,stats['task_total']??0,stats['dabo_total']??0,stats['expenses_syp']??0,stats['expenses_usd']??0,'${stats['last_ratio']??0}%','${stats['last_share']??0}']]),
      pw.SizedBox(height:12),pw.Text('سجلات المهمات',style:pw.TextStyle(font:font,fontSize:13,fontWeight:pw.FontWeight.bold,letterSpacing:0,fontFallback:_fallback)),
      table(['التاريخ','اليوم','السائق','المعاون','كمية المهمة','كمية الدبو','التعبئة','المحاسبة'],jobs.map((j)=>[
        j['job_date']??'',
        weekday('${j['job_date']}'),
        j['driver_name']??'',
        j['assistant_name']??'',
        j['task_qty']??0,
        j['actual_dabol_qty']??0,
        refuelsForJob(j['id']),
        j['settled']==1?'محاسَب':'غير محاسَب',
      ]).toList()),
      pw.SizedBox(height:12),pw.Text('إيرادات المخزون المرتبطة بالمهمات',style:pw.TextStyle(font:font,fontSize:13,fontWeight:pw.FontWeight.bold,letterSpacing:0,fontFallback:_fallback)),
      table(['المهمة','المادة / المستودع','الكمية','التاريخ'],stock.map((x)=>[x['job_id']??'', '${x['product_name']??''} / ${x['warehouse_name']??''}',x['quantity']??0,x['created_at']??'']).toList()),
      pw.SizedBox(height:12),pw.Text('مصاريف السيارة',style:pw.TextStyle(font:font,fontSize:13,fontWeight:pw.FontWeight.bold,letterSpacing:0,fontFallback:_fallback)),
      table(['التاريخ','السبب','المبلغ','الصندوق'],expenses.map((x)=>[x['created_at']??'',x['memo']??'','${x['amount']??0} ${x['currency']??''}',x['cashbox']??'']).toList()),
    ]));
    await _showPreview(context,await doc.save(),'تقرير-سيارة-${vehicle['name']}.pdf','تقرير السيارة • ${vehicle['name']}');
  }

  static Future<void> showInvoicePreview(
    BuildContext context,
    Map<String, Object?> invoice,
    List<Map<String, Object?>> items,
    {Map<String, Object?> center = const {},}
  ) async {
    final doc = pw.Document();
    final font = await _font();
    final centerHeader = await _centerHeader(center, font);
    final paymentRows = (invoice['payments'] as List?)?.cast<Map<String, Object?>>() ?? const <Map<String, Object?>>[];
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        theme: pw.ThemeData.withFont(base: font),
        textDirection: pw.TextDirection.rtl,
        footer: (_) => _centerFooter(center,font),
        build: (_) => [
          ...centerHeader,
          pw.Text(
            'فاتورة ${invoice['kind']} رقم ${invoice['id']}',
            style: pw.TextStyle(
                font: font, fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            'الشخص: ${invoice['name']}  •  التاريخ: ${invoice['created_at']}',
            style: pw.TextStyle(font: font, fontSize: 10, color: PdfColors.grey700, letterSpacing: 0, fontFallback: _fallback),
          ),
          pw.SizedBox(height: 8),
          pw.Container(padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8), decoration: pw.BoxDecoration(color: PdfColor.fromHex('#EEF4F7'), borderRadius: pw.BorderRadius.circular(6)), child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('الحالة: ${invoice['payment'] ?? 'نقدي'}', style: pw.TextStyle(font: font, fontSize: 10, letterSpacing: 0, fontFallback: _fallback)), pw.Text('المدفوع: ${invoice['first_payment'] ?? 0} ${invoice['currency']} • المتبقي: ${(invoice['total'] as num) - ((invoice['first_payment'] as num?) ?? 0)} ${invoice['currency']}', style: pw.TextStyle(font: font, fontSize: 10, letterSpacing: 0, fontFallback: _fallback))])),
          if (paymentRows.isNotEmpty) ...[
            pw.SizedBox(height: 10),
            pw.Text('تفاصيل الدفعة', style: pw.TextStyle(font: font, fontSize: 11, fontWeight: pw.FontWeight.bold, letterSpacing: 0, fontFallback: _fallback)),
            pw.Directionality(textDirection: pw.TextDirection.rtl, child: pw.Table.fromTextArray(
              headers: ['الصندوق', 'المدفوع بعملة الصندوق', 'المعادل بعملة الفاتورة', 'سعر الصرف'],
              data: paymentRows.map((p) {
                final wallet = '${p['wallet']}';
                final label = switch (wallet) { 'GENERAL_SYP' => 'عام — ليرة سورية', 'GENERAL_USD' => 'عام — دولار', 'SHAM_SYP' => 'شام كاش — ليرة سورية', 'SHAM_USD' => 'شام كاش — دولار', _ => wallet };
                final paidCurrency = wallet.endsWith('_USD') ? 'USD' : 'SYP';
                return [label, '${p['amount']} $paidCurrency', '${p['invoice_amount']} ${invoice['currency']}', p['exchange_rate'] ?? '—'];
              }).toList(),
              headerStyle: pw.TextStyle(font: font, fontSize: 9, color: PdfColors.white, fontWeight: pw.FontWeight.bold, letterSpacing: 0, fontFallback: _fallback),
              headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xff176B87)),
              cellStyle: pw.TextStyle(font: font, fontSize: 9, letterSpacing: 0, fontFallback: _fallback),
              cellAlignment: pw.Alignment.centerRight,
              border: pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColor.fromHex('#DCE5EB'), width: .5)),
            )),
          ],
          pw.SizedBox(height: 18),
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Table.fromTextArray(
            headers: ['الإجمالي', 'السعر الإفرادي', 'الكمية', 'الوحدة', 'اسم المادة', 'م'],
            data: items
                .toList().asMap().entries.map((entry) { final x = entry.value; return [x['line_total'], x['unit_price'], x['quantity'], x['unit'], x['name'], entry.key + 1]; })
                .toList(),
            headerStyle: pw.TextStyle(font: font, fontSize: 10, color: PdfColors.white, fontWeight: pw.FontWeight.bold, letterSpacing: 0, fontFallback: _fallback),
            headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xff176B87)),
            cellStyle: pw.TextStyle(font: font, fontSize: 9, letterSpacing: 0, fontFallback: _fallback),
            cellAlignment: pw.Alignment.centerRight,
            border: pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColor.fromHex('#DCE5EB'), width: .5)),
            ),
          ),
          pw.SizedBox(height: 12),
          if ((invoice['discount'] as num? ?? 0) > 0)
            pw.Align(alignment: pw.Alignment.centerLeft, child: pw.Text('الخصم: ${invoice['discount']} ${invoice['currency']}', style: pw.TextStyle(font: font, letterSpacing: 0, fontFallback: _fallback))),
          pw.Container(alignment: pw.Alignment.centerLeft, padding: const pw.EdgeInsets.all(12), decoration: pw.BoxDecoration(color: PdfColor.fromHex('#123B5D'), borderRadius: pw.BorderRadius.circular(7)), child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text('الإجمالي: ${invoice['total']} ${invoice['currency']}', style: pw.TextStyle(font: font, color: PdfColors.white, fontSize: 15, fontWeight: pw.FontWeight.bold, letterSpacing: 0, fontFallback: _fallback)),
            if ((invoice['first_payment'] as num? ?? 0) > 0) pw.Text('المتبقي: ${(invoice['total'] as num) - (invoice['first_payment'] as num)} ${invoice['currency']}', style: pw.TextStyle(font: font, color: PdfColors.white, fontSize: 11, letterSpacing: 0, fontFallback: _fallback)),
          ])),
        ],
      ),
    );
    await _showPreview(context, await doc.save(), 'فاتورة-${invoice['id']}.pdf', 'معاينة الفاتورة');
  }
}
