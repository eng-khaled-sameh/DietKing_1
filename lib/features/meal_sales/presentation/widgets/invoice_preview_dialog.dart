import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/local_db.dart';
import '../../../../core/models/invoice_data.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_dimens.dart';
import '../../../../core/utils/direct_print_helper.dart';
import '../../../../core/utils/payment_helper.dart';
import '../../../../cubits/session/session_cubit.dart';
import '../../../../cubits/sync/sync_cubit.dart';
import '../cubits/cart_cubit.dart';
import '../services/invoice_pdf_builder.dart';

enum _PaymentInputMode { none, cash, split }

/// Dialog معاينة الفاتورة — offline-first:
/// يدعم الدفع كاش (مع حاسبة الباقي أو الإنهاء المباشر)، الدفع شبكة، والدفع المشترك (كاش + شبكة).
/// عند إتمام الدفع تُحفظ الفاتورة محلياً أولاً ثم يُطبع رقمها المحلي فوراً.
class InvoicePreviewDialog extends StatefulWidget {
  final InvoiceData invoiceData;
  final CartState cartState;
  final SessionState sessionState;
  final VoidCallback onPaymentComplete;

  const InvoicePreviewDialog({
    super.key,
    required this.invoiceData,
    required this.cartState,
    required this.sessionState,
    required this.onPaymentComplete,
  });

  @override
  State<InvoicePreviewDialog> createState() => _InvoicePreviewDialogState();
}

class _InvoicePreviewDialogState extends State<InvoicePreviewDialog> {
  _PaymentInputMode _mode = _PaymentInputMode.none;

  String? _selectedPaymentMethod;
  double _lastCashAmount = 0.0;
  double _lastCardAmount = 0.0;
  double _lastPaidAmount = 0.0;
  double _lastChangeAmount = 0.0;

  bool _isPrintingPdf = false;
  bool _isSaving = false;
  String? _errorMessage;

  /// رقم الفاتورة المحلي المولَّد عند الحفظ
  String? _localInvoiceNumber;

  final _cashPaidCtrl = TextEditingController();
  final _cashPaidFocus = FocusNode();
  final _splitCashCtrl = TextEditingController();
  final _splitCardCtrl = TextEditingController();
  final _splitCashFocus = FocusNode();
  bool _updatingSplit = false;

  static final _decimalFormatter = FilteringTextInputFormatter.allow(
    RegExp(r'^\d*\.?\d{0,2}$'),
  );

  double get _grandTotal =>
      double.parse(widget.cartState.grandTotal.toStringAsFixed(2));

  double? get _parsedCashPaid {
    final txt = _cashPaidCtrl.text.trim().replaceAll(',', '.');
    if (txt.isEmpty) return null;
    return double.tryParse(txt);
  }

  double get _parsedSplitCash {
    final txt = _splitCashCtrl.text.trim().replaceAll(',', '.');
    return double.tryParse(txt) ?? 0.0;
  }

  double get _parsedSplitCard {
    final txt = _splitCardCtrl.text.trim().replaceAll(',', '.');
    return double.tryParse(txt) ?? 0.0;
  }

  bool get _canConfirmCash {
    if (_cashPaidCtrl.text.trim().isEmpty) return true;
    final paid = _parsedCashPaid;
    return paid != null && paid >= _grandTotal - 0.001;
  }

  bool get _canConfirmSplit {
    if (_grandTotal <= 0.01) return false;
    final c = _parsedSplitCash;
    final k = _parsedSplitCard;
    return c > 0.001 && k > 0.001 && ((c + k) - _grandTotal).abs() <= 0.005;
  }

  @override
  void dispose() {
    _cashPaidCtrl.dispose();
    _cashPaidFocus.dispose();
    _splitCashCtrl.dispose();
    _splitCardCtrl.dispose();
    _splitCashFocus.dispose();
    super.dispose();
  }

  void _enterCashMode() {
    setState(() {
      _errorMessage = null;
      _mode = _PaymentInputMode.cash;
      _cashPaidCtrl.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cashPaidFocus.requestFocus();
    });
  }

  void _enterSplitMode({double? initialCash}) {
    if (_grandTotal <= 0.01) return;
    final c = initialCash != null
        ? double.parse(initialCash.clamp(0.0, _grandTotal).toStringAsFixed(2))
        : double.parse((_grandTotal / 2).toStringAsFixed(2));
    final k = double.parse((_grandTotal - c).clamp(0.0, _grandTotal).toStringAsFixed(2));
    setState(() {
      _errorMessage = null;
      _mode = _PaymentInputMode.split;
      _updatingSplit = true;
      _splitCashCtrl.text = initialCash != null ? c.toStringAsFixed(2) : '';
      _splitCardCtrl.text = initialCash != null ? k.toStringAsFixed(2) : '';
      _updatingSplit = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _splitCashFocus.requestFocus();
    });
  }

