import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/direct_print_helper.dart';
import '../../data/accounting_repository.dart';
import '../../data/purchases_pdf_builder.dart';
import 'accounting_shared_widgets.dart';

final NumberFormat _dlgMoney = NumberFormat.currency(
  locale: 'ar',
  symbol: 'ر.س ',
  decimalDigits: 2,
);

/// مساعد موحد للطباعة المباشرة على الطابعة الافتراضية بدون نافذة اختيار نوع الطباعة
Future<void> printAccountingPdf(
  BuildContext context, {
  required String documentName,
  required Future<Uint8List> Function() buildPdf,
  PdfPageFormat format = PdfPageFormat.a4,
}) async {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text('جاري طباعة "$documentName" على الطابعة الافتراضية...'),
      duration: const Duration(seconds: 1),
    ),
  );
  try {
    final bytes = await buildPdf();
    final result = await DirectPrintHelper.printPdf(
      pdfBytes: bytes,
      documentName: documentName,
      format: format,
    );
    if (!context.mounted) return;
    if (!result.usedFallbackDialog) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم إرسال "$documentName" إلى الطابعة الافتراضية (${result.printerName})',
          ),
          backgroundColor: AppColors.tertiary,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تعذرت الطباعة: $e'),
        backgroundColor: const Color(0xFFFF6B6B),
      ),
    );
  }
}

/// التحقق إن كان الخطأ بسبب عدم تشغيل ملف الترحيل 042 على Supabase
bool isMigration042MissingError(Object error) {
  final msg = error.toString().toLowerCase();
  return msg.contains('pgrst202') ||
      msg.contains('could not find the function') ||
      msg.contains('acc_get_suppliers_ledger') ||
      msg.contains('acc_get_supplier_payments') ||
      msg.contains('supplier_payments');
}

