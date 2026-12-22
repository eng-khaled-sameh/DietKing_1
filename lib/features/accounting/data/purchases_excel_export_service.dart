import 'dart:io';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';

import 'purchases_accounting_reports.dart';
import 'purchases_pdf_builder.dart';

/// ═══════════════════════════════════════════════════════════════════
/// PurchasesExcelExportService — تصدير تقارير المشتريات وطلبات التوريد
/// ═══════════════════════════════════════════════════════════════════
class PurchasesExcelExportService {
  PurchasesExcelExportService._();

  static final DateFormat _df = DateFormat('yyyy-MM-dd');
  static final DateFormat _dtf = DateFormat('yyyy-MM-dd HH:mm');
  static final NumberFormat _money = NumberFormat('#,##0.00', 'ar');

  // الألوان الرسمية
  static const String _cHeaderBg = '#1B365D';    // نيلي داكن
  static const String _cHeaderFg = '#FFFFFF';    // أبيض
  static const String _cSubHeaderBg = '#2E6DA4'; // أزرق متوسط
  static const String _cKpiBg = '#EBF3FA';       // خلفية كروت الملخص
  static const String _cTotalBg = '#FFC107';     // أصفر ذهبي للإجماليات
  static const String _cAltRow = '#F8FAFC';      // صف متبادل

  // أعراض الأعمدة (A..K)
  static const List<double> _colWidths = [
    6,  // A: م
    16, // B: رقم طلب التوريد
    20, // C: المورد
    16, // D: هاتف المورد
    12, // E: الأولوية
    16, // F: الحالة
    16, // G: تاريخ الإنشاء
    16, // H: تاريخ التوريد المتوقع
    55, // I: المنتجات والأصناف الموردة والكميات والتكلفة (عرض واسع للنقر والتمدد)
    18, // J: إجمالي التكلفة المقدرة (ر.س)
    25, // K: ملاحظات الطلب
  ];

  static Future<String?> exportPurchasesReport({
    required List<Map<String, dynamic>> orders,
    String? statusFilter,
  }) async {
    final excel = Excel.createExcel();
    const sheetName = 'تقرير المشتريات والتوريد';
    final sh = excel[sheetName];
    excel.setDefaultSheet(sheetName);
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    sh.isRTL = true;

    // ضبط أعراض الأعمدة
    for (int i = 0; i < _colWidths.length; i++) {
      sh.setColumnWidth(i, _colWidths[i]);
    }

    int row = 0;

    // ── 1. العنوان الرئيسي ──────────────────────────────────────
    const mainTitle = 'تقرير طلبات التوريد والمشتريات للمستودع العام — دايت كنج';

    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: 10,
      value: mainTitle,
      bold: true,
      fontSize: 14,
      bgHex: _cHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 32,
    );
    row++;