  void _onSplitCashChanged(String raw) {
    if (_updatingSplit) return;
    _updatingSplit = true;
    final val = double.tryParse(raw.trim().replaceAll(',', '.'));
    if (raw.trim().isEmpty) {
      _splitCardCtrl.clear();
    } else if (val != null) {
      final rem = double.parse((_grandTotal - val).clamp(0.0, _grandTotal).toStringAsFixed(2));
      _splitCardCtrl.text = rem.toStringAsFixed(2);
    }
    _updatingSplit = false;
    setState(() {});
  }

  void _onSplitCardChanged(String raw) {
    if (_updatingSplit) return;
    _updatingSplit = true;
    final val = double.tryParse(raw.trim().replaceAll(',', '.'));
    if (raw.trim().isEmpty) {
      _splitCashCtrl.clear();
    } else if (val != null) {
      final rem = double.parse((_grandTotal - val).clamp(0.0, _grandTotal).toStringAsFixed(2));
      _splitCashCtrl.text = rem.toStringAsFixed(2);
    }
    _updatingSplit = false;
    setState(() {});
  }

  void _confirmCashPayment() {
    if (!_canConfirmCash) return;
    final entered = _parsedCashPaid;
    final paid = entered != null
        ? double.parse(entered.toStringAsFixed(2))
        : _grandTotal;
    final change = double.parse((paid - _grandTotal).clamp(0.0, double.infinity).toStringAsFixed(2));
    _handlePayment(
      paymentMethod: PaymentHelper.methodCash,
      cashAmount: _grandTotal,
      cardAmount: 0.0,
      paidAmount: paid,
      changeAmount: change,
    );
  }

  void _confirmCardPayment() {
    _handlePayment(
      paymentMethod: PaymentHelper.methodCard,
      cashAmount: 0.0,
      cardAmount: _grandTotal,
      paidAmount: _grandTotal,
      changeAmount: 0.0,
    );
  }

  void _confirmSplitPayment() {
    if (!_canConfirmSplit) return;
    final cash = double.parse(_parsedSplitCash.toStringAsFixed(2));
    final card = double.parse((_grandTotal - cash).toStringAsFixed(2));
    _handlePayment(
      paymentMethod: PaymentHelper.methodSplit,
      cashAmount: cash,
      cardAmount: card,
      paidAmount: _grandTotal,
      changeAmount: 0.0,
    );
  }

  // ── حفظ الفاتورة محلياً وطباعتها ─────────────────────────────────────────

