import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'purchases_accounting_reports.dart';

const String _companyVatNumber = '312147386800003';

class _PdfTheme {
  final pw.Font regular;
  final pw.Font bold;
  final pw.MemoryImage logo;

  const _PdfTheme({
    required this.regular,
    required this.bold,
    required this.logo,
  });
}

Future<_PdfTheme> _loadPdfTheme() async {
  final regular = await PdfGoogleFonts.iBMPlexSansArabicRegular();
  final bold = await PdfGoogleFonts.iBMPlexSansArabicBold();
  final logoBytes = await rootBundle.load('assets/images/logo.png');
  return _PdfTheme(
    regular: regular,
    bold: bold,
    logo: pw.MemoryImage(logoBytes.buffer.asUint8List()),
  );
}

String _fmtMoney(num value) => '${value.toStringAsFixed(2)} ر.س';

String _fmtDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) return '—';
  final dt = DateTime.tryParse(raw);
  if (dt == null) return raw.split('T').first;
  final local = dt.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
}

String _orderStatusAr(String status) => switch (status) {
  'pending_review' => 'قيد المراجعة',
  'approved' => 'معتمد — قيد الاستلام',
  'received' => 'مستلم',
  'rejected' => 'مرفوض',
  'cancelled' => 'ملغى',
  _ => status,
};

String _paymentMethodAr(String method) => switch (method) {
  'cash' => 'نقدي (كاش)',
  'bank_transfer' => 'تحويل بنكي',
  'card' => 'شبكة / بطاقة',
  'cheque' => 'شيك',
  _ => method,
};

double computeOrderLineQty(Map<String, dynamic> line, String orderStatus) {
  if (orderStatus == 'received') {
    return ((line['qty_received'] ??
                line['qty_approved'] ??
                line['qty_requested']) as num?)
            ?.toDouble() ??
        0.0;
  }
  return ((line['qty_approved'] ?? line['qty_requested']) as num?)
          ?.toDouble() ??
      0.0;
}

double computeOrderTotal(Map<String, dynamic> order) {
  final status = (order['status'] as String?) ?? '';
  final lines = (order['lines'] as List?) ?? [];
  double total = 0.0;
  for (final raw in lines) {
    if (raw is Map<String, dynamic>) {
      final qty = computeOrderLineQty(raw, status);
      final cost = (raw['unit_cost'] as num?)?.toDouble() ?? 0.0;
      total += qty * cost;
    } else if (raw is Map) {
      final line = Map<String, dynamic>.from(raw);
      final qty = computeOrderLineQty(line, status);
      final cost = (line['unit_cost'] as num?)?.toDouble() ?? 0.0;
      total += qty * cost;
    }
  }
  return total;
}