    // ── 2. معلومات التقرير ───────────────────────────────────────
    final statusText = (statusFilter != null && statusFilter.isNotEmpty)
        ? '   |   تصفية الحالة: $statusFilter'
        : '   |   الحالة: جميع الحالات';
    final subTitle =
        'المشتريات العامة (المستودع الرئيسي)   |   تاريخ الاستخراج: ${_dtf.format(DateTime.now())}   |   إجمالي الطلبات: ${orders.length}$statusText';
    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: 10,
      value: subTitle,
      bold: false,
      fontSize: 10,
      bgHex: _cSubHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 22,
    );
    row += 2;

    // ── 3. كروت مؤشرات الأداء (KPIs) ────────────────────────────
    int pendingCount = 0;
    int approvedCount = 0;
    int receivedCount = 0;
    int rejectedCount = 0;
    double sumEstimatedCost = 0;

    for (final o in orders) {
      final st = (o['status'] as String? ?? '').toLowerCase();
      if (st == 'pending_review') {
        pendingCount++;
      } else if (st == 'approved') {
        approvedCount++;
      } else if (st == 'received') {
        receivedCount++;
      } else if (st == 'rejected' || st == 'cancelled') {
        rejectedCount++;
        continue;
      }

      if (st == 'approved' || st == 'received') {
        sumEstimatedCost += computeOrderTotal(o);
      }
    }

    _styleCell(sh, col: 0, row: row, value: 'المؤشر', bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg);
    _styleCell(sh, col: 1, row: row, value: 'إجمالي الطلبات', bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg);
    _styleCell(sh, col: 2, row: row, value: 'قيد المراجعة', bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg);
    _styleCell(sh, col: 3, row: row, value: 'معتمد (بانتظار الاستلام)', bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg);
    _styleCell(sh, col: 4, row: row, value: 'مستلم بالمستودع', bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg);
    _styleCell(sh, col: 5, row: row, value: 'مرفوض / ملغى', bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg);
    _styleCell(sh, col: 6, row: row, value: 'إجمالي التكلفة المقدرة', bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg);
    row++;

    _styleCell(sh, col: 0, row: row, value: 'القيمة', bold: true, bgHex: _cKpiBg);
    _styleCell(sh, col: 1, row: row, value: '${orders.length} طلب', bold: true, bgHex: _cKpiBg);
    _styleCell(sh, col: 2, row: row, value: '$pendingCount طلب', bold: true, bgHex: '#FFF3CD', fgHex: '#856404');
    _styleCell(sh, col: 3, row: row, value: '$approvedCount طلب', bold: true, bgHex: '#D1ECF1', fgHex: '#0C5460');
    _styleCell(sh, col: 4, row: row, value: '$receivedCount طلب', bold: true, bgHex: '#D4EDDA', fgHex: '#155724');
    _styleCell(sh, col: 5, row: row, value: '$rejectedCount طلب', bold: true, bgHex: '#F8D7DA', fgHex: '#721C24');
    _styleCell(sh, col: 6, row: row, value: _money.format(sumEstimatedCost), bold: true, bgHex: _cKpiBg);
    row += 2;

    // ── 4. ترويسة جدول طلبات التوريد ────────────────────────────
    final tableHeaders = [
      'م',
      'رقم طلب التوريد',
      'المورد',
      'هاتف المورد',
      'الأولوية',
      'الحالة',
      'تاريخ الإنشاء',
      'تاريخ التوريد المتوقع',
      'المنتجات والأصناف الموردة (انقر على الخلية لعرض التفاصيل الكاملة)',
      'إجمالي التكلفة (ر.س)',
      'ملاحظات الطلب',
    ];

    for (int c = 0; c < tableHeaders.length; c++) {
      _styleCell(
        sh,
        col: c,
        row: row,
        value: tableHeaders[c],
        bold: true,
        fontSize: 10,
        bgHex: _cHeaderBg,
        fgHex: _cHeaderFg,
        border: true,
      );
    }
    sh.setRowHeight(row, 26);
    row++;

    // ── 5. تعبئة صفوف طلبات التوريد ─────────────────────────────
    for (int i = 0; i < orders.length; i++) {
      final o = orders[i];
      final bg = i.isEven ? '#FFFFFF' : _cAltRow;

      final number = o['number'] as String? ?? '—';
      final supplier = o['supplier_name'] as String? ?? '—';
      final phone = o['supplier_phone'] as String? ?? '—';
      final priority = o['priority'] == 'urgent' ? 'عاجل ⚠️' : 'عادي';
      final statusRaw = (o['status'] as String? ?? '').toLowerCase();

      String statusLabel;
      String statusFg = '#000000';
      if (statusRaw == 'approved') {
        statusLabel = 'معتمد';
        statusFg = '#0C5460';
      } else if (statusRaw == 'received') {
        statusLabel = 'مستلم';
        statusFg = '#155724';
      } else if (statusRaw == 'rejected') {
        statusLabel = 'مرفوض';
        statusFg = '#721C24';
      } else if (statusRaw == 'cancelled') {
        statusLabel = 'ملغى';
        statusFg = '#8A92A3';
      } else {
        statusLabel = 'قيد المراجعة';
        statusFg = '#856404';
      }

      final createdRaw = DateTime.tryParse(o['created_at'] as String? ?? '');
      final createdStr = createdRaw != null ? _df.format(createdRaw.toLocal()) : '—';

      final expectedRaw = DateTime.tryParse(o['expected_date'] as String? ?? '');
      final expectedStr = expectedRaw != null ? _df.format(expectedRaw.toLocal()) : '—';

      final notes = o['notes'] as String? ?? '—';

      // تجهيز المنتجات والأصناف داخل الخلية مع bullet points والتكلفة
      final lines = (o['lines'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      double orderTotal = 0;

      final formattedLines = lines.map((l) {
        final itemName = l['item_name'] as String? ?? 'صنف';
        final unit = l['unit_code'] ?? l['unit'] ?? '';
        final qReq = l['qty_requested'] ?? 0;
        final qApp = l['qty_approved'];
        final qRec = l['qty_received'];
        final cost = (l['unit_cost'] as num?)?.toDouble() ?? 0;

        final effectiveQty = computeOrderLineQty(l, statusRaw);
        final lineTotal = effectiveQty * cost;
        orderTotal += lineTotal;

        final unitText = unit.toString().isNotEmpty ? ' ($unit)' : '';
        String qtyText = 'مطلوب: $qReq';
        if (qApp != null) qtyText += ' | معتمد: $qApp';
        if (qRec != null) qtyText += ' | مستلم: $qRec';

        final costText = cost > 0 ? ' — التكلفة: ${_money.format(cost)} ر.س' : '';
        final totalText = lineTotal > 0 ? ' (إجمالي: ${_money.format(lineTotal)})' : '';

        return '• $itemName$unitText — $qtyText$costText$totalText';
      }).join('\r\n');

      final itemsCellText = formattedLines.isEmpty ? '—' : formattedLines;

      final rowCells = [
        '${i + 1}',
        number,
        supplier,
        phone,
        priority,
        statusLabel,
        createdStr,
        expectedStr,
        itemsCellText,
        _money.format(orderTotal),
        notes,
      ];

      for (int c = 0; c < rowCells.length; c++) {
        _styleCell(
          sh,
          col: c,
          row: row,
          value: rowCells[c],
          bold: c == 9,
          fontSize: 10,
          bgHex: bg,
          fgHex: c == 5 ? statusFg : (c == 4 && priority.contains('عاجل') ? '#B71C1C' : '#2A2E3D'),
          hAlign: (c == 0 || c == 3 || c == 4 || c == 5 || c == 6 || c == 7)
              ? HorizontalAlign.Center
              : (c == 9 ? HorizontalAlign.Center : HorizontalAlign.Right),
          border: true,
          wrap: c == 8, // التفاف النص لتعدد أسطر المنتجات
        );
      }

      final lineCount = lines.isEmpty ? 1 : lines.length;
      final rowHeight = lineCount > 1 ? (lineCount * 18.0) : 22.0;
      sh.setRowHeight(row, rowHeight);
      row++;
    }

    // ── 6. صف الإجمالي النهائي ────────────────────────────────
    final totalsRow = [
      'الإجمالي',
      '${orders.length} طلب توريد',
      '',
      '',
      '',
      'مستلم: $receivedCount | معتمد: $approvedCount',
      '',
      '',
      '',
      _money.format(sumEstimatedCost),
      '',
    ];

    for (int c = 0; c < totalsRow.length; c++) {
      _styleCell(
        sh,
        col: c,
        row: row,
        value: totalsRow[c],
        bold: true,
        fontSize: 10,
        bgHex: _cTotalBg,
        fgHex: '#000000',
        hAlign: HorizontalAlign.Center,
        border: true,
      );
    }
    sh.setRowHeight(row, 24);

    final bytes = excel.encode();
    if (bytes == null) throw Exception('فشل تحويل ملف Excel إلى بايتات');

    final fileName = 'DietKing_مشتريات_المستودع_${_df.format(DateTime.now())}.xlsx';
    return _saveFile(bytes, fileName);
  }

  /// تصدير ملف Excel محاسبي متكامل للمشتريات والموردين (5 أوراق عمل احترافية)
  static Future<String?> exportFullPurchasesAndSuppliersWorkbook(
    PurchasesAccountingReport report,
  ) async {
    final excel = Excel.createExcel();
    const sSummary = 'الملخص التنفيذي والميزان';
    const sSuppliers = 'ذمم وأعمار الموردين';
    const sOrders = 'فواتير المشتريات والانحراف';
    const sItems = 'تحليل تكاليف الأصناف';
    const sPayments = 'سندات الصرف والتدفقات';

    final shSum = excel[sSummary];
    excel.setDefaultSheet(sSummary);
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final shSup = excel[sSuppliers];
    final shOrd = excel[sOrders];
    final shItm = excel[sItems];
    final shPay = excel[sPayments];

    for (final s in [shSum, shSup, shOrd, shItm, shPay]) {
      s.isRTL = true;
    }

    _fillExecutiveSummarySheet(shSum, report);
    _fillSuppliersLedgerSheet(shSup, report);
    _fillOrdersVarianceSheet(shOrd, report);
    _fillItemCostAnalysisSheet(shItm, report);
    _fillPaymentsOutflowSheet(shPay, report);

    final bytes = excel.encode();
    if (bytes == null) throw Exception('فشل تحويل ملف Excel إلى بايتات');

    final fileName =
        'DietKing_التقرير_المحاسبي_للمشتريات_والموردين_${_df.format(report.from)}_${_df.format(report.to)}.xlsx';
    return _saveFile(bytes, fileName);
  }

  /// تصدير شيت ذمم وأرصدة الموردين مباشرة من كائن التقرير المحاسبي
  static Future<String?> exportSuppliersLedgerReport(
    PurchasesAccountingReport report,
  ) async {
    final excel = Excel.createExcel();
    const sheetName = 'ذمم وأرصدة الموردين';
    final sh = excel[sheetName];
    excel.setDefaultSheet(sheetName);
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    sh.isRTL = true;

    _fillSuppliersLedgerSheet(sh, report);

    final bytes = excel.encode();
    if (bytes == null) throw Exception('فشل تحويل ملف Excel إلى بايتات');
    return _saveFile(
      bytes,
      'DietKing_ذمم_الموردين_${_df.format(DateTime.now())}.xlsx',
    );
  }

  /// تصدير سجل سندات الصرف للموردين مباشرة من كائن التقرير المحاسبي
  static Future<String?> exportSupplierPaymentsReport(
    PurchasesAccountingReport report,
  ) async {
    final excel = Excel.createExcel();
    const sheetName = 'سندات الصرف للموردين';
    final sh = excel[sheetName];
    excel.setDefaultSheet(sheetName);
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }
    sh.isRTL = true;

    _fillPaymentsOutflowSheet(sh, report);

    final bytes = excel.encode();
    if (bytes == null) throw Exception('فشل تحويل ملف Excel إلى بايتات');
    return _saveFile(
      bytes,
      'DietKing_سندات_صرف_الموردين_${_df.format(DateTime.now())}.xlsx',
    );
  }

  static void _fillExecutiveSummarySheet(
    Sheet sh,
    PurchasesAccountingReport report,
  ) {
    final widths = [8.0, 34.0, 22.0, 18.0, 40.0];
    for (int i = 0; i < widths.length; i++) {
      sh.setColumnWidth(i, widths[i]);
    }

    int row = 0;
    final s = report.summary;
    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: 4,
      value: 'دايت كنج — التقرير المحاسبي المتكامل للمشتريات والذمم الدائنة (AP)',
      bold: true,
      fontSize: 15,
      bgHex: _cHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 34,
    );
    row++;

    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: 4,
      value:
          'المورد: ${report.supplierNameFilter}   |   الفترة: ${_df.format(report.from)} إلى ${_df.format(report.to)}   |   الاستخراج: ${_dtf.format(DateTime.now())}',
      fontSize: 10,
      bgHex: _cSubHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 22,
    );
    row += 2;

    // 1. مطابقة ميزان الذمم الدائنة
    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: 4,
      value: '١. ميزان مطابقة الذمم الدائنة ومؤشرات المشتريات',
      bold: true,
      fontSize: 12,
      bgHex: _cHeaderBg,
      fgHex: _cHeaderFg,
      hAlign: HorizontalAlign.Right,
      rowHeight: 24,
    );
    row++;

    final apHeaders = ['م', 'البند المحاسبي', 'القيمة (ر.س)', 'العدد / النسبة', 'البيان المحاسبي'];
    for (int c = 0; c < apHeaders.length; c++) {
      _styleCell(
        sh,
        col: c,
        row: row,
        value: apHeaders[c],
        bold: true,
        bgHex: _cSubHeaderBg,
        fgHex: _cHeaderFg,
        border: true,
      );
    }
    row++;

    final apRows = [
      ('الأرصدة الافتتاحية المرحلة للموردين', s.openingBalance, '${s.suppliersCount} مورد', 'أرصدة بداية المدة الدائنة للموردين'),
      ('المشتريات المستلمة فعلياً بالمخزون (الفترة)', s.periodReceivedValue, '${s.receivedCount} فاتورة', 'تم استلامها وإضافتها للمخزون (استحقاق مؤكد)'),
      ('أوامر شراء معتمدة قيد الاستلام (الفترة)', s.periodApprovedPendingValue, '${s.approvedCount} أمر', 'التزامات مشتريات معتمدة بانتظار التوريد للمخزون'),
      ('إجمالي المشتريات المعتمدة والمستلمة (الفترة)', s.periodAccruedPurchases, '${s.receivedCount + s.approvedCount} أمر', 'إجمالي المشتريات المعترف بها خلال الفترة'),
      ('انحراف الاستلام (المعتمد - المستلم)', s.periodVarianceAmount, '—', 'فروقات الكميات بين المعتمد والمستلم فعلياً'),
      ('طلبات قيد المراجعة (غير معتمدة)', s.periodPendingReviewValue, '${s.pendingReviewCount} طلب', 'لا تدخل في ذمة المورد قبل الاعتماد'),
      ('إجمالي المدفوع للموردين خلال الفترة (-)', s.periodPaid, '${s.paymentsCount} سند', 'التدفقات النقدية والبنكية الخارجة للموردين في الفترة'),
      ('إجمالي المشتريات التراكمية للموردين', s.allTimePurchases, '—', 'مجموع المشتريات المعتمدة والمستلمة المسجلة على الموردين'),
      ('إجمالي المدفوعات التراكمية للموردين (-)', s.allTimePaid, '${s.settlementRatePct.toStringAsFixed(1)}% سداد', 'مجموع سندات الصرف المعتمدة المسددة للموردين'),
    ];

    for (int i = 0; i < apRows.length; i++) {
      final r = apRows[i];
      final bg = i.isEven ? '#FFFFFF' : _cAltRow;
      final vals = ['${i + 1}', r.$1, _money.format(r.$2), r.$3, r.$4];
      for (int c = 0; c < vals.length; c++) {
        _styleCell(
          sh,
          col: c,
          row: row,
          value: vals[c],
          bold: c == 2,
          bgHex: bg,
          hAlign: c == 1 || c == 4 ? HorizontalAlign.Right : HorizontalAlign.Center,
          border: true,
        );
      }
      row++;
    }

    final closingVals = [
      'Σ',
      'صافي الرصيد المستحق للموردين (Closing AP)',
      _money.format(s.closingBalanceDue),
      '${s.activeDueSuppliersCount} مورد مستحق',
      'المعادلة: الافتتاحي + إجمالي المشتريات - إجمالي المدفوعات',
    ];
    for (int c = 0; c < closingVals.length; c++) {
      _styleCell(
        sh,
        col: c,
        row: row,
        value: closingVals[c],
        bold: true,
        bgHex: _cTotalBg,
        hAlign: c == 1 || c == 4 ? HorizontalAlign.Right : HorizontalAlign.Center,
        border: true,
      );
    }
    row += 2;

    // 2. أعمار الذمم الدائنة FIFO
    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: 4,
      value: '٢. تحليل أعمار الذمم الدائنة (AP Aging — FIFO)',
      bold: true,
      fontSize: 12,
      bgHex: _cHeaderBg,
      fgHex: _cHeaderFg,
      hAlign: HorizontalAlign.Right,
      rowHeight: 24,
    );
    row++;

    final ageHeaders = ['م', 'الفئة العمرية للدين', 'المبلغ المستحق (ر.س)', 'النسبة من المستحق', 'التقييم المحاسبي'];
    for (int c = 0; c < ageHeaders.length; c++) {
      _styleCell(sh, col: c, row: row, value: ageHeaders[c], bold: true, bgHex: _cSubHeaderBg, fgHex: _cHeaderFg, border: true);
    }
    row++;

    final totalDuePos = s.closingBalanceDue > 0 ? s.closingBalanceDue : 0.0;
    final ageRows = [
      ('0 - 30 يوم (التزامات جارية)', s.ageing0To30, 'ذمم حديثة ضمن فترة السداد الاعتيادية'),
      ('31 - 60 يوم (متأخر متوسط)', s.ageing31To60, 'ذمم تستدعي الجدولة للسداد'),
      ('+60 يوم (متأخر حرج)', s.ageing61Plus, 'ذمم قديمة تتطلب أولوية قصوى للسداد'),
    ];
    for (int i = 0; i < ageRows.length; i++) {
      final a = ageRows[i];
      final pct = totalDuePos > 0 ? (a.$2 / totalDuePos * 100).toStringAsFixed(1) : '0.0';
      final vals = ['${i + 1}', a.$1, _money.format(a.$2), '$pct%', a.$3];
      for (int c = 0; c < vals.length; c++) {
        _styleCell(
          sh,
          col: c,
          row: row,
          value: vals[c],
          bold: c == 2,
          bgHex: i.isEven ? '#FFFFFF' : _cAltRow,
          hAlign: c == 1 || c == 4 ? HorizontalAlign.Right : HorizontalAlign.Center,
          border: true,
        );
      }
      row++;
    }
    row++;

    // 3. توزيع المدفوعات حسب وسيلة الدفع
    if (report.paymentMethods.isNotEmpty) {
      _setMergedCell(
        sh,
        col: 0,
        row: row,
        toCol: 4,
        value: '٣. التدفقات النقدية الخارجة حسب وسيلة الدفع (الفترة)',
        bold: true,
        fontSize: 12,
        bgHex: _cHeaderBg,
        fgHex: _cHeaderFg,
        hAlign: HorizontalAlign.Right,
        rowHeight: 24,
      );
      row++;
      final pmHeaders = ['م', 'وسيلة الدفع', 'المبلغ المدفوع (ر.س)', 'النسبة %', 'عدد السندات'];
      for (int c = 0; c < pmHeaders.length; c++) {
        _styleCell(sh, col: c, row: row, value: pmHeaders[c], bold: true, bgHex: _cSubHeaderBg, fgHex: _cHeaderFg, border: true);
      }
      row++;
      for (int i = 0; i < report.paymentMethods.length; i++) {
        final pm = report.paymentMethods[i];
        final vals = ['${i + 1}', pm.label, _money.format(pm.amount), '${pm.percentage.toStringAsFixed(1)}%', '${pm.count} سند'];
        for (int c = 0; c < vals.length; c++) {
          _styleCell(
            sh,
            col: c,
            row: row,
            value: vals[c],
            bold: c == 2,
            bgHex: i.isEven ? '#FFFFFF' : _cAltRow,
            hAlign: c == 1 ? HorizontalAlign.Right : HorizontalAlign.Center,
            border: true,
          );
        }
        row++;
      }
    }
  }

  static void _fillSuppliersLedgerSheet(
    Sheet sh,
    PurchasesAccountingReport report,
  ) {
    final widths = [6.0, 26.0, 15.0, 16.0, 16.0, 18.0, 16.0, 16.0, 18.0, 12.0, 15.0, 15.0, 15.0];
    for (int i = 0; i < widths.length; i++) {
      sh.setColumnWidth(i, widths[i]);
    }

    int row = 0;
    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: widths.length - 1,
      value: 'ميزان مراجعة الموردين وأعمار الذمم الدائنة — دايت كنج',
      bold: true,
      fontSize: 14,
      bgHex: _cHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 32,
    );
    row++;

    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: widths.length - 1,
      value: 'تاريخ الاستخراج: ${_dtf.format(DateTime.now())}   |   عدد الموردين: ${report.supplierRows.length}   |   إجمالي المستحق: ${_money.format(report.summary.closingBalanceDue)} ر.س',
      fontSize: 10,
      bgHex: _cSubHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 22,
    );
    row += 2;

    final headers = [
      'م',
      'اسم المورد',
      'الجوال',
      'الرقم الضريبي',
      'الرصيد الافتتاحي',
      'مشتريات مستلمة',
      'معتمد قيد الاستلام',
      'إجمالي المسدد',
      'صافي المستحق',
      'نسبة السداد',
      '0-30 يوم',
      '31-60 يوم',
      '+60 يوم',
    ];
    for (int c = 0; c < headers.length; c++) {
      _styleCell(sh, col: c, row: row, value: headers[c], bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg, border: true);
    }
    sh.setRowHeight(row, 26);
    row++;

    for (int i = 0; i < report.supplierRows.length; i++) {
      final s = report.supplierRows[i];
      final bg = i.isEven ? '#FFFFFF' : _cAltRow;
      final dueFg = s.balanceDue > 0.01
          ? '#B71C1C'
          : (s.balanceDue < -0.01 ? '#0C5460' : '#155724');
      final vals = [
        '${i + 1}',
        s.name,
        s.phone.isEmpty ? '—' : s.phone,
        s.taxNumber.isEmpty ? '—' : s.taxNumber,
        _money.format(s.openingBalance),
        _money.format(s.receivedPurchases),
        _money.format(s.approvedPending),
        _money.format(s.totalPaid),
        _money.format(s.balanceDue),
        '${s.settlementRatePct.toStringAsFixed(1)}%',
        _money.format(s.ageing0To30),
        _money.format(s.ageing31To60),
        _money.format(s.ageing61Plus),
      ];
      for (int c = 0; c < vals.length; c++) {
        _styleCell(
          sh,
          col: c,
          row: row,
          value: vals[c],
          bold: c == 1 || c == 8,
          bgHex: bg,
          fgHex: c == 8 ? dueFg : '#2A2E3D',
          hAlign: c == 1 ? HorizontalAlign.Right : HorizontalAlign.Center,
          border: true,
        );
      }
      sh.setRowHeight(row, 22);
      row++;
    }

    final sm = report.summary;
    final totReceived = report.supplierRows.fold(0.0, (a, b) => a + b.receivedPurchases);
    final totApproved = report.supplierRows.fold(0.0, (a, b) => a + b.approvedPending);
    final totVals = [
      'Σ',
      'الإجمالي (${report.supplierRows.length} مورد)',
      '',
      '',
      _money.format(sm.openingBalance),
      _money.format(totReceived),
      _money.format(totApproved),
      _money.format(sm.allTimePaid),
      _money.format(sm.closingBalanceDue),
      '${sm.settlementRatePct.toStringAsFixed(1)}%',
      _money.format(sm.ageing0To30),
      _money.format(sm.ageing31To60),
      _money.format(sm.ageing61Plus),
    ];
    for (int c = 0; c < totVals.length; c++) {
      _styleCell(sh, col: c, row: row, value: totVals[c], bold: true, bgHex: _cTotalBg, border: true);
    }
    sh.setRowHeight(row, 24);
  }

  static void _fillOrdersVarianceSheet(
    Sheet sh,
    PurchasesAccountingReport report,
  ) {
    final widths = [6.0, 16.0, 22.0, 18.0, 14.0, 10.0, 16.0, 16.0, 16.0, 16.0, 16.0];
    for (int i = 0; i < widths.length; i++) {
      sh.setColumnWidth(i, widths[i]);
    }

    int row = 0;
    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: widths.length - 1,
      value: 'سجل فواتير المشتريات وانحراف الاستلام والسداد (${_df.format(report.from)} — ${_df.format(report.to)})',
      bold: true,
      fontSize: 14,
      bgHex: _cHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 32,
    );
    row += 2;

    final headers = [
      'م',
      'رقم الفاتورة',
      'المورد',
      'الحالة',
      'التاريخ',
      'الأصناف',
      'القيمة المعتمدة',
      'القيمة المستلمة',
      'انحراف الاستلام',
      'المسدد المرتبط',
      'المتبقي على الفاتورة',
    ];
    for (int c = 0; c < headers.length; c++) {
      _styleCell(sh, col: c, row: row, value: headers[c], bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg, border: true);
    }
    sh.setRowHeight(row, 26);
    row++;

    double sumApp = 0, sumRec = 0, sumVar = 0, sumPaid = 0, sumRem = 0;
    for (int i = 0; i < report.orderRows.length; i++) {
      final o = report.orderRows[i];
      if (o.status == 'approved' || o.status == 'received') {
        sumApp += o.approvedValue;
        sumRec += o.receivedValue;
        sumVar += o.varianceAmount;
        sumPaid += o.linkedPaidAmount;
        sumRem += o.remainingAmount;
      }
      final vals = [
        '${i + 1}',
        o.number,
        o.supplierName,
        PurchasesAccountingCalculator.orderStatusLabel(o.status),
        o.createdAt != null ? _df.format(o.createdAt!.toLocal()) : '—',
        '${o.linesCount}',
        _money.format(o.approvedValue),
        o.status == 'received' ? _money.format(o.receivedValue) : '—',
        o.status == 'received' ? _money.format(o.varianceAmount) : '—',
        _money.format(o.linkedPaidAmount),
        _money.format(o.remainingAmount),
      ];
      for (int c = 0; c < vals.length; c++) {
        _styleCell(
          sh,
          col: c,
          row: row,
          value: vals[c],
          bold: c == 1 || c == 10,
          bgHex: i.isEven ? '#FFFFFF' : _cAltRow,
          hAlign: c == 2 ? HorizontalAlign.Right : HorizontalAlign.Center,
          border: true,
        );
      }
      sh.setRowHeight(row, 22);
      row++;
    }

    final totVals = [
      'Σ',
      '${report.orderRows.length} فاتورة',
      '',
      '',
      '',
      '',
      _money.format(sumApp),
      _money.format(sumRec),
      _money.format(sumVar),
      _money.format(sumPaid),
      _money.format(sumRem),
    ];
    for (int c = 0; c < totVals.length; c++) {
      _styleCell(sh, col: c, row: row, value: totVals[c], bold: true, bgHex: _cTotalBg, border: true);
    }
  }

  static void _fillItemCostAnalysisSheet(
    Sheet sh,
    PurchasesAccountingReport report,
  ) {
    final widths = [6.0, 28.0, 12.0, 12.0, 16.0, 16.0, 16.0, 16.0, 18.0, 14.0];
    for (int i = 0; i < widths.length; i++) {
      sh.setColumnWidth(i, widths[i]);
    }

    int row = 0;
    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: widths.length - 1,
      value: 'تحليل تكاليف وكميات الأصناف المشتراة (${_df.format(report.from)} — ${_df.format(report.to)})',
      bold: true,
      fontSize: 14,
      bgHex: _cHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 32,
    );
    row += 2;

    final headers = [
      'م',
      'اسم الصنف',
      'الوحدة',
      'عدد الفواتير',
      'إجمالي الكمية',
      'متوسط التكلفة المرجح',
      'أقل سعر وحدة',
      'أعلى سعر وحدة',
      'إجمالي الإنفاق (ر.س)',
      'نسبة المساهمة %',
    ];
    for (int c = 0; c < headers.length; c++) {
      _styleCell(sh, col: c, row: row, value: headers[c], bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg, border: true);
    }
    sh.setRowHeight(row, 26);
    row++;

    double sumSpend = 0;
    for (int i = 0; i < report.itemRows.length; i++) {
      final it = report.itemRows[i];
      sumSpend += it.totalSpend;
      final vals = [
        '${i + 1}',
        it.itemName,
        it.unit,
        '${it.ordersCount}',
        it.totalQty.toStringAsFixed(2),
        _money.format(it.weightedAvgCost),
        _money.format(it.minUnitCost),
        _money.format(it.maxUnitCost),
        _money.format(it.totalSpend),
        '${it.spendSharePct.toStringAsFixed(1)}%',
      ];
      for (int c = 0; c < vals.length; c++) {
        _styleCell(
          sh,
          col: c,
          row: row,
          value: vals[c],
          bold: c == 1 || c == 8,
          bgHex: i.isEven ? '#FFFFFF' : _cAltRow,
          hAlign: c == 1 ? HorizontalAlign.Right : HorizontalAlign.Center,
          border: true,
        );
      }
      sh.setRowHeight(row, 22);
      row++;
    }

    final totVals = [
      'Σ',
      'إجمالي الأصناف (${report.itemRows.length})',
      '',
      '',
      '',
      '',
      '',
      '',
      _money.format(sumSpend),
      '100.0%',
    ];
    for (int c = 0; c < totVals.length; c++) {
      _styleCell(sh, col: c, row: row, value: totVals[c], bold: true, bgHex: _cTotalBg, border: true);
    }
  }

  static void _fillPaymentsOutflowSheet(
    Sheet sh,
    PurchasesAccountingReport report, {
    bool hideDateRange = false,
  }) {
    final widths = [6.0, 18.0, 24.0, 14.0, 16.0, 18.0, 16.0, 14.0, 28.0];
    for (int i = 0; i < widths.length; i++) {
      sh.setColumnWidth(i, widths[i]);
    }

    int row = 0;
    _setMergedCell(
      sh,
      col: 0,
      row: row,
      toCol: widths.length - 1,
      value: hideDateRange
          ? 'سجل سندات الصرف للموردين — دايت كنج'
          : 'سجل سندات الصرف والتدفقات النقدية للموردين (${_df.format(report.from)} — ${_df.format(report.to)})',
      bold: true,
      fontSize: 14,
      bgHex: _cHeaderBg,
      fgHex: _cHeaderFg,
      rowHeight: 32,
    );
    row += 2;

    final headers = [
      'م',
      'رقم السند',
      'المورد',
      'تاريخ السداد',
      'وسيلة الدفع',
      'رقم المرجع / الحوالة',
      'رقم الفاتورة',
      'الحالة',
      'المبلغ (ر.س)',
    ];
    for (int c = 0; c < headers.length; c++) {
      _styleCell(sh, col: c, row: row, value: headers[c], bold: true, bgHex: _cHeaderBg, fgHex: _cHeaderFg, border: true);
    }
    sh.setRowHeight(row, 26);
    row++;

    double sumPosted = 0;
    int postedCnt = 0;
    for (int i = 0; i < report.periodPayments.length; i++) {
      final p = report.periodPayments[i];
      final isCancelled = p['status'] == 'cancelled';
      final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
      if (!isCancelled) {
        sumPosted += amt;
        postedCnt++;
      }
      final vals = [
        '${i + 1}',
        (p['voucher_number'] as String?) ?? '—',
        (p['supplier_name'] as String?) ?? '—',
        (p['payment_date'] as String?) ?? '—',
        PurchasesAccountingCalculator.paymentMethodLabel(
          (p['payment_method'] as String?) ?? 'cash',
        ),
        (p['reference_number'] as String?) ?? '—',
        (p['order_number'] as String?) ?? '—',
        isCancelled ? 'ملغى' : 'معتمد',
        _money.format(amt),
      ];
      for (int c = 0; c < vals.length; c++) {
        _styleCell(
          sh,
          col: c,
          row: row,
          value: vals[c],
          bold: c == 1 || c == 8,
          bgHex: i.isEven ? '#FFFFFF' : _cAltRow,
          fgHex: isCancelled ? '#B71C1C' : '#2A2E3D',
          hAlign: c == 2 ? HorizontalAlign.Right : HorizontalAlign.Center,
          border: true,
        );
      }
      sh.setRowHeight(row, 22);
      row++;
    }

    final totVals = [
      'Σ',
      '$postedCnt سند معتمد',
      '',
      '',
      '',
      '',
      '',
      'الصافي المعتمد',
      _money.format(sumPosted),
    ];
    for (int c = 0; c < totVals.length; c++) {
      _styleCell(sh, col: c, row: row, value: totVals[c], bold: true, bgHex: _cTotalBg, border: true);
    }
  }

  // ── أدوات تنسيق الخلايا ───────────────────────────────────────
  static void _styleCell(
    Sheet sh, {
    required int col,
    required int row,
    required String value,
    bool bold = false,
    double fontSize = 10,
    String fgHex = '#000000',
    String bgHex = '#FFFFFF',
    HorizontalAlign hAlign = HorizontalAlign.Center,
    VerticalAlign vAlign = VerticalAlign.Center,
    bool border = false,
    bool wrap = false,
  }) {
    final cell = sh.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row));
    cell.value = TextCellValue(value);

    final cellBorder = border
        ? Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: ExcelColor.fromHexString('#D0D5DD'),
          )
        : null;

    cell.cellStyle = CellStyle(
      fontFamily: getFontFamily(FontFamily.Arial),
      bold: bold,
      fontSize: fontSize.toInt(),
      fontColorHex: ExcelColor.fromHexString(fgHex),
      backgroundColorHex: ExcelColor.fromHexString(bgHex),
      horizontalAlign: hAlign,
      verticalAlign: vAlign,
      textWrapping: wrap ? TextWrapping.WrapText : TextWrapping.Clip,
      leftBorder: cellBorder,
      rightBorder: cellBorder,
      topBorder: cellBorder,
      bottomBorder: cellBorder,
    );
  }

  static void _setMergedCell(
    Sheet sh, {
    required int col,
    required int row,
    required int toCol,
    required String value,
    bool bold = false,
    double fontSize = 11,
    String fgHex = '#FFFFFF',
    String bgHex = '#1B365D',
    HorizontalAlign hAlign = HorizontalAlign.Center,
    VerticalAlign vAlign = VerticalAlign.Center,
    double? rowHeight,
  }) {
    if (toCol > col) {
      sh.merge(
        CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
        CellIndex.indexByColumnRow(columnIndex: toCol, rowIndex: row),
      );
    }
    _styleCell(
      sh,
      col: col,
      row: row,
      value: value,
      bold: bold,
      fontSize: fontSize,
      fgHex: fgHex,
      bgHex: bgHex,
      hAlign: hAlign,
      vAlign: vAlign,
      border: true,
    );
    if (rowHeight != null) {
      sh.setRowHeight(row, rowHeight);
    }
  }

  static Future<String?> _saveFile(List<int> bytes, String fileName) async {
    String? outputPath;
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      outputPath = await FilePicker.platform.saveFile(
        dialogTitle: 'حفظ تقرير المشتريات Excel',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );
    }

    if (outputPath == null || outputPath.trim().isEmpty) {
      Directory? dir;
      try {
        dir = await getDownloadsDirectory();
      } catch (_) {}
      dir ??= await getApplicationDocumentsDirectory();
      outputPath = '${dir.path}${Platform.pathSeparator}$fileName';
    }

    if (!outputPath.toLowerCase().endsWith('.xlsx')) {
      outputPath += '.xlsx';
    }

    final file = File(outputPath);
    await file.writeAsBytes(bytes, flush: true);
    return outputPath;
  }
}
