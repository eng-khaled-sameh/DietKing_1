import '../local_db.dart';

/// الثوابت والدوال الموحدة لطرق الدفع (كاش / شبكة / دفع مشترك)
/// تُستخدم في الكاشير، تقارير الفواتير، إقفال الوردية، وملفات Excel والـ PDF.
class PaymentHelper {
  PaymentHelper._();

  static const String methodCash = 'كاش';
  static const String methodCard = 'شبكة';
  static const String methodSplit = 'كاش + شبكة';

  static bool hasCashKeyword(String method) {
    final lower = method.trim().toLowerCase();
    return lower.contains('cash') ||
        lower.contains('كاش') ||
        lower.contains('نقد');
  }

  static bool hasCardKeyword(String method) {
    final lower = method.trim().toLowerCase();
    return lower.contains('card') ||
        lower.contains('visa') ||
        lower.contains('mada') ||
        lower.contains('network') ||
        lower.contains('شبك') ||
        lower.contains('مدى') ||
        lower.contains('فيزا') ||
        lower.contains('بطاق') ||
        lower.contains('pos');
  }

  /// هل الدفع مشترك (كاش + شبكة)؟
  static bool isSplitSale(Map<String, dynamic> sale) {
    final cash = (sale['cash_amount'] as num?)?.toDouble() ?? 0.0;
    final card = (sale['card_amount'] as num?)?.toDouble() ?? 0.0;
    if (cash > 0.005 && card > 0.005) return true;
    final method = sale['payment_method']?.toString() ?? '';
    return hasCashKeyword(method) && hasCardKeyword(method);
  }

  /// استخراج قيمة الكاش من سجل فاتورة (سواء من العمود أو بالرجوع لطريقة الدفع للفواتير القديمة)
  static double extractCashAmount(Map<String, dynamic> sale) {
    final explicit = sale['cash_amount'];
    if (explicit is num) return explicit.toDouble();
    final total = (sale['total'] as num?)?.toDouble() ?? 0.0;
    final method = sale['payment_method']?.toString() ?? '';
    return hasCashKeyword(method) ? total : 0.0;
  }

  /// استخراج قيمة الشبكة من سجل فاتورة
  static double extractCardAmount(Map<String, dynamic> sale) {
    final explicit = sale['card_amount'];
    if (explicit is num) return explicit.toDouble();
    final total = (sale['total'] as num?)?.toDouble() ?? 0.0;
    final method = sale['payment_method']?.toString() ?? '';
    return (hasCardKeyword(method) && !hasCashKeyword(method)) ? total : 0.0;
  }

  /// استخراج قيمة الكاش من [LocalRecord] محفوظ في SQLite
  static double extractRecordCash(LocalRecord record) {
    final explicit = record.payload['cash_amount'];
    if (explicit is num) return explicit.toDouble();
    final total = record.total ?? 0.0;
    final method = record.paymentMethod ?? '';
    return hasCashKeyword(method) ? total : 0.0;
  }

  /// استخراج قيمة الشبكة من [LocalRecord] محفوظ في SQLite
  static double extractRecordCard(LocalRecord record) {
    final explicit = record.payload['card_amount'];
    if (explicit is num) return explicit.toDouble();
    final total = record.total ?? 0.0;
    final method = record.paymentMethod ?? '';
    return (hasCardKeyword(method) && !hasCashKeyword(method)) ? total : 0.0;
  }

  /// هل الـ [LocalRecord] يمثل فاتورة دفع مشترك؟
  static bool isRecordSplit(LocalRecord record) {
    final cash = (record.payload['cash_amount'] as num?)?.toDouble() ?? 0.0;
    final card = (record.payload['card_amount'] as num?)?.toDouble() ?? 0.0;
    if (cash > 0.005 && card > 0.005) return true;
    final method = record.paymentMethod ?? '';
    return hasCashKeyword(method) && hasCardKeyword(method);
  }

  /// اسم العرض العربي الموحد لطريقة الدفع
  static String formatLabel(
    String method, {
    double? cashAmount,
    double? cardAmount,
  }) {
    if (cashAmount != null &&
        cardAmount != null &&
        cashAmount > 0.005 &&
        cardAmount > 0.005) {
      return methodSplit;
    }
    final isCash = hasCashKeyword(method);
    final isCard = hasCardKeyword(method);
    if (isCash && isCard) return methodSplit;
    if (isCash) return methodCash;
    if (isCard) return methodCard;
    final trimmed = method.trim();
    return trimmed.isNotEmpty ? trimmed : 'أخرى';
  }
}
