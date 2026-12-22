import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/theme/app_colors.dart';
import '../../data/accounting_date_utils.dart';
import '../../data/accounting_repository.dart';
import '../../data/purchases_accounting_reports.dart';
import '../../data/purchases_excel_export_service.dart';
import '../../data/purchases_pdf_builder.dart';
import '../widgets/accounting_shared_widgets.dart';
import '../widgets/purchases_dialogs.dart';

// ══════════════════════════════════════════════════════════════════════════════
// PurchasesScreen — صفحة المشتريات، حسابات الموردين، وسندات الصرف
// ══════════════════════════════════════════════════════════════════════════════

class PurchasesScreen extends StatefulWidget {
  final AccountingRepository repo;
  const PurchasesScreen({super.key, required this.repo});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  // 0: فواتير وطلبات الشراء, 1: الموردين وحساباتهم, 2: سندات الصرف للموردين, 3: التقارير المحاسبية
  int _currentTab = 0;

  // ── تبويب الطلبات (0) ───────────────────────────────────────────────────────
  String? _statusFilter;
  bool _loadingOrders = false;
  bool _loadingMoreOrders = false;
  bool _hasMoreOrders = false;
  String? _ordersError;
  List<Map<String, dynamic>> _orders = [];

  // ── تبويب الموردين وحساباتهم (1) ─────────────────────────────────────────────
  bool _suppliersLoadedOnce = false;
  bool _loadingSuppliers = false;
  String? _suppliersError;
  bool _suppliersMigrationMissing = false;
  String _supplierSearch = '';
  String _supplierBalanceFilter = 'all'; // 'all' | 'due' | 'settled'
  Map<String, dynamic> _suppliersSummary = {};
  List<Map<String, dynamic>> _suppliers = [];
  final TextEditingController _searchCtrl = TextEditingController();

  // ── تبويب سندات الصرف للموردين (2) ───────────────────────────────────────────
  bool _paymentsLoadedOnce = false;
  bool _loadingPayments = false;
  bool _loadingMorePayments = false;
  bool _hasMorePayments = false;
  String? _paymentsError;
  bool _paymentsMigrationMissing = false;
  String? _paymentSupplierFilterId;
  Map<String, dynamic> _paymentsSummary = {};
  List<Map<String, dynamic>> _payments = [];

  // ── تبويب التقارير المحاسبية للمشتريات والموردين (3) ───────────────────────
  late DateTimeRange _reportRange;
  String _reportPeriodKey = 'current_month';
  String? _reportSupplierId;
  bool _loadingReport = false;
  String? _reportError;
  List<Map<String, dynamic>> _reportSuppliers = [];
  PurchasesAccountingReport? _cachedReport;

  static final _dtFmt = DateFormat('dd/MM/yyyy');
  static final _isoFmt = DateFormat('yyyy-MM-dd');
  static final _money = NumberFormat.currency(
    locale: 'ar',
    symbol: 'ر.س ',
    decimalDigits: 2,
  );

