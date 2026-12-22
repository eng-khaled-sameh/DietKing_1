import 'purchases_pdf_builder.dart';

/// ══════════════════════════════════════════════════════════════════════════════
/// PurchasesAccountingReports — محرك التحليل والتقارير المحاسبية للمشتريات والموردين
/// يتبع منهجية المحاسبة على أساس الاستحقاق (Accrual) + التدفق النقدي + أعمار الذمم FIFO
/// ══════════════════════════════════════════════════════════════════════════════

double _round2(double v) => double.parse(v.toStringAsFixed(2));

DateTime? _parseDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  return DateTime.tryParse(s);
}

double computeOrderApprovedValue(Map<String, dynamic> order) {
  final lines = (order['lines'] as List?) ?? [];
  double total = 0.0;
  for (final raw in lines) {
    final l = raw is Map<String, dynamic>
        ? raw
        : Map<String, dynamic>.from(raw as Map);
    final qty =
        ((l['qty_approved'] ?? l['qty_requested']) as num?)?.toDouble() ?? 0.0;
    final cost = (l['unit_cost'] as num?)?.toDouble() ?? 0.0;
    total += qty * cost;
  }
  return _round2(total);
}

double computeOrderReceivedValue(Map<String, dynamic> order) {
  final status = (order['status'] as String?) ?? '';
  if (status != 'received') return 0.0;
  return _round2(computeOrderTotal(order));
}

class PurchasesApSummary {
  final int suppliersCount;
  final int activeDueSuppliersCount;
  final double openingBalance;
  final double periodReceivedValue;
  final double periodApprovedPendingValue;
  final double periodAccruedPurchases;
  final double periodPendingReviewValue;
  final double periodRejectedCancelledValue;
  final double periodVarianceAmount;
  final double periodPaid;
  final double allTimePurchases;
  final double allTimePaid;
  final double closingBalanceDue;
  final double settlementRatePct;
  final int ordersCount;
  final int receivedCount;
  final int approvedCount;
  final int pendingReviewCount;
  final int rejectedCancelledCount;
  final int paymentsCount;
  final int cancelledPaymentsCount;
  final double ageing0To30;
  final double ageing31To60;
  final double ageing61Plus;

  const PurchasesApSummary({
    required this.suppliersCount,
    required this.activeDueSuppliersCount,
    required this.openingBalance,
    required this.periodReceivedValue,
    required this.periodApprovedPendingValue,
    required this.periodAccruedPurchases,
    required this.periodPendingReviewValue,
    required this.periodRejectedCancelledValue,
    required this.periodVarianceAmount,
    required this.periodPaid,
    required this.allTimePurchases,
    required this.allTimePaid,
    required this.closingBalanceDue,
    required this.settlementRatePct,
    required this.ordersCount,
    required this.receivedCount,
    required this.approvedCount,
    required this.pendingReviewCount,
    required this.rejectedCancelledCount,
    required this.paymentsCount,
    required this.cancelledPaymentsCount,
    required this.ageing0To30,
    required this.ageing31To60,
    required this.ageing61Plus,
  });
}

class PaymentMethodBreakdownRow {
  final String methodCode;
  final String label;
  final int count;
  final double amount;
  final double percentage;

  const PaymentMethodBreakdownRow({
    required this.methodCode,
    required this.label,
    required this.count,
    required this.amount,
    required this.percentage,
  });
}

class SupplierBalanceReportRow {
  final String supplierId;
  final String name;
  final String phone;
  final String taxNumber;
  final double openingBalance;
  final double receivedPurchases;
  final double approvedPending;
  final double totalPurchases;
  final double totalPaid;
  final double balanceDue;
  final double periodPurchases;
  final double periodPaid;
  final double settlementRatePct;
  final int ordersCount;
  final int paymentsCount;
  final double ageing0To30;
  final double ageing31To60;
  final double ageing61Plus;
  final DateTime? lastOrderAt;
  final DateTime? lastPaymentDate;

