import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class PdfService {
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
  ) async {
    final viewport = MediaQuery.sizeOf(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: (viewport.width - 32).clamp(320.0, 1100.0).toDouble(),
          height: (viewport.height - 32).clamp(320.0, 820.0).toDouble(),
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
                  initialPageFormat: PdfPageFormat.a4,
                  canChangePageFormat: false,
                  canChangeOrientation: false,
                  canDebug: false,
                  allowPrinting: true,
                  allowSharing: true,
                  maxPageWidth: 850,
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
    {Map<String, Object?> center = const {}, Map<String, Object?> balances = const {}, Map<String, Object?> walletTotals = const {}, Map<int, List<Map<String, Object?>>> invoiceItems = const {},}
  ) async {
    final doc = pw.Document();
    final font = await _font();
    final centerHeader = await _centerHeader(center, font);
    final statementData = _statementRows(rows);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        theme: pw.ThemeData.withFont(base: font),
        textDirection: pw.TextDirection.rtl,
        footer: (_) => _centerFooter(center,font),
        build: (_) => [
          ...centerHeader,
          pw.Container(padding: const pw.EdgeInsets.all(12), decoration: pw.BoxDecoration(color: PdfColor.fromHex('#123B5D'), borderRadius: pw.BorderRadius.circular(8)), child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text('كشف حساب', style: pw.TextStyle(font: font, fontSize: 20, color: PdfColors.white, fontWeight: pw.FontWeight.bold)), pw.Text(person, style: pw.TextStyle(font: font, fontSize: 15, color: PdfColors.white))])),
          pw.SizedBox(height: 18),
          ..._statementContent(rows, statementData, invoiceItems, font),
          if (balances.isNotEmpty) ...[
            pw.SizedBox(height: 12),
            pw.Text('الملخص المالي', style: pw.TextStyle(font: font, fontSize: 13, fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#123B5D'), letterSpacing: 0, fontFallback: _fallback)),
            pw.SizedBox(height: 6),
            pw.Row(children: [
              _summaryCard('الرصيد ل.س', '${balances['balance_syp'] ?? 0}', font, width: 250), pw.SizedBox(width: 8),
              _summaryCard('الرصيد USD', '${balances['balance_usd'] ?? 0}', font, width: 250),
            ]),
            pw.SizedBox(height: 6),
            pw.Row(children: [
              _summaryCard('عام • ل.س', '${walletTotals['GENERAL_SYP'] ?? 0}', font, width: 122), pw.SizedBox(width: 5),
              _summaryCard('عام • USD', '${walletTotals['GENERAL_USD'] ?? 0}', font, width: 122), pw.SizedBox(width: 5),
              _summaryCard('شام كاش • ل.س', '${walletTotals['SHAM_SYP'] ?? 0}', font, width: 122), pw.SizedBox(width: 5),
              _summaryCard('شام كاش • USD', '${walletTotals['SHAM_USD'] ?? 0}', font, width: 122),
            ]),
          ],
        ],
      ),
    );
    await _showPreview(context, await doc.save(), 'كشف-$person.pdf', 'معاينة كشف الحساب • $person');
  }

  static List<List<Object?>> _statementRows(List<Map<String, Object?>> rows) {
    final balances = <String, double>{};
    return rows.map((r) {
      final currency = '${r['currency'] ?? 'SYP'}';
      final signed = (r['balance_delta'] as num?)?.toDouble() ?? 0;
      final cumulative = (balances[currency] ?? 0) + signed;
      balances[currency] = cumulative;
      return [r['created_at'] ?? '', r['kind'] ?? '', r['memo'] ?? '', signed > 0 ? signed : '', signed < 0 ? -signed : '', '${cumulative.toStringAsFixed(2)} $currency'];
    }).toList();
  }

  static List<pw.Widget> _statementContent(List<Map<String,Object?>> rows, List<List<Object?>> data, Map<int,List<Map<String,Object?>>> items, pw.Font font) {
    const mainWidths = <double>[66, 62, 175, 62, 62, 85];
    const detailWidths = <double>[160, 55, 55, 88, 88];
    pw.Widget cells(List<Object?> values, List<double> widths, {bool header = false, bool detail = false}) =>
        pw.Container(
          width: widths.fold<double>(0, (sum, width) => sum + width),
          decoration: pw.BoxDecoration(
            color: header ? PdfColor.fromHex(detail ? '#47788E' : '#176B87') : null,
            border: pw.Border(bottom: pw.BorderSide(color: PdfColor.fromHex('#DCE5EB'), width: .5)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < widths.length; index++)
                pw.Container(
                  width: widths[index],
                  padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                  child: pw.Text(
                    index < values.length ? '${values[index] ?? ''}' : '',
                    maxLines: header ? 2 : 4,
                    overflow: pw.TextOverflow.clip,
                    textAlign: pw.TextAlign.right,
                    style: pw.TextStyle(
                      font: font,
                      fontSize: header ? (detail ? 8 : 9) : 8,
                      color: header ? PdfColors.white : PdfColors.black,
                      fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
                      letterSpacing: 0,
                      fontFallback: _fallback,
                    ),
                  ),
                ),
            ],
          ),
        );
    return [
      pw.Directionality(textDirection: pw.TextDirection.rtl, child: cells(const ['التاريخ', 'النوع', 'البيان', 'مدين - عليه', 'دائن - له', 'الرصيد التراكمي'], mainWidths, header: true)),
      for(var i=0;i<rows.length;i++)...[
        pw.Directionality(textDirection: pw.TextDirection.rtl, child: cells(data[i], mainWidths)),
        if(rows[i]['invoice_id']!=null)...[
          pw.SizedBox(height:3),
          pw.Text('بنود الفاتورة رقم ${rows[i]['invoice_id']}',style:pw.TextStyle(font:font,fontSize:8,fontWeight:pw.FontWeight.bold,letterSpacing:0,fontFallback:_fallback)),
          pw.Directionality(textDirection: pw.TextDirection.rtl, child: pw.Column(children: [
            cells(const ['اسم المادة', 'الوحدة', 'الكمية', 'السعر الإفرادي', 'الإجمالي'], detailWidths, header: true, detail: true),
            for (final item in items[rows[i]['invoice_id']] ?? const <Map<String, Object?>>[])
              cells([item['name'], item['unit'], item['quantity'], item['unit_price'], item['line_total']], detailWidths, detail: true),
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