  Future<void> _handlePayment({
    required String paymentMethod,
    required double cashAmount,
    required double cardAmount,
    required double paidAmount,
    required double changeAmount,
  }) async {
    if (_isSaving || _isPrintingPdf) return;

    setState(() {
      _selectedPaymentMethod = paymentMethod;
      _lastCashAmount = cashAmount;
      _lastCardAmount = cardAmount;
      _lastPaidAmount = paidAmount;
      _lastChangeAmount = changeAmount;
      _errorMessage = null;
      _isSaving = true;
    });

    try {
      final repo = LocalRecordsRepository();
      final session = widget.sessionState;
      final branchId = session.branchId;
      if (branchId == null) {
        throw StateError('لا يمكن إنشاء بيع بلا فرع');
      }
      final cart = widget.cartState;
      final now = DateTime.now();

      final localNumber = await repo.nextLocalNumber(
        session.branchCode.isNotEmpty ? session.branchCode : 'DK',
      );
      final clientId = generateUuidV4();

      final payload = <String, dynamic>{
        'client_id': clientId,
        'branch_id': branchId,
        'shift': session.shift,
        'payment_method': paymentMethod,
        'cash_amount': cashAmount,
        'card_amount': cardAmount,
        'paid_amount': paidAmount,
        'change_amount': changeAmount,
        'local_number': localNumber,
        'discount_amount': double.parse(cart.discountAmount.toStringAsFixed(2)),
        'discount_percent': cart.isDiscountPercentage
            ? double.parse(cart.discountValue.toStringAsFixed(2))
            : null,
        'vat_rate': cart.isVatPercentage
            ? double.parse(cart.vatValue.toStringAsFixed(2))
            : 0.0,
        'vat_amount': double.parse(cart.vatAmount.toStringAsFixed(2)),
        'total': _grandTotal,
        'session_id': session.sessionId,
        'sold_at': now.toUtc().toIso8601String(),
        'notes': null,
        'items': cart.lines
            .map(
              (l) => {
                'product_id': l.productId,
                if (l.variantId != null) 'variant_id': l.variantId,
                'product_name': l.name,
                'variant_label': l.variantLabel,
                'qty': l.quantity,
                'unit_price': l.isPackage
                    ? 0.0
                    : double.parse(l.unitPrice.toStringAsFixed(2)),
                'is_package': l.isPackage,
              },
            )
            .toList(),
      };

      final displayData = <String, dynamic>{
        'company_name': 'دايت كنج',
        'branch_name': session.branchName.isNotEmpty
            ? session.branchName
            : session.branchCode,
        'cashier_name': session.cashierName,
        'order_number': localNumber,
        'date_time': now.toIso8601String(),
        'payment_method': paymentMethod,
        'cash_amount': cashAmount,
        'card_amount': cardAmount,
        'paid_amount': paidAmount,
        'change_amount': changeAmount,
        'subtotal': cart.subtotal,
        'discount_amount': cart.discountAmount,
        'vat_amount': cart.vatAmount,
        'grand_total': _grandTotal,
        'items': cart.lines
            .map(
              (l) => {
                'name': l.variantLabel.isNotEmpty
                    ? '${l.name} (${l.variantLabel})'
                    : l.name,
                'quantity': l.quantity,
                'unit_price': l.isPackage ? 0.0 : l.unitPrice,
                'total_price': l.lineTotal,
              },
            )
            .toList(),
      };

      await repo.insert(
        LocalRecord(
          kind: 'sale',
          clientId: clientId,
          userId: session.userId,
          branchId: branchId,
          sessionId: session.sessionId,
          localNumber: localNumber,
          paymentMethod: paymentMethod,
          total: _grandTotal,
          payload: payload,
          displayData: displayData,
          status: 'pending',
          createdAt: now,
        ),
      );

      _localInvoiceNumber = localNumber;

      if (mounted) {
        try {
          await context.read<SyncCubit>().triggerSync(userId: session.userId);
        } catch (_) {}
      }

      if (mounted) {
        setState(() => _isSaving = false);
        await _printPdfAndClose(
          localNumber,
          paymentMethod,
          cashAmount: cashAmount,
          cardAmount: cardAmount,
          paidAmount: paidAmount,
          changeAmount: changeAmount,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = 'خطأ في حفظ الفاتورة: ${e.toString()}';
        });
      }
    }
  }

  Future<void> _printPdfAndClose(
    String invoiceNumber,
    String paymentMethod, {
    required double cashAmount,
    required double cardAmount,
    required double paidAmount,
    required double changeAmount,
  }) async {
    if (!mounted) return;
    setState(() => _isPrintingPdf = true);
    try {
      final invoiceToPrint = widget.invoiceData.copyWith(
        paymentMethod: paymentMethod,
        orderNumber: invoiceNumber,
        cashAmount: cashAmount,
        cardAmount: cardAmount,
        paidAmount: paidAmount,
        changeAmount: changeAmount,
      );

      final pdfBytes = await buildInvoicePdf(invoiceToPrint);

      await DirectPrintHelper.printPdf(
        pdfBytes: pdfBytes,
        documentName: 'DietKing_Invoice_$invoiceNumber',
        format: DirectPrintHelper.thermalRoll80,
      );

      if (mounted) {
        Navigator.of(context).pop();
        widget.onPaymentComplete();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isPrintingPdf = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('فشلت الطباعة: $e', textAlign: TextAlign.right),
            backgroundColor: Colors.orange,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.invoiceData;
    final displayNumber = _localInvoiceNumber ?? data.orderNumber;
    final maxDlgH =
        (MediaQuery.sizeOf(context).height * 0.90).clamp(440.0, 760.0);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        backgroundColor: AppColors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDimens.radiusLg),
          side: BorderSide(
            color: AppColors.outlineVariant.withValues(alpha: 0.3),
          ),
        ),
        child: Container(
          width: 520,
          constraints: BoxConstraints(maxHeight: maxDlgH),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Header ──────────────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.spaceLg,
                  vertical: AppDimens.spaceMd,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppColors.primaryContainer.withValues(alpha: 0.15),
                      AppColors.surfaceContainerLow,
                    ],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(AppDimens.radiusLg),
                    topRight: Radius.circular(AppDimens.radiusLg),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primaryContainer.withValues(
                          alpha: 0.2,
                        ),
                        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                      ),
                      child: const Icon(
                        Icons.receipt_long_rounded,
                        color: AppColors.primary,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: AppDimens.spaceSm),
                    Expanded(
                      child: Text(
                        'معاينة الفاتورة والدفع',
                        style: GoogleFonts.ibmPlexSansArabic(
                          fontSize: AppDimens.fontLg,
                          fontWeight: FontWeight.w700,
                          color: AppColors.onSurface,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _isSaving || _isPrintingPdf
                          ? null
                          : () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppColors.onSurfaceVariant,
                        size: 20,
                      ),
                      splashRadius: 18,
                    ),
                  ],
                ),
              ),

              // ── محتوى الفاتورة المرئي ─────────────────────────────────────
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.spaceLg,
                    vertical: AppDimens.spaceMd,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(AppDimens.spaceMd),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                      border: Border.all(
                        color: AppColors.outlineVariant.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Image.asset(
                            'assets/images/logo.png',
                            width: 54,
                            height: 54,
                            errorBuilder: (context, error, stackTrace) =>
                                const SizedBox(width: 54, height: 54),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Center(
                          child: Text(
                            data.companyName,
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: AppDimens.fontXxl,
                              fontWeight: FontWeight.w900,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                        Center(
                          child: Text(
                            data.branchName,
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: AppDimens.fontSm,
                              color: AppColors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(height: AppDimens.spaceSm),
                        _buildDivider(),
                        const SizedBox(height: AppDimens.spaceSm),

                        _buildInfoRow('رقم الطلب', displayNumber),
                        const SizedBox(height: 4),
                        _buildInfoRow(
                          'التاريخ',
                          '${data.dateTime.year}-${data.dateTime.month.toString().padLeft(2, '0')}-${data.dateTime.day.toString().padLeft(2, '0')}  ${data.dateTime.hour.toString().padLeft(2, '0')}:${data.dateTime.minute.toString().padLeft(2, '0')}',
                        ),
                        const SizedBox(height: 4),
                        _buildInfoRow('الكاشير', data.cashierName),
                        const SizedBox(height: AppDimens.spaceSm),
                        _buildDivider(),
                        const SizedBox(height: AppDimens.spaceSm),

                        Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: Text('الصنف', style: _headerStyle()),
                            ),
                            Expanded(
                              flex: 1,
                              child: Text(
                                'الكمية',
                                style: _headerStyle(),
                                textAlign: TextAlign.center,
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                'السعر',
                                style: _headerStyle(),
                                textAlign: TextAlign.left,
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                'الإجمالي',
                                style: _headerStyle(),
                                textAlign: TextAlign.left,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Divider(
                          height: 1,
                          color: AppColors.outlineVariant.withValues(
                            alpha: 0.3,
                          ),
                        ),
                        const SizedBox(height: 6),

                        ...data.items.map(
                          (item) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          item.name,
                                          style: GoogleFonts.ibmPlexSansArabic(
                                            fontSize: AppDimens.fontSm,
                                            color: AppColors.onSurface,
                                          ),
                                        ),
                                      ),
                                      if (item.isPackage) ...[
                                        const SizedBox(width: 5),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF33200A),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            border: Border.all(
                                              color: const Color(
                                                0xFFD97706,
                                              ).withValues(alpha: 0.5),
                                            ),
                                          ),
                                          child: Text(
                                            'باقة',
                                            style: GoogleFonts.ibmPlexSansArabic(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: const Color(0xFFD97706),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Expanded(
                                  flex: 1,
                                  child: Text(
                                    '${item.quantity}',
                                    style: GoogleFonts.ibmPlexSansArabic(
                                      fontSize: AppDimens.fontSm,
                                      color: AppColors.onSurface,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    item.unitPrice.toStringAsFixed(2),
                                    style: GoogleFonts.ibmPlexSansArabic(
                                      fontSize: AppDimens.fontSm,
                                      color: AppColors.onSurfaceVariant,
                                    ),
                                    textAlign: TextAlign.left,
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    item.totalPrice.toStringAsFixed(2),
                                    style: GoogleFonts.ibmPlexSansArabic(
                                      fontSize: AppDimens.fontSm,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.onSurface,
                                    ),
                                    textAlign: TextAlign.left,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        const SizedBox(height: AppDimens.spaceSm),
                        _buildDivider(),
                        const SizedBox(height: AppDimens.spaceSm),

                        if (data.discountAmount > 0) ...[
                          _buildTotalRow(
                            'الخصم',
                            data.discountAmount,
                            isNegative: true,
                          ),
                          const SizedBox(height: AppDimens.spaceSm),
                        ],

                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppDimens.spaceSm,
                            vertical: AppDimens.spaceSm,
                          ),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                AppColors.primaryContainer.withValues(
                                  alpha: 0.15,
                                ),
                                AppColors.primaryContainer.withValues(
                                  alpha: 0.05,
                                ),
                              ],
                              begin: Alignment.centerRight,
                              end: Alignment.centerLeft,
                            ),
                            borderRadius: BorderRadius.circular(
                              AppDimens.radiusSm,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'الإجمالي النهائي',
                                style: GoogleFonts.ibmPlexSansArabic(
                                  fontSize: AppDimens.fontMd + 1,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.onSurface,
                                ),
                              ),
                              Text(
                                '${_grandTotal.toStringAsFixed(2)} ر.س',
                                style: GoogleFonts.ibmPlexSansArabic(
                                  fontSize: AppDimens.fontXl,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: AppDimens.spaceMd),
                        _buildDivider(),
                        const SizedBox(height: AppDimens.spaceSm),

                        Center(
                          child: Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Icon(
                              Icons.qr_code_2_rounded,
                              size: 46,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Center(
                          child: Text(
                            'شكرًا لزيارتكم - دايت كنج',
                            style: GoogleFonts.ibmPlexSansArabic(
                              fontSize: AppDimens.fontXs,
                              fontWeight: FontWeight.w700,
                              color: AppColors.onSurfaceVariant.withValues(
                                alpha: 0.8,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // ── لوحة الدفع والإجراءات السفلية ───────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.spaceLg,
                  vertical: AppDimens.spaceMd,
                ),
                decoration: const BoxDecoration(
                  color: AppColors.surfaceContainer,
                  borderRadius: BorderRadius.only(
                    bottomLeft: Radius.circular(AppDimens.radiusLg),
                    bottomRight: Radius.circular(AppDimens.radiusLg),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_errorMessage != null) ...[
                      Text(
                        _errorMessage!,
                        style: GoogleFonts.ibmPlexSansArabic(
                          fontSize: AppDimens.fontSm,
                          fontWeight: FontWeight.w700,
                          color: Colors.redAccent,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: AppDimens.spaceSm),
                    ],
                    _buildBottomContent(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomContent() {
    if (_errorMessage != null) {
      return Row(
        children: [
          Expanded(
            child: _backButton(
              label: 'رجوع',
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          const SizedBox(width: AppDimens.spaceMd),
          Expanded(
            flex: 2,
            child: SizedBox(
              height: 46,
              child: ElevatedButton.icon(
                onPressed: _isSaving || _isPrintingPdf
                    ? null
                    : () => _handlePayment(
                          paymentMethod:
                              _selectedPaymentMethod ?? PaymentHelper.methodCash,
                          cashAmount: _lastCashAmount,
                          cardAmount: _lastCardAmount,
                          paidAmount: _lastPaidAmount,
                          changeAmount: _lastChangeAmount,
                        ),
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.refresh_rounded, size: 20),
                label: Text(
                  'إعادة المحاولة',
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: AppDimens.fontMd + 1,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange.shade600,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    switch (_mode) {
      case _PaymentInputMode.none:
        return _buildModeSelectionRow();
      case _PaymentInputMode.cash:
        return _buildCashPanel();
      case _PaymentInputMode.split:
        return _buildSplitPanel();
    }
  }

  Widget _buildModeSelectionRow() {
    final busy = _isSaving || _isPrintingPdf;
    final canSplit = _grandTotal > 0.01;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            // ── زر كاش ────────────────────────────────────────────────────────
            Expanded(
              child: SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: busy ? null : _enterCashMode,
                  icon: _isSaving &&
                          _selectedPaymentMethod == PaymentHelper.methodCash
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.payments_outlined, size: 20),
                  label: Text(
                    'كاش',
                    style: GoogleFonts.ibmPlexSansArabic(
                      fontSize: AppDimens.fontMd + 1,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade600,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppDimens.spaceSm),

            // ── زر شبكة ────────────────────────────────────────────────────────
            Expanded(
              child: SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: busy ? null : _confirmCardPayment,
                  icon: _isSaving &&
                          _selectedPaymentMethod == PaymentHelper.methodCard
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.onPrimary,
                          ),
                        )
                      : const Icon(Icons.credit_card_rounded, size: 20),
                  label: Text(
                    'شبكة',
                    style: GoogleFonts.ibmPlexSansArabic(
                      fontSize: AppDimens.fontMd + 1,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryContainer,
                    foregroundColor: AppColors.onPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppDimens.spaceSm),

            // ── زر دفع مشترك (كاش + شبكة) ────────────────────────────────────
            Expanded(
              child: SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: (busy || !canSplit) ? null : () => _enterSplitMode(),
                  icon: const Icon(Icons.call_split_rounded, size: 18),
                  label: Text(
                    'كاش + شبكة',
                    style: GoogleFonts.ibmPlexSansArabic(
                      fontSize: AppDimens.fontSm + 1,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFF1E293B),
                    disabledForegroundColor: Colors.white38,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppDimens.spaceSm),
        SizedBox(
          width: double.infinity,
          height: 38,
          child: _backButton(
            label: 'رجوع للتعديل',
            onTap: busy ? null : () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }

  Widget _buildCashPanel() {
    final busy = _isSaving || _isPrintingPdf;
    final rawEmpty = _cashPaidCtrl.text.trim().isEmpty;
    final paid = _parsedCashPaid;
    final change = paid != null ? (paid - _grandTotal) : 0.0;
    final isShort = !rawEmpty && paid != null && paid < _grandTotal - 0.001;
    final remainingForCard = isShort ? (_grandTotal - paid) : 0.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                const Icon(Icons.payments_rounded, color: Colors.greenAccent, size: 18),
                const SizedBox(width: 6),
                Text(
                  'الدفع كاش (حساب الباقي للعميل)',
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: AppDimens.fontSm + 1,
                    fontWeight: FontWeight.w700,
                    color: AppColors.onSurface,
                  ),
                ),
              ],
            ),
            Text(
              'المطلوب: ${_grandTotal.toStringAsFixed(2)} ر.س',
              style: GoogleFonts.spaceGrotesk(
                fontSize: AppDimens.fontSm + 1,
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // ── حقل إدخال المبلغ المدفوع من العميل ──────────────────────────────
        TextField(
          controller: _cashPaidCtrl,
          focusNode: _cashPaidFocus,
          enabled: !busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [_decimalFormatter],
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _confirmCashPayment(),
          style: GoogleFonts.spaceGrotesk(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
          decoration: InputDecoration(
            hintText: 'أدخل المبلغ المستلم (أو اضغط إنهاء مباشرة)',
            hintStyle: GoogleFonts.ibmPlexSansArabic(
              fontSize: 12,
              color: AppColors.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            filled: true,
            fillColor: AppColors.surfaceContainerLowest,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 11,
            ),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'ر.س',
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 13,
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
                if (!rawEmpty)
                  IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 16),
                    color: AppColors.onSurfaceVariant,
                    onPressed: () {
                      _cashPaidCtrl.clear();
                      setState(() {});
                    },
                  )
                else
                  const SizedBox(width: 10),
              ],
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppDimens.radiusMd),
              borderSide: BorderSide(
                color: Colors.green.shade600.withValues(alpha: 0.5),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppDimens.radiusMd),
              borderSide: BorderSide(color: Colors.green.shade500, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 8),

        // ── أزرار الفئات النقدية السريعة ──────────────────────────────────────
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _quickChip(
              label: 'المبلغ بالضبط',
              onTap: () {
                _cashPaidCtrl.text = _grandTotal.toStringAsFixed(2);
                setState(() {});
              },
            ),
            for (final amt in [20, 50, 100, 200, 500])
              if (amt >= _grandTotal || _grandTotal > 100)
                _quickChip(
                  label: '$amt',
                  onTap: () {
                    _cashPaidCtrl.text = amt.toString();
                    setState(() {});
                  },
                ),
          ],
        ),
        const SizedBox(height: 10),

        // ── عرض الباقي للعميل مباشرة ─────────────────────────────────────────
        if (rawEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppDimens.radiusSm),
              border: Border.all(color: Colors.green.withValues(alpha: 0.25)),
            ),
            child: Text(
              'سيتم إنهاء الفاتورة كاش بالمبلغ الكامل (${_grandTotal.toStringAsFixed(2)} ر.س)',
              textAlign: TextAlign.center,
              style: GoogleFonts.ibmPlexSansArabic(
                fontSize: 12,
                color: Colors.greenAccent.shade200,
              ),
            ),
          )
        else if (paid == null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppDimens.radiusSm),
            ),
            child: Text(
              'يرجى إدخال رقم صحيح',
              textAlign: TextAlign.center,
              style: GoogleFonts.ibmPlexSansArabic(
                fontSize: 12,
                color: Colors.redAccent,
              ),
            ),
          )
        else if (isShort)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppDimens.radiusSm),
              border: Border.all(color: Colors.orange.withValues(alpha: 0.35)),
            ),
            child: Column(
              children: [
                Text(
                  'المبلغ أقل من قيمة الفاتورة — متبقي ${remainingForCard.toStringAsFixed(2)} ر.س',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.orangeAccent,
                  ),
                ),
                if (paid > 0.01) ...[
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 30,
                    child: OutlinedButton.icon(
                      onPressed: () => _enterSplitMode(initialCash: paid),
                      icon: const Icon(Icons.call_split_rounded, size: 14),
                      label: Text(
                        'دفع ${paid.toStringAsFixed(2)} كاش + ${remainingForCard.toStringAsFixed(2)} شبكة',
                        style: GoogleFonts.ibmPlexSansArabic(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF38BDF8),
                        side: const BorderSide(color: Color(0xFF0284C7)),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(AppDimens.radiusSm),
              border: Border.all(color: Colors.green.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'العميل له (الباقي):',
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Colors.greenAccent.shade100,
                  ),
                ),
                Text(
                  '${change.clamp(0.0, double.infinity).toStringAsFixed(2)} ر.س',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: Colors.greenAccent,
                  ),
                ),
              ],
            ),
          ),

        const SizedBox(height: 12),

        // ── أزرار التأكيد والرجوع ────────────────────────────────────────────
        Row(
          children: [
            Expanded(
              child: _backButton(
                label: 'تغيير الطريقة',
                onTap: busy
                    ? null
                    : () => setState(() => _mode = _PaymentInputMode.none),
              ),
            ),
            const SizedBox(width: AppDimens.spaceMd),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: (busy || !_canConfirmCash) ? null : _confirmCashPayment,
                  icon: _isSaving || _isPrintingPdf
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_rounded, size: 20),
                  label: Text(
                    'إنهاء وطباعة',
                    style: GoogleFonts.ibmPlexSansArabic(
                      fontSize: AppDimens.fontMd + 1,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade600,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.green.shade900.withValues(alpha: 0.4),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSplitPanel() {
    final busy = _isSaving || _isPrintingPdf;
    final cash = _parsedSplitCash;
    final card = _parsedSplitCard;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.call_split_rounded,
                  color: Color(0xFF38BDF8),
                  size: 18,
                ),
                const SizedBox(width: 6),
                Text(
                  'دفع مشترك (كاش + شبكة)',
                  style: GoogleFonts.ibmPlexSansArabic(
                    fontSize: AppDimens.fontSm + 1,
                    fontWeight: FontWeight.w700,
                    color: AppColors.onSurface,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          final half = double.parse((_grandTotal / 2).toStringAsFixed(2));
                          final rest = double.parse((_grandTotal - half).toStringAsFixed(2));
                          _updatingSplit = true;
                          _splitCashCtrl.text = half.toStringAsFixed(2);
                          _splitCardCtrl.text = rest.toStringAsFixed(2);
                          _updatingSplit = false;
                          setState(() {});
                        },
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF38BDF8),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 26),
                  ),
                  child: Text(
                    'نصف / نصف',
                    style: GoogleFonts.ibmPlexSansArabic(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'الإجمالي: ${_grandTotal.toStringAsFixed(2)} ر.س',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: AppDimens.fontSm + 1,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),

        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _splitCashCtrl,
                focusNode: _splitCashFocus,
                enabled: !busy,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [_decimalFormatter],
                onChanged: _onSplitCashChanged,
                onSubmitted: (_) => _confirmSplitPayment(),
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Colors.greenAccent,
                ),
                decoration: InputDecoration(
                  labelText: 'المبلغ كاش',
                  labelStyle: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 12,
                    color: Colors.greenAccent.shade100,
                  ),
                  hintText: '0.00',
                  suffixText: 'ر.س',
                  filled: true,
                  fillColor: AppColors.surfaceContainerLowest,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    borderSide: const BorderSide(color: Colors.greenAccent, width: 1.5),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppDimens.spaceSm),
            Expanded(
              child: TextField(
                controller: _splitCardCtrl,
                enabled: !busy,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [_decimalFormatter],
                onChanged: _onSplitCardChanged,
                onSubmitted: (_) => _confirmSplitPayment(),
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF38BDF8),
                ),
                decoration: InputDecoration(
                  labelText: 'المبلغ شبكة (فيزا)',
                  labelStyle: GoogleFonts.ibmPlexSansArabic(
                    fontSize: 12,
                    color: const Color(0xFF7DD3FC),
                  ),
                  hintText: '0.00',
                  suffixText: 'ر.س',
                  filled: true,
                  fillColor: AppColors.surfaceContainerLowest,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    borderSide: const BorderSide(color: Color(0xFF38BDF8), width: 1.5),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: _canConfirmSplit
                ? const Color(0xFF0284C7).withValues(alpha: 0.14)
                : Colors.orange.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(AppDimens.radiusSm),
            border: Border.all(
              color: _canConfirmSplit
                  ? const Color(0xFF0284C7).withValues(alpha: 0.45)
                  : Colors.orange.withValues(alpha: 0.35),
            ),
          ),
          child: Text(
            _canConfirmSplit
                ? 'كاش: ${cash.toStringAsFixed(2)} ر.س  +  شبكة: ${card.toStringAsFixed(2)} ر.س  =  ${_grandTotal.toStringAsFixed(2)} ر.س'
                : 'أدخل مبلغ الكاش أو الشبكة (كل جزء > 0 والمجموع ${_grandTotal.toStringAsFixed(2)} ر.س)',
            textAlign: TextAlign.center,
            style: GoogleFonts.ibmPlexSansArabic(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _canConfirmSplit
                  ? const Color(0xFF7DD3FC)
                  : Colors.orangeAccent,
            ),
          ),
        ),
        const SizedBox(height: 12),

        Row(
          children: [
            Expanded(
              child: _backButton(
                label: 'تغيير الطريقة',
                onTap: busy
                    ? null
                    : () => setState(() => _mode = _PaymentInputMode.none),
              ),
            ),
            const SizedBox(width: AppDimens.spaceMd),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: (busy || !_canConfirmSplit)
                      ? null
                      : _confirmSplitPayment,
                  icon: _isSaving || _isPrintingPdf
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_rounded, size: 20),
                  label: Text(
                    'تأكيد الدفع والطباعة',
                    style: GoogleFonts.ibmPlexSansArabic(
                      fontSize: AppDimens.fontMd + 1,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFF1E293B),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _quickChip({required String label, required VoidCallback onTap}) {
    return InkWell(
      onTap: (_isSaving || _isPrintingPdf) ? null : onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: AppColors.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.ibmPlexSansArabic(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: AppColors.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _backButton({required String label, VoidCallback? onTap}) {
    return SizedBox(
      height: 44,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: const Icon(Icons.arrow_back_rounded, size: 17),
        label: Text(
          label,
          style: GoogleFonts.ibmPlexSansArabic(
            fontSize: AppDimens.fontSm + 1,
            fontWeight: FontWeight.w600,
          ),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.onSurfaceVariant,
          backgroundColor: AppColors.surfaceContainer,
          side: BorderSide(
            color: AppColors.outlineVariant.withValues(alpha: 0.5),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          ),
        ),
      ),
    );
  }

  // ── Helpers ──────────────────────────────────────────────────────────────────

  TextStyle _headerStyle() => GoogleFonts.ibmPlexSansArabic(
    fontSize: AppDimens.fontXs,
    fontWeight: FontWeight.w700,
    color: AppColors.onSurfaceVariant,
  );

  Widget _buildDivider() => Container(
    height: 1,
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(
          color: AppColors.outlineVariant.withValues(alpha: 0.25),
          width: 1,
          style: BorderStyle.solid,
        ),
      ),
    ),
  );

  Widget _buildInfoRow(String label, String value) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(
        label,
        style: GoogleFonts.ibmPlexSansArabic(
          fontSize: AppDimens.fontXs,
          color: AppColors.onSurfaceVariant,
        ),
      ),
      Text(
        value,
        style: GoogleFonts.ibmPlexSansArabic(
          fontSize: AppDimens.fontXs,
          fontWeight: FontWeight.w600,
          color: AppColors.onSurface,
        ),
      ),
    ],
  );

  Widget _buildTotalRow(
    String label,
    double amount, {
    bool isNegative = false,
  }) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(
        label,
        style: GoogleFonts.ibmPlexSansArabic(
          fontSize: AppDimens.fontSm,
          color: AppColors.onSurface,
        ),
      ),
      Text(
        '${isNegative && amount > 0 ? '-' : ''}${amount.toStringAsFixed(2)} ر.س',
        style: GoogleFonts.ibmPlexSansArabic(
          fontSize: AppDimens.fontSm,
          fontWeight: FontWeight.w600,
          color: isNegative && amount > 0
              ? Colors.redAccent
              : AppColors.onSurface,
        ),
      ),
    ],
  );
}