  const SupplierBalanceReportRow({
    required this.supplierId,
    required this.name,
    required this.phone,
    required this.taxNumber,
    required this.openingBalance,
    required this.receivedPurchases,
    required this.approvedPending,
    required this.totalPurchases,
    required this.totalPaid,
    required this.balanceDue,
    required this.periodPurchases,
    required this.periodPaid,
    required this.settlementRatePct,
    required this.ordersCount,
    required this.paymentsCount,
    required this.ageing0To30,
    required this.ageing31To60,
    required this.ageing61Plus,
    this.lastOrderAt,
    this.lastPaymentDate,
  });
}

class PurchaseOrderReportRow {
  final String id;
  final String number;
  final String supplierId;
  final String supplierName;
  final String status;
  final String priority;
  final DateTime? createdAt;
  final DateTime? expectedDate;
  final int linesCount;
  final double approvedValue;
  final double receivedValue;
  final double effectiveValue;
  final double varianceAmount;
  final double linkedPaidAmount;
  final double remainingAmount;
  final Map<String, dynamic> rawOrder;

  const PurchaseOrderReportRow({
    required this.id,
    required this.number,
    required this.supplierId,
    required this.supplierName,
    required this.status,
    required this.priority,
    this.createdAt,
    this.expectedDate,
    required this.linesCount,
    required this.approvedValue,
    required this.receivedValue,
    required this.effectiveValue,
    required this.varianceAmount,
    required this.linkedPaidAmount,
    required this.remainingAmount,
    required this.rawOrder,
  });
}

class PurchaseItemAnalysisRow {
  final String itemKey;
  final String itemName;
  final String unit;
  final int ordersCount;
  final double totalQty;
  final double weightedAvgCost;
  final double minUnitCost;
  final double maxUnitCost;
  final double totalSpend;
  final double spendSharePct;

  const PurchaseItemAnalysisRow({
    required this.itemKey,
    required this.itemName,
    required this.unit,
    required this.ordersCount,
    required this.totalQty,
    required this.weightedAvgCost,
    required this.minUnitCost,
    required this.maxUnitCost,
    required this.totalSpend,
    required this.spendSharePct,
  });
}

class PurchasesAccountingReport {
  final DateTime from;
  final DateTime to;
  final String? supplierIdFilter;
  final String supplierNameFilter;
  final PurchasesApSummary summary;
  final List<PaymentMethodBreakdownRow> paymentMethods;
  final List<SupplierBalanceReportRow> supplierRows;
  final List<PurchaseOrderReportRow> orderRows;
  final List<PurchaseItemAnalysisRow> itemRows;
  final List<Map<String, dynamic>> periodPayments;

  const PurchasesAccountingReport({
    required this.from,
    required this.to,
    this.supplierIdFilter,
    required this.supplierNameFilter,
    required this.summary,
    required this.paymentMethods,
    required this.supplierRows,
    required this.orderRows,
    required this.itemRows,
    required this.periodPayments,
  });
}

class PurchasesAccountingCalculator {
  PurchasesAccountingCalculator._();

  static String paymentMethodLabel(String method) => switch (method) {
        'cash' => 'نقدي (كاش)',
        'bank_transfer' => 'تحويل بنكي',
        'card' => 'شبكة / بطاقة',
        'cheque' => 'شيك',
        _ => method,
      };

  static String orderStatusLabel(String status) => switch (status) {
        'pending_review' => 'قيد المراجعة',
        'approved' => 'معتمد (قيد الاستلام)',
        'received' => 'مستلم بالمخزون',
        'rejected' => 'مرفوض',
        'cancelled' => 'ملغى',
        _ => status,
      };