/// ترويسة موحدة لمستندات المشتريات والحسابات (A4)
pw.Widget _buildDocumentHeader(
  _PdfTheme t, {
  required String title,
  required String docNumber,
  required String dateStr,
  String? badge,
}) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Row(
            children: [
              pw.Image(t.logo, width: 48, height: 48),
              pw.SizedBox(width: 10),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'دايت كنج',
                    style: pw.TextStyle(font: t.bold, fontSize: 18),
                  ),
                  pw.Text(
                    'الرقم الضريبي: $_companyVatNumber',
                    style: pw.TextStyle(
                      font: t.regular,
                      fontSize: 9,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                title,
                style: pw.TextStyle(
                  font: t.bold,
                  fontSize: 15,
                  color: PdfColors.amber800,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                'رقم المستند: $docNumber',
                style: pw.TextStyle(font: t.bold, fontSize: 10),
              ),
              pw.Text(
                'التاريخ: $dateStr',
                style: pw.TextStyle(
                  font: t.regular,
                  fontSize: 9,
                  color: PdfColors.grey700,
                ),
              ),
              if (badge != null && badge.isNotEmpty) ...[
                pw.SizedBox(height: 3),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: pw.BoxDecoration(
                    color: PdfColors.grey200,
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Text(
                    badge,
                    style: pw.TextStyle(font: t.bold, fontSize: 8),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
      pw.SizedBox(height: 10),
      pw.Divider(thickness: 1.2, color: PdfColors.grey400),
      pw.SizedBox(height: 10),
    ],
  );
}

pw.Widget _buildInfoBox(
  _PdfTheme t, {
  required String heading,
  required List<(String, String)> rows,
}) {
  return pw.Container(
    padding: const pw.EdgeInsets.all(10),
    decoration: pw.BoxDecoration(
      color: PdfColors.grey100,
      borderRadius: pw.BorderRadius.circular(6),
      border: pw.Border.all(color: PdfColors.grey300, width: 0.7),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          heading,
          style: pw.TextStyle(
            font: t.bold,
            fontSize: 10,
            color: PdfColors.grey800,
          ),
        ),
        pw.SizedBox(height: 5),
        ...rows.map(
          (r) => pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  r.$1,
                  style: pw.TextStyle(
                    font: t.regular,
                    fontSize: 9,
                    color: PdfColors.grey700,
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  child: pw.Text(
                    r.$2,
                    textAlign: pw.TextAlign.left,
                    style: pw.TextStyle(font: t.bold, fontSize: 9),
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

pw.Widget _buildSignaturesFooter(_PdfTheme t, {required List<String> labels}) {
  return pw.Column(
    children: [
      pw.SizedBox(height: 22),
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
        children: labels
            .map(
              (lbl) => pw.Column(
                children: [
                  pw.Text(
                    lbl,
                    style: pw.TextStyle(font: t.bold, fontSize: 9),
                  ),
                  pw.SizedBox(height: 24),
                  pw.Container(
                    width: 130,
                    height: 0.8,
                    color: PdfColors.grey500,
                  ),
                ],
              ),
            )
            .toList(),
      ),
    ],
  );
}

/// ── 1. طباعة فاتورة المشتريات / أمر التوريد (A4) ─────────────────────────────
Future<Uint8List> buildPurchaseInvoicePdf(
  Map<String, dynamic> order, {
  Map<String, dynamic>? supplierMeta,
}) async {
  final t = await _loadPdfTheme();
  final pdf = pw.Document();

  final status = (order['status'] as String?) ?? '';
  final orderNumber = (order['number'] as String?) ?? '—';
  final supplierName =
      (order['supplier_name'] as String?) ??
      (supplierMeta?['name'] as String?) ??
      '—';
  final supplierPhone =
      (order['supplier_phone'] as String?) ??
      (supplierMeta?['phone'] as String?) ??
      '—';
  final supplierTax = (supplierMeta?['tax_number'] as String?) ?? '—';
  final supplierAddress = (supplierMeta?['address'] as String?) ?? '—';

  final rawLines = (order['lines'] as List?) ?? [];
  final lines = rawLines
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();

  double totalQty = 0.0;
  double grandTotal = 0.0;
  for (final l in lines) {
    final qty = computeOrderLineQty(l, status);
    final cost = (l['unit_cost'] as num?)?.toDouble() ?? 0.0;
    totalQty += qty;
    grandTotal += qty * cost;
  }

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      textDirection: pw.TextDirection.rtl,
      build: (context) => [
        _buildDocumentHeader(
          t,
          title: 'فاتورة مشتريات / أمر توريد',
          docNumber: orderNumber,
          dateStr: _fmtDate(order['created_at'] as String?),
          badge: _orderStatusAr(status),
        ),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: _buildInfoBox(
                t,
                heading: 'بيانات المورد',
                rows: [
                  ('اسم المورد:', supplierName),
                  ('رقم الجوال:', supplierPhone),
                  if (supplierTax != '—' && supplierTax.isNotEmpty)
                    ('الرقم الضريبي:', supplierTax),
                  if (supplierAddress != '—' && supplierAddress.isNotEmpty)
                    ('العنوان:', supplierAddress),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: _buildInfoBox(
                t,
                heading: 'تفاصيل الفاتورة والطلب',
                rows: [
                  ('رقم الفاتورة:', orderNumber),
                  ('تاريخ الطلب:', _fmtDate(order['created_at'] as String?)),
                  (
                    'التوريد المتوقع:',
                    _fmtDate(order['expected_date'] as String?),
                  ),
                  (
                    'الأولوية:',
                    order['priority'] == 'urgent' ? 'عاجلة' : 'عادية',
                  ),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 14),
        pw.Text(
          'أصناف الفاتورة (${lines.length})',
          style: pw.TextStyle(font: t.bold, fontSize: 11),
        ),
        pw.SizedBox(height: 6),
        pw.TableHelper.fromTextArray(
          headers: [
            '#',
            'الصنف',
            'الوحدة',
            'مطلوب',
            'معتمد',
            'مستلم',
            'سعر الوحدة',
            'الإجمالي',
          ],
          data: List.generate(lines.length, (index) {
            final l = lines[index];
            final qtyReq = (l['qty_requested'] as num?)?.toDouble() ?? 0.0;
            final qtyApp = (l['qty_approved'] as num?)?.toDouble();
            final qtyRec = (l['qty_received'] as num?)?.toDouble();
            final effQty = computeOrderLineQty(l, status);
            final cost = (l['unit_cost'] as num?)?.toDouble() ?? 0.0;
            final lineTotal = effQty * cost;
            return [
              '${index + 1}',
              l['item_name']?.toString() ?? '—',
              (l['unit_code'] ?? l['unit'] ?? '—').toString(),
              qtyReq.toStringAsFixed(2),
              qtyApp != null ? qtyApp.toStringAsFixed(2) : '—',
              qtyRec != null ? qtyRec.toStringAsFixed(2) : '—',
              cost.toStringAsFixed(2),
              lineTotal.toStringAsFixed(2),
            ];
          }),
          headerStyle: pw.TextStyle(
            font: t.bold,
            fontSize: 8.5,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
          cellStyle: pw.TextStyle(font: t.regular, fontSize: 8.5),
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          cellAlignment: pw.Alignment.center,
          cellAlignments: {1: pw.Alignment.centerRight},
          columnWidths: {
            0: const pw.FlexColumnWidth(0.6),
            1: const pw.FlexColumnWidth(3.0),
            2: const pw.FlexColumnWidth(1.0),
            3: const pw.FlexColumnWidth(1.1),
            4: const pw.FlexColumnWidth(1.1),
            5: const pw.FlexColumnWidth(1.1),
            6: const pw.FlexColumnWidth(1.3),
            7: const pw.FlexColumnWidth(1.5),
          },
        ),
        pw.SizedBox(height: 14),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.end,
          children: [
            pw.Container(
              width: 240,
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColors.amber50,
                borderRadius: pw.BorderRadius.circular(6),
                border: pw.Border.all(color: PdfColors.amber400, width: 0.8),
              ),
              child: pw.Column(
                children: [
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        'إجمالي الكميات المعتمدة/المستلمة:',
                        style: pw.TextStyle(font: t.regular, fontSize: 9),
                      ),
                      pw.Text(
                        totalQty.toStringAsFixed(2),
                        style: pw.TextStyle(font: t.bold, fontSize: 9),
                      ),
                    ],
                  ),
                  pw.Divider(color: PdfColors.amber200, thickness: 0.6),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        'الإجمالي المستحق للفاتورة:',
                        style: pw.TextStyle(font: t.bold, fontSize: 11),
                      ),
                      pw.Text(
                        _fmtMoney(grandTotal),
                        style: pw.TextStyle(
                          font: t.bold,
                          fontSize: 12,
                          color: PdfColors.amber900,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (order['notes'] != null &&
            order['notes'].toString().trim().isNotEmpty) ...[
          pw.SizedBox(height: 12),
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.Text(
              'ملاحظات: ${order['notes']}',
              style: pw.TextStyle(font: t.regular, fontSize: 9),
            ),
          ),
        ],
        _buildSignaturesFooter(
          t,
          labels: ['إعداد المحاسب', 'اعتماد الإدارة', 'استلام المستودع'],
        ),
      ],
    ),
  );

  return pdf.save();
}

/// ── 2. طباعة سند صرف لمورد (بند دفع) ─────────────────────────────────────────
Future<Uint8List> buildSupplierPaymentPdf(
  Map<String, dynamic> payment, {
  double? balanceBefore,
  double? balanceAfter,
}) async {
  final t = await _loadPdfTheme();
  final pdf = pw.Document();

  final voucherNumber = (payment['voucher_number'] as String?) ?? '—';
  final supplierName = (payment['supplier_name'] as String?) ?? '—';
  final supplierPhone = (payment['supplier_phone'] as String?) ?? '—';
  final supplierTax = (payment['supplier_tax_number'] as String?) ?? '—';
  final amount = (payment['amount'] as num?)?.toDouble() ?? 0.0;
  final method = (payment['payment_method'] as String?) ?? 'cash';
  final dateStr = _fmtDate(payment['payment_date'] as String?);
  final refNumber = (payment['reference_number'] as String?) ?? '';
  final orderNumber = (payment['order_number'] as String?) ?? '';
  final notes = (payment['notes'] as String?) ?? '';
  final status = (payment['status'] as String?) ?? 'posted';

  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(26),
      textDirection: pw.TextDirection.rtl,
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          _buildDocumentHeader(
            t,
            title: 'سند صرف لمورد (بند دفع)',
            docNumber: voucherNumber,
            dateStr: dateStr,
            badge: status == 'cancelled' ? 'ملغى' : 'سند معتمد',
          ),
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: PdfColors.green50,
              borderRadius: pw.BorderRadius.circular(8),
              border: pw.Border.all(color: PdfColors.green300, width: 1),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'يصرف إلى المورد / السادة:',
                      style: pw.TextStyle(
                        font: t.regular,
                        fontSize: 9,
                        color: PdfColors.grey700,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      supplierName,
                      style: pw.TextStyle(font: t.bold, fontSize: 14),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'المبلغ المدفوع:',
                      style: pw.TextStyle(
                        font: t.regular,
                        fontSize: 9,
                        color: PdfColors.grey700,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      _fmtMoney(amount),
                      style: pw.TextStyle(
                        font: t.bold,
                        fontSize: 18,
                        color: PdfColors.green900,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: _buildInfoBox(
                  t,
                  heading: 'بيانات المورد',
                  rows: [
                    ('اسم المورد:', supplierName),
                    ('رقم الجوال:', supplierPhone),
                    if (supplierTax != '—' && supplierTax.isNotEmpty)
                      ('الرقم الضريبي:', supplierTax),
                  ],
                ),
              ),
              pw.SizedBox(width: 12),
              pw.Expanded(
                child: _buildInfoBox(
                  t,
                  heading: 'تفاصيل الدفع',
                  rows: [
                    ('طريقة الدفع:', _paymentMethodAr(method)),
                    ('تاريخ السداد:', dateStr),
                    if (refNumber.isNotEmpty) ('رقم المرجع / الحوالة:', refNumber),
                    if (orderNumber.isNotEmpty)
                      ('مقابل فاتورة رقم:', orderNumber),
                  ],
                ),
              ),
            ],
          ),
          if (balanceBefore != null && balanceAfter != null) ...[
            pw.SizedBox(height: 14),
            _buildInfoBox(
              t,
              heading: 'ملخص الأثر المحاسبي على حساب المورد',
              rows: [
                ('الرصيد المستحق قبل الدفع:', _fmtMoney(balanceBefore)),
                ('(-) قيمة هذا السند:', _fmtMoney(amount)),
                ('(=) الرصيد المتبقي للمورد بعد الدفع:', _fmtMoney(balanceAfter)),
              ],
            ),
          ],
          if (notes.isNotEmpty) ...[
            pw.SizedBox(height: 14),
            _buildInfoBox(
              t,
              heading: 'البيان والملاحظات',
              rows: [('الملاحظات:', notes)],
            ),
          ],
          pw.Spacer(),
          _buildSignaturesFooter(
            t,
            labels: ['المحاسب', 'اعتماد المدير المالي', 'توقيع المستلم (المورد)'],
          ),
        ],
      ),
    ),
  );

  return pdf.save();
}

/// ── 3. طباعة كشف حساب مورد تفصيلي (A4) ───────────────────────────────────────
Future<Uint8List> buildSupplierStatementPdf(
  Map<String, dynamic> statementData,
) async {
  final t = await _loadPdfTheme();
  final pdf = pw.Document();

  final supplier =
      (statementData['supplier'] as Map<String, dynamic>?) ?? {};
  final summary =
      (statementData['summary'] as Map<String, dynamic>?) ?? {};
  final rawEntries = (statementData['entries'] as List?) ?? [];
  final entries = rawEntries
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();

  final supplierName = (supplier['name'] as String?) ?? '—';
  final supplierPhone = (supplier['phone'] as String?) ?? '—';
  final supplierTax = (supplier['tax_number'] as String?) ?? '—';
  final opening = (summary['opening_balance'] as num?)?.toDouble() ?? 0.0;
  final totalPurchases = (summary['total_purchases'] as num?)?.toDouble() ?? 0.0;
  final totalPaid = (summary['total_paid'] as num?)?.toDouble() ?? 0.0;
  final balanceDue = (summary['balance_due'] as num?)?.toDouble() ?? 0.0;

  final today = DateTime.now();
  final todayStr =
      '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(22),
      textDirection: pw.TextDirection.rtl,
      build: (context) => [
        _buildDocumentHeader(
          t,
          title: 'كشف حساب مورد',
          docNumber: supplierName,
          dateStr: todayStr,
          badge: balanceDue > 0.01
              ? 'مستحق للمورد: ${_fmtMoney(balanceDue)}'
              : 'الحساب متوازن',
        ),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: _buildInfoBox(
                t,
                heading: 'بيانات المورد',
                rows: [
                  ('الاسم:', supplierName),
                  ('الجوال:', supplierPhone),
                  if (supplierTax != '—' && supplierTax.isNotEmpty)
                    ('الرقم الضريبي:', supplierTax),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: _buildInfoBox(
                t,
                heading: 'الخلاصة المحاسبية',
                rows: [
                  ('الرصيد الافتتاحي:', _fmtMoney(opening)),
                  ('إجمالي المشتريات (دائن +):', _fmtMoney(totalPurchases)),
                  ('إجمالي المدفوعات (مدين -):', _fmtMoney(totalPaid)),
                  ('الرصيد المستحق المتبقي:', _fmtMoney(balanceDue)),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 14),
        pw.Text(
          'حركات الحساب (${entries.length})',
          style: pw.TextStyle(font: t.bold, fontSize: 11),
        ),
        pw.SizedBox(height: 6),
        pw.TableHelper.fromTextArray(
          headers: [
            'التاريخ',
            'المرجع',
            'البيان',
            'دائن (+ مشتريات)',
            'مدين (- مدفوعات)',
            'الرصيد التراكمي',
          ],
          data: entries.map((e) {
            final credit = (e['credit'] as num?)?.toDouble() ?? 0.0;
            final debit = (e['debit'] as num?)?.toDouble() ?? 0.0;
            final bal = (e['running_balance'] as num?)?.toDouble() ?? 0.0;
            return [
              _fmtDate(e['date'] as String?),
              (e['ref_number'] as String?) ?? '—',
              (e['description'] as String?) ?? '—',
              credit > 0 ? credit.toStringAsFixed(2) : '—',
              debit > 0 ? debit.toStringAsFixed(2) : '—',
              bal.toStringAsFixed(2),
            ];
          }).toList(),
          headerStyle: pw.TextStyle(
            font: t.bold,
            fontSize: 8,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
          cellStyle: pw.TextStyle(font: t.regular, fontSize: 8),
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          cellAlignment: pw.Alignment.center,
          cellAlignments: {2: pw.Alignment.centerRight},
          columnWidths: {
            0: const pw.FlexColumnWidth(1.4),
            1: const pw.FlexColumnWidth(1.6),
            2: const pw.FlexColumnWidth(3.0),
            3: const pw.FlexColumnWidth(1.3),
            4: const pw.FlexColumnWidth(1.3),
            5: const pw.FlexColumnWidth(1.4),
          },
        ),
        _buildSignaturesFooter(
          t,
          labels: ['إعداد المحاسب', 'مطابقة المورد'],
        ),
      ],
    ),
  );

  return pdf.save();
}

String _fmtDt(DateTime dt) =>
    '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

/// ── 4. التقرير المحاسبي الشامل للمشتريات والموردين وأعمار الذمم (A4) ────────
Future<Uint8List> buildPurchasesAccountingReportPdf(
  PurchasesAccountingReport report,
) async {
  final t = await _loadPdfTheme();
  final pdf = pw.Document();
  final s = report.summary;
  final todayStr = _fmtDt(DateTime.now());

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(22),
      textDirection: pw.TextDirection.rtl,
      build: (context) => [
        _buildDocumentHeader(
          t,
          title: 'التقرير المحاسبي للمشتريات والموردين',
          docNumber: 'AP-${_fmtDt(report.from)} إلى ${_fmtDt(report.to)}',
          dateStr: todayStr,
          badge: report.supplierNameFilter,
        ),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: _buildInfoBox(
                t,
                heading: 'ملخص المشتريات والانحراف (الفترة)',
                rows: [
                  ('المشتريات المستلمة فعلياً:', _fmtMoney(s.periodReceivedValue)),
                  ('أوامر معتمدة قيد الاستلام:', _fmtMoney(s.periodApprovedPendingValue)),
                  ('إجمالي المشتريات المعتمدة:', _fmtMoney(s.periodAccruedPurchases)),
                  ('انحراف الاستلام (معتمد - مستلم):', _fmtMoney(s.periodVarianceAmount)),
                  ('المدفوع للموردين في الفترة:', _fmtMoney(s.periodPaid)),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: _buildInfoBox(
                t,
                heading: 'ميزان الذمم الدائنة وأعمارها',
                rows: [
                  ('الأرصدة الافتتاحية المرحلة:', _fmtMoney(s.openingBalance)),
                  ('صافي المستحق للموردين:', _fmtMoney(s.closingBalanceDue)),
                  ('ذمم 0 - 30 يوم:', _fmtMoney(s.ageing0To30)),
                  ('ذمم 31 - 60 يوم:', _fmtMoney(s.ageing31To60)),
                  ('ذمم +60 يوم:', _fmtMoney(s.ageing61Plus)),
                ],
              ),
            ),
          ],
        ),
        if (report.paymentMethods.isNotEmpty) ...[
          pw.SizedBox(height: 12),
          pw.Text(
            'توزيع المدفوعات حسب وسيلة الدفع (${s.paymentsCount} سند)',
            style: pw.TextStyle(font: t.bold, fontSize: 10.5),
          ),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headers: ['وسيلة الدفع', 'عدد السندات', 'المبلغ المدفوع', 'النسبة %'],
            data: report.paymentMethods
                .map(
                  (pm) => [
                    pm.label,
                    '${pm.count}',
                    _fmtMoney(pm.amount),
                    '${pm.percentage.toStringAsFixed(1)}%',
                  ],
                )
                .toList(),
            headerStyle: pw.TextStyle(
              font: t.bold,
              fontSize: 8.5,
              color: PdfColors.white,
            ),
            headerDecoration:
                const pw.BoxDecoration(color: PdfColors.blueGrey800),
            cellStyle: pw.TextStyle(font: t.regular, fontSize: 8.5),
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            cellAlignment: pw.Alignment.center,
          ),
        ],
        pw.SizedBox(height: 14),
        pw.Text(
          'أرصدة وذمم الموردين (${report.supplierRows.length})',
          style: pw.TextStyle(font: t.bold, fontSize: 10.5),
        ),
        pw.SizedBox(height: 4),
        pw.TableHelper.fromTextArray(
          headers: [
            '#',
            'المورد',
            'الافتتاحي',
            'المشتريات',
            'المسدد',
            'المستحق',
            '0-30 ي',
            '31-60 ي',
            '+60 ي',
          ],
          data: List.generate(report.supplierRows.length, (i) {
            final row = report.supplierRows[i];
            return [
              '${i + 1}',
              row.name,
              row.openingBalance.toStringAsFixed(2),
              row.totalPurchases.toStringAsFixed(2),
              row.totalPaid.toStringAsFixed(2),
              row.balanceDue.toStringAsFixed(2),
              row.ageing0To30.toStringAsFixed(2),
              row.ageing31To60.toStringAsFixed(2),
              row.ageing61Plus.toStringAsFixed(2),
            ];
          }),
          headerStyle: pw.TextStyle(
            font: t.bold,
            fontSize: 8,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
          cellStyle: pw.TextStyle(font: t.regular, fontSize: 7.8),
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          cellAlignment: pw.Alignment.center,
          cellAlignments: {1: pw.Alignment.centerRight},
        ),
        if (report.itemRows.isNotEmpty) ...[
          pw.SizedBox(height: 14),
          pw.Text(
            'تحليل المشتريات حسب الأصناف (${report.itemRows.length})',
            style: pw.TextStyle(font: t.bold, fontSize: 10.5),
          ),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headers: [
              '#',
              'الصنف',
              'الوحدة',
              'الكمية',
              'متوسط التكلفة',
              'إجمالي الإنفاق',
              'المساهمة %',
            ],
            data: List.generate(report.itemRows.length, (i) {
              final it = report.itemRows[i];
              return [
                '${i + 1}',
                it.itemName,
                it.unit,
                it.totalQty.toStringAsFixed(2),
                it.weightedAvgCost.toStringAsFixed(2),
                it.totalSpend.toStringAsFixed(2),
                '${it.spendSharePct.toStringAsFixed(1)}%',
              ];
            }),
            headerStyle: pw.TextStyle(
              font: t.bold,
              fontSize: 8,
              color: PdfColors.white,
            ),
            headerDecoration:
                const pw.BoxDecoration(color: PdfColors.blueGrey800),
            cellStyle: pw.TextStyle(font: t.regular, fontSize: 8),
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            cellAlignment: pw.Alignment.center,
            cellAlignments: {1: pw.Alignment.centerRight},
          ),
        ],
        _buildSignaturesFooter(
          t,
          labels: ['إعداد المحاسب', 'مراجعة المدير المالي', 'اعتماد الإدارة'],
        ),
      ],
    ),
  );

  return pdf.save();
}

/// ── 5. طباعة تقرير أرصدة وذمم الموردين (A4) ──────────────────────────────────
Future<Uint8List> buildSuppliersLedgerPdf(
  PurchasesAccountingReport report,
) async {
  final suppliers = report.supplierRows;
  final summary = report.summary;
  final filterLabel = report.supplierNameFilter;

  final t = await _loadPdfTheme();
  final pdf = pw.Document();
  final todayStr = _fmtDt(DateTime.now());

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(22),
      textDirection: pw.TextDirection.rtl,
      build: (context) => [
        _buildDocumentHeader(
          t,
          title: 'تقرير أرصدة وذمم الموردين',
          docNumber: '${suppliers.length} مورد',
          dateStr: todayStr,
          badge: filterLabel,
        ),
        _buildInfoBox(
          t,
          heading: 'ملخص الذمم الدائنة',
          rows: [
            ('إجمالي الأرصدة الافتتاحية:', _fmtMoney(summary.openingBalance)),
            ('إجمالي المشتريات:', _fmtMoney(summary.allTimePurchases)),
            ('إجمالي المدفوعات:', _fmtMoney(summary.allTimePaid)),
            ('صافي الرصيد المستحق للموردين:', _fmtMoney(summary.closingBalanceDue)),
          ],
        ),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: [
            '#',
            'المورد',
            'الافتتاحي',
            'المشتريات',
            'المسدد',
            'المستحق',
            'نسبة السداد',
          ],
          data: List.generate(suppliers.length, (i) {
            final s = suppliers[i];
            return [
              '${i + 1}',
              s.name,
              s.openingBalance.toStringAsFixed(2),
              s.totalPurchases.toStringAsFixed(2),
              s.totalPaid.toStringAsFixed(2),
              s.balanceDue.toStringAsFixed(2),
              '${s.settlementRatePct.toStringAsFixed(1)}%',
            ];
          }),
          headerStyle: pw.TextStyle(
            font: t.bold,
            fontSize: 8.5,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
          cellStyle: pw.TextStyle(font: t.regular, fontSize: 8.5),
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          cellAlignment: pw.Alignment.center,
          cellAlignments: {1: pw.Alignment.centerRight},
        ),
        _buildSignaturesFooter(
          t,
          labels: ['إعداد المحاسب', 'اعتماد الإدارة'],
        ),
      ],
    ),
  );

  return pdf.save();
}

/// ── 6. طباعة سجل سندات الصرف للموردين (A4) ──────────────────────────────────
Future<Uint8List> buildSupplierPaymentsRegisterPdf(
  PurchasesAccountingReport report,
) async {
  final payments = report.periodPayments;
  final supplierLabel = report.supplierNameFilter;

  final t = await _loadPdfTheme();
  final pdf = pw.Document();
  final todayStr = _fmtDt(DateTime.now());

  double totalPosted = 0;
  int postedCount = 0;
  for (final p in payments) {
    if (p['status'] != 'cancelled') {
      totalPosted += (p['amount'] as num?)?.toDouble() ?? 0.0;
      postedCount++;
    }
  }

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(22),
      textDirection: pw.TextDirection.rtl,
      build: (context) => [
        _buildDocumentHeader(
          t,
          title: 'سجل سندات الصرف للموردين',
          docNumber: '$postedCount سند معتمد',
          dateStr: todayStr,
          badge: supplierLabel,
        ),
        _buildInfoBox(
          t,
          heading: 'ملخص المدفوعات',
          rows: [
            ('عدد السندات المعتمدة:', '$postedCount سند'),
            ('إجمالي المدفوعات المعتمدة:', _fmtMoney(totalPosted)),
          ],
        ),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headers: [
            '#',
            'رقم السند',
            'المورد',
            'التاريخ',
            'الطريقة',
            'الحالة',
            'المبلغ',
          ],
          data: List.generate(payments.length, (i) {
            final p = payments[i];
            final isCancelled = p['status'] == 'cancelled';
            final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
            return [
              '${i + 1}',
              (p['voucher_number'] as String?) ?? '—',
              (p['supplier_name'] as String?) ?? '—',
              _fmtDate(p['payment_date'] as String?),
              _paymentMethodAr((p['payment_method'] as String?) ?? 'cash'),
              isCancelled ? 'ملغى' : 'معتمد',
              amt.toStringAsFixed(2),
            ];
          }),
          headerStyle: pw.TextStyle(
            font: t.bold,
            fontSize: 8.5,
            color: PdfColors.white,
          ),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
          cellStyle: pw.TextStyle(font: t.regular, fontSize: 8.5),
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          cellAlignment: pw.Alignment.center,
          cellAlignments: {2: pw.Alignment.centerRight},
        ),
        _buildSignaturesFooter(
          t,
          labels: ['إعداد المحاسب', 'اعتماد المدير المالي'],
        ),
      ],
    ),
  );

  return pdf.save();
}
