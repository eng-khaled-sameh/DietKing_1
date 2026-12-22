import 'package:flutter_test/flutter_test.dart';
import 'package:my_desktop_app/core/local_db.dart';
import 'package:my_desktop_app/core/utils/payment_helper.dart';
import 'package:my_desktop_app/models/sale_models.dart';

void main() {
  group('PaymentHelper', () {
    test('extracts explicit cash and card amounts for split sales', () {
      final sale = <String, dynamic>{
        'payment_method': PaymentHelper.methodSplit,
        'total': 100.0,
        'cash_amount': 35.0,
        'card_amount': 65.0,
      };

      expect(PaymentHelper.isSplitSale(sale), isTrue);
      expect(PaymentHelper.extractCashAmount(sale), 35.0);
      expect(PaymentHelper.extractCardAmount(sale), 65.0);
      expect(
        PaymentHelper.formatLabel(
          sale['payment_method'] as String,
          cashAmount: 35.0,
          cardAmount: 65.0,
        ),
        PaymentHelper.methodSplit,
      );
    });

    test('falls back cleanly for legacy cash and card records without split fields', () {
      final legacyCash = <String, dynamic>{
        'payment_method': 'كاش',
        'total': 50.0,
      };
      final legacyCard = <String, dynamic>{
        'payment_method': 'card',
        'total': 75.0,
      };

      expect(PaymentHelper.isSplitSale(legacyCash), isFalse);
      expect(PaymentHelper.extractCashAmount(legacyCash), 50.0);
      expect(PaymentHelper.extractCardAmount(legacyCash), 0.0);

      expect(PaymentHelper.isSplitSale(legacyCard), isFalse);
      expect(PaymentHelper.extractCashAmount(legacyCard), 0.0);
      expect(PaymentHelper.extractCardAmount(legacyCard), 75.0);
    });

    test('extracts cash and card portions from LocalRecord payloads', () {
      final splitRecord = LocalRecord(
        kind: 'sale',
        clientId: 'c1',
        userId: 'u1',
        branchId: 'b1',
        sessionId: 's1',
        paymentMethod: PaymentHelper.methodSplit,
        total: 120.0,
        payload: const {
          'cash_amount': 50.0,
          'card_amount': 70.0,
          'paid_amount': 120.0,
          'change_amount': 0.0,
        },
        status: 'pending',
        createdAt: DateTime(2026, 11, 29),
      );

      expect(PaymentHelper.isRecordSplit(splitRecord), isTrue);
      expect(PaymentHelper.extractRecordCash(splitRecord), 50.0);
      expect(PaymentHelper.extractRecordCard(splitRecord), 70.0);
    });
  });

  group('SaleDraft.toJson', () {
    test('serializes split and cash-change fields when provided', () {
      const draft = SaleDraft(
        clientId: 'cid',
        branchId: 'bid',
        shift: 'الصباحية',
        paymentMethod: PaymentHelper.methodCash,
        discountAmount: 0,
        vatRate: 15,
        vatAmount: 1.96,
        total: 15,
        cashAmount: 15,
        cardAmount: 0,
        paidAmount: 50,
        changeAmount: 35,
        items: [],
      );

      final json = draft.toJson();
      expect(json['cash_amount'], 15.0);
      expect(json['card_amount'], 0.0);
      expect(json['paid_amount'], 50.0);
      expect(json['change_amount'], 35.0);
    });
  });
}
