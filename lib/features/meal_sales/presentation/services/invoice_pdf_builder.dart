import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../core/models/invoice_data.dart';

// TODO: الانتقال لـ ESC/POS مباشر (esc_pos_printer) لاحقًا لو احتجنا تحكم أدق في طابعات حرارية معينة أو فتح درج الكاش تلقائيًا.

// الرقم الضريبي لدايت كنج
const String _vatNumber = '312147386800003';

/// يبني ملف PDF من بيانات الفاتورة بعرض إيصال حراري 80مم
Future<Uint8List> buildInvoicePdf(InvoiceData data) async {
  final pdf = pw.Document();

  // تحميل خطوط عربية
  final font = await PdfGoogleFonts.iBMPlexSansArabicRegular();
  final boldFont = await PdfGoogleFonts.iBMPlexSansArabicBold();

  // تحميل اللوجو
  final logoData = await rootBundle.load('assets/images/logo.png');
  final logoImage = pw.MemoryImage(logoData.buffer.asUint8List());

  // تنسيق التاريخ والوقت
  final dateStr =
      '${data.dateTime.year}-${data.dateTime.month.toString().padLeft(2, '0')}-${data.dateTime.day.toString().padLeft(2, '0')}';
  final timeStr =
      '${data.dateTime.hour.toString().padLeft(2, '0')}:${data.dateTime.minute.toString().padLeft(2, '0')}';

  // حجم الورق: العرض الفعلي القابل للطباعة على رول 80مم هو 72مم (رأس الطباعة)
  // نترك هامشاً يمينياً أكبر قليلاً (4.5مم) ويسارياً (2.5مم) لمنع قص الحافة اليمنى للنصوص العربية.
  final pageFormat = PdfPageFormat(
    72 * PdfPageFormat.mm,
    double.infinity,
    marginLeft: 2.5 * PdfPageFormat.mm,
    marginRight: 4.5 * PdfPageFormat.mm,
    marginTop: 4 * PdfPageFormat.mm,
    marginBottom: 6 * PdfPageFormat.mm,
  );

  pdf.addPage(
    pw.Page(
      pageFormat: pageFormat,
      textDirection: pw.TextDirection.rtl,
      build: (context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            // ── 1. اللوجو + اسم الشركة ───────────────────────────────────
            pw.Center(child: pw.Image(logoImage, width: 60, height: 60)),
            pw.SizedBox(height: 4),
            pw.Center(
              child: pw.Text(
                data.companyName,
                style: pw.TextStyle(font: boldFont, fontSize: 18),
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Center(
              child: pw.Text(
                'الرقم الضريبي: $_vatNumber',
                style: pw.TextStyle(font: font, fontSize: 8),
              ),
            ),
            pw.SizedBox(height: 8),

            // ── 2. خط فاصل ──────────────────────────────────────────────────
            pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),
            pw.SizedBox(height: 6),

            // ── 3. رقم الطلب + التاريخ والوقت + اسم الكاشير ─────────────────
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'رقم الطلب: ${data.orderNumber}',
                  style: pw.TextStyle(font: boldFont, fontSize: 9),
                ),
                pw.Text(
                  '$dateStr  $timeStr',
                  style: pw.TextStyle(font: font, fontSize: 9),
                ),
              ],
            ),
            pw.SizedBox(height: 3),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'الكاشير: ${data.cashierName}',
                  style: pw.TextStyle(font: font, fontSize: 9),
                ),
                pw.Text(
                  'الفرع: ${data.branchName}',
                  style: pw.TextStyle(font: font, fontSize: 9),
                ),
              ],
            ),
            pw.SizedBox(height: 6),

            // ── 4. خط فاصل ──────────────────────────────────────────────────
            pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),
            pw.SizedBox(height: 6),

            // ── 5. جدول الأصناف ─────────────────────────────────────────────
            // Header — عروض ثابتة بالـ mm + فراغات بين الأعمدة
            // العرض الكلي القابل للطباعة ≈ 65mm (72 - 4.5 - 2.5)
            // الصنف: ما تبقّى | الكمية: 11mm | السعر: 12mm | الإجمالي: 14mm
            // فراغ 2mm بين كل عمودين = 3 × 2 = 6mm إجمالي فراغات
            pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Text(
                    'الصنف',
                    maxLines: 1,
                    softWrap: false,
                    style: pw.TextStyle(font: boldFont, fontSize: 9),
                  ),
                ),
                pw.SizedBox(width: 2 * PdfPageFormat.mm),
                pw.SizedBox(
                  width: 11 * PdfPageFormat.mm,
                  child: pw.Text(
                    'الكمية',
                    maxLines: 1,
                    softWrap: false,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(font: boldFont, fontSize: 9),
                  ),
                ),
                pw.SizedBox(width: 2 * PdfPageFormat.mm),
                pw.SizedBox(
                  width: 12 * PdfPageFormat.mm,
                  child: pw.Text(
                    'السعر',
                    maxLines: 1,
                    softWrap: false,
                    textAlign: pw.TextAlign.left,
                    style: pw.TextStyle(font: boldFont, fontSize: 9),
                  ),
                ),
                pw.SizedBox(width: 2 * PdfPageFormat.mm),
                pw.SizedBox(
                  width: 14 * PdfPageFormat.mm,
                  child: pw.Text(
                    'الإجمالي',
                    maxLines: 1,
                    softWrap: false,
                    textAlign: pw.TextAlign.left,
                    style: pw.TextStyle(font: boldFont, fontSize: 9),
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Divider(thickness: 0.5),
            pw.SizedBox(height: 4),

            // Rows — نفس العروض الثابتة بالضبط لمحاذاة صحيحة مع الـ header
            ...data.items.map((item) {
              return pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 2),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Text(
                        item.isPackage && !item.name.contains('باقة')
                            ? '${item.name} (باقة)'
                            : item.name,
                        style: pw.TextStyle(font: font, fontSize: 9),
                      ),
                    ),
                    pw.SizedBox(width: 2 * PdfPageFormat.mm),
                    pw.SizedBox(
                      width: 11 * PdfPageFormat.mm,
                      child: pw.Text(
                        item.quantity.toString(),
                        style: pw.TextStyle(font: font, fontSize: 9),
                        textAlign: pw.TextAlign.center,
                      ),
                    ),
                    pw.SizedBox(width: 2 * PdfPageFormat.mm),
                    pw.SizedBox(
                      width: 12 * PdfPageFormat.mm,
                      child: pw.Text(
                        item.unitPrice.toStringAsFixed(2),
                        style: pw.TextStyle(font: font, fontSize: 9),
                        textAlign: pw.TextAlign.left,
                      ),
                    ),
                    pw.SizedBox(width: 2 * PdfPageFormat.mm),
                    pw.SizedBox(
                      width: 14 * PdfPageFormat.mm,
                      child: pw.Text(
                        item.totalPrice.toStringAsFixed(2),
                        style: pw.TextStyle(font: font, fontSize: 9),
                        textAlign: pw.TextAlign.left,
                      ),
                    ),
                  ],
                ),
              );
            }),

            pw.SizedBox(height: 8),

            // ── 6. خط فاصل ──────────────────────────────────────────────────
            pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),
            pw.SizedBox(height: 6),

            // ── 7. الخصم (إن وجد) ────────────────────────────────────
            if (data.discountAmount > 0) ...[
              _buildTotalRow(
                label: 'الخصم:',
                value: '${data.discountAmount.toStringAsFixed(2)} ر.س',
                font: font,
                fontSize: 10,
              ),
              pw.SizedBox(height: 8),
            ],

            // ── 8. الإجمالي النهائي ─────────────────────────────────────────
            pw.Divider(thickness: 1),
            pw.SizedBox(height: 6),
            _buildTotalRow(
              label: 'الإجمالي النهائي:',
              value: '${data.grandTotal.toStringAsFixed(2)} ر.س',
              font: boldFont,
              fontSize: 12.5,
            ),
            if (data.vatAmount > 0) ...[
              pw.SizedBox(height: 2),
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Text(
                  '(المجموع الكلي مضاف اليه القيمة المضافة)',
                  style: pw.TextStyle(
                    font: font,
                    fontSize: 7,
                    color: PdfColors.grey700,
                  ),
                ),
              ),
            ],
            if (data.paymentMethod != null) ...[
              pw.SizedBox(height: 6),
              _buildTotalRow(
                label: 'طريقة الدفع:',
                value: data.paymentMethod!,
                font: boldFont,
                fontSize: 10,
              ),
              if ((data.cashAmount ?? 0) > 0 && (data.cardAmount ?? 0) > 0) ...[
                pw.SizedBox(height: 2),
                _buildTotalRow(
                  label: 'المدفوع كاش:',
                  value: '${data.cashAmount!.toStringAsFixed(2)} ر.س',
                  font: font,
                  fontSize: 9,
                ),
                pw.SizedBox(height: 2),
                _buildTotalRow(
                  label: 'المدفوع شبكة:',
                  value: '${data.cardAmount!.toStringAsFixed(2)} ر.س',
                  font: font,
                  fontSize: 9,
                ),
              ] else if ((data.changeAmount ?? 0) > 0 &&
                  data.paidAmount != null) ...[
                pw.SizedBox(height: 2),
                _buildTotalRow(
                  label: 'المبلغ المستلم:',
                  value: '${data.paidAmount!.toStringAsFixed(2)} ر.س',
                  font: font,
                  fontSize: 9,
                ),
                pw.SizedBox(height: 2),
                _buildTotalRow(
                  label: 'الباقي للعميل:',
                  value: '${data.changeAmount!.toStringAsFixed(2)} ر.س',
                  font: boldFont,
                  fontSize: 9,
                ),
              ],
            ],
            pw.SizedBox(height: 10),

            // ── 9. خط فاصل + نص شكر وباركود ───────────────────────────────────────
            pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),
            pw.SizedBox(height: 10),
            pw.Center(
              child: pw.BarcodeWidget(
                barcode: pw.Barcode.qrCode(),
                data: 'https://dietking.sa/',
                width: 60,
                height: 60,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Center(
              child: pw.Text(
                'للاشتراك في الباقات زوروا موقعنا',
                style: pw.TextStyle(font: boldFont, fontSize: 9),
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Center(
              child: pw.Text(
                'شكرًا لزيارتكم - دايت كنج',
                style: pw.TextStyle(font: boldFont, fontSize: 10),
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Center(
              child: pw.Text(
                'دايت كينج شريكك الصحي',
                style: pw.TextStyle(font: font, fontSize: 10),
              ),
            ),
            pw.SizedBox(height: 16),
          ],
        );
      },
    ),
  );

  return pdf.save();
}

/// Helper: صف مبلغ واحد في قسم المجاميع
pw.Widget _buildTotalRow({
  required String label,
  required String value,
  required pw.Font font,
  required double fontSize,
}) {
  return pw.Row(
    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
    children: [
      pw.Text(
        label,
        style: pw.TextStyle(font: font, fontSize: fontSize),
      ),
      pw.Text(
        value,
        style: pw.TextStyle(font: font, fontSize: fontSize),
      ),
    ],
  );
}
