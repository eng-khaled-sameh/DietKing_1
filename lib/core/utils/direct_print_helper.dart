import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

/// نتيجة عملية الطباعة المباشرة
class DirectPrintResult {
  final String printerName;
  final bool usedFallbackDialog;

  const DirectPrintResult({
    required this.printerName,
    required this.usedFallbackDialog,
  });
}

/// مساعد موحد للطباعة المباشرة على الطابعة الافتراضية بدون إظهار نافذة اختيار نوع الطباعة.
class DirectPrintHelper {
  DirectPrintHelper._();

  /// العرض الفعلي القابل للطباعة لرأس الطابعة الحرارية 80مم (72مم = 576 نقطة @ 203 DPI).
  /// استخدام 72مم بدلاً من 80مم يمنع قص الحافة اليمنى للنصوص العربية على ويندوز.
  static const PdfPageFormat thermalRoll80 = PdfPageFormat(
    72 * PdfPageFormat.mm,
    double.infinity,
    marginLeft: 2.5 * PdfPageFormat.mm,
    marginRight: 4.5 * PdfPageFormat.mm,
    marginTop: 4 * PdfPageFormat.mm,
    marginBottom: 6 * PdfPageFormat.mm,
  );

  static const List<String> _virtualPrinterHints = [
    'microsoft print to pdf',
    'microsoft xps',
    'onenote',
    'fax',
  ];

  /// اختيار الطابعة الافتراضية للنظام (أو أول طابعة حقيقية متاحة).
  static Printer? pickDefaultPrinter(List<Printer> printers) {
    if (printers.isEmpty) return null;

    // 1. الطابعة الافتراضية في النظام (ويُفضل المتاحة)
    for (final p in printers) {
      if (p.isDefault && p.isAvailable) return p;
    }
    for (final p in printers) {
      if (p.isDefault) return p;
    }

    // 2. أول طابعة فعلية متاحة (تجنب الطابعات الوهمية مثل Fax / XPS إذا وُجد بديل)
    for (final p in printers) {
      final lower = p.name.toLowerCase();
      final isVirtual = _virtualPrinterHints.any(lower.contains);
      if (p.isAvailable && !isVirtual) return p;
    }

    // 3. أي طابعة متاحة أو أول طابعة في القائمة
    for (final p in printers) {
      if (p.isAvailable) return p;
    }
    return printers.first;
  }

  /// يطبع ملف PDF مباشرة على الطابعة الافتراضية بدون حوار اختيار الطابعة أو نوع الطباعة.
  /// لا يُظهر شاشة النظام إلا في حالة عدم وجود أي طابعة معرّفة على الجهاز.
  static Future<DirectPrintResult> printPdf({
    required Uint8List pdfBytes,
    required String documentName,
    PdfPageFormat format = PdfPageFormat.a4,
    bool usePrinterSettings = false,
  }) async {
    final printers = await Printing.listPrinters();
    final targetPrinter = pickDefaultPrinter(printers);

    if (targetPrinter != null) {
      await Printing.directPrintPdf(
        printer: targetPrinter,
        onLayout: (_) async => pdfBytes,
        name: documentName,
        format: format,
        usePrinterSettings: usePrinterSettings,
      );
      return DirectPrintResult(
        printerName: targetPrinter.name,
        usedFallbackDialog: false,
      );
    }

    await Printing.layoutPdf(
      onLayout: (_) async => pdfBytes,
      name: documentName,
      format: format,
    );
    return const DirectPrintResult(
      printerName: 'طابعة النظام',
      usedFallbackDialog: true,
    );
  }
}