  static PurchasesAccountingReport build({
    required List<Map<String, dynamic>> allOrders,
    required List<Map<String, dynamic>> suppliersLedger,
    required List<Map<String, dynamic>> allPayments,
    required DateTime from,
    required DateTime to,
    String? supplierId,
    String supplierName = 'جميع الموردين',
    DateTime? asOfDate,
  }) {
    final startDay = DateTime(from.year, from.month, from.day);
    final endDay = DateTime(to.year, to.month, to.day, 23, 59, 59);
    final agingRef = asOfDate ?? endDay;

    // 1. تصفية الطلبات والمدفوعات حسب المورد والفترة
    bool matchesSupplier(String? sId) =>
        supplierId == null || supplierId.isEmpty || sId == supplierId;

    bool inPeriod(DateTime? dt) {
      if (dt == null) return false;
      final local = dt.toLocal();
      return !local.isBefore(startDay) && !local.isAfter(endDay);
    }

    // مبالغ السداد المرتبطة بكل فاتورة (من جميع السندات المعتمدة)
    final paidByOrderId = <String, double>{};
    for (final p in allPayments) {
      if (p['status'] == 'cancelled') continue;
      final oid = p['supply_order_id'] as String?;
      if (oid == null || oid.isEmpty) continue;
      final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
      paidByOrderId[oid] = (paidByOrderId[oid] ?? 0.0) + amt;
    }

    final periodOrders = <Map<String, dynamic>>[];
    final allSupplierOrdersBySup = <String, List<Map<String, dynamic>>>{};

    for (final o in allOrders) {
      final sId = o['supplier_id'] as String?;
      if (sId != null) {
        allSupplierOrdersBySup.putIfAbsent(sId, () => []).add(o);
      }
      if (!matchesSupplier(sId)) continue;
      final dt = _parseDate(o['created_at']) ?? _parseDate(o['expected_date']);
      if (inPeriod(dt)) {
        periodOrders.add(o);
      }
    }

    final periodPayments = <Map<String, dynamic>>[];
    final periodPaidBySup = <String, double>{};
    for (final p in allPayments) {
      final sId = p['supplier_id'] as String?;
      if (!matchesSupplier(sId)) continue;
      final dt = _parseDate(p['payment_date']) ?? _parseDate(p['created_at']);
      if (inPeriod(dt)) {
        periodPayments.add(p);
        if (p['status'] != 'cancelled' && sId != null) {
          periodPaidBySup[sId] =
              (periodPaidBySup[sId] ?? 0.0) +
              ((p['amount'] as num?)?.toDouble() ?? 0.0);
        }
      }
    }

    // 2. تحليل أوامر الشراء والفواتير خلال الفترة
    double periodReceived = 0.0;
    double periodApprovedPending = 0.0;
    double periodPendingReview = 0.0;
    double periodRejectedCancelled = 0.0;
    double periodVariance = 0.0;
    int receivedCount = 0;
    int approvedCount = 0;
    int pendingReviewCount = 0;
    int rejectedCancelledCount = 0;

    final periodPurchasesBySup = <String, double>{};
    final orderRows = <PurchaseOrderReportRow>[];

    // تجميع تحليل الأصناف
    final itemAcc = <String, _ItemAccumulator>{};

    for (final o in periodOrders) {
      final st = (o['status'] as String?) ?? '';
      final sId = (o['supplier_id'] as String?) ?? '';
      final approvedVal = computeOrderApprovedValue(o);
      final effectiveVal = _round2(computeOrderTotal(o));
      final receivedVal = st == 'received' ? effectiveVal : 0.0;
      final variance = st == 'received'
          ? _round2(approvedVal - receivedVal)
          : 0.0;

      if (st == 'received') {
        receivedCount++;
        periodReceived += receivedVal;
        periodVariance += variance;
        periodPurchasesBySup[sId] =
            (periodPurchasesBySup[sId] ?? 0.0) + receivedVal;
      } else if (st == 'approved') {
        approvedCount++;
        periodApprovedPending += effectiveVal;
        periodPurchasesBySup[sId] =
            (periodPurchasesBySup[sId] ?? 0.0) + effectiveVal;
      } else if (st == 'pending_review') {
        pendingReviewCount++;
        periodPendingReview += effectiveVal;
      } else {
        rejectedCancelledCount++;
        periodRejectedCancelled += effectiveVal;
      }

      final orderId = (o['id'] as String?) ?? '';
      final linkedPaid = _round2(paidByOrderId[orderId] ?? 0.0);
      final remaining = (st == 'approved' || st == 'received')
          ? _round2((effectiveVal - linkedPaid).clamp(0.0, double.infinity))
          : 0.0;

      final lines = (o['lines'] as List?) ?? [];
      orderRows.add(
        PurchaseOrderReportRow(
          id: orderId,
          number: (o['number'] as String?) ?? '—',
          supplierId: sId,
          supplierName: (o['supplier_name'] as String?) ?? '—',
          status: st,
          priority: (o['priority'] as String?) ?? 'normal',
          createdAt: _parseDate(o['created_at']),
          expectedDate: _parseDate(o['expected_date']),
          linesCount: lines.length,
          approvedValue: approvedVal,
          receivedValue: receivedVal,
          effectiveValue: effectiveVal,
          varianceAmount: variance,
          linkedPaidAmount: linkedPaid,
          remainingAmount: remaining,
          rawOrder: o,
        ),
      );

      if (st == 'approved' || st == 'received') {
        for (final raw in lines) {
          final l = raw is Map<String, dynamic>
              ? raw
              : Map<String, dynamic>.from(raw as Map);
          final qty = computeOrderLineQty(l, st);
          final cost = (l['unit_cost'] as num?)?.toDouble() ?? 0.0;
          if (qty <= 0) continue;
          final itemId = (l['item_id']?.toString() ?? '').trim();
          final itemName = (l['item_name'] as String?)?.trim() ?? 'صنف';
          final unit = (l['unit_code'] ?? l['unit'] ?? '—').toString();
          final key = itemId.isNotEmpty ? itemId : '$itemName|$unit';

          final acc = itemAcc.putIfAbsent(
            key,
            () => _ItemAccumulator(key: key, name: itemName, unit: unit),
          );
          acc.add(orderId: orderId, qty: qty, unitCost: cost);
        }
      }
    }

    final totalAccruedPeriod = _round2(periodReceived + periodApprovedPending);

    // 3. تحليل الأصناف
    final itemRows = itemAcc.values.map((a) {
      final spend = _round2(a.totalSpend);
      final avg = a.totalQty > 0 ? _round2(a.totalSpend / a.totalQty) : 0.0;
      final share = totalAccruedPeriod > 0
          ? _round2((spend / totalAccruedPeriod) * 100)
          : 0.0;
      return PurchaseItemAnalysisRow(
        itemKey: a.key,
        itemName: a.name,
        unit: a.unit,
        ordersCount: a.orderIds.length,
        totalQty: _round2(a.totalQty),
        weightedAvgCost: avg,
        minUnitCost: _round2(a.minCostSafe),
        maxUnitCost: _round2(a.maxCost),
        totalSpend: spend,
        spendSharePct: share,
      );
    }).toList()..sort((a, b) => b.totalSpend.compareTo(a.totalSpend));

    // 4. تحليل المدفوعات وطرق السداد خلال الفترة
    double periodPaidTotal = 0.0;
    int postedPayCount = 0;
    int cancelledPayCount = 0;
    final methodMap = <String, _MethodAccumulator>{};

    for (final p in periodPayments) {
      if (p['status'] == 'cancelled') {
        cancelledPayCount++;
        continue;
      }
      postedPayCount++;
      final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
      periodPaidTotal += amt;
      final m = (p['payment_method'] as String?) ?? 'cash';
      final acc = methodMap.putIfAbsent(m, () => _MethodAccumulator(m));
      acc.count++;
      acc.amount += amt;
    }
    periodPaidTotal = _round2(periodPaidTotal);

    final paymentMethods = methodMap.values.map((m) {
      final pct = periodPaidTotal > 0
          ? _round2((m.amount / periodPaidTotal) * 100)
          : 0.0;
      return PaymentMethodBreakdownRow(
        methodCode: m.code,
        label: paymentMethodLabel(m.code),
        count: m.count,
        amount: _round2(m.amount),
        percentage: pct,
      );
    }).toList()..sort((a, b) => b.amount.compareTo(a.amount));

    // 5. جدول أرصدة الموردين وأعمار الذمم FIFO
    final filteredSuppliers = suppliersLedger
        .where((s) => matchesSupplier(s['id'] as String?))
        .toList();

    double sumOpening = 0.0;
    double sumAllTimePurchases = 0.0;
    double sumAllTimePaid = 0.0;
    double sumBalanceDue = 0.0;
    double sumAge0To30 = 0.0;
    double sumAge31To60 = 0.0;
    double sumAge61Plus = 0.0;
    int activeDueSuppliers = 0;

    final supplierRows = <SupplierBalanceReportRow>[];
    for (final s in filteredSuppliers) {
      final sId = (s['id'] as String?) ?? '';
      final opening = (s['opening_balance'] as num?)?.toDouble() ?? 0.0;
      final received = (s['total_received'] as num?)?.toDouble() ?? 0.0;
      final approved =
          (s['total_approved_pending'] as num?)?.toDouble() ?? 0.0;
      final totPur =
          (s['total_purchases'] as num?)?.toDouble() ?? (received + approved);
      final totPaid = (s['total_paid'] as num?)?.toDouble() ?? 0.0;
      final balDue =
          (s['balance_due'] as num?)?.toDouble() ??
          _round2(opening + totPur - totPaid);

      final denom = opening + totPur;
      final settlePct = denom > 0
          ? _round2(((totPaid / denom) * 100).clamp(0.0, 999.9))
          : (totPaid > 0 ? 100.0 : 0.0);

      final aging = _computeSupplierAgingFifo(
        openingBalance: opening,
        totalPaid: totPaid,
        balanceDue: balDue,
        supplierOrders: allSupplierOrdersBySup[sId] ?? const [],
        asOfDate: agingRef,
      );

      sumOpening += opening;
      sumAllTimePurchases += totPur;
      sumAllTimePaid += totPaid;
      sumBalanceDue += balDue;
      sumAge0To30 += aging.$1;
      sumAge31To60 += aging.$2;
      sumAge61Plus += aging.$3;
      if (balDue > 0.01) activeDueSuppliers++;

      supplierRows.add(
        SupplierBalanceReportRow(
          supplierId: sId,
          name: (s['name'] as String?) ?? '—',
          phone: (s['phone'] as String?) ?? '',
          taxNumber: (s['tax_number'] as String?) ?? '',
          openingBalance: _round2(opening),
          receivedPurchases: _round2(received),
          approvedPending: _round2(approved),
          totalPurchases: _round2(totPur),
          totalPaid: _round2(totPaid),
          balanceDue: _round2(balDue),
          periodPurchases: _round2(periodPurchasesBySup[sId] ?? 0.0),
          periodPaid: _round2(periodPaidBySup[sId] ?? 0.0),
          settlementRatePct: settlePct,
          ordersCount: (s['orders_count'] as num?)?.toInt() ?? 0,
          paymentsCount: (s['payments_count'] as num?)?.toInt() ?? 0,
          ageing0To30: aging.$1,
          ageing31To60: aging.$2,
          ageing61Plus: aging.$3,
          lastOrderAt: _parseDate(s['last_order_at']),
          lastPaymentDate: _parseDate(s['last_payment_date']),
        ),
      );
    }

    supplierRows.sort((a, b) => b.balanceDue.compareTo(a.balanceDue));

    final allDenom = sumOpening + sumAllTimePurchases;
    final overallSettlePct = allDenom > 0
        ? _round2(((sumAllTimePaid / allDenom) * 100).clamp(0.0, 999.9))
        : 0.0;

    final summary = PurchasesApSummary(
      suppliersCount: supplierRows.length,
      activeDueSuppliersCount: activeDueSuppliers,
      openingBalance: _round2(sumOpening),
      periodReceivedValue: _round2(periodReceived),
      periodApprovedPendingValue: _round2(periodApprovedPending),
      periodAccruedPurchases: totalAccruedPeriod,
      periodPendingReviewValue: _round2(periodPendingReview),
      periodRejectedCancelledValue: _round2(periodRejectedCancelled),
      periodVarianceAmount: _round2(periodVariance),
      periodPaid: periodPaidTotal,
      allTimePurchases: _round2(sumAllTimePurchases),
      allTimePaid: _round2(sumAllTimePaid),
      closingBalanceDue: _round2(sumBalanceDue),
      settlementRatePct: overallSettlePct,
      ordersCount: periodOrders.length,
      receivedCount: receivedCount,
      approvedCount: approvedCount,
      pendingReviewCount: pendingReviewCount,
      rejectedCancelledCount: rejectedCancelledCount,
      paymentsCount: postedPayCount,
      cancelledPaymentsCount: cancelledPayCount,
      ageing0To30: _round2(sumAge0To30),
      ageing31To60: _round2(sumAge31To60),
      ageing61Plus: _round2(sumAge61Plus),
    );

    return PurchasesAccountingReport(
      from: startDay,
      to: endDay,
      supplierIdFilter: supplierId,
      supplierNameFilter: supplierName,
      summary: summary,
      paymentMethods: paymentMethods,
      supplierRows: supplierRows,
      orderRows: orderRows,
      itemRows: itemRows,
      periodPayments: periodPayments,
    );
  }