  static const _statusOptions = [
    (null, 'الكل'),
    ('pending_review', 'قيد المراجعة'),
    ('approved', 'معتمد'),
    ('received', 'مستلم'),
    ('rejected', 'مرفوض'),
    ('cancelled', 'ملغى'),
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _reportRange = DateTimeRange(
      start: DateTime(now.year, now.month, 1),
      end: now,
    );
    _loadOrders();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── تحميل الطلبات ──────────────────────────────────────────────────────────
  Future<void> _loadOrders({bool loadMore = false}) async {
    if (loadMore) {
      if (_loadingMoreOrders || !_hasMoreOrders || _orders.isEmpty) return;
      setState(() => _loadingMoreOrders = true);
    } else {
      setState(() {
        _loadingOrders = true;
        _ordersError = null;
      });
    }

    try {
      const pageSize = 50;
      final last = loadMore && _orders.isNotEmpty ? _orders.last : null;
      final data = await widget.repo.getSupplyOrders(
        status: _statusFilter,
        limit: pageSize,
        cursorTs: last?['created_at'] as String?,
        cursorId: last?['id'] as String?,
      );
      final fetched = List<Map<String, dynamic>>.from(
        data['items'] as List? ?? [],
      );
      if (mounted) {
        setState(() {
          if (loadMore) {
            _orders = [..._orders, ...fetched];
          } else {
            _orders = fetched;
          }
          _hasMoreOrders = fetched.length >= pageSize;
        });
      }
    } catch (e) {
      if (mounted && !loadMore) setState(() => _ordersError = e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _loadingOrders = false;
          _loadingMoreOrders = false;
        });
      }
    }
  }

  // ── تحميل الموردين وحساباتهم (Server Aggregation) ──────────────────────────
  Future<void> _loadSuppliers() async {
    setState(() {
      _loadingSuppliers = true;
      _suppliersError = null;
      _suppliersMigrationMissing = false;
    });
    try {
      final data = await widget.repo.getSuppliersLedger(
        search: _supplierSearch,
      );
      if (mounted) {
        setState(() {
          _suppliersLoadedOnce = true;
          _suppliersSummary =
              (data['summary'] as Map<String, dynamic>?) ?? {};
          _suppliers = List<Map<String, dynamic>>.from(
            data['items'] as List? ?? [],
          );
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _suppliersLoadedOnce = true;
          _suppliersMigrationMissing = isMigration042MissingError(e);
          _suppliersError = e.toString();
        });
      }
    } finally {
      if (mounted) setState(() => _loadingSuppliers = false);
    }
  }

  // ── تحميل سندات الصرف للموردين ──────────────────────────────────────────────
  Future<void> _loadPayments({bool loadMore = false}) async {
    if (loadMore) {
      if (_loadingMorePayments || !_hasMorePayments || _payments.isEmpty) {
        return;
      }
      setState(() => _loadingMorePayments = true);
    } else {
      setState(() {
        _loadingPayments = true;
        _paymentsError = null;
        _paymentsMigrationMissing = false;
      });
    }

    try {
      const pageSize = 50;
      final last = loadMore && _payments.isNotEmpty ? _payments.last : null;
      final data = await widget.repo.getSupplierPayments(
        supplierId: _paymentSupplierFilterId,
        limit: pageSize,
        cursorTs: last?['created_at'] as String?,
        cursorId: last?['id'] as String?,
      );
      final fetched = List<Map<String, dynamic>>.from(
        data['items'] as List? ?? [],
      );
      if (mounted) {
        setState(() {
          _paymentsLoadedOnce = true;
          _paymentsSummary =
              (data['summary'] as Map<String, dynamic>?) ?? {};
          if (loadMore) {
            _payments = [..._payments, ...fetched];
          } else {
            _payments = fetched;
          }
          _hasMorePayments = fetched.length >= pageSize;
        });
      }
    } catch (e) {
      if (mounted && !loadMore) {
        setState(() {
          _paymentsLoadedOnce = true;
          _paymentsMigrationMissing = isMigration042MissingError(e);
          _paymentsError = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loadingPayments = false;
          _loadingMorePayments = false;
        });
      }
    }
  }

  Future<void> _refreshActiveTab() async {
    if (_currentTab == 0) {
      await _loadOrders();
    } else if (_currentTab == 1) {
      await _loadSuppliers();
    } else if (_currentTab == 2) {
      await _loadPayments();
    } else {
      await _loadAccountingReport();
    }
  }

  Future<void> _refreshAfterMutation() async {
    await _loadOrders();
    if (_suppliersLoadedOnce) await _loadSuppliers();
    if (_paymentsLoadedOnce) await _loadPayments();
    if (_cachedReport != null) await _loadAccountingReport();
  }

  void _onTabChanged(int idx) {
    if (_currentTab == idx) return;
    setState(() => _currentTab = idx);
    if (idx == 1 && !_suppliersLoadedOnce) {
      _loadSuppliers();
    } else if (idx == 2) {
      if (!_suppliersLoadedOnce) _loadSuppliers();
      if (!_paymentsLoadedOnce) _loadPayments();
    } else if (idx == 3 && _cachedReport == null && !_loadingReport) {
      _loadAccountingReport();
    }
  }

  // ── KPIs تبويب الطلبات ───────────────────────────────────────────────────────
  int get _pendingCount =>
      _orders.where((o) => o['status'] == 'pending_review').length;
  double get _ordersTotalValue => _orders
      .where((o) => o['status'] == 'approved' || o['status'] == 'received')
      .fold(0.0, (sum, o) => sum + computeOrderTotal(o));
  double get _receivedTotalValue => _orders
      .where((o) => o['status'] == 'received')
      .fold(0.0, (sum, o) => sum + computeOrderTotal(o));

  List<Map<String, dynamic>> get _filteredSuppliers {
    return _suppliers.where((s) {
      final due = (s['balance_due'] as num?)?.toDouble() ?? 0.0;
      if (_supplierBalanceFilter == 'due' && due <= 0.01) return false;
      if (_supplierBalanceFilter == 'settled' && due > 0.01) return false;
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF0B0E14),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(),
            const SizedBox(height: 16),
            _buildTabBar(),
            const SizedBox(height: 20),
            if (_currentTab == 0) _buildOrdersTab(),
            if (_currentTab == 1) _buildSuppliersTab(),
            if (_currentTab == 2) _buildPaymentsTab(),
            if (_currentTab == 3) _buildReportsTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() => Row(
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'المشتريات وحسابات الموردين',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          Text(
            'إدارة الموردين، فواتير المشتريات للمخزون، الذمم المستحقة، وسندات الصرف',
            style: GoogleFonts.ibmPlexSansArabic(
              fontSize: 13,
              color: const Color(0xFF8A92A3),
            ),
          ),
        ],
      ),
      const Spacer(),
      // ── أزرار التصدير حسب التبويب النشط ─────────────────────────────────────
      if (_currentTab == 0 || _currentTab == 3) ...[
        AccActionButton(
          icon: Icons.picture_as_pdf_outlined,
          label: 'تقرير PDF',
          onTap: _exportPurchasesAccountingPdf,
          color: const Color(0xFFCC3333),
        ),
        const SizedBox(width: 8),
        AccActionButton(
          icon: Icons.table_view_rounded,
          label: 'Excel شامل',
          onTap: _exportFullWorkbookExcel,
          color: const Color(0xFF107C41),
        ),
        const SizedBox(width: 8),
      ],
      if (_currentTab == 1) ...[
        AccActionButton(
          icon: Icons.picture_as_pdf_outlined,
          label: 'دفتر الموردين PDF',
          onTap: _exportSuppliersLedgerPdf,
          color: const Color(0xFFCC3333),
        ),
        const SizedBox(width: 8),
        AccActionButton(
          icon: Icons.table_view_rounded,
          label: 'دفتر الموردين Excel',
          onTap: _exportSuppliersLedgerExcel,
          color: const Color(0xFF107C41),
        ),
        const SizedBox(width: 8),
      ],
      if (_currentTab == 2) ...[
        AccActionButton(
          icon: Icons.picture_as_pdf_outlined,
          label: 'سجل المدفوعات PDF',
          onTap: _exportPaymentsRegisterPdf,
          color: const Color(0xFFCC3333),
        ),
        const SizedBox(width: 8),
        AccActionButton(
          icon: Icons.table_view_rounded,
          label: 'سجل المدفوعات Excel',
          onTap: _exportPaymentsRegisterExcel,
          color: const Color(0xFF107C41),
        ),
        const SizedBox(width: 8),
      ],
      AccActionButton(
        icon: Icons.payments_outlined,
        label: 'بند دفع لمورد',
        onTap: () => _openQuickPaymentDialog(),
        color: AppColors.tertiary,
      ),
      const SizedBox(width: 8),
      AccActionButton(
        icon: Icons.add_rounded,
        label: 'طلب شراء جديد',
        onTap: () => _showNewOrderDialog(context),
        color: AppColors.primaryContainer,
      ),
      const SizedBox(width: 8),
      AccActionButton(
        icon: Icons.refresh_rounded,
        label: 'تحديث',
        onTap: _refreshActiveTab,
        color: const Color(0xFF8A92A3),
      ),
    ],
  );

  Widget _buildTabBar() {
    const tabs = [
      (0, 'فواتير وطلبات الشراء', Icons.receipt_long_outlined),
      (1, 'الموردين وحساباتهم', Icons.store_mall_directory_outlined),
      (2, 'سندات الصرف للموردين', Icons.payments_outlined),
      (3, 'التقارير المحاسبية', Icons.analytics_outlined),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF141720),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1E2430)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: tabs.map((t) {
          final active = _currentTab == t.$1;
          return InkWell(
            onTap: () => _onTabChanged(t.$1),
            borderRadius: BorderRadius.circular(8),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: active
                    ? AppColors.primaryContainer.withValues(alpha: 0.16)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: active
                      ? AppColors.primaryContainer.withValues(alpha: 0.45)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    t.$3,
                    size: 16,
                    color: active
                        ? AppColors.primaryContainer
                        : const Color(0xFF8A92A3),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    t.$2,
                    style: GoogleFonts.ibmPlexSansArabic(
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? Colors.white : const Color(0xFF8A92A3),
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════════
  // TAB 0: فواتير وطلبات الشراء
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildOrdersTab() {
    if (_loadingOrders) {
      return const Padding(
        padding: EdgeInsets.all(64),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.primaryContainer),
        ),
      );
    }
    if (_ordersError != null) {
      return AccErrorWidget(message: _ordersError!, onRetry: _loadOrders);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFilters(),
        const SizedBox(height: 20),
        Row(
          children: [
            AccKpiCard(
              title: 'إجمالي الطلبات',
              value: '${_orders.length}',
              icon: Icons.shopping_cart_outlined,
              iconColor: AppColors.primaryContainer,
              bgColor: const Color(0xFF1A1200),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'قيد المراجعة',
              value: '$_pendingCount',
              icon: Icons.pending_actions_rounded,
              iconColor: const Color(0xFFFFAA00),
              bgColor: const Color(0xFF1A1400),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'قيمة الفواتير المعتمدة',
              value: _money.format(_ordersTotalValue),
              icon: Icons.receipt_long_outlined,
              iconColor: const Color(0xFF60A0FF),
              bgColor: const Color(0xFF0D1225),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'قيمة المستلم بالمخزون',
              value: _money.format(_receivedTotalValue),
              icon: Icons.inventory_2_outlined,
              iconColor: AppColors.tertiary,
              bgColor: const Color(0xFF0D1A10),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _buildOrdersList(),
      ],
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // Export helpers — بناء كائن التقرير المحاسبي المركزي ثم التصدير
  // ══════════════════════════════════════════════════════════════════════════

  /// جلب البيانات الكاملة غير المفلترة من السيرفر وبناء التقرير المحاسبي بدقة
  Future<PurchasesAccountingReport> _loadAndBuildFullReport({
    String? supplierIdOverride,
    DateTimeRange? rangeOverride,
    bool updateTabState = false,
  }) async {
    if (updateTabState && mounted) {
      setState(() {
        _loadingReport = true;
        _reportError = null;
      });
    }

    try {
      final results = await Future.wait([
        widget.repo.getAllSupplyOrdersForReport(),
        widget.repo.getSuppliersLedger(),
        widget.repo.getAllSupplierPaymentsForReport(),
      ]);

      final allOrders = results[0] as List<Map<String, dynamic>>;
      final ledgerMap = results[1] as Map<String, dynamic>;
      final allSuppliers = List<Map<String, dynamic>>.from(
        ledgerMap['items'] as List? ?? [],
      );
      final allPayments = results[2] as List<Map<String, dynamic>>;

      final supId = supplierIdOverride ?? _reportSupplierId;
      String supName = 'جميع الموردين';
      if (supId != null) {
        final match = allSuppliers.where((s) => s['id'] == supId);
        if (match.isNotEmpty) {
          supName = (match.first['name'] as String?) ?? 'مورد محدد';
        }
      }

      final range = rangeOverride ?? _reportRange;
      final report = PurchasesAccountingCalculator.build(
        allOrders: allOrders,
        suppliersLedger: allSuppliers,
        allPayments: allPayments,
        from: range.start,
        to: range.end,
        supplierId: supId,
        supplierName: supName,
      );

      if (mounted) {
        setState(() {
          _reportSuppliers = allSuppliers;
          _cachedReport = report;
          if (!_suppliersLoadedOnce) {
            _suppliersLoadedOnce = true;
            _suppliersSummary =
                (ledgerMap['summary'] as Map<String, dynamic>?) ?? {};
            _suppliers = allSuppliers;
          }
        });
      }
      return report;
    } catch (e) {
      if (updateTabState && mounted) {
        setState(() => _reportError = e.toString());
      }
      rethrow;
    } finally {
      if (updateTabState && mounted) {
        setState(() => _loadingReport = false);
      }
    }
  }

  Future<void> _loadAccountingReport() async {
    try {
      await _loadAndBuildFullReport(updateTabState: true);
    } catch (_) {
      // الخطأ محفوظ في _reportError
    }
  }

  // ── Tab 0 & Tab 3: تقارير المشتريات والموردين الشاملة ───────────────────────

  /// تصدير Excel الكامل (5 صفحات) — ملخص تنفيذي + دفاتر + فروقات + تكاليف الأصناف + سجل المدفوعات
  Future<void> _exportFullWorkbookExcel() async {
    _showProgress('جاري إعداد مصنف Excel الشامل (5 صفحات)...');
    try {
      final report = _currentTab == 3 && _cachedReport != null
          ? _cachedReport!
          : await _loadAndBuildFullReport(
              rangeOverride: _currentTab == 3 ? _reportRange : _defaultAllRange(),
            );
      final path =
          await PurchasesExcelExportService.exportFullPurchasesAndSuppliersWorkbook(
        report,
      );
      if (!mounted) return;
      if (path != null) {
        _showSuccess('تم تصدير مصنف Excel الشامل بنجاح:\n$path');
      }
    } catch (e) {
      if (!mounted) return;
      _showError('فشل تصدير Excel الشامل: $e');
    }
  }

  /// تصدير PDF تقرير المشتريات والموردين المحاسبي الشامل (طباعة مباشرة على الافتراضية)
  Future<void> _exportPurchasesAccountingPdf() async {
    _showProgress('جاري إعداد تقرير PDF المحاسبي...');
    try {
      final report = _currentTab == 3 && _cachedReport != null
          ? _cachedReport!
          : await _loadAndBuildFullReport(
              rangeOverride: _currentTab == 3 ? _reportRange : _defaultAllRange(),
            );
      if (!mounted) return;
      await printAccountingPdf(
        context,
        documentName: 'تقرير_المشتريات_المحاسبي',
        buildPdf: () => buildPurchasesAccountingReportPdf(report),
      );
    } catch (e) {
      if (!mounted) return;
      _showError('فشل تصدير PDF المحاسبي: $e');
    }
  }

  DateTimeRange _defaultAllRange() {
    final now = DateTime.now();
    return DateTimeRange(start: DateTime(now.year, now.month - 1, 1), end: now);
  }

  // ── Tab 1: الموردين وحساباتهم ─────────────────────────────────────────────

  /// تصدير Excel لدفتر الموردين (أرصدة + أعمار الذمم)
  Future<void> _exportSuppliersLedgerExcel() async {
    _showProgress('جاري تصدير دفتر الموردين Excel...');
    try {
      final report = await _loadAndBuildFullReport(
        rangeOverride: _defaultAllRange(),
      );
      final path = await PurchasesExcelExportService.exportSuppliersLedgerReport(
        report,
      );
      if (!mounted) return;
      if (path != null) {
        _showSuccess('تم تصدير دفتر الموردين بنجاح:\n$path');
      }
    } catch (e) {
      if (!mounted) return;
      _showError('فشل تصدير دفتر الموردين: $e');
    }
  }

  /// طباعة PDF لدفتر الموردين (أرصدة + أعمار الذمم)
  Future<void> _exportSuppliersLedgerPdf() async {
    try {
      final report = await _loadAndBuildFullReport(
        rangeOverride: _defaultAllRange(),
      );
      if (!mounted) return;
      await printAccountingPdf(
        context,
        documentName: 'دفتر_الموردين',
        buildPdf: () => buildSuppliersLedgerPdf(report),
      );
    } catch (e) {
      if (!mounted) return;
      _showError('فشل طباعة دفتر الموردين: $e');
    }
  }

  // ── Tab 2: سندات الصرف للموردين ──────────────────────────────────────────

  /// تصدير Excel لسجل المدفوعات للموردين
  Future<void> _exportPaymentsRegisterExcel() async {
    _showProgress('جاري تصدير سجل المدفوعات Excel...');
    try {
      final report = await _loadAndBuildFullReport(
        supplierIdOverride: _paymentSupplierFilterId,
        rangeOverride: DateTimeRange(start: DateTime(2020, 1, 1), end: DateTime.now()),
      );
      final path = await PurchasesExcelExportService.exportSupplierPaymentsReport(
        report,
      );
      if (!mounted) return;
      if (path != null) {
        _showSuccess('تم تصدير سجل المدفوعات بنجاح:\n$path');
      }
    } catch (e) {
      if (!mounted) return;
      _showError('فشل تصدير سجل المدفوعات: $e');
    }
  }

  /// طباعة PDF لسجل المدفوعات للموردين
  Future<void> _exportPaymentsRegisterPdf() async {
    try {
      final report = await _loadAndBuildFullReport(
        supplierIdOverride: _paymentSupplierFilterId,
        rangeOverride: DateTimeRange(start: DateTime(2020, 1, 1), end: DateTime.now()),
      );
      if (!mounted) return;
      await printAccountingPdf(
        context,
        documentName: 'سجل_مدفوعات_الموردين',
        buildPdf: () => buildSupplierPaymentsRegisterPdf(report),
      );
    } catch (e) {
      if (!mounted) return;
      _showError('فشل طباعة سجل المدفوعات: $e');
    }
  }

  // ── Snackbar helpers ──────────────────────────────────────────────────────

  void _showProgress(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontSize: 13)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showSuccess(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF107C41),
        content: Text(msg, style: const TextStyle(fontSize: 13)),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.red.shade800,
        content: Text(msg, style: const TextStyle(fontSize: 13)),
        duration: const Duration(seconds: 6),
      ),
    );
  }

  Widget _buildFilters() => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFF141720),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFF1E2430)),
    ),
    child: Row(
      children: _statusOptions.map((opt) {
        final active = _statusFilter == opt.$1;
        return Padding(
          padding: const EdgeInsets.only(left: 8),
          child: InkWell(
            onTap: () {
              setState(() => _statusFilter = opt.$1);
              _loadOrders();
            },
            borderRadius: BorderRadius.circular(999),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: active
                    ? AppColors.primaryContainer.withValues(alpha: 0.15)
                    : const Color(0xFF1A1E26),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: active
                      ? AppColors.primaryContainer
                      : const Color(0xFF2A2E3A),
                ),
              ),
              child: Text(
                opt.$2,
                style: GoogleFonts.ibmPlexSansArabic(
                  fontSize: 12,
                  color: active
                      ? AppColors.primaryContainer
                      : const Color(0xFF8A92A3),
                  fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
          ),
        );
      }).toList(),
    ),
  );

  Widget _buildOrdersList() {
    if (_orders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(48),
          child: Text(
            'لا توجد طلبات توريد',
            style: GoogleFonts.ibmPlexSansArabic(
              fontSize: 14,
              color: const Color(0xFF8A92A3),
            ),
          ),
        ),
      );
    }

    return AccSectionCard(
      title: 'فواتير المشتريات وطلبات التوريد (${_orders.length})',
      child: Column(
        children: [
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _orders.length,
            separatorBuilder: (_, _) =>
                const Divider(color: Color(0xFF1E2430), height: 1),
            itemBuilder: (_, i) {
              final order = _orders[i];
              return _OrderTile(
                order: order,
                moneyFmt: _money,
                onApprove: () => _showApproveOrderDialog(context, order),
                onReject: () => _showRejectOrderDialog(context, order),
                onPrint: () => _printPurchaseInvoice(order),
                onPaySupplier: () => _openQuickPaymentDialog(
                  initialOrder: order,
                ),
              );
            },
          ),
          if (_hasMoreOrders) ...[
            const SizedBox(height: 12),
            Center(
              child: OutlinedButton.icon(
                onPressed: _loadingMoreOrders
                    ? null
                    : () => _loadOrders(loadMore: true),
                icon: _loadingMoreOrders
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.expand_more_rounded, size: 18),
                label: const Text('تحميل فواتير أقدم'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primaryContainer,
                  side: BorderSide(
                    color: AppColors.primaryContainer.withValues(alpha: 0.4),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _printPurchaseInvoice(Map<String, dynamic> order) async {
    final supId = order['supplier_id'] as String?;
    Map<String, dynamic>? supMeta;
    if (supId != null && _suppliers.isNotEmpty) {
      final match = _suppliers.where((s) => s['id'] == supId);
      if (match.isNotEmpty) supMeta = match.first;
    }
    final numStr = (order['number'] as String?) ?? 'invoice';
    await printAccountingPdf(
      context,
      documentName: 'فاتورة_مشتريات_$numStr',
      buildPdf: () => buildPurchaseInvoicePdf(order, supplierMeta: supMeta),
    );
  }

  // ════════════════════════════════════════════════════════════════════════════
  // TAB 1: الموردين وحساباتهم (الذمم الدائنة)
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildSuppliersTab() {
    if (_suppliersMigrationMissing) {
      return _buildMigrationBanner(onRetry: _loadSuppliers);
    }
    if (_loadingSuppliers && !_suppliersLoadedOnce) {
      return const Padding(
        padding: EdgeInsets.all(64),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.primaryContainer),
        ),
      );
    }
    if (_suppliersError != null) {
      return AccErrorWidget(
        message: _suppliersError!,
        onRetry: _loadSuppliers,
      );
    }

    final totSuppliers =
        (_suppliersSummary['suppliers_count'] as num?)?.toInt() ??
        _suppliers.length;
    final totPurchases =
        (_suppliersSummary['total_purchases'] as num?)?.toDouble() ?? 0.0;
    final totPaid =
        (_suppliersSummary['total_paid'] as num?)?.toDouble() ?? 0.0;
    final totDue =
        (_suppliersSummary['total_balance_due'] as num?)?.toDouble() ?? 0.0;

    final filtered = _filteredSuppliers;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            AccKpiCard(
              title: 'عدد الموردين النشطين',
              value: '$totSuppliers',
              icon: Icons.store_mall_directory_outlined,
              iconColor: AppColors.primaryContainer,
              bgColor: const Color(0xFF1A1200),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'إجمالي المشتريات (دائن)',
              value: _money.format(totPurchases),
              icon: Icons.shopping_bag_outlined,
              iconColor: const Color(0xFF60A0FF),
              bgColor: const Color(0xFF0D1225),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'إجمالي المدفوعات (مدين)',
              value: _money.format(totPaid),
              icon: Icons.check_circle_outline_rounded,
              iconColor: AppColors.tertiary,
              bgColor: const Color(0xFF0D1A10),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'المبالغ المستحقة للموردين',
              value: _money.format(totDue),
              icon: Icons.account_balance_wallet_outlined,
              iconColor: totDue > 0.01
                  ? const Color(0xFFFF6B6B)
                  : AppColors.tertiary,
              bgColor: totDue > 0.01
                  ? const Color(0xFF2B1014)
                  : const Color(0xFF0D1A10),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // شريط البحث والفلترة وإضافة مورد
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF141720),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF1E2430)),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => _supplierSearch = v,
                  onSubmitted: (_) => _loadSuppliers(),
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 12,
                    color: Colors.white,
                  ),
                  decoration: InputDecoration(
                    hintText: 'بحث باسم المورد أو الجوال أو الرقم الضريبي...',
                    hintStyle: GoogleFonts.ibmPlexSansArabic(
                      fontSize: 11,
                      color: const Color(0xFF636E7E),
                    ),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: Color(0xFF8A92A3),
                    ),
                    suffixIcon: _supplierSearch.isNotEmpty
                        ? IconButton(
                            icon: const Icon(
                              Icons.clear_rounded,
                              size: 16,
                              color: Color(0xFF8A92A3),
                            ),
                            onPressed: () {
                              _searchCtrl.clear();
                              _supplierSearch = '';
                              _loadSuppliers();
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    filled: true,
                    fillColor: const Color(0xFF0B0E14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFF262C3A)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFF262C3A)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              AccActionButton(
                icon: Icons.search_rounded,
                label: 'بحث',
                color: const Color(0xFF60A0FF),
                onTap: _loadSuppliers,
              ),
              const SizedBox(width: 16),
              for (final opt in [
                ('all', 'الكل'),
                ('due', 'عليهم مستحقات'),
                ('settled', 'حساب خالص'),
              ])
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ChoiceChip(
                    label: Text(
                      opt.$2,
                      style: GoogleFonts.ibmPlexSansArabic(
                        fontSize: 11,
                        color: _supplierBalanceFilter == opt.$1
                            ? AppColors.primaryContainer
                            : const Color(0xFF8A92A3),
                      ),
                    ),
                    selected: _supplierBalanceFilter == opt.$1,
                    onSelected: (_) =>
                        setState(() => _supplierBalanceFilter = opt.$1),
                    backgroundColor: const Color(0xFF1A1E26),
                    selectedColor: AppColors.primaryContainer.withValues(
                      alpha: 0.16,
                    ),
                    side: BorderSide(
                      color: _supplierBalanceFilter == opt.$1
                          ? AppColors.primaryContainer
                          : const Color(0xFF2A2E3A),
                    ),
                    showCheckmark: false,
                  ),
                ),
              const Spacer(),
              AccActionButton(
                icon: Icons.person_add_alt_1_rounded,
                label: 'إضافة مورد جديد',
                color: AppColors.primaryContainer,
                onTap: () async {
                  final ok = await showUpsertSupplierDialog(
                    context,
                    repo: widget.repo,
                  );
                  if (ok) _loadSuppliers();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        if (_loadingSuppliers)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(
              child: CircularProgressIndicator(
                color: AppColors.primaryContainer,
              ),
            ),
          )
        else if (filtered.isEmpty)
          AccSectionCard(
            title: 'دليل الموردين وحساباتهم',
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Column(
                  children: [
                    const Icon(
                      Icons.store_outlined,
                      size: 42,
                      color: Color(0xFF4A5060),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'لا يوجد موردون مطابقون للبحث',
                      style: GoogleFonts.ibmPlexSansArabic(
                        fontSize: 14,
                        color: const Color(0xFF8A92A3),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          AccSectionCard(
            title: 'أرصدة الموردين (${filtered.length})',
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: filtered.length,
              separatorBuilder: (_, _) =>
                  const Divider(color: Color(0xFF1E2430), height: 1),
              itemBuilder: (_, i) => _buildSupplierRow(filtered[i]),
            ),
          ),
      ],
    );
  }

  Widget _buildSupplierRow(Map<String, dynamic> s) {
    final name = (s['name'] as String?) ?? '—';
    final phone = (s['phone'] as String?) ?? '';
    final taxNum = (s['tax_number'] as String?) ?? '';
    final ordersCount = (s['orders_count'] as num?)?.toInt() ?? 0;
    final paymentsCount = (s['payments_count'] as num?)?.toInt() ?? 0;
    final totalPurchases =
        (s['total_purchases'] as num?)?.toDouble() ?? 0.0;
    final totalPaid = (s['total_paid'] as num?)?.toDouble() ?? 0.0;
    final opening = (s['opening_balance'] as num?)?.toDouble() ?? 0.0;
    final balanceDue = (s['balance_due'] as num?)?.toDouble() ?? 0.0;

    final isDue = balanceDue > 0.01;
    final isCredit = balanceDue < -0.01;
    final dueColor = isDue
        ? const Color(0xFFFF6B6B)
        : isCredit
        ? const Color(0xFF60A0FF)
        : AppColors.tertiary;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: dueColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.store_mall_directory_outlined,
              color: dueColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (phone.isNotEmpty) 'جوال: $phone',
                    if (taxNum.isNotEmpty) 'ضريبي: $taxNum',
                    '$ordersCount فواتير',
                    '$paymentsCount سندات دفع',
                  ].join('  •  '),
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 11,
                    color: const Color(0xFF8A92A3),
                  ),
                ),
              ],
            ),
          ),
          _supplierMetric(
            'المشتريات${opening > 0 ? ' (+افتتاحي)' : ''}',
            _money.format(totalPurchases + opening),
            const Color(0xFF60A0FF),
          ),
          const SizedBox(width: 18),
          _supplierMetric(
            'المدفوع',
            _money.format(totalPaid),
            AppColors.tertiary,
          ),
          const SizedBox(width: 18),
          _supplierMetric(
            isDue
                ? 'المستحق للمورد'
                : isCredit
                ? 'رصيد مقدم لنا'
                : 'الرصيد',
            _money.format(balanceDue.abs()),
            dueColor,
            bold: true,
          ),
          const SizedBox(width: 16),
          // أزرار الإجراءات
          Wrap(
            spacing: 6,
            children: [
              _miniBtn(
                icon: Icons.add_shopping_cart_rounded,
                label: 'طلب منتجات',
                color: AppColors.primaryContainer,
                onTap: () => _showNewOrderDialog(context, initialSupplier: s),
              ),
              _miniBtn(
                icon: Icons.payments_outlined,
                label: 'دفع',
                color: AppColors.tertiary,
                onTap: () => _openQuickPaymentDialog(initialSupplier: s),
              ),
              _miniBtn(
                icon: Icons.receipt_long_outlined,
                label: 'كشف حساب',
                color: const Color(0xFF60A0FF),
                onTap: () => showSupplierStatementDialog(
                  context,
                  repo: widget.repo,
                  supplierId: s['id'] as String,
                  supplierName: name,
                  onPayPressed: (sup) =>
                      _openQuickPaymentDialog(initialSupplier: sup),
                ),
              ),
              IconButton(
                tooltip: 'تعديل بيانات المورد',
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: Color(0xFF8A92A3),
                ),
                onPressed: () async {
                  final ok = await showUpsertSupplierDialog(
                    context,
                    repo: widget.repo,
                    existing: s,
                  );
                  if (ok) _loadSuppliers();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _supplierMetric(
    String label,
    String value,
    Color color, {
    bool bold = false,
  }) => SizedBox(
    width: 125,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          label,
          style: GoogleFonts.ibmPlexSansArabic(
            fontSize: 10,
            color: const Color(0xFF8A92A3),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: GoogleFonts.spaceGrotesk(
            fontSize: bold ? 14 : 13,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            color: color,
          ),
        ),
      ],
    ),
  );

  Widget _miniBtn({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.ibmPlexSansArabic(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    ),
  );

  // ════════════════════════════════════════════════════════════════════════════
  // TAB 2: سندات الصرف للموردين (بنود الدفع)
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildPaymentsTab() {
    if (_paymentsMigrationMissing) {
      return _buildMigrationBanner(onRetry: _loadPayments);
    }
    if (_loadingPayments && !_paymentsLoadedOnce) {
      return const Padding(
        padding: EdgeInsets.all(64),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.primaryContainer),
        ),
      );
    }
    if (_paymentsError != null) {
      return AccErrorWidget(message: _paymentsError!, onRetry: _loadPayments);
    }

    final count = (_paymentsSummary['count'] as num?)?.toInt() ?? 0;
    final totalPaid =
        (_paymentsSummary['total_paid'] as num?)?.toDouble() ?? 0.0;
    final cashPaid = (_paymentsSummary['cash_paid'] as num?)?.toDouble() ?? 0.0;
    final nonCashPaid =
        ((_paymentsSummary['transfer_paid'] as num?)?.toDouble() ?? 0.0) +
        ((_paymentsSummary['card_paid'] as num?)?.toDouble() ?? 0.0) +
        ((_paymentsSummary['cheque_paid'] as num?)?.toDouble() ?? 0.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            AccKpiCard(
              title: 'عدد سندات الصرف',
              value: '$count',
              icon: Icons.receipt_outlined,
              iconColor: AppColors.primaryContainer,
              bgColor: const Color(0xFF1A1200),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'إجمالي المدفوع للموردين',
              value: _money.format(totalPaid),
              icon: Icons.payments_outlined,
              iconColor: AppColors.tertiary,
              bgColor: const Color(0xFF0D1A10),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'مدفوع نقدي (كاش)',
              value: _money.format(cashPaid),
              icon: Icons.money_rounded,
              iconColor: const Color(0xFF60A0FF),
              bgColor: const Color(0xFF0D1225),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'تحويل بنكي / شبكة / شيك',
              value: _money.format(nonCashPaid),
              icon: Icons.account_balance_outlined,
              iconColor: const Color(0xFFCC66FF),
              bgColor: const Color(0xFF1A0D25),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // فلتر حسب المورد + زر تسجيل سند جديد
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF141720),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF1E2430)),
          ),
          child: Row(
            children: [
              Text(
                'تصفية حسب المورد:',
                style: GoogleFonts.ibmPlexSansArabic(
                  fontSize: 12,
                  color: const Color(0xFF8A92A3),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 260,
                child: DropdownButtonFormField<String?>(
                  key: ValueKey(
                    'pay_filter_${_paymentSupplierFilterId}_${_suppliers.length}',
                  ),
                  initialValue: (_paymentSupplierFilterId != null &&
                          _suppliers.any(
                            (s) => s['id'] == _paymentSupplierFilterId,
                          ))
                      ? _paymentSupplierFilterId
                      : null,
                  dropdownColor: const Color(0xFF1A1E26),
                  style: GoogleFonts.ibmPlexSansArabic(
                    color: Colors.white,
                    fontSize: 12,
                  ),
                  decoration: const InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    filled: true,
                    fillColor: Color(0xFF0B0E14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(8)),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('جميع الموردين'),
                    ),
                    ..._suppliers.map(
                      (s) => DropdownMenuItem<String?>(
                        value: s['id'] as String,
                        child: Text(s['name'] as String? ?? '—'),
                      ),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _paymentSupplierFilterId = v);
                    _loadPayments();
                  },
                ),
              ),
              const Spacer(),
              AccActionButton(
                icon: Icons.add_rounded,
                label: 'تسجيل بند دفع لمورد',
                color: AppColors.tertiary,
                onTap: () => _openQuickPaymentDialog(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        if (_payments.isEmpty)
          AccSectionCard(
            title: 'سجل سندات الصرف للموردين',
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Text(
                  'لا توجد سندات دفع مسجلة حتى الآن',
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 14,
                    color: const Color(0xFF8A92A3),
                  ),
                ),
              ),
            ),
          )
        else
          AccSectionCard(
            title: 'سندات الصرف (${_payments.length})',
            child: Column(
              children: [
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _payments.length,
                  separatorBuilder: (_, _) =>
                      const Divider(color: Color(0xFF1E2430), height: 1),
                  itemBuilder: (_, i) => _buildPaymentRow(_payments[i]),
                ),
                if (_hasMorePayments) ...[
                  const SizedBox(height: 12),
                  Center(
                    child: OutlinedButton.icon(
                      onPressed: _loadingMorePayments
                          ? null
                          : () => _loadPayments(loadMore: true),
                      icon: _loadingMorePayments
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.expand_more_rounded, size: 18),
                      label: const Text('تحميل سندات أقدم'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryContainer,
                        side: BorderSide(
                          color: AppColors.primaryContainer.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildPaymentRow(Map<String, dynamic> p) {
    final voucher = (p['voucher_number'] as String?) ?? '—';
    final supplierName = (p['supplier_name'] as String?) ?? '—';
    final amount = (p['amount'] as num?)?.toDouble() ?? 0.0;
    final method = (p['payment_method'] as String?) ?? 'cash';
    final dateStr = (p['payment_date'] as String?) ?? '—';
    final orderNum = (p['order_number'] as String?) ?? '';
    final refNum = (p['reference_number'] as String?) ?? '';
    final notes = (p['notes'] as String?) ?? '';
    final isCancelled = p['status'] == 'cancelled';

    final methodLabel = switch (method) {
      'cash' => 'كاش',
      'bank_transfer' => 'تحويل بنكي',
      'card' => 'شبكة',
      'cheque' => 'شيك',
      _ => method,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: (isCancelled
                      ? const Color(0xFFFF6B6B)
                      : AppColors.tertiary)
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isCancelled ? Icons.cancel_outlined : Icons.receipt_long_rounded,
              color: isCancelled ? const Color(0xFFFF6B6B) : AppColors.tertiary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      voucher,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: isCancelled
                            ? const Color(0xFF8A92A3)
                            : Colors.white,
                        decoration: isCancelled
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      supplierName,
                      style: GoogleFonts.ibmPlexSansArabic(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primaryContainer,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF60A0FF).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        methodLabel,
                        style: GoogleFonts.ibmPlexSansArabic(
                          fontSize: 10,
                          color: const Color(0xFF60A0FF),
                        ),
                      ),
                    ),
                    if (isCancelled) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFFFF6B6B,
                          ).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'ملغى',
                          style: GoogleFonts.ibmPlexSansArabic(
                            fontSize: 10,
                            color: const Color(0xFFFF6B6B),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    'التاريخ: $dateStr',
                    if (orderNum.isNotEmpty) 'فاتورة: $orderNum',
                    if (refNum.isNotEmpty) 'مرجع: $refNum',
                    if (notes.isNotEmpty) notes,
                  ].join('  •  '),
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 11,
                    color: const Color(0xFF8A92A3),
                  ),
                ),
              ],
            ),
          ),
          Text(
            _money.format(amount),
            style: GoogleFonts.spaceGrotesk(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: isCancelled ? const Color(0xFF8A92A3) : AppColors.tertiary,
            ),
          ),
          const SizedBox(width: 12),
          _miniBtn(
            icon: Icons.print_outlined,
            label: 'طباعة',
            color: const Color(0xFF60A0FF),
            onTap: () => printAccountingPdf(
              context,
              documentName: 'سند_صرف_$voucher',
              buildPdf: () => buildSupplierPaymentPdf(p),
            ),
          ),
          if (!isCancelled) ...[
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'إلغاء السند',
              icon: const Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: Color(0xFFFF6B6B),
              ),
              onPressed: () => _confirmCancelPayment(p),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmCancelPayment(Map<String, dynamic> p) async {
    final reasonCtrl = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1E26),
        title: Text(
          'إلغاء سند الصرف ${p['voucher_number']}',
          style: GoogleFonts.ibmPlexSansArabic(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'سيتم إلغاء السند وإعادة المبلغ (${_money.format((p['amount'] as num?)?.toDouble() ?? 0)}) إلى الرصيد المستحق للمورد.',
              style: GoogleFonts.ibmPlexSansArabic(
                fontSize: 12,
                color: const Color(0xFF8A92A3),
              ),
            ),
            const SizedBox(height: 12),
            AccDlgField(
              'سبب الإلغاء (اختياري)',
              hint: 'مثال: خطأ في المبلغ أو تكرار...',
              ctrl: reasonCtrl,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'تراجع',
              style: TextStyle(color: Color(0xFF8A92A3)),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF6B6B),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تأكيد الإلغاء'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    try {
      await widget.repo.cancelSupplierPayment(
        paymentId: p['id'] as String,
        reason: reasonCtrl.text.trim().isEmpty ? null : reasonCtrl.text.trim(),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم إلغاء السند وتحديث رصيد المورد'),
            backgroundColor: Color(0xFFFFAA00),
          ),
        );
      }
      await _refreshAfterMutation();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('خطأ: $e'),
            backgroundColor: const Color(0xFFFF6B6B),
          ),
        );
      }
    }
  }

  // ── فتح نافذة الدفع لمورد ──────────────────────────────────────────────────
  Future<void> _openQuickPaymentDialog({
    Map<String, dynamic>? initialSupplier,
    Map<String, dynamic>? initialOrder,
  }) async {
    List<Map<String, dynamic>> suppliersList = _suppliers;
    if (suppliersList.isEmpty) {
      try {
        suppliersList = await widget.repo.listSuppliers();
      } catch (_) {}
    }
    if (!mounted) return;

    final saved = await showSupplierPaymentDialog(
      context,
      repo: widget.repo,
      suppliers: suppliersList,
      initialSupplier: initialSupplier,
      initialOrder: initialOrder,
    );
    if (saved) {
      await _refreshAfterMutation();
    }
  }

  // ════════════════════════════════════════════════════════════════════════════
  // TAB 3: التقارير المحاسبية للمشتريات والموردين
  // (أساس الاستحقاق + ميزان الذمم الدائنة + أعمار الديون FIFO + تكاليف الأصناف)
  // ════════════════════════════════════════════════════════════════════════════

  void _applyReportPeriod(String key) {
    final now = DateTime.now();
    late DateTime start;
    late DateTime end;
    switch (key) {
      case 'current_month':
        start = DateTime(now.year, now.month, 1);
        end = now;
      case 'prev_month':
        final prev = DateTime(now.year, now.month - 1, 1);
        start = DateTime(prev.year, prev.month, 1);
        end = DateTime(now.year, now.month, 0, 23, 59, 59);
      case 'last_90_days':
        start = now.subtract(const Duration(days: 90));
        end = now;
      case 'all_time':
        start = DateTime(2020, 1, 1);
        end = now;
      default:
        return;
    }
    setState(() {
      _reportPeriodKey = key;
      _reportRange = DateTimeRange(start: start, end: end);
    });
    _loadAccountingReport();
  }

  Future<void> _pickReportRange() async {
    final earliest = AccountingDateUtils.getRetentionEarliestDate();
    final latest = AccountingDateUtils.getRetentionLatestDate();
    final safeStart = _reportRange.start.isBefore(earliest)
        ? earliest
        : _reportRange.start;
    final safeEnd = _reportRange.end.isAfter(latest) ? latest : _reportRange.end;

    final picked = await showDateRangePicker(
      context: context,
      firstDate: earliest,
      lastDate: latest,
      initialDateRange: DateTimeRange(start: safeStart, end: safeEnd),
      locale: const Locale('ar'),
      builder: (ctx, child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: AppColors.primaryContainer,
            onPrimary: Color(0xFF1A1200),
            surface: Color(0xFF1A1E26),
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        _reportPeriodKey = 'custom';
        _reportRange = picked;
      });
      _loadAccountingReport();
    }
  }

  Widget _buildReportsTab() {
    if (_loadingReport && _cachedReport == null) {
      return const Padding(
        padding: EdgeInsets.all(64),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.primaryContainer),
        ),
      );
    }
    if (_reportError != null && _cachedReport == null) {
      return AccErrorWidget(
        message: _reportError!,
        onRetry: _loadAccountingReport,
      );
    }

    final report = _cachedReport;
    if (report == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(48),
          child: AccActionButton(
            icon: Icons.analytics_outlined,
            label: 'تحميل التقارير المحاسبية',
            color: AppColors.primaryContainer,
            onTap: _loadAccountingReport,
          ),
        ),
      );
    }

    final s = report.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildReportFiltersBar(),
        if (_loadingReport) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(
            color: AppColors.primaryContainer,
            backgroundColor: Color(0xFF1E2430),
          ),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            AccKpiCard(
              title: 'المشتريات المستحقة (الفترة)',
              value: _money.format(s.periodAccruedPurchases),
              icon: Icons.receipt_long_outlined,
              iconColor: const Color(0xFF60A0FF),
              bgColor: const Color(0xFF0D1225),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'المستلم فعلياً بالمخزون',
              value: _money.format(s.periodReceivedValue),
              icon: Icons.inventory_2_outlined,
              iconColor: AppColors.tertiary,
              bgColor: const Color(0xFF0D1A10),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'المدفوعات للموردين (الفترة)',
              value: _money.format(s.periodPaid),
              icon: Icons.payments_outlined,
              iconColor: const Color(0xFFFFAA00),
              bgColor: const Color(0xFF1A1400),
            ),
            const SizedBox(width: 12),
            AccKpiCard(
              title: 'صافي الذمم الدائنة المستحقة',
              value: _money.format(s.closingBalanceDue),
              icon: Icons.account_balance_wallet_outlined,
              iconColor: s.closingBalanceDue > 0.01
                  ? const Color(0xFFFF6B6B)
                  : AppColors.tertiary,
              bgColor: s.closingBalanceDue > 0.01
                  ? const Color(0xFF2B1014)
                  : const Color(0xFF0D1A10),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 6, child: _buildApReconciliationCard(s)),
            const SizedBox(width: 16),
            Expanded(flex: 5, child: _buildApAgingCard(s)),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 5, child: _buildPaymentMethodsCard(report)),
            const SizedBox(width: 16),
            Expanded(flex: 6, child: _buildOrderStatusVarianceCard(s)),
          ],
        ),
        const SizedBox(height: 20),
        _buildSuppliersAgingTableCard(report),
        const SizedBox(height: 20),
        _buildItemCostAnalysisCard(report),
      ],
    );
  }

  Widget _buildReportFiltersBar() => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFF141720),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFF1E2430)),
    ),
    child: Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final opt in const [
          ('current_month', 'الشهر الحالي'),
          ('prev_month', 'الشهر السابق'),
          ('last_90_days', 'آخر 90 يوماً'),
          ('all_time', 'كل الفترات'),
        ])
          InkWell(
            onTap: () => _applyReportPeriod(opt.$1),
            borderRadius: BorderRadius.circular(8),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _reportPeriodKey == opt.$1
                    ? AppColors.primaryContainer.withValues(alpha: 0.16)
                    : const Color(0xFF1A1E26),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _reportPeriodKey == opt.$1
                      ? AppColors.primaryContainer
                      : const Color(0xFF2A2E3A),
                ),
              ),
              child: Text(
                opt.$2,
                style: GoogleFonts.ibmPlexSansArabic(
                  fontSize: 12,
                  fontWeight: _reportPeriodKey == opt.$1
                      ? FontWeight.w600
                      : FontWeight.normal,
                  color: _reportPeriodKey == opt.$1
                      ? AppColors.primaryContainer
                      : const Color(0xFF8A92A3),
                ),
              ),
            ),
          ),
        InkWell(
          onTap: _pickReportRange,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF1A1E26),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _reportPeriodKey == 'custom'
                    ? AppColors.primaryContainer
                    : const Color(0xFF2A2E3A),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.calendar_month_outlined,
                  size: 15,
                  color: Color(0xFF8A92A3),
                ),
                const SizedBox(width: 6),
                Text(
                  '${_isoFmt.format(_reportRange.start)} — ${_isoFmt.format(_reportRange.end)}',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    color: _reportPeriodKey == 'custom'
                        ? AppColors.primaryContainer
                        : Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(
          width: 240,
          child: DropdownButtonFormField<String?>(
            key: ValueKey('rep_sup_${_reportSupplierId}_${_reportSuppliers.length}'),
            initialValue: (_reportSupplierId != null &&
                    _reportSuppliers.any((s) => s['id'] == _reportSupplierId))
                ? _reportSupplierId
                : null,
            dropdownColor: const Color(0xFF1A1E26),
            style: GoogleFonts.ibmPlexSansArabic(
              color: Colors.white,
              fontSize: 12,
            ),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              filled: true,
              fillColor: Color(0xFF0B0E14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(8)),
                borderSide: BorderSide.none,
              ),
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('جميع الموردين'),
              ),
              ..._reportSuppliers.map(
                (s) => DropdownMenuItem<String?>(
                  value: s['id'] as String,
                  child: Text(s['name'] as String? ?? '—'),
                ),
              ),
            ],
            onChanged: (v) {
              setState(() => _reportSupplierId = v);
              _loadAccountingReport();
            },
          ),
        ),
      ],
    ),
  );

  Widget _buildApReconciliationCard(PurchasesApSummary s) => AccSectionCard(
    title: 'معادلة تسوية الذمم الدائنة (Accounts Payable)',
    child: Column(
      children: [
        _reportMetricRow(
          'إجمالي الأرصدة الافتتاحية للموردين',
          _money.format(s.openingBalance),
          color: Colors.white,
        ),
        const Divider(color: Color(0xFF1E2430), height: 1),
        _reportMetricRow(
          '(+) إجمالي المشتريات التراكمية المستحقة',
          _money.format(s.allTimePurchases),
          color: const Color(0xFF60A0FF),
        ),
        const Divider(color: Color(0xFF1E2430), height: 1),
        _reportMetricRow(
          '(-) إجمالي المدفوعات التراكمية المعتمدة',
          _money.format(s.allTimePaid),
          color: AppColors.tertiary,
        ),
        const Divider(color: Color(0xFF1E2430), height: 1),
        _reportMetricRow(
          '(=) صافي الذمم الدائنة المستحقة حالياً',
          _money.format(s.closingBalanceDue),
          color: s.closingBalanceDue > 0.01
              ? const Color(0xFFFF6B6B)
              : AppColors.tertiary,
          bold: true,
        ),
        const Divider(color: Color(0xFF1E2430), height: 1),
        _reportMetricRow(
          'نسبة السداد الإجمالية  |  موردون عليهم أرصدة',
          '${s.settlementRatePct.toStringAsFixed(1)}%  |  ${s.activeDueSuppliersCount} / ${s.suppliersCount}',
          color: const Color(0xFFFFAA00),
        ),
      ],
    ),
  );

  Widget _buildApAgingCard(PurchasesApSummary s) {
    final total = s.closingBalanceDue > 0 ? s.closingBalanceDue : 1.0;
    final buckets = [
      ('0 - 30 يوماً (حالية)', s.ageing0To30, AppColors.tertiary),
      ('31 - 60 يوماً (متأخرة)', s.ageing31To60, const Color(0xFFFFAA00)),
      ('أكثر من 60 يوماً (حرجة)', s.ageing61Plus, const Color(0xFFFF6B6B)),
    ];

    return AccSectionCard(
      title: 'أعمار الذمم الدائنة (FIFO Aging)',
      child: Column(
        children: [
          for (final b in buckets) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        b.$1,
                        style: GoogleFonts.ibmPlexSansArabic(
                          fontSize: 12,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${_money.format(b.$2)} (${(b.$2 / total * 100).toStringAsFixed(1)}%)',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: b.$3,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (b.$2 / total).clamp(0.0, 1.0),
                      minHeight: 7,
                      backgroundColor: const Color(0xFF1E2430),
                      valueColor: AlwaysStoppedAnimation<Color>(b.$3),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPaymentMethodsCard(PurchasesAccountingReport report) =>
      AccSectionCard(
        title: 'توزيع المدفوعات حسب طريقة الدفع (${report.summary.paymentsCount} سند)',
        child: report.paymentMethods.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'لا توجد مدفوعات معتمدة خلال الفترة',
                    style: TextStyle(color: Color(0xFF8A92A3)),
                  ),
                ),
              )
            : Column(
                children: report.paymentMethods.map((m) {
                  return Column(
                    children: [
                      _reportMetricRow(
                        '${m.label} (${m.count} سند)',
                        '${_money.format(m.amount)}  (${m.percentage.toStringAsFixed(1)}%)',
                        color: const Color(0xFF60A0FF),
                      ),
                      const Divider(color: Color(0xFF1E2430), height: 1),
                    ],
                  );
                }).toList(),
              ),
      );

  Widget _buildOrderStatusVarianceCard(PurchasesApSummary s) => AccSectionCard(
    title: 'حالة أوامر الشراء وتحليل الانحراف (${s.ordersCount} طلب)',
    child: Column(
      children: [
        _reportMetricRow(
          'مستلم بالمخزون (${s.receivedCount} طلب)',
          _money.format(s.periodReceivedValue),
          color: AppColors.tertiary,
        ),
        const Divider(color: Color(0xFF1E2430), height: 1),
        _reportMetricRow(
          'معتمد قيد الاستلام (${s.approvedCount} طلب)',
          _money.format(s.periodApprovedPendingValue),
          color: const Color(0xFF60A0FF),
        ),
        const Divider(color: Color(0xFF1E2430), height: 1),
        _reportMetricRow(
          'قيد المراجعة (${s.pendingReviewCount} طلب)',
          _money.format(s.periodPendingReviewValue),
          color: const Color(0xFFFFAA00),
        ),
        const Divider(color: Color(0xFF1E2430), height: 1),
        _reportMetricRow(
          'مرفوض / ملغى (${s.rejectedCancelledCount} طلب)',
          _money.format(s.periodRejectedCancelledValue),
          color: const Color(0xFF8A92A3),
        ),
        const Divider(color: Color(0xFF1E2430), height: 1),
        _reportMetricRow(
          'انحراف الاستلام (المعتمد - المستلم)',
          _money.format(s.periodVarianceAmount),
          color: s.periodVarianceAmount.abs() < 0.01
              ? AppColors.tertiary
              : const Color(0xFFFF6B6B),
          bold: true,
        ),
      ],
    ),
  );

  Widget _buildSuppliersAgingTableCard(PurchasesAccountingReport report) =>
      AccSectionCard(
        title: 'ملخص أرصدة الموردين وأعمار الديون (${report.supplierRows.length})',
        child: report.supplierRows.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'لا توجد بيانات موردين لعرضها',
                    style: TextStyle(color: Color(0xFF8A92A3)),
                  ),
                ),
              )
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowColor: WidgetStateProperty.all(
                    const Color(0xFF1A1E26),
                  ),
                  columns: const [
                    DataColumn(label: Text('المورد', style: TextStyle(color: Color(0xFF8A92A3)))),
                    DataColumn(label: Text('الافتتاحي', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('المشتريات', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('المسدد', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('المستحق', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('0-30 يوم', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('31-60 يوم', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('+61 يوم', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('السداد %', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('إجراء', style: TextStyle(color: Color(0xFF8A92A3)))),
                  ],
                  rows: report.supplierRows.map((row) {
                    return DataRow(
                      cells: [
                        DataCell(Text(row.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
                        DataCell(Text(row.openingBalance.toStringAsFixed(2), style: const TextStyle(color: Colors.white))),
                        DataCell(Text(row.totalPurchases.toStringAsFixed(2), style: const TextStyle(color: Color(0xFF60A0FF)))),
                        DataCell(Text(row.totalPaid.toStringAsFixed(2), style: const TextStyle(color: AppColors.tertiary))),
                        DataCell(Text(
                          row.balanceDue.toStringAsFixed(2),
                          style: TextStyle(
                            color: row.balanceDue > 0.01 ? const Color(0xFFFF6B6B) : AppColors.tertiary,
                            fontWeight: FontWeight.w700,
                          ),
                        )),
                        DataCell(Text(row.ageing0To30.toStringAsFixed(2), style: const TextStyle(color: AppColors.tertiary))),
                        DataCell(Text(row.ageing31To60.toStringAsFixed(2), style: const TextStyle(color: Color(0xFFFFAA00)))),
                        DataCell(Text(row.ageing61Plus.toStringAsFixed(2), style: const TextStyle(color: Color(0xFFFF6B6B)))),
                        DataCell(Text('${row.settlementRatePct.toStringAsFixed(1)}%', style: const TextStyle(color: Colors.white))),
                        DataCell(
                          _miniBtn(
                            icon: Icons.receipt_long_outlined,
                            label: 'كشف حساب',
                            color: const Color(0xFF60A0FF),
                            onTap: () => showSupplierStatementDialog(
                              context,
                              repo: widget.repo,
                              supplierId: row.supplierId,
                              supplierName: row.name,
                              onPayPressed: (sup) =>
                                  _openQuickPaymentDialog(initialSupplier: sup),
                            ),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
      );

  Widget _buildItemCostAnalysisCard(PurchasesAccountingReport report) =>
      AccSectionCard(
        title: 'تحليل تكاليف الأصناف المشتراة — المتوسط المرجح للتكلفة WAC (${report.itemRows.length} صنف)',
        child: report.itemRows.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'لا توجد حركات أصناف مشتراة خلال الفترة المحددة',
                    style: TextStyle(color: Color(0xFF8A92A3)),
                  ),
                ),
              )
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowColor: WidgetStateProperty.all(
                    const Color(0xFF1A1E26),
                  ),
                  columns: const [
                    DataColumn(label: Text('الصنف', style: TextStyle(color: Color(0xFF8A92A3)))),
                    DataColumn(label: Text('الوحدة', style: TextStyle(color: Color(0xFF8A92A3)))),
                    DataColumn(label: Text('الطلبات', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('إجمالي الكمية', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('المتوسط المرجح', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('أقل سعر', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('أعلى سعر', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('إجمالي الإنفاق', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                    DataColumn(label: Text('النسبة %', style: TextStyle(color: Color(0xFF8A92A3))), numeric: true),
                  ],
                  rows: report.itemRows.take(50).map((it) {
                    return DataRow(
                      cells: [
                        DataCell(Text(it.itemName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
                        DataCell(Text(it.unit.isEmpty ? '—' : it.unit, style: const TextStyle(color: Color(0xFF8A92A3)))),
                        DataCell(Text('${it.ordersCount}', style: const TextStyle(color: Colors.white))),
                        DataCell(Text(it.totalQty.toStringAsFixed(2), style: const TextStyle(color: Colors.white))),
                        DataCell(Text(it.weightedAvgCost.toStringAsFixed(2), style: const TextStyle(color: Color(0xFF60A0FF), fontWeight: FontWeight.w600))),
                        DataCell(Text(it.minUnitCost.toStringAsFixed(2), style: const TextStyle(color: AppColors.tertiary))),
                        DataCell(Text(it.maxUnitCost.toStringAsFixed(2), style: const TextStyle(color: Color(0xFFFFAA00)))),
                        DataCell(Text(_money.format(it.totalSpend), style: const TextStyle(color: AppColors.primaryContainer, fontWeight: FontWeight.w700))),
                        DataCell(Text('${it.spendSharePct.toStringAsFixed(1)}%', style: const TextStyle(color: Colors.white))),
                      ],
                    );
                  }).toList(),
                ),
              ),
      );

  Widget _reportMetricRow(
    String label,
    String value, {
    Color? color,
    bool bold = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.ibmPlexSansArabic(
              fontSize: bold ? 13 : 12,
              fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
              color: Colors.white,
            ),
          ),
        ),
        Text(
          value,
          style: GoogleFonts.spaceGrotesk(
            fontSize: bold ? 14 : 13,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            color: color ?? Colors.white,
          ),
        ),
      ],
    ),
  );

  Widget _buildMigrationBanner({required VoidCallback onRetry}) => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: const Color(0xFF1A1400),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(
        color: AppColors.primaryContainer.withValues(alpha: 0.4),
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.info_outline_rounded,
              color: AppColors.primaryContainer,
              size: 22,
            ),
            const SizedBox(width: 10),
            Text(
              'مطلوب تفعيل جداول الموردين وسندات الصرف على السيرفر',
              style: GoogleFonts.ibmPlexSansArabic(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'لتشغيل حسابات الموردين وسندات الصرف عبر السيرفر بأقل حجم بيانات، يرجى تنفيذ ملف الترحيل:\n'
          'supabase/migrations/042_suppliers_accounting_and_payments.sql\n'
          'في Supabase SQL Editor ثم الضغط على إعادة المحاولة.',
          style: GoogleFonts.ibmPlexSansArabic(
            fontSize: 13,
            color: const Color(0xFFD0D5DD),
          ),
        ),
        const SizedBox(height: 14),
        AccActionButton(
          icon: Icons.refresh_rounded,
          label: 'إعادة المحاولة',
          color: AppColors.primaryContainer,
          onTap: onRetry,
        ),
      ],
    ),
  );

  // ════════════════════════════════════════════════════════════════════════════
  // Approve / Reject / New Order Dialogs
  // ════════════════════════════════════════════════════════════════════════════

  void _showApproveOrderDialog(
    BuildContext context,
    Map<String, dynamic> order,
  ) {
    final rawLines =
        (order['lines'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    if (rawLines.isEmpty) return;

    final lineQtyControllers = <String, TextEditingController>{};
    final lineCostControllers = <String, TextEditingController>{};

    for (final l in rawLines) {
      final lineId = l['id']?.toString() ?? '';
      final reqQty = (l['qty_requested'] as num?)?.toDouble() ?? 0;
      final cost = (l['unit_cost'] as num?)?.toDouble() ?? 0;
      lineQtyControllers[lineId] = TextEditingController(
        text: reqQty.toString(),
      );
      lineCostControllers[lineId] = TextEditingController(
        text: cost.toString(),
      );
    }

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF1A1E26),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(
          width: 720,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline_rounded,
                      color: Color(0xFF60A0FF),
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'اعتماد طلب توريد — ${order['number'] ?? ''}',
                          style: GoogleFonts.ibmPlexSansArabic(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          'المورد: ${order['supplier_name'] ?? '—'} | يرجى مراجعة واعتماد الكميات وأسعار التكلفة',
                          style: GoogleFonts.ibmPlexSansArabic(
                            fontSize: 12,
                            color: const Color(0xFF8A92A3),
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close, color: Color(0xFF8A92A3)),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const Divider(color: Color(0xFF1E2430), height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Table(
                    columnWidths: const {
                      0: FlexColumnWidth(3),
                      1: FlexColumnWidth(1.2),
                      2: FlexColumnWidth(2),
                      3: FlexColumnWidth(2),
                    },
                    children: [
                      TableRow(
                        decoration: const BoxDecoration(
                          color: Color(0xFF141720),
                        ),
                        children:
                            [
                                  'الصنف',
                                  'المطلوب',
                                  'الكمية المعتمدة',
                                  'سعر الوحدة (ر.س)',
                                ]
                                .map(
                                  (h) => Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 10,
                                    ),
                                    child: Text(
                                      h,
                                      style: GoogleFonts.ibmPlexSansArabic(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: const Color(0xFF8A92A3),
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                      ),
                      ...rawLines.map((l) {
                        final lineId = l['id']?.toString() ?? '';
                        return TableRow(
                          decoration: const BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: Color(0xFF1E2430)),
                            ),
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 12,
                              ),
                              child: Text(
                                '${l['item_name'] ?? '—'} (${l['unit_code'] ?? l['unit'] ?? ''})',
                                style: GoogleFonts.ibmPlexSansArabic(
                                  fontSize: 13,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 12,
                              ),
                              child: Text(
                                '${l['qty_requested'] ?? '—'}',
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 13,
                                  color: const Color(0xFF8A92A3),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 6,
                              ),
                              child: TextFormField(
                                controller: lineQtyControllers[lineId],
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 13,
                                  color: Colors.white,
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  filled: true,
                                  fillColor: const Color(0xFF0B0E14),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(6),
                                    borderSide: const BorderSide(
                                      color: Color(0xFF2A2E3A),
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(6),
                                    borderSide: const BorderSide(
                                      color: Color(0xFF60A0FF),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 6,
                              ),
                              child: TextFormField(
                                controller: lineCostControllers[lineId],
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 13,
                                  color: Colors.white,
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  filled: true,
                                  fillColor: const Color(0xFF0B0E14),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(6),
                                    borderSide: const BorderSide(
                                      color: Color(0xFF2A2E3A),
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(6),
                                    borderSide: const BorderSide(
                                      color: Color(0xFF60A0FF),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      }),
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
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text(
                        'إلغاء',
                        style: TextStyle(color: Color(0xFF8A92A3)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.check_circle_rounded, size: 16),
                      label: const Text('تأكيد واعتماد الطلب'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF60A0FF),
                        foregroundColor: const Color(0xFF0D1225),
                      ),
                      onPressed: () async {
                        final approvedLines = <Map<String, dynamic>>[];
                        for (final l in rawLines) {
                          final lineId = l['id']?.toString() ?? '';
                          final q =
                              double.tryParse(
                                lineQtyControllers[lineId]?.text ?? '0',
                              ) ??
                              0;
                          final c =
                              double.tryParse(
                                lineCostControllers[lineId]?.text ?? '0',
                              ) ??
                              0;
                          approvedLines.add({
                            'line_id': lineId,
                            'qty_approved': q,
                            'unit_cost': c,
                          });
                        }

                        Navigator.pop(ctx);
                        setState(() => _loadingOrders = true);
                        try {
                          await widget.repo.reviewSupplyOrder(
                            orderId: order['id'] as String,
                            expectedVersion:
                                (order['version'] as num?)?.toInt() ?? 1,
                            decision: 'approved',
                            lines: approvedLines,
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'تم اعتماد طلب التوريد بنجاح، وأصبح جاهزاً للاستلام بالمستودع',
                                ),
                                backgroundColor: AppColors.tertiary,
                              ),
                            );
                          }
                          await _refreshAfterMutation();
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(
                                content: Text('خطأ في الاعتماد: $e'),
                                backgroundColor: const Color(0xFFFF6B6B),
                              ),
                            );
                            setState(() => _loadingOrders = false);
                          }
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
  }

  void _showRejectOrderDialog(
    BuildContext context,
    Map<String, dynamic> order,
  ) {
    final reasonCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF1A1E26),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    const Icon(
                      Icons.cancel_outlined,
                      color: Color(0xFFFF6B6B),
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'رفض طلب توريد — ${order['number'] ?? ''}',
                      style: GoogleFonts.ibmPlexSansArabic(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close, color: Color(0xFF8A92A3)),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const Divider(color: Color(0xFF1E2430), height: 1),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'سبب الرفض:',
                      style: GoogleFonts.ibmPlexSansArabic(
                        fontSize: 12,
                        color: const Color(0xFF8A92A3),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: reasonCtrl,
                      maxLines: 3,
                      style: GoogleFonts.ibmPlexSansArabic(
                        fontSize: 13,
                        color: Colors.white,
                      ),
                      decoration: InputDecoration(
                        hintText: 'اكتب سبب رفض طلب التوريد لمسؤول المخزن...',
                        hintStyle: GoogleFonts.ibmPlexSansArabic(
                          fontSize: 12,
                          color: const Color(0xFF6C7280),
                        ),
                        filled: true,
                        fillColor: const Color(0xFF141720),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(
                            color: Color(0xFF2A2E3A),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(color: Color(0xFF1E2430), height: 1),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text(
                        'إلغاء',
                        style: TextStyle(color: Color(0xFF8A92A3)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.close_rounded, size: 16),
                      label: const Text('تأكيد الرفض'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF6B6B),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () async {
                        final reason = reasonCtrl.text.trim();
                        if (reason.isEmpty) return;

                        Navigator.pop(ctx);
                        setState(() => _loadingOrders = true);
                        try {
                          await widget.repo.reviewSupplyOrder(
                            orderId: order['id'] as String,
                            expectedVersion:
                                (order['version'] as num?)?.toInt() ?? 1,
                            decision: 'rejected',
                            rejectionReason: reason,
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(
                                content: Text('تم رفض طلب التوريد بنجاح'),
                                backgroundColor: Color(0xFFFF6B6B),
                              ),
                            );
                          }
                          await _refreshAfterMutation();
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(
                                content: Text('خطأ: $e'),
                                backgroundColor: const Color(0xFFFF6B6B),
                              ),
                            );
                            setState(() => _loadingOrders = false);
                          }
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
  }

  void _showNewOrderDialog(
    BuildContext context, {
    Map<String, dynamic>? initialSupplier,
  }) async {
    List<Map<String, dynamic>> inventoryItems = [];
    List<Map<String, dynamic>> availableSuppliers = _suppliers;
    try {
      final results = await Future.wait([
        widget.repo.getInventoryOverview(limit: 150),
        if (availableSuppliers.isEmpty)
          widget.repo.listSuppliers()
        else
          Future.value(availableSuppliers),
      ]);
      inventoryItems = List<Map<String, dynamic>>.from(
        (results[0] as Map<String, dynamic>)['items'] as List? ?? [],
      );
      availableSuppliers = List<Map<String, dynamic>>.from(
        results[1] as List? ?? [],
      );
    } catch (_) {}
    if (!mounted) return;

    if (initialSupplier != null &&
        initialSupplier['id'] != null &&
        !availableSuppliers.any((s) => s['id'] == initialSupplier['id'])) {
      availableSuppliers = [initialSupplier, ...availableSuppliers];
    }

    final supplierNameCtrl = TextEditingController(
      text: initialSupplier?['name'] as String? ?? '',
    );
    final supplierPhoneCtrl = TextEditingController(
      text: initialSupplier?['phone'] as String? ?? '',
    );
    final notesCtrl = TextEditingController();
    String? selectedExistingSupplierId = initialSupplier?['id'] as String?;
    bool createNewSupplierMode =
        availableSuppliers.isEmpty ||
        (initialSupplier == null && selectedExistingSupplierId == null);

    if (initialSupplier == null && availableSuppliers.isNotEmpty) {
      createNewSupplierMode = false;
      selectedExistingSupplierId = availableSuppliers.first['id'] as String?;
      supplierNameCtrl.text =
          availableSuppliers.first['name'] as String? ?? '';
      supplierPhoneCtrl.text =
          availableSuppliers.first['phone'] as String? ?? '';
    }

    DateTime expectedDate = DateTime.now().add(const Duration(days: 3));
    String priority = 'normal';
    bool autoApprove = true;
    final List<_OrderLineEntry> lines = [_OrderLineEntry()];

    showDialog(
      context: this.context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final orderEstimatedTotal = lines.fold<double>(
            0.0,
            (sum, l) => sum + (l.qty * l.unitCost),
          );

          return Dialog(
            backgroundColor: const Color(0xFF1A1E26),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: SizedBox(
              width: 720,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Text(
                          'طلب شراء / توريد جديد للمخزون',
                          style: GoogleFonts.ibmPlexSansArabic(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(
                            Icons.close,
                            color: Color(0xFF8A92A3),
                          ),
                          onPressed: () => Navigator.pop(ctx),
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
                          if (availableSuppliers.isNotEmpty) ...[
                            Row(
                              children: [
                                Text(
                                  'اختيار المورد',
                                  style: GoogleFonts.ibmPlexSansArabic(
                                    fontSize: 11,
                                    color: const Color(0xFF8A92A3),
                                  ),
                                ),
                                const Spacer(),
                                TextButton.icon(
                                  onPressed: () {
                                    setDlg(() {
                                      createNewSupplierMode =
                                          !createNewSupplierMode;
                                      if (!createNewSupplierMode &&
                                          availableSuppliers.isNotEmpty) {
                                        final first = availableSuppliers.first;
                                        selectedExistingSupplierId =
                                            first['id'] as String?;
                                        supplierNameCtrl.text =
                                            first['name'] as String? ?? '';
                                        supplierPhoneCtrl.text =
                                            first['phone'] as String? ?? '';
                                      } else {
                                        selectedExistingSupplierId = null;
                                        supplierNameCtrl.clear();
                                        supplierPhoneCtrl.clear();
                                      }
                                    });
                                  },
                                  icon: Icon(
                                    createNewSupplierMode
                                        ? Icons.list_alt_rounded
                                        : Icons.person_add_outlined,
                                    size: 15,
                                  ),
                                  label: Text(
                                    createNewSupplierMode
                                        ? 'اختر من الموردين المسجلين'
                                        : '+ إدخال مورد جديد',
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: AppColors.primaryContainer,
                                  ),
                                ),
                              ],
                            ),
                            if (!createNewSupplierMode) ...[
                              DropdownButtonFormField<String>(
                                key: ValueKey(
                                  'new_ord_sup_$selectedExistingSupplierId',
                                ),
                                initialValue: selectedExistingSupplierId,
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
                                items: availableSuppliers
                                    .map(
                                      (sup) => DropdownMenuItem(
                                        value: sup['id'] as String,
                                        child: Text(
                                          '${sup['name'] ?? '—'}${(sup['phone'] as String?)?.isNotEmpty == true ? ' (${sup['phone']})' : ''}',
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v == null) return;
                                  final sup = availableSuppliers.firstWhere(
                                    (s) => s['id'] == v,
                                    orElse: () => {},
                                  );
                                  setDlg(() {
                                    selectedExistingSupplierId = v;
                                    supplierNameCtrl.text =
                                        sup['name'] as String? ?? '';
                                    supplierPhoneCtrl.text =
                                        sup['phone'] as String? ?? '';
                                  });
                                },
                              ),
                              const SizedBox(height: 12),
                            ],
                          ],
                          if (createNewSupplierMode) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: AccDlgField(
                                    'اسم المورد',
                                    hint: 'اسم المورد',
                                    ctrl: supplierNameCtrl,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: AccDlgField(
                                    'رقم الجوال (اختياري)',
                                    hint: '05xxxxxxxx',
                                    ctrl: supplierPhoneCtrl,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'تاريخ التوريد المتوقع',
                                      style: GoogleFonts.ibmPlexSansArabic(
                                        fontSize: 11,
                                        color: const Color(0xFF8A92A3),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    InkWell(
                                      onTap: () async {
                                        final d = await showDatePicker(
                                          context: ctx,
                                          initialDate: expectedDate,
                                          firstDate: DateTime.now(),
                                          lastDate: DateTime.now().add(
                                            const Duration(days: 365),
                                          ),
                                        );
                                        if (d != null) {
                                          setDlg(() => expectedDate = d);
                                        }
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 9,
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
                                              _dtFmt.format(expectedDate),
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
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'الأولوية',
                                      style: GoogleFonts.ibmPlexSansArabic(
                                        fontSize: 11,
                                        color: const Color(0xFF8A92A3),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    DropdownButtonFormField<String>(
                                      initialValue: priority,
                                      dropdownColor: const Color(0xFF1A1E26),
                                      style: GoogleFonts.ibmPlexSansArabic(
                                        color: Colors.white,
                                        fontSize: 13,
                                      ),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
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
                                          value: 'normal',
                                          child: Text('عادية'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'urgent',
                                          child: Text('عاجلة'),
                                        ),
                                      ],
                                      onChanged: (v) =>
                                          setDlg(() => priority = v!),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          AccDlgField(
                            'ملاحظات',
                            hint: 'ملاحظات الطلب',
                            ctrl: notesCtrl,
                            maxLines: 2,
                          ),
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF141720),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: const Color(0xFF2A2E3A),
                              ),
                            ),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: autoApprove,
                                  activeColor: const Color(0xFF60A0FF),
                                  onChanged: (v) =>
                                      setDlg(() => autoApprove = v ?? true),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'اعتماد الطلب فوراً (بانتظار استلام المخزون)',
                                        style: GoogleFonts.ibmPlexSansArabic(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white,
                                        ),
                                      ),
                                      Text(
                                        'تفعيل هذا الخيار ينشئ الطلب كمعتمد مباشرة ويُرسل إشعاراً للمستودع للاستلام ويقيد القيمة على حساب المورد',
                                        style: GoogleFonts.ibmPlexSansArabic(
                                          fontSize: 11,
                                          color: const Color(0xFF8A92A3),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Text(
                                'أصناف الطلب',
                                style: GoogleFonts.ibmPlexSansArabic(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              const Spacer(),
                              TextButton.icon(
                                icon: const Icon(Icons.add_rounded, size: 16),
                                label: const Text('إضافة صنف'),
                                style: TextButton.styleFrom(
                                  foregroundColor: AppColors.primaryContainer,
                                ),
                                onPressed: () =>
                                    setDlg(() => lines.add(_OrderLineEntry())),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ...lines.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final line = entry.value;
                            return _OrderLineTile(
                              line: line,
                              items: inventoryItems,
                              onRemove: lines.length > 1
                                  ? () => setDlg(() => lines.removeAt(idx))
                                  : null,
                              onChanged: () => setDlg(() {}),
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                  const Divider(color: Color(0xFF1E2430), height: 1),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryContainer.withValues(
                              alpha: 0.14,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'الإجمالي التقديري: ${_money.format(orderEstimatedTotal)}',
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryContainer,
                            ),
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text(
                            'إلغاء',
                            style: TextStyle(color: Color(0xFF8A92A3)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          icon: const Icon(Icons.send_rounded, size: 16),
                          label: Text(
                            autoApprove
                                ? 'إنشاء واعتماد الطلب'
                                : 'إرسال الطلب للمراجعة',
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primaryContainer,
                            foregroundColor: const Color(0xFF1A1200),
                          ),
                          onPressed: () async {
                            if (supplierNameCtrl.text.trim().isEmpty) return;
                            if (lines.any((l) => l.itemId == null || l.qty <= 0)) {
                              return;
                            }
                            Navigator.pop(ctx);
                            setState(() => _loadingOrders = true);
                            try {
                              await widget.repo.createSupplyOrder(
                                clientId: const Uuid().v4(),
                                supplierName: supplierNameCtrl.text.trim(),
                                supplierPhone:
                                    supplierPhoneCtrl.text.trim().isEmpty
                                    ? null
                                    : supplierPhoneCtrl.text.trim(),
                                expectedDate: expectedDate,
                                priority: priority,
                                notes: notesCtrl.text.trim().isEmpty
                                    ? null
                                    : notesCtrl.text.trim(),
                                lines: lines
                                    .map(
                                      (l) => {
                                        'item_id': l.itemId,
                                        'qty_requested': l.qty,
                                        'unit_cost': l.unitCost,
                                      },
                                    )
                                    .toList(),
                                autoApprove: autoApprove,
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      autoApprove
                                          ? 'تم إنشاء واعتماد طلب التوريد بنجاح، وبانتظار استلام المخزون'
                                          : 'تم إرسال طلب التوريد للمراجعة بنجاح',
                                    ),
                                    backgroundColor: AppColors.tertiary,
                                  ),
                                );
                              }
                              await _refreshAfterMutation();
                            } catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  SnackBar(
                                    content: Text('خطأ: $e'),
                                    backgroundColor: const Color(0xFFFF6B6B),
                                  ),
                                );
                              }
                              if (mounted) {
                                setState(() => _loadingOrders = false);
                              }
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// ── Order Tile ────────────────────────────────────────────────────────────────
class _OrderTile extends StatelessWidget {
  final Map<String, dynamic> order;
  final NumberFormat moneyFmt;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;
  final VoidCallback? onPrint;
  final VoidCallback? onPaySupplier;

  const _OrderTile({
    required this.order,
    required this.moneyFmt,
    this.onApprove,
    this.onReject,
    this.onPrint,
    this.onPaySupplier,
  });

  static final _dtFmt = DateFormat('dd/MM/yyyy');

  @override
  Widget build(BuildContext context) {
    final status = order['status'] as String? ?? '';
    final lines =
        (order['lines'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    final expectedDt = DateTime.tryParse(
      order['expected_date'] as String? ?? '',
    );
    final isUrgent = order['priority'] == 'urgent';
    final orderTotal = computeOrderTotal(order);
    final canPay = status == 'approved' || status == 'received';

    return ExpansionTile(
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: _statusBg(status),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(_statusIcon(status), color: _statusColor(status), size: 20),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              order['number'] as String? ?? '—',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          Text(
            order['supplier_name'] as String? ?? '—',
            style: GoogleFonts.ibmPlexSansArabic(
              fontSize: 12,
              color: const Color(0xFF8A92A3),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            moneyFmt.format(orderTotal),
            style: GoogleFonts.spaceGrotesk(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryContainer,
            ),
          ),
          const SizedBox(width: 8),
          if (isUrgent)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFFF6B6B).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: const Color(0xFFFF6B6B).withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                'عاجل',
                style: GoogleFonts.ibmPlexSansArabic(
                  fontSize: 10,
                  color: const Color(0xFFFF6B6B),
                ),
              ),
            ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: _statusBg(status),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              _statusLabel(status),
              style: GoogleFonts.ibmPlexSansArabic(
                fontSize: 10,
                color: _statusColor(status),
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'طباعة فاتورة المشتريات',
            icon: const Icon(
              Icons.print_outlined,
              size: 18,
              color: Color(0xFF60A0FF),
            ),
            onPressed: onPrint,
          ),
        ],
      ),
      subtitle: Text(
        'التوريد المتوقع: ${expectedDt != null ? _dtFmt.format(expectedDt) : '—'}  —  ${lines.length} صنف',
        style: GoogleFonts.ibmPlexSansArabic(
          fontSize: 11,
          color: const Color(0xFF8A92A3),
        ),
      ),
      iconColor: const Color(0xFF8A92A3),
      collapsedIconColor: const Color(0xFF8A92A3),
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF0B0E14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF1E2430)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(3),
                  1: FlexColumnWidth(1),
                  2: FlexColumnWidth(1),
                  3: FlexColumnWidth(1),
                  4: FlexColumnWidth(1.2),
                  5: FlexColumnWidth(1.4),
                },
                children: [
                  TableRow(
                    decoration: const BoxDecoration(color: Color(0xFF1A1E26)),
                    children:
                        [
                              'الصنف',
                              'مطلوب',
                              'معتمد',
                              'مستلم',
                              'السعر',
                              'الإجمالي',
                            ]
                            .map(
                              (h) => Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                child: Text(
                                  h,
                                  style: GoogleFonts.ibmPlexSansArabic(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFF8A92A3),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                  ),
                  ...lines.map((l) {
                    final effQty = computeOrderLineQty(l, status);
                    final unitCost = (l['unit_cost'] as num?)?.toDouble() ?? 0;
                    final lineTot = effQty * unitCost;
                    return TableRow(
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: Color(0xFF1E2430)),
                        ),
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Text(
                            '${l['item_name'] ?? '—'} (${l['unit_code'] ?? l['unit'] ?? ''})',
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Text(
                            '${l['qty_requested'] ?? '—'}',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Text(
                            l['qty_approved']?.toString() ?? '—',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 12,
                              color: const Color(0xFF60A0FF),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Text(
                            l['qty_received']?.toString() ?? '—',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 12,
                              color: AppColors.tertiary,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Text(
                            unitCost.toStringAsFixed(2),
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 12,
                              color: const Color(0xFF8A92A3),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Text(
                            lineTot.toStringAsFixed(2),
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primaryContainer,
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.print_outlined, size: 15),
                    label: const Text('طباعة الفاتورة PDF'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF60A0FF),
                      side: const BorderSide(color: Color(0xFF60A0FF)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onPressed: onPrint,
                  ),
                  if (canPay) ...[
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.payments_outlined, size: 15),
                      label: const Text('سداد للمورد (بند دفع)'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.tertiary,
                        foregroundColor: const Color(0xFF0D1A10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: onPaySupplier,
                    ),
                  ],
                  const Spacer(),
                  if (status == 'pending_review') ...[
                    OutlinedButton.icon(
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: Color(0xFFFF6B6B),
                      ),
                      label: const Text(
                        'رفض الطلب',
                        style: TextStyle(color: Color(0xFFFF6B6B)),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFFFF6B6B)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: onReject,
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(
                        Icons.check_circle_outline_rounded,
                        size: 16,
                      ),
                      label: const Text('اعتماد وتحديد الكميات'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF60A0FF),
                        foregroundColor: const Color(0xFF0D1225),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: onApprove,
                    ),
                  ],
                ],
              ),
              if (order['notes'] != null &&
                  (order['notes'] as String).isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'ملاحظات: ${order['notes']}',
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 11,
                    color: const Color(0xFF8A92A3),
                  ),
                ),
              ],
              if (order['rejection_reason'] != null &&
                  (order['rejection_reason'] as String).isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'سبب الرفض: ${order['rejection_reason']}',
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 11,
                    color: const Color(0xFFFF6B6B),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Color _statusColor(String s) => switch (s) {
    'pending_review' => const Color(0xFFFFAA00),
    'approved' => const Color(0xFF60A0FF),
    'received' => AppColors.tertiary,
    'rejected' => const Color(0xFFFF6B6B),
    'cancelled' => const Color(0xFF8A92A3),
    _ => const Color(0xFF8A92A3),
  };

  Color _statusBg(String s) => _statusColor(s).withValues(alpha: 0.12);

  IconData _statusIcon(String s) => switch (s) {
    'pending_review' => Icons.pending_actions_rounded,
    'approved' => Icons.check_circle_outline_rounded,
    'received' => Icons.inventory_2_outlined,
    'rejected' => Icons.cancel_outlined,
    'cancelled' => Icons.remove_circle_outline_rounded,
    _ => Icons.help_outline_rounded,
  };

  String _statusLabel(String s) => switch (s) {
    'pending_review' => 'قيد المراجعة',
    'approved' => 'معتمد',
    'received' => 'مستلم',
    'rejected' => 'مرفوض',
    'cancelled' => 'ملغى',
    _ => s,
  };
}

// ── Order Line Entry (stateful for new order dialog) ──────────────────────────
class _OrderLineEntry {
  String? itemId;
  String? itemName;
  double qty = 1;
  double unitCost = 0;
}

class _OrderLineTile extends StatefulWidget {
  final _OrderLineEntry line;
  final List<Map<String, dynamic>> items;
  final VoidCallback? onRemove;
  final VoidCallback onChanged;

  const _OrderLineTile({
    required this.line,
    required this.items,
    this.onRemove,
    required this.onChanged,
  });

  @override
  State<_OrderLineTile> createState() => _OrderLineTileState();
}

class _OrderLineTileState extends State<_OrderLineTile> {
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _costCtrl;

  @override
  void initState() {
    super.initState();
    _qtyCtrl = TextEditingController(text: widget.line.qty.toString());
    _costCtrl = TextEditingController(text: widget.line.unitCost.toString());
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _costCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lineTotal = widget.line.qty * widget.line.unitCost;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF0B0E14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF1E2430)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String>(
              initialValue: widget.line.itemId,
              dropdownColor: const Color(0xFF1A1E26),
              style: GoogleFonts.ibmPlexSansArabic(
                color: Colors.white,
                fontSize: 12,
              ),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                filled: true,
                fillColor: Color(0xFF141720),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                  borderSide: BorderSide.none,
                ),
              ),
              hint: const Text(
                'اختر صنف',
                style: TextStyle(color: Color(0xFF8A92A3), fontSize: 12),
              ),
              items: widget.items.map((item) {
                final id = (item['id'] ?? item['item_id']) as String;
                final unit = item['unit_code'] ?? item['unit'] ?? '';
                return DropdownMenuItem(
                  value: id,
                  child: Text(
                    '${item['name'] ?? ''} ($unit)',
                    style: const TextStyle(fontSize: 12),
                  ),
                );
              }).toList(),
              onChanged: (v) {
                if (v == null) return;
                final matched = widget.items.firstWhere(
                  (it) => (it['id'] ?? it['item_id']) == v,
                  orElse: () => {},
                );
                final avgCost =
                    (matched['avg_cost'] as num?)?.toDouble() ?? 0.0;
                setState(() {
                  widget.line.itemId = v;
                  if (widget.line.unitCost == 0 && avgCost > 0) {
                    widget.line.unitCost = avgCost;
                    _costCtrl.text = avgCost.toStringAsFixed(2);
                  }
                });
                widget.onChanged();
              },
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 80,
            child: TextFormField(
              controller: _qtyCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: GoogleFonts.spaceGrotesk(
                fontSize: 13,
                color: Colors.white,
              ),
              decoration: const InputDecoration(
                labelText: 'الكمية',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                filled: true,
                fillColor: Color(0xFF141720),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (v) {
                widget.line.qty = double.tryParse(v) ?? 1;
                widget.onChanged();
              },
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 96,
            child: TextFormField(
              controller: _costCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: GoogleFonts.spaceGrotesk(
                fontSize: 13,
                color: Colors.white,
              ),
              decoration: const InputDecoration(
                labelText: 'التكلفة',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                filled: true,
                fillColor: Color(0xFF141720),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (v) {
                widget.line.unitCost = double.tryParse(v) ?? 0;
                widget.onChanged();
              },
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 78,
            child: Text(
              lineTotal.toStringAsFixed(2),
              textAlign: TextAlign.left,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryContainer,
              ),
            ),
          ),
          if (widget.onRemove != null) ...[
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(
                Icons.remove_circle_outline_rounded,
                size: 18,
                color: Color(0xFFFF6B6B),
              ),
              onPressed: widget.onRemove,
            ),
          ],
        ],
      ),
    );
  }
}
