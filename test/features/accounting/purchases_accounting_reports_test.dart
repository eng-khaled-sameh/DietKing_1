import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:my_desktop_app/core/utils/direct_print_helper.dart';
import 'package:my_desktop_app/features/accounting/data/purchases_accounting_reports.dart';

void main() {
  group('PurchasesAccountingCalculator', () {
    test('computes accrual AP reconciliation, variance, WAC, and FIFO aging', () {
      final asOf = DateTime(2026, 11, 30);
      final from = DateTime(2026, 11, 1);
      final to = DateTime(2026, 11, 30);

      final suppliersLedger = [
        {
          'id': 'sup-1',
          'name': 'مورد الأغذية الممتازة',
          'phone': '0501234567',
          'tax_number': '300011122200003',
          'opening_balance': 500.0,
          // إجمالي المشتريات: طلب قديم (45 يوم) بـ 1000 + طلب حالي مستلم بـ 800 = 1800
          'total_received': 1800.0,
          'total_approved_pending': 300.0,
          'total_purchases': 2100.0,
          'total_paid': 1100.0,
          'balance_due': 1500.0, // 500 + 2100 - 1100
        },
      ];

      final allOrders = [
        // طلب قديم (عمره 45 يوم -> ضمن شريحة 31-60 يوم)
        {
          'id': 'ord-old',
          'number': 'PO-001',
          'supplier_id': 'sup-1',
          'supplier_name': 'مورد الأغذية الممتازة',
          'status': 'received',
          'created_at': asOf.subtract(const Duration(days: 45)).toIso8601String(),
          'lines': [
            {
              'item_id': 'itm-rice',
              'item_name': 'أرز بسمتي',
              'unit': 'كجم',
              'qty_requested': 100,
              'qty_approved': 100,
              'qty_received': 100,
              'unit_cost': 10.0,
            },
          ],
        },
        // طلب داخل الفترة مستلم بكمية أقل من المعتمد (انحراف = 1000 - 800 = 200)
        {
          'id': 'ord-cur',
          'number': 'PO-002',
          'supplier_id': 'sup-1',
          'supplier_name': 'مورد الأغذية الممتازة',
          'status': 'received',
          'created_at': asOf.subtract(const Duration(days: 10)).toIso8601String(),
          'lines': [
            {
              'item_id': 'itm-rice',
              'item_name': 'أرز بسمتي',
              'unit': 'كجم',
              'qty_requested': 100,
              'qty_approved': 100,
              'qty_received': 80,
              'unit_cost': 10.0,
            },
          ],
        },
        // طلب معتمد قيد الاستلام داخل الفترة (300)
        {
          'id': 'ord-app',
          'number': 'PO-003',
          'supplier_id': 'sup-1',
          'supplier_name': 'مورد الأغذية الممتازة',
          'status': 'approved',
          'created_at': asOf.subtract(const Duration(days: 5)).toIso8601String(),
          'lines': [
            {
              'item_id': 'itm-oil',
              'item_name': 'زيت زيتون',
              'unit': 'لتر',
              'qty_requested': 10,
              'qty_approved': 10,
              'unit_cost': 30.0,
            },
          ],
        },
        // طلب مرفوض لا يدخل في المشتريات المستحقة
        {
          'id': 'ord-rej',
          'number': 'PO-004',
          'supplier_id': 'sup-1',
          'supplier_name': 'مورد الأغذية الممتازة',
          'status': 'rejected',
          'created_at': asOf.subtract(const Duration(days: 2)).toIso8601String(),
          'lines': [
            {
              'item_id': 'itm-oil',
              'item_name': 'زيت زيتون',
              'unit': 'لتر',
              'qty_requested': 5,
              'unit_cost': 30.0,
            },
          ],
        },
      ];

      final allPayments = [
        {
          'id': 'pay-1',
          'voucher_number': 'PV-001',
          'supplier_id': 'sup-1',
          'supplier_name': 'مورد الأغذية الممتازة',
          'amount': 600.0,
          'payment_method': 'bank_transfer',
          'payment_date': asOf.subtract(const Duration(days: 8)).toIso8601String().substring(0, 10),
          'status': 'posted',
        },
        {
          'id': 'pay-2',
          'voucher_number': 'PV-002',
          'supplier_id': 'sup-1',
          'supplier_name': 'مورد الأغذية الممتازة',
          'amount': 500.0,
          'payment_method': 'cash',
          'payment_date': asOf.subtract(const Duration(days: 3)).toIso8601String().substring(0, 10),
          'status': 'posted',
        },
        // سند ملغى يُستثنى من المبالغ
        {
          'id': 'pay-3',
          'voucher_number': 'PV-003',
          'supplier_id': 'sup-1',
          'supplier_name': 'مورد الأغذية الممتازة',
          'amount': 999.0,
          'payment_method': 'cash',
          'payment_date': asOf.subtract(const Duration(days: 1)).toIso8601String().substring(0, 10),
          'status': 'cancelled',
        },
      ];

      final report = PurchasesAccountingCalculator.build(
        allOrders: allOrders,
        suppliersLedger: suppliersLedger,
        allPayments: allPayments,
        from: from,
        to: to,
        asOfDate: asOf,
      );

      final s = report.summary;
      // الفترة: 800 مستلم + 300 معتمد = 1100
      expect(s.periodReceivedValue, 800.0);
      expect(s.periodApprovedPendingValue, 300.0);
      expect(s.periodAccruedPurchases, 1100.0);
      expect(s.periodVarianceAmount, 200.0); // 1000 معتمد - 800 مستلم
      expect(s.periodPaid, 1100.0);
      expect(s.paymentsCount, 2);
      expect(s.cancelledPaymentsCount, 1);

      // الرصيد النهائي المستحق
      expect(s.openingBalance, 500.0);
      expect(s.allTimePurchases, 2100.0);
      expect(s.allTimePaid, 1100.0);
      expect(s.closingBalanceDue, 1500.0);

      // FIFO Aging:
      // الالتزامات بالترتيب: 500 افتتاحي (90 يوم) + 1000 قديم (45 يوم) + 800 (10 أيام) + 300 (5 أيام) = 2600
      // المدفوع 1100 يسدد: 500 افتتاحي بالكامل + 600 من القديم (يتبقى 400 في 31-60)
      // والباقي 800 + 300 = 1100 في 0-30!
      expect(s.ageing61Plus, 0.0);
      expect(s.ageing31To60, 400.0);
      expect(s.ageing0To30, 1100.0);

      // تحليل الأصناف: الأرز 800 / زيت الزيتون 300
      expect(report.itemRows.length, 2);
      expect(report.itemRows.first.itemName, 'أرز بسمتي');
      expect(report.itemRows.first.totalSpend, 800.0);
      expect(report.itemRows.first.weightedAvgCost, 10.0);
    });
  });

  group('DirectPrintHelper', () {
    test('returns null when printer list is empty', () {
      expect(DirectPrintHelper.pickDefaultPrinter(const []), isNull);
    });

    test('prioritizes available default printer over virtual printers', () {
      const printers = [
        Printer(url: 'pdf', name: 'Microsoft Print to PDF', isAvailable: true),
        Printer(url: 'usb', name: 'EPSON TM-T88V', isDefault: true, isAvailable: true),
      ];
      final picked = DirectPrintHelper.pickDefaultPrinter(printers);
      expect(picked?.name, 'EPSON TM-T88V');
    });

    test('avoids virtual printer when no printer is marked default', () {
      const printers = [
        Printer(url: 'pdf', name: 'Microsoft Print to PDF', isAvailable: true),
        Printer(url: 'xps', name: 'Microsoft XPS Document Writer', isAvailable: true),
        Printer(url: 'lan', name: 'HP LaserJet Pro', isAvailable: true),
      ];
      final picked = DirectPrintHelper.pickDefaultPrinter(printers);
      expect(picked?.name, 'HP LaserJet Pro');
    });
  });
}