  /// حساب أعمار الذمم الدائنة بطريقة FIFO (سداد الالتزامات الأقدم أولاً)
  static (double, double, double) _computeSupplierAgingFifo({
    required double openingBalance,
    required double totalPaid,
    required double balanceDue,
    required List<Map<String, dynamic>> supplierOrders,
    required DateTime asOfDate,
  }) {
    if (balanceDue <= 0.01) return (0.0, 0.0, 0.0);

    final validOrders =
        supplierOrders.where((o) {
          final st = (o['status'] as String?) ?? '';
          return st == 'approved' || st == 'received';
        }).toList()..sort((a, b) {
          final da = _parseDate(a['created_at']) ?? DateTime(1970);
          final db = _parseDate(b['created_at']) ?? DateTime(1970);
          return da.compareTo(db);
        });

    // قائمة الالتزامات بترتيبها الزمني من الأقدم للأحدث
    final liabilities = <(DateTime date, double amount)>[];
    if (openingBalance > 0.01) {
      liabilities.add((asOfDate.subtract(const Duration(days: 90)), openingBalance));
    }
    for (final o in validOrders) {
      final amt = computeOrderTotal(o);
      if (amt <= 0.0) continue;
      final dt = _parseDate(o['created_at'])?.toLocal() ?? asOfDate;
      liabilities.add((dt, amt));
    }

    if (liabilities.isEmpty) {
      return (_round2(balanceDue), 0.0, 0.0);
    }

    // تطبيق المدفوعات على الأقدم أولاً (FIFO)
    double remPaid = totalPaid.clamp(0.0, double.infinity);
    double b0To30 = 0.0;
    double b31To60 = 0.0;
    double b61Plus = 0.0;

    for (final item in liabilities) {
      final dt = item.$1;
      double amt = item.$2;
      if (remPaid > 0) {
        final applied = remPaid >= amt ? amt : remPaid;
        amt -= applied;
        remPaid -= applied;
      }
      if (amt <= 0.001) continue;

      final ageDays = asOfDate.difference(dt).inDays;
      if (ageDays <= 30) {
        b0To30 += amt;
      } else if (ageDays <= 60) {
        b31To60 += amt;
      } else {
        b61Plus += amt;
      }
    }

    // تسوية أي فرق تقريب بسيط لضمان مطابقة المجموع لـ balanceDue
    final sumBuckets = b0To30 + b31To60 + b61Plus;
    if ((sumBuckets - balanceDue).abs() > 0.02 && sumBuckets <= 0.01) {
      b0To30 = balanceDue;
    }

    return (_round2(b0To30), _round2(b31To60), _round2(b61Plus));
  }
}

class _ItemAccumulator {
  final String key;
  final String name;
  final String unit;
  final Set<String> orderIds = {};
  double totalQty = 0.0;
  double totalSpend = 0.0;
  double minCost = double.infinity;
  double maxCost = 0.0;

  _ItemAccumulator({
    required this.key,
    required this.name,
    required this.unit,
  });

  void add({
    required String orderId,
    required double qty,
    required double unitCost,
  }) {
    if (orderId.isNotEmpty) orderIds.add(orderId);
    totalQty += qty;
    totalSpend += qty * unitCost;
    if (unitCost > 0 && unitCost < minCost) minCost = unitCost;
    if (unitCost > maxCost) maxCost = unitCost;
  }

  double get minCostSafe => minCost == double.infinity ? 0.0 : minCost;
}

class _MethodAccumulator {
  final String code;
  int count = 0;
  double amount = 0.0;

  _MethodAccumulator(this.code);
}