/// نافذة إضافة أو تعديل مورد
Future<bool> showUpsertSupplierDialog(
  BuildContext context, {
  required AccountingRepository repo,
  Map<String, dynamic>? existing,
}) async {
  final isEdit = existing != null;
  final nameCtrl = TextEditingController(
    text: existing?['name'] as String? ?? '',
  );
  final phoneCtrl = TextEditingController(
    text: existing?['phone'] as String? ?? '',
  );
  final taxCtrl = TextEditingController(
    text: existing?['tax_number'] as String? ?? '',
  );
  final addressCtrl = TextEditingController(
    text: existing?['address'] as String? ?? '',
  );
  final openingCtrl = TextEditingController(
    text: ((existing?['opening_balance'] as num?)?.toDouble() ?? 0.0)
        .toStringAsFixed(2),
  );
  final notesCtrl = TextEditingController(
    text: existing?['notes'] as String? ?? '',
  );

  bool saving = false;
  String? localError;

  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) => Directionality(
        textDirection: ui.TextDirection.rtl,
        child: Dialog(
          backgroundColor: const Color(0xFF1A1E26),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: SizedBox(
            width: 560,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.primaryContainer.withValues(
                            alpha: 0.15,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.store_mall_directory_outlined,
                          color: AppColors.primaryContainer,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        isEdit ? 'تعديل بيانات المورد' : 'إضافة مورد جديد',
                        style: GoogleFonts.ibmPlexSansArabic(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close, color: Color(0xFF8A92A3)),
                        onPressed: saving ? null : () => Navigator.pop(ctx, false),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Color(0xFF1E2430), height: 1),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: AccDlgField(
                                'اسم المورد *',
                                hint: 'مثال: شركة المراعي للتوريدات',
                                ctrl: nameCtrl,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AccDlgField(
                                'رقم الجوال',
                                hint: '05xxxxxxxx',
                                ctrl: phoneCtrl,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AccDlgField(
                                'الرقم الضريبي للمورد (اختياري)',
                                hint: '3000xxxxxxxxxxx',
                                ctrl: taxCtrl,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AccDlgField(
                                'الرصيد الافتتاحي المستحق (ر.س)',
                                hint: '0.00',
                                ctrl: openingCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                      signed: true,
                                    ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AccDlgField(
                          'العنوان (اختياري)',
                          hint: 'المدينة — الحي — الشارع',
                          ctrl: addressCtrl,
                        ),
                        const SizedBox(height: 12),
                        AccDlgField(
                          'ملاحظات',
                          hint: 'شروط السداد أو ملاحظات أخرى...',
                          ctrl: notesCtrl,
                          maxLines: 2,
                        ),
                        if (localError != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            localError!,
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: 12,
                              color: const Color(0xFFFF6B6B),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const Divider(color: Color(0xFF1E2430), height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: saving
                            ? null
                            : () => Navigator.pop(ctx, false),
                        child: const Text(
                          'إلغاء',
                          style: TextStyle(color: Color(0xFF8A92A3)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        icon: saving
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF1A1200),
                                ),
                              )
                            : const Icon(Icons.save_rounded, size: 16),
                        label: Text(isEdit ? 'حفظ التعديلات' : 'حفظ المورد'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryContainer,
                          foregroundColor: const Color(0xFF1A1200),
                        ),
                        onPressed: saving
                            ? null
                            : () async {
                                final name = nameCtrl.text.trim();
                                if (name.isEmpty) {
                                  setDlg(
                                    () => localError = 'يرجى إدخال اسم المورد',
                                  );
                                  return;
                                }
                                final opening =
                                    double.tryParse(openingCtrl.text.trim()) ??
                                    0.0;
                                setDlg(() {
                                  saving = true;
                                  localError = null;
                                });
                                try {
                                  await repo.upsertSupplier(
                                    id: existing?['id'] as String?,
                                    name: name,
                                    phone: phoneCtrl.text.trim().isEmpty
                                        ? null
                                        : phoneCtrl.text.trim(),
                                    taxNumber: taxCtrl.text.trim().isEmpty
                                        ? null
                                        : taxCtrl.text.trim(),
                                    address: addressCtrl.text.trim().isEmpty
                                        ? null
                                        : addressCtrl.text.trim(),
                                    openingBalance: opening,
                                    notes: notesCtrl.text.trim().isEmpty
                                        ? null
                                        : notesCtrl.text.trim(),
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx, true);
                                } catch (e) {
                                  setDlg(() {
                                    saving = false;
                                    localError = e.toString();
                                  });
                                }
                              },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  return saved == true;
}

/// نافذة تسجيل بند دفع / سند صرف لمورد مع إمكانية الطباعة الفورية
Future<bool> showSupplierPaymentDialog(
  BuildContext context, {
  required AccountingRepository repo,
  required List<Map<String, dynamic>> suppliers,
  Map<String, dynamic>? initialSupplier,
  Map<String, dynamic>? initialOrder,
}) async {
  final effectiveSuppliers = List<Map<String, dynamic>>.from(suppliers);
  if (initialSupplier != null &&
      initialSupplier['id'] != null &&
      !effectiveSuppliers.any((s) => s['id'] == initialSupplier['id'])) {
    effectiveSuppliers.insert(0, initialSupplier);
  } else if (initialOrder != null &&
      initialOrder['supplier_id'] != null &&
      !effectiveSuppliers.any((s) => s['id'] == initialOrder['supplier_id'])) {
    effectiveSuppliers.insert(0, {
      'id': initialOrder['supplier_id'],
      'name': initialOrder['supplier_name'] ?? '—',
    });
  }

  if (effectiveSuppliers.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('يرجى إضافة مورد أولاً قبل تسجيل سند صرف'),
        backgroundColor: Color(0xFFFFAA00),
      ),
    );
    return false;
  }

  String? selectedSupplierId =
      (initialSupplier?['id'] as String?) ??
      (initialOrder?['supplier_id'] as String?) ??
      (effectiveSuppliers.first['id'] as String?);
  if (selectedSupplierId != null &&
      !effectiveSuppliers.any((s) => s['id'] == selectedSupplierId)) {
    selectedSupplierId = effectiveSuppliers.first['id'] as String?;
  }

  String? selectedOrderId = initialOrder?['id'] as String?;
  final amountCtrl = TextEditingController();
  final refCtrl = TextEditingController();
  final notesCtrl = TextEditingController();
  String paymentMethod = 'cash';
  DateTime paymentDate = DateTime.now();
  bool printAfterSave = true;
  bool loadingStatement = false;
  bool saving = false;
  String? localError;

  double currentDue =
      (initialSupplier?['balance_due'] as num?)?.toDouble() ?? 0.0;
  List<Map<String, dynamic>> supplierOrders = [];

  if (initialOrder != null) {
    final initTotal = computeOrderTotal(initialOrder);
    if (initTotal > 0) {
      amountCtrl.text = initTotal.toStringAsFixed(2);
    }
  } else if (currentDue > 0) {
    amountCtrl.text = currentDue.toStringAsFixed(2);
  }

  Future<void> loadSupplierDetails(
    String supplierId,
    void Function(void Function()) setDlg,
  ) async {
    setDlg(() {
      loadingStatement = true;
      localError = null;
    });
    try {
      final res = await repo.getSupplierStatement(
        supplierId: supplierId,
        limit: 50,
      );
      final sum = (res['summary'] as Map<String, dynamic>?) ?? {};
      final orders = List<Map<String, dynamic>>.from(
        res['orders'] as List? ?? [],
      );
      setDlg(() {
        currentDue = (sum['balance_due'] as num?)?.toDouble() ?? 0.0;
        supplierOrders = orders;
        if (selectedOrderId != null &&
            !orders.any((o) => o['id'] == selectedOrderId)) {
          selectedOrderId = null;
        }
        if (amountCtrl.text.trim().isEmpty && currentDue > 0) {
          amountCtrl.text = currentDue.toStringAsFixed(2);
        }
        loadingStatement = false;
      });
    } catch (e) {
      setDlg(() {
        loadingStatement = false;
        localError = isMigration042MissingError(e)
            ? 'يرجى تشغيل ملف الترحيل 042_suppliers_accounting_and_payments.sql في Supabase أولاً'
            : e.toString();
      });
    }
  }

  bool initialized = false;
  final dateFmt = DateFormat('yyyy-MM-dd');

  final savedPayment = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) {
        if (!initialized && selectedSupplierId != null) {
          initialized = true;
          Future.microtask(() => loadSupplierDetails(selectedSupplierId!, setDlg));
        }

        final enteredAmount = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
        final balanceAfter = currentDue - enteredAmount;

        return Directionality(
          textDirection: ui.TextDirection.rtl,
          child: Dialog(
            backgroundColor: const Color(0xFF1A1E26),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: SizedBox(
              width: 620,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.tertiary.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.payments_outlined,
                            color: AppColors.tertiary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'سند صرف لمورد (بند دفع)',
                              style: GoogleFonts.ibmPlexSansArabic(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              'يُخصم المبلغ تلقائياً من الرصيد المستحق للمورد على السيرفر',
                              style: GoogleFonts.ibmPlexSansArabic(
                                fontSize: 11,
                                color: const Color(0xFF8A92A3),
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close, color: Color(0xFF8A92A3)),
                          onPressed: saving ? null : () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                  ),
                  const Divider(color: Color(0xFF1E2430), height: 1),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // اختيار المورد
                          Text(
                            'المورد *',
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: 11,
                              color: const Color(0xFF8A92A3),
                            ),
                          ),
                          const SizedBox(height: 6),
                          DropdownButtonFormField<String>(
                            key: ValueKey('pay_sup_$selectedSupplierId'),
                            initialValue: selectedSupplierId,
                            dropdownColor: const Color(0xFF1A1E26),
                            style: GoogleFonts.ibmPlexSansArabic(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                            decoration: const InputDecoration(
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              filled: true,
                              fillColor: Color(0xFF141720),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(
                                  Radius.circular(8),
                                ),
                                borderSide: BorderSide.none,
                              ),
                            ),
                            items: effectiveSuppliers
                                .map(
                                  (s) => DropdownMenuItem(
                                    value: s['id'] as String,
                                    child: Text(
                                      s['name'] as String? ?? '—',
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v == null) return;
                              setDlg(() {
                                selectedSupplierId = v;
                                selectedOrderId = null;
                                amountCtrl.clear();
                              });
                              loadSupplierDetails(v, setDlg);
                            },
                          ),
                          const SizedBox(height: 12),

                          // بطاقة ملخص الرصيد المستحق والأثر المحاسبي
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFF141720),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFF262C3A),
                              ),
                            ),
                            child: loadingStatement
                                ? const Center(
                                    child: Padding(
                                      padding: EdgeInsets.all(8),
                                      child: SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppColors.primaryContainer,
                                        ),
                                      ),
                                    ),
                                  )
                                : Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'المستحق الحالي للمورد',
                                              style:
                                                  GoogleFonts.ibmPlexSansArabic(
                                                    fontSize: 11,
                                                    color: const Color(
                                                      0xFF8A92A3,
                                                    ),
                                                  ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _dlgMoney.format(currentDue),
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: currentDue > 0.01
                                                    ? const Color(0xFFFF6B6B)
                                                    : AppColors.tertiary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        width: 1,
                                        height: 32,
                                        color: const Color(0xFF262C3A),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'الرصيد المتبقي بعد الدفع',
                                              style:
                                                  GoogleFonts.ibmPlexSansArabic(
                                                    fontSize: 11,
                                                    color: const Color(
                                                      0xFF8A92A3,
                                                    ),
                                                  ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _dlgMoney.format(balanceAfter),
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: balanceAfter <= 0.01
                                                    ? AppColors.tertiary
                                                    : AppColors.primaryContainer,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (currentDue > 0)
                                        TextButton(
                                          onPressed: () {
                                            setDlg(() {
                                              amountCtrl.text =
                                                  currentDue.toStringAsFixed(2);
                                            });
                                          },
                                          child: Text(
                                            'سداد الكل',
                                            style:
                                                GoogleFonts.ibmPlexSansArabic(
                                                  fontSize: 11,
                                                  color: AppColors
                                                      .primaryContainer,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                    ],
                                  ),
                          ),
                          const SizedBox(height: 12),

                          // ربط بفاتورة محددة (اختياري)
                          if (supplierOrders.isNotEmpty) ...[
                            Text(
                              'مقابل فاتورة مشتريات (اختياري)',
                              style: GoogleFonts.ibmPlexSansArabic(
                                fontSize: 11,
                                color: const Color(0xFF8A92A3),
                              ),
                            ),
                            const SizedBox(height: 6),
                            DropdownButtonFormField<String?>(
                              key: ValueKey('pay_ord_${selectedSupplierId}_$selectedOrderId'),
                              initialValue: selectedOrderId,
                              dropdownColor: const Color(0xFF1A1E26),
                              style: GoogleFonts.ibmPlexSansArabic(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                              decoration: const InputDecoration(
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                filled: true,
                                fillColor: Color(0xFF141720),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.all(
                                    Radius.circular(8),
                                  ),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                              items: [
                                const DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text('دفعة عامة من حساب المورد'),
                                ),
                                ...supplierOrders.map((o) {
                                  final rem =
                                      (o['remaining_amount'] as num?)
                                          ?.toDouble() ??
                                      0.0;
                                  final tot =
                                      (o['total_amount'] as num?)?.toDouble() ??
                                      0.0;
                                  return DropdownMenuItem<String?>(
                                    value: o['id'] as String,
                                    child: Text(
                                      '${o['number']} — الإجمالي: ${tot.toStringAsFixed(2)} | المتبقي: ${rem.toStringAsFixed(2)} ر.س',
                                    ),
                                  );
                                }),
                              ],
                              onChanged: (v) {
                                setDlg(() {
                                  selectedOrderId = v;
                                  if (v != null) {
                                    final ord = supplierOrders.firstWhere(
                                      (o) => o['id'] == v,
                                      orElse: () => {},
                                    );
                                    final rem =
                                        (ord['remaining_amount'] as num?)
                                            ?.toDouble() ??
                                        0.0;
                                    if (rem > 0) {
                                      amountCtrl.text = rem.toStringAsFixed(2);
                                    }
                                  }
                                });
                              },
                            ),
                            const SizedBox(height: 12),
                          ],

                          // المبلغ + تاريخ الدفع
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'المبلغ المدفوع (ر.س) *',
                                      style: GoogleFonts.ibmPlexSansArabic(
                                        fontSize: 11,
                                        color: const Color(0xFF8A92A3),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    TextField(
                                      controller: amountCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                      onChanged: (_) => setDlg(() {}),
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 14,
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: '0.00',
                                        hintStyle: const TextStyle(
                                          color: Color(0xFF4A5060),
                                        ),
                                        isDense: true,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 10,
                                            ),
                                        filled: true,
                                        fillColor: const Color(0xFF141720),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          borderSide: BorderSide.none,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'تاريخ الدفع',
                                      style: GoogleFonts.ibmPlexSansArabic(
                                        fontSize: 11,
                                        color: const Color(0xFF8A92A3),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    InkWell(
                                      onTap: () async {
                                        final picked = await showDatePicker(
                                          context: ctx,
                                          initialDate: paymentDate,
                                          firstDate: DateTime(2024),
                                          lastDate: DateTime.now().add(
                                            const Duration(days: 30),
                                          ),
                                        );
                                        if (picked != null) {
                                          setDlg(() => paymentDate = picked);
                                        }
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 10,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF141720),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.calendar_today_outlined,
                                              size: 15,
                                              color: Color(0xFF8A92A3),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              dateFmt.format(paymentDate),
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 13,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // طريقة الدفع + رقم المرجع
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'طريقة الدفع',
                                      style: GoogleFonts.ibmPlexSansArabic(
                                        fontSize: 11,
                                        color: const Color(0xFF8A92A3),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    DropdownButtonFormField<String>(
                                      initialValue: paymentMethod,
                                      dropdownColor: const Color(0xFF1A1E26),
                                      style: GoogleFonts.ibmPlexSansArabic(
                                        color: Colors.white,
                                        fontSize: 13,
                                      ),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 9,
                                        ),
                                        filled: true,
                                        fillColor: Color(0xFF141720),
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.all(
                                            Radius.circular(8),
                                          ),
                                          borderSide: BorderSide.none,
                                        ),
                                      ),
                                      items: const [
                                        DropdownMenuItem(
                                          value: 'cash',
                                          child: Text('كاش (نقدي)'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'bank_transfer',
                                          child: Text('تحويل بنكي'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'card',
                                          child: Text('شبكة / بطاقة'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'cheque',
                                          child: Text('شيك'),
                                        ),
                                      ],
                                      onChanged: (v) {
                                        if (v != null) {
                                          setDlg(() => paymentMethod = v);
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: AccDlgField(
                                  'رقم الحوالة / المرجع (اختياري)',
                                  hint: 'رقم الإيصال أو التحويل',
                                  ctrl: refCtrl,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          AccDlgField(
                            'البيان / الملاحظات',
                            hint: 'دفعة من حساب المورد أو سداد فاتورة...',
                            ctrl: notesCtrl,
                            maxLines: 2,
                          ),
                          const SizedBox(height: 10),
                          CheckboxListTile(
                            value: printAfterSave,
                            onChanged: (v) =>
                                setDlg(() => printAfterSave = v ?? true),
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: AppColors.tertiary,
                            title: Text(
                              'طباعة سند الصرف مباشرة بعد الحفظ',
                              style: GoogleFonts.ibmPlexSansArabic(
                                fontSize: 12,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          if (localError != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              localError!,
                              style: GoogleFonts.ibmPlexSansArabic(
                                fontSize: 12,
                                color: const Color(0xFFFF6B6B),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const Divider(color: Color(0xFF1E2430), height: 1),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: saving ? null : () => Navigator.pop(ctx),
                          child: const Text(
                            'إلغاء',
                            style: TextStyle(color: Color(0xFF8A92A3)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          icon: saving
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF0D1A10),
                                  ),
                                )
                              : const Icon(Icons.check_rounded, size: 16),
                          label: Text(
                            printAfterSave ? 'حفظ وطباعة السند' : 'حفظ السند',
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.tertiary,
                            foregroundColor: const Color(0xFF0D1A10),
                          ),
                          onPressed: saving
                              ? null
                              : () async {
                                  if (selectedSupplierId == null) return;
                                  final amt =
                                      double.tryParse(amountCtrl.text.trim()) ??
                                      0.0;
                                  if (amt <= 0) {
                                    setDlg(
                                      () => localError =
                                          'يرجى إدخال مبلغ صحيح أكبر من صفر',
                                    );
                                    return;
                                  }
                                  setDlg(() {
                                    saving = true;
                                    localError = null;
                                  });
                                  try {
                                    final res =
                                        await repo.createSupplierPayment(
                                      clientId: const Uuid().v4(),
                                      supplierId: selectedSupplierId!,
                                      amount: amt,
                                      paymentMethod: paymentMethod,
                                      paymentDate: paymentDate,
                                      supplyOrderId: selectedOrderId,
                                      referenceNumber:
                                          refCtrl.text.trim().isEmpty
                                              ? null
                                              : refCtrl.text.trim(),
                                      notes: notesCtrl.text.trim().isEmpty
                                          ? null
                                          : notesCtrl.text.trim(),
                                    );
                                    if (ctx.mounted) {
                                      Navigator.pop(ctx, res);
                                    }
                                  } catch (e) {
                                    setDlg(() {
                                      saving = false;
                                      localError = e.toString();
                                    });
                                  }
                                },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  if (savedPayment == null) return false;

  if (printAfterSave && context.mounted) {
    final paymentMap =
        (savedPayment['payment'] as Map<String, dynamic>?) ?? {};
    final balBefore = (savedPayment['balance_before'] as num?)?.toDouble();
    final balAfter = (savedPayment['balance_after'] as num?)?.toDouble();
    final vNum = paymentMap['voucher_number'] as String? ?? 'سند صرف';
    await printAccountingPdf(
      context,
      documentName: 'سند_صرف_$vNum',
      buildPdf: () => buildSupplierPaymentPdf(
        paymentMap,
        balanceBefore: balBefore,
        balanceAfter: balAfter,
      ),
    );
  }

  return true;
}

/// نافذة كشف حساب مورد تفصيلي (دفتر الأستاذ)
Future<void> showSupplierStatementDialog(
  BuildContext context, {
  required AccountingRepository repo,
  required String supplierId,
  required String supplierName,
  required Future<void> Function(Map<String, dynamic> supplier) onPayPressed,
}) async {
  await showDialog(
    context: context,
    builder: (ctx) => _SupplierStatementDialog(
      repo: repo,
      supplierId: supplierId,
      supplierName: supplierName,
      onPayPressed: onPayPressed,
    ),
  );
}

class _SupplierStatementDialog extends StatefulWidget {
  final AccountingRepository repo;
  final String supplierId;
  final String supplierName;
  final Future<void> Function(Map<String, dynamic> supplier) onPayPressed;

  const _SupplierStatementDialog({
    required this.repo,
    required this.supplierId,
    required this.supplierName,
    required this.onPayPressed,
  });

  @override
  State<_SupplierStatementDialog> createState() =>
      _SupplierStatementDialogState();
}

class _SupplierStatementDialogState extends State<_SupplierStatementDialog> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.repo.getSupplierStatement(
        supplierId: widget.supplierId,
      );
      if (mounted) {
        setState(() {
          _data = res;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final supplier = (_data['supplier'] as Map<String, dynamic>?) ?? {};
    final summary = (_data['summary'] as Map<String, dynamic>?) ?? {};
    final entries = List<Map<String, dynamic>>.from(
      _data['entries'] as List? ?? [],
    );

    final opening = (summary['opening_balance'] as num?)?.toDouble() ?? 0.0;
    final totPurchases =
        (summary['total_purchases'] as num?)?.toDouble() ?? 0.0;
    final totPaid = (summary['total_paid'] as num?)?.toDouble() ?? 0.0;
    final balanceDue = (summary['balance_due'] as num?)?.toDouble() ?? 0.0;

    return Directionality(
      textDirection: ui.TextDirection.rtl,
      child: Dialog(
        backgroundColor: const Color(0xFF141720),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF262C3A)),
        ),
        child: Container(
          width: 860,
          constraints: const BoxConstraints(maxHeight: 700),
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.primaryContainer.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.account_balance_outlined,
                      color: AppColors.primaryContainer,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'كشف حساب المورد — ${supplier['name'] ?? widget.supplierName}',
                          style: GoogleFonts.ibmPlexSansArabic(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        if ((supplier['phone'] as String?)?.isNotEmpty == true ||
                            (supplier['tax_number'] as String?)?.isNotEmpty ==
                                true)
                          Text(
                            [
                              if ((supplier['phone'] as String?)?.isNotEmpty ==
                                  true)
                                'جوال: ${supplier['phone']}',
                              if ((supplier['tax_number'] as String?)
                                      ?.isNotEmpty ==
                                  true)
                                'الرقم الضريبي: ${supplier['tax_number']}',
                            ].join('  •  '),
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: 11,
                              color: const Color(0xFF8A92A3),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!_loading && _error == null) ...[
                    AccActionButton(
                      icon: Icons.print_outlined,
                      label: 'طباعة الكشف',
                      color: const Color(0xFF60A0FF),
                      onTap: () => printAccountingPdf(
                        context,
                        documentName:
                            'كشف_حساب_${supplier['name'] ?? widget.supplierName}',
                        buildPdf: () => buildSupplierStatementPdf(_data),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AccActionButton(
                      icon: Icons.payments_outlined,
                      label: 'دفع مبلغ',
                      color: AppColors.tertiary,
                      onTap: () async {
                        await widget.onPayPressed({
                          ...supplier,
                          'balance_due': balanceDue,
                        });
                        if (mounted) _load();
                      },
                    ),
                  ],
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.close, color: Color(0xFF8A92A3)),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_loading)
                const Expanded(
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppColors.primaryContainer,
                    ),
                  ),
                )
              else if (_error != null)
                Expanded(
                  child: AccErrorWidget(message: _error!, onRetry: _load),
                )
              else ...[
                // بطاقات الخلاصة
                Row(
                  children: [
                    _stmtStatCard(
                      'رصيد افتتاحي',
                      _dlgMoney.format(opening),
                      const Color(0xFF8A92A3),
                    ),
                    const SizedBox(width: 10),
                    _stmtStatCard(
                      'إجمالي المشتريات (+)',
                      _dlgMoney.format(totPurchases),
                      const Color(0xFF60A0FF),
                    ),
                    const SizedBox(width: 10),
                    _stmtStatCard(
                      'إجمالي المدفوعات (-)',
                      _dlgMoney.format(totPaid),
                      AppColors.tertiary,
                    ),
                    const SizedBox(width: 10),
                    _stmtStatCard(
                      'الرصيد المستحق للمورد',
                      _dlgMoney.format(balanceDue),
                      balanceDue > 0.01
                          ? const Color(0xFFFF6B6B)
                          : AppColors.tertiary,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: entries.isEmpty
                      ? Center(
                          child: Text(
                            'لا توجد حركات مسجلة لهذا المورد حتى الآن',
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: 13,
                              color: const Color(0xFF8A92A3),
                            ),
                          ),
                        )
                      : Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF0B0E14),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF1E2430)),
                          ),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: const BoxDecoration(
                                  color: Color(0xFF1A1E26),
                                  borderRadius: BorderRadius.vertical(
                                    top: Radius.circular(10),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    _hdrCell('التاريخ', flex: 2),
                                    _hdrCell('المرجع', flex: 2),
                                    _hdrCell('البيان', flex: 4),
                                    _hdrCell('دائن (+)', flex: 2),
                                    _hdrCell('مدين (-)', flex: 2),
                                    _hdrCell('الرصيد', flex: 2),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: ListView.separated(
                                  itemCount: entries.length,
                                  separatorBuilder: (_, _) => const Divider(
                                    color: Color(0xFF1E2430),
                                    height: 1,
                                  ),
                                  itemBuilder: (_, i) {
                                    final e = entries[i];
                                    final dt = DateTime.tryParse(
                                      e['date'] as String? ?? '',
                                    );
                                    final credit =
                                        (e['credit'] as num?)?.toDouble() ??
                                        0.0;
                                    final debit =
                                        (e['debit'] as num?)?.toDouble() ?? 0.0;
                                    final runBal =
                                        (e['running_balance'] as num?)
                                            ?.toDouble() ??
                                        0.0;
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              dt != null
                                                  ? DateFormat(
                                                      'dd/MM/yyyy',
                                                    ).format(dt.toLocal())
                                                  : '—',
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 11,
                                                color: const Color(0xFF8A92A3),
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              e['ref_number'] as String? ?? '—',
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 11,
                                                color: Colors.white,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 4,
                                            child: Text(
                                              e['description'] as String? ??
                                                  '—',
                                              style:
                                                  GoogleFonts.ibmPlexSansArabic(
                                                    fontSize: 12,
                                                    color: Colors.white,
                                                  ),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              credit > 0
                                                  ? credit.toStringAsFixed(2)
                                                  : '—',
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 12,
                                                color: credit > 0
                                                    ? const Color(0xFF60A0FF)
                                                    : const Color(0xFF525A6A),
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              debit > 0
                                                  ? debit.toStringAsFixed(2)
                                                  : '—',
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 12,
                                                color: debit > 0
                                                    ? AppColors.tertiary
                                                    : const Color(0xFF525A6A),
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: Text(
                                              runBal.toStringAsFixed(2),
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: runBal > 0.01
                                                    ? const Color(0xFFFF6B6B)
                                                    : AppColors.tertiary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _stmtStatCard(String title, String val, Color color) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0B0E14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF1E2430)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.ibmPlexSansArabic(
              fontSize: 11,
              color: const Color(0xFF8A92A3),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            val,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _hdrCell(String text, {required int flex}) => Expanded(
    flex: flex,
    child: Text(
      text,
      style: GoogleFonts.ibmPlexSansArabic(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: const Color(0xFF8A92A3),
      ),
    ),
  );
}
