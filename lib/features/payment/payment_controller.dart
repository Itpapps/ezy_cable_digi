import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../collections/data/pay_later_repository.dart';
import '../../core/data/customer.dart';
import '../../core/data/payment.dart';
import '../../core/services/notification_service.dart';
import '../../core/services/error_handler_service.dart';
import '../../core/services/session_service.dart';
import 'data/pending_amount_repository.dart';
import 'data/make_payment_repository.dart';

// ── Android amount boxes (CustomerMgmt_MakePayment_Fragment :441-442) ───────
// The STB and broadband amount boxes take digits and one ".", at most 2
// decimals and at most 7 characters including the dot (LengthFilter(7) +
// DecimalDigitsInputFilter(2) + android:digits="1234567890.").

/// Android's `"" + amount` text (Java Double.toString) of an amount kept to
/// 2 decimals: 11699.0 → "11699.0", 1169.99 → "1169.99", 1170.0 → "1170.0".
String androidAmountText(double v) =>
    double.parse(v.toStringAsFixed(2)).toString();

/// The text Android puts in an amount box: [androidAmountText] cut to the
/// box's 7 characters — Android's LengthFilter(7) also applies to setText,
/// so a due of 11699.99 is filled in as "11699.9".
String amountBoxText(double v) {
  final s = androidAmountText(v);
  return s.length > 7 ? s.substring(0, 7) : s;
}

/// Input rule of the STB and broadband amount boxes (see above). Like
/// Android's filters it never blocks a pure deletion — e.g. clearing a
/// negative due that the discount box filled in.
final List<TextInputFormatter> amountInputFormatters = [
  LengthLimitingTextInputFormatter(7),
  TextInputFormatter.withFunction((oldValue, newValue) =>
      RegExp(r'^\d*\.?\d{0,2}$').hasMatch(newValue.text) ||
              _isDeletion(oldValue.text, newValue.text)
          ? newValue
          : oldValue),
];

/// True when [after] is [before] with one run of characters removed.
bool _isDeletion(String before, String after) {
  if (after.length >= before.length) return false;
  var i = 0;
  while (i < after.length && before.codeUnitAt(i) == after.codeUnitAt(i)) {
    i++;
  }
  return before.substring(i + before.length - after.length) ==
      after.substring(i);
}

/// R1: the server answered makePayments with a non-zero statusCode (payment
/// NOT made). Carries Android's statusCode/statusMessage so the screen can
/// show Android's per-status message (CustomerMgmt_MakePayment_Fragment
/// :2348-2367) instead of a raw "Exception: …" text.
class PaymentRejectedException implements Exception {
  final int statusCode;
  final String statusMessage;
  const PaymentRejectedException(this.statusCode, this.statusMessage);

  @override
  String toString() => 'PaymentRejected($statusCode): $statusMessage';
}

// ─────────────────────────────────────────────────────────────────────────────
// PaymentController — ChangeNotifier for PaymentOptionsScreen
// Owns all mutable state: method, fields, loading flag, date.
// Screens use ListenableBuilder to rebuild when notifyListeners() is called.
// ─────────────────────────────────────────────────────────────────────────────
class PaymentController extends ChangeNotifier {
  final Customer customer;

  PaymentController({required this.customer}) {
    // SMS checkbox default mirrors Android: pre-checked when the dealer's
    // send_sms config == 1 (CustomerMgmt_MakePayment_Fragment :459-461).
    _sendSms = SessionService.instance.sendSms == 1;
  }

  // ── TextEditingControllers ──────────────────────────────────────────────────
  final amountCtrl    = TextEditingController();
  final discountCtrl  = TextEditingController();
  final remarksCtrl   = TextEditingController();
  final mobileCtrl    = TextEditingController();
  final chequeNoCtrl  = TextEditingController();
  final bankNameCtrl  = TextEditingController();
  final branchCtrl    = TextEditingController();
  final broadbandAmountCtrl = TextEditingController(); // broadband leg

  // ── State fields ────────────────────────────────────────────────────────────
  String    _paymentMethod    = 'cash';
  bool      _sendSms          = false;
  DateTime? _instrumentDate;
  bool      _isStoring        = false;
  bool      _isForRenewal     = false; // broadband renewal checkbox

  // Payment GPS — Android parity (GPSTracker last-known + 0.0 fallback). Captured
  // once at screen open, off the pay path; stays '0.0' unless a cached fix is
  // safely obtained. Sent as audit metadata; never gates payment.
  String    _latitude         = '0.0';
  String    _longitude        = '0.0';

  // gpa — live pending amount fetched when the payment screen opens
  double  pendingAmount  = 0;
  bool    pendingLoading = false;
  String? pendingError;
  // A3: last gpa outcome — 0 ok · the server's statusCode · -1 no reply
  // (transport failure, Android's null response).
  int     pendingStatus = 0;
  // A-B8: true once gpa answered with status 0 (Android only then sets the
  // PAY LATER visibility; before that / on failure the button stays visible).
  bool    pendingLoaded = false;
  int     _billingId     = 0; // bill to settle (from gpa) — sent to mpay
  double  _dueAmount     = 0; // due_amount (from gpa) — sent to mpay (= cable leg)
  String? discountError;      // set when discount > due (mirrors Android toast)
  double  cablePending   = 0; // STB/cable leg (from gpa) — the STB amount + due
  double  broadcasterPending = 0; // broadband pending (from gpa; 0 for STB)
  double  lastPaidAmount = 0; // Android last_paid_amount (from gpa) — the REAL
                              // "last paid", NOT the pending/bill amount.
  int     paymentsCount = 0;   // A4: gpa payments_count (current month)
  int     adjustmentCount = 0; // A4: gpa adjustment_count (current month)
  MakePaymentResult? lastResult;  // last successful mpay response (for receipt)

  String    get paymentMethod   => _paymentMethod;
  bool      get sendSms         => _sendSms;
  DateTime? get instrumentDate  => _instrumentDate;
  bool      get isStoring       => _isStoring;

  void setPaymentMethod(String v) {
    if (_paymentMethod == v) return;
    _paymentMethod = v;
    notifyListeners();
  }

  void setSendSms(bool v) {
    _sendSms = v;
    notifyListeners();
  }

  bool get isForRenewal => _isForRenewal;
  void setIsForRenewal(bool v) {
    _isForRenewal = v;
    notifyListeners();
  }

  void setInstrumentDate(DateTime? d) {
    _instrumentDate = d;
    notifyListeners();
  }

  void _setStoring(bool v) {
    _isStoring = v;
    notifyListeners();
  }

  /// Back on the Payment screen after a successful payment. Android clears the
  /// discount (:2346) and its GetPendingAmount refills the amount and clears
  /// remarks/mobile (:1500-1508). The amount boxes are cleared first so only
  /// the fresh due from [loadPendingAmount] is shown — never the paid amount.
  void resetAfterPayment() {
    amountCtrl.clear();
    broadbandAmountCtrl.clear();
    discountCtrl.clear();
    remarksCtrl.clear();
    mobileCtrl.clear();
    notifyListeners();
  }

  /// Payment GPS — Android parity (GPSTracker.getLastKnownLocation + 0.0
  /// fallback, CustomerMgmt_MakePayment_Fragment :339-348). Captured ONCE when
  /// the payment screen opens, fire-and-forget, OFF the pay path. Uses
  /// last-known location only (never waits for a fresh fix, so it cannot hang);
  /// ANY failure/denial/null leaves the Android-default '0.0'/'0.0'. `pay()`
  /// never awaits this → it cannot delay or fail a payment.
  Future<void> captureLocation() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return; // Android swallows the SecurityException → 0.0
      }
      final pos = await Geolocator.getLastKnownPosition();
      if (pos != null) {
        _latitude = pos.latitude.toString();
        _longitude = pos.longitude.toString();
      }
    } catch (e, s) {
      // Android: try/catch → printStackTrace → keeps 0.0. Never throws.
      ErrorHandlerService.recordError(e, s,
          reason: 'PaymentController.captureLocation');
    }
  }

  // A1 / Android CustomerMgmt_MakePayment_Fragment :245 + :1945-1951: the
  // mobile-network state is read when the payment screen opens; makePayments
  // then waits 100 s if mobile data is connected, otherwise 200 s. Default
  // 200 s = Android's branch when the mobile state is not connected.
  Duration _payTimeout = const Duration(seconds: 200);

  /// A1: called once at screen open (like [captureLocation]); never throws,
  /// never blocks the pay path. Any failure keeps the 200 s default.
  Future<void> capturePaymentTimeout() async {
    try {
      final conn = await Connectivity()
          .checkConnectivity()
          .timeout(const Duration(seconds: 3));
      _payTimeout = conn.contains(ConnectivityResult.mobile)
          ? const Duration(seconds: 100)
          : const Duration(seconds: 200);
    } catch (e, s) {
      ErrorHandlerService.recordError(e, s,
          reason: 'PaymentController.capturePaymentTimeout');
    }
  }

  /// gpa: fetch the live pending amount and prefill the amount field.
  /// altCustomerId = the customer's customer_id (stored in lcoCustomerId).
  Future<void> loadPendingAmount() async {
    pendingLoading = true;
    pendingError = null;
    pendingStatus = 0;
    notifyListeners();
    try {
      final id = int.tryParse(customer.lcoCustomerId) ?? 0;
      final result = await PendingAmountRepository.instance.fetch(id);
      if (result.statusCode == 0) {
        // `pendingAmount` = overall total (cable + broadcaster) — display only.
        pendingAmount = result.pendingAmount;
        // STB/cable leg is what Android prefills into the amount box and sends as
        // due_amount (CustomerMgmt_MakePayment_Fragment :1487/:1829). For STB-only
        // customers cable == overall total, so this is a no-op for them.
        // A-B4 / Android :1485-1497: the dealer's amount rounding is applied
        // to both dues BEFORE prefill, due_amount and every comparison.
        final round = SessionService.instance.applyAmountRound;
        cablePending = round(result.cablePendingAmount);
        _dueAmount = cablePending;          // due_amount for mpay (STB leg)
        _billingId = result.billingId;      // billingId for mpay (from gpa)
        broadcasterPending =
            round(result.broadcasterPendingAmount); // broadband pending
        lastPaidAmount = result.lastPaidAmount; // Android last_paid_amount
        paymentsCount = result.paymentsCount;     // A4: confirm popup
        adjustmentCount = result.adjustmentCount; // A4: confirm popup
        // Android parity (CustomerMgmt_MakePayment_Fragment :1500-1507): prefill the
        // STB amount box with the pending only when it is positive; a zero/negative
        // pending (customer credit/advance) prefills "0", exactly like Android's
        // `if (pendingAmount > 0) et_amount.setText(...) else et_amount.setText("0")`,
        // in Android's number text, cut to the box's 7 characters.
        amountCtrl.text = cablePending > 0 ? amountBoxText(cablePending) : '0';
        // A-B7 / Android :1510: nothing pending → the SMS box is unticked
        // (a positive pending keeps the dealer default, like Android).
        if (cablePending <= 0) _sendSms = false;
        pendingLoaded = true; // A-B8
        // Android prefills the broadband field only when there is a broadband due.
        if (broadcasterPending > 0) {
          broadbandAmountCtrl.text = amountBoxText(broadcasterPending);
        }
        _applyScheme(result.scheme); // A-B3 (Android viewUpdating)
      } else {
        pendingError = result.statusMessage;
        pendingStatus = result.statusCode; // A3
      }
    } catch (e, s) {
      pendingError = 'Failed to load pending amount';
      pendingStatus = -1; // A3: no server reply
      ErrorHandlerService.recordError(e, s,
          reason: 'PaymentController.loadPendingAmount');
    } finally {
      pendingLoading = false;
      notifyListeners();
    }
  }

  /// Whether the discount field is offered. A-B2 / Android :549-551: role
  /// permission `customer_discount == "1"` AND `enable_payment_discount == 1`.
  bool get discountEnabled =>
      SessionService.instance.enablePaymentDiscount == 1 &&
      SessionService.instance.customerDiscount;

  /// A-B8 / Android CustomerMgmt_MakePayment_Fragment :1500-1511 (button
  /// visible by default in custmgmt_makepayment.xml): after a successful gpa,
  /// PAY LATER shows only when the cable pending is above 0 — so STB-only and
  /// combined STB & Broadband customers with a cable due get it; broadband-only
  /// (cable pending 0) and zero-pending customers don't.
  bool get showPayLater => !pendingLoaded || cablePending > 0;

  /// Broadband customer? Android's master switch is "broadband account id
  /// non-empty" (set for customer_type 1 and 2). Empty → STB-only.
  bool get isBroadbandCustomer => customer.broadbandUserId.trim().isNotEmpty;

  /// BroadBand-ONLY (customer_type == 1). Android disables the STB amount +
  /// discount fields for these (CustomerMgmt_MakePayment_Fragment :303-310).
  bool get isBroadbandOnly =>
      isBroadbandCustomer && customer.customerType.trim() == '1';

  /// STB amount lock: only when a discount/penalty scheme is applied (A-B3).
  /// Native's code also freezes `et_amount` for LCO-deposit dealers
  /// (useLcoDeposit==1, viewUpdating :1638/1664/1709), but on device that line
  /// is never reached: `disc_pen_chk` is null in custmgmt_makepayment.xml, so
  /// viewUpdating throws at its first line and the amount stays editable.
  /// Flutter matches that real native behaviour (LCO deposit does not lock).
  bool get amountLocked => schemeApplied; // A-B3

  // ── A-B3: billing-scheme discount / penalty (Android viewUpdating) ─────────
  PendingScheme scheme = const PendingScheme();
  String schemeFrom = '0';  // 'D' discount · 'P' penalty · '0' none
  String schemeMode = '0';  // 'A' automatic · 'M' manual (checkbox)
  bool schemeApplied = false; // amount = total after discount/penalty, locked
  String discountPenaltyFlag = '0000'; // sent as discount_penalty_flag

  bool get schemeVisible =>
      (schemeFrom == 'D' || schemeFrom == 'P') &&
      (schemeMode == 'A' || schemeMode == 'M');
  bool get schemeIsDiscount => schemeFrom == 'D';
  double get schemeAmount =>
      schemeIsDiscount ? scheme.discountAmount : scheme.penaltyAmount;
  double get schemeTotal =>
      schemeIsDiscount ? scheme.totalAfterDiscount : scheme.totalAfterPenalty;
  /// Android disc_pen_chk text.
  String get schemeCheckLabel => schemeIsDiscount
      ? (schemeMode == 'A' ? 'Discount Applied' : 'Apply Discount')
      : (schemeMode == 'A' ? 'Penalty Applied' : 'Apply Penalty');
  /// Android dis_pen_tv text (shown with the amount while applied).
  String get schemeAppliedLabel =>
      schemeIsDiscount ? 'Discount Applied' : 'Penalty Applied';

  /// A-B3 / Android :1576-1606: pick the scheme whose dates contain today
  /// (server current_date), discount first, then penalty.
  void _applyScheme(PendingScheme s) {
    scheme = s;
    schemeFrom = '0';
    schemeMode = '0';
    schemeApplied = false;
    discountPenaltyFlag = '0000';
    final today = _schemeToday();
    DateTime? ymd(String v) => v.length >= 10 ? DateTime.tryParse(v.substring(0, 10)) : null;
    bool has(String a, String b) => a.length > 1 && b.length > 1;
    bool inRange(String a, String b) {
      final st = ymd(a), en = ymd(b);
      return st != null && en != null && !today.isBefore(st) && !today.isAfter(en);
    }
    final f = s.flag;
    if (has(s.discountStart, s.discountEnd)) {
      if (inRange(s.discountStart, s.discountEnd)) {
        schemeFrom = f[0].toUpperCase();
        schemeMode = f[1].toUpperCase();
      } else if (has(s.penaltyStart, s.penaltyEnd) &&
          inRange(s.penaltyStart, s.penaltyEnd)) {
        schemeFrom = f[2].toUpperCase();
        schemeMode = f[3].toUpperCase();
      }
    } else if (has(s.penaltyStart, s.penaltyEnd) &&
        inRange(s.penaltyStart, s.penaltyEnd)) {
      schemeFrom = f[2].toUpperCase();
      schemeMode = f[3].toUpperCase();
    }
    if (!schemeVisible) {
      schemeFrom = '0';
      schemeMode = '0';
      return;
    }
    // Automatic: applied at once and the checkbox is fixed (Android "A").
    if (schemeMode == 'A') setSchemeApplied(true);
  }

  /// Android LoginActivity.current_date (dd-MM-yyyy); the device date if absent.
  DateTime _schemeToday() {
    final p = SessionService.instance.serverCurrentDate.trim().split('-');
    if (p.length == 3) {
      final d = int.tryParse(p[0]), m = int.tryParse(p[1]), y = int.tryParse(p[2]);
      if (d != null && m != null && y != null && y > 31) return DateTime(y, m, d);
    }
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  /// A-B3 / Android disc_pen_chk: applied → amount = total after the
  /// discount/penalty, locked, flag DA00/DM00/00PA/00PM; not applied → the
  /// pending amount again, editable, flag 0000.
  void setSchemeApplied(bool on) {
    if (!schemeVisible) return;
    schemeApplied = on;
    if (on) {
      amountCtrl.text = amountBoxText(schemeTotal);
      discountPenaltyFlag = schemeIsDiscount
          ? (schemeMode == 'A' ? 'DA00' : 'DM00')
          : (schemeMode == 'A' ? '00PA' : '00PM');
    } else {
      amountCtrl.text = cablePending > 0 ? amountBoxText(cablePending) : '0';
      discountPenaltyFlag = '0000';
    }
    notifyListeners();
  }

  /// Mirrors Android's discount TextWatcher (CustomerMgmt_MakePayment_Fragment
  /// afterTextChanged :607–639): the collector types the DISCOUNT and the amount
  /// field auto-updates to `due − discount`.
  /// - Discount > due → clamp amount to full due (Android :622).
  /// - Discount > (due × max% ÷ 100) → warn but still apply (Android :623–630):
  ///   the cap is a warning client-side; the server is the final authority.
  void onDiscountChanged() {
    final due = cablePending; // discount applies to the STB/cable leg (Android)
    final raw = discountCtrl.text.trim();
    final discount =
        (raw.isEmpty || raw == '.') ? 0.0 : (double.tryParse(raw) ?? 0.0);
    if (due < discount) {
      discountError = 'Discount should not exceed amount';
      amountCtrl.text = amountBoxText(due); // Android :622 — full due
    } else {
      final maxPct = SessionService.instance.maxDiscountPercentAllowed;
      final maxAllowed = due * maxPct / 100.0;
      if (discount > maxAllowed) {
        discountError =
            'Discount cannot exceed $maxPct% (max ₹${maxAllowed.toStringAsFixed(2)})';
      } else {
        discountError = null;
      }
      amountCtrl.text = amountBoxText(due - discount); // Android :630/:634
    }
    notifyListeners();
  }

  // ── Validation ──────────────────────────────────────────────────────────────
  String? validate() {
    final stb = double.tryParse(amountCtrl.text) ?? 0.0;
    if (isBroadbandCustomer) {
      // Android skips the STB amount check for broadband customers; instead at
      // least one leg (STB or broadband) must be a valid positive amount.
      if (stb <= 0 && parsedBroadbandAmount <= 0) {
        return 'Please enter a valid amount';
      }
    } else {
      if (amountCtrl.text.isEmpty) return 'Please enter amount';
      // A-B7 / Android :682: below 1 is blocked unless a discount is entered
      // (so a full-discount payment of 0 can be posted).
      final discountVal =
          discountEnabled ? (double.tryParse(discountCtrl.text) ?? 0.0) : 0.0;
      if (stb < 1 && discountVal == 0) {
        return 'Amount should not be less than 1/Enter Valid amount.';
      }
    }

    // A-B7 / Android :688-690: an entered mobile number must be 10 digits.
    final mobile = mobileCtrl.text.trim();
    if (mobile.isNotEmpty && mobile.length < 10) {
      return 'Enter 10 digit mobile number';
    }

    // A-B1 / Android CustomerMgmt_MakePayment_Fragment :693: dealer setting
    // "restrict partial payment" — a cable-only customer must pay the full due
    // (amount + discount >= cable pending). Compared in paise to avoid
    // floating-point noise on a prefilled full amount.
    if (!isBroadbandCustomer &&
        SessionService.instance.restrictPartialPayment == 1) {
      final discount =
          discountEnabled ? (double.tryParse(discountCtrl.text) ?? 0.0) : 0.0;
      if (((stb + discount) * 100).round() < (cablePending * 100).round()) {
        return 'Partial payments not allowed. Please pay the full amount';
      }
    }

    // A-B7 / Android :700-717: with the discount field on, a discount over the
    // max % of the bill, or over the bill itself, is blocked BEFORE the
    // confirm popup (Android checks the cable pending, cap first).
    if (discountEnabled) {
      final raw = discountCtrl.text.trim();
      final entered = double.tryParse(raw);
      if (raw.isNotEmpty && entered != null) {
        final maxPct = SessionService.instance.maxDiscountPercentAllowed;
        final maxAllowed = cablePending * maxPct / 100.0;
        if (entered > maxAllowed) {
          return 'Discount cannot exceed $maxPct% of bill amount '
              '(Max: ₹${maxAllowed.toStringAsFixed(2)})';
        }
        if (entered > cablePending) {
          return 'Discount cannot exceed bill amount';
        }
      }
    }

    if (_paymentMethod == 'bank') {
      if (chequeNoCtrl.text.trim().isEmpty) return 'Please enter Cheque / DD number';
      if (bankNameCtrl.text.trim().isEmpty) return 'Please enter bank name';
      if (branchCtrl.text.trim().isEmpty)   return 'Please enter branch';
      if (_instrumentDate == null)           return 'Please select instrument date';
    }
    return null;
  }

  double get parsedAmount => double.tryParse(amountCtrl.text) ?? 0.0;
  double get parsedBroadbandAmount =>
      double.tryParse(broadbandAmountCtrl.text) ?? 0.0;

  /// Cheque/instrument date in Android's exact wire format: "yyyy-MM-dd", or
  /// "0000-00-00" when no date was picked (CustomerMgmt_MakePayment_Fragment
  /// :1788-1791). `validate()` already requires a date for bank mode, so this is
  /// the defensive fallback only.
  String get _chequeDate {
    final d = _instrumentDate;
    if (d == null) return '0000-00-00';
    return '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  bool get _isCombined =>
      isBroadbandCustomer && customer.customerType.trim() == '2';

  /// Android `pendingAmount` for the receipt's TOT.DUE.AMT: the GPA due of the
  /// primary leg — broadband pending for a BroadBand-only customer, else STB
  /// (CustomerMgmt_MakePayment_Fragment :1487 / :2087).
  double get receiptDueAmount =>
      (isBroadbandCustomer && !_isCombined) ? broadcasterPending : _dueAmount;

  /// Android `outstanding` for the receipt's OUT.AMT: remaining after this
  /// payment (CustomerMgmt_MakePayment_Fragment :2088 / :2100-2106).
  /// BroadBand-only: broadcasterPending − bbPaid. Else: due − paid − discount.
  double get receiptOutAmount {
    if (isBroadbandCustomer && !_isCombined) {
      return broadcasterPending - parsedBroadbandAmount;
    }
    // A-B3 / Android :2089-2096: with a scheme applied, outstanding is
    // counted from the total after the discount / penalty.
    if (discountPenaltyFlag.contains('D')) {
      return scheme.totalAfterDiscount - parsedAmount;
    }
    if (discountPenaltyFlag.contains('P')) {
      return scheme.totalAfterPenalty - parsedAmount;
    }
    final discount = double.tryParse(discountCtrl.text) ?? 0.0;
    return _dueAmount - parsedAmount - discount;
  }

  // ── Pay Now (STB online — real makePayments / mpay) ──────────────────────────
  /// Calls the server `makePayments` (STB cash) and returns a receipt [Payment]
  /// built from the SERVER response. Returns null if a duplicate submit is
  /// blocked. Throws on server rejection / network failure (screen shows it).
  ///
  /// SCOPE: STB cash + bank/cheque (Android's only two modes) + broadband leg
  /// (🟡 under live verification — see server docs/BROADBAND_PAYMENT_FLOW.md).
  /// Bank now sends chequeNo/bank/branch/chequeDate (Android :1876-1879).
  Future<Payment?> pay() async {
    if (_isStoring) return null; // double-submit guard
    _setStoring(true);
    try {
      final mobile = mobileCtrl.text.isEmpty
          ? customer.primaryMobileNumber
          : mobileCtrl.text;

      final isBank = _paymentMethod == 'bank';
      final result = await MakePaymentRepository.instance.pay(
        altCustomerId:   int.tryParse(customer.lcoCustomerId) ?? 0,
        billingId:       _billingId,             // from gpa
        amount:          parsedAmount,           // = due − discount (user-entered)
        dueAmount:       _dueAmount,             // from gpa
        // A-B2 / Android :1851-1859: 0 unless the discount is permitted.
        discountApplied: discountEnabled
            ? (double.tryParse(discountCtrl.text) ?? 0.0)
            : 0.0,
        modeType:        _paymentMethod,         // "cash" or "bank"
        sendSms:         _sendSms,
        remarks:         remarksCtrl.text.trim(),
        mobileNumber:    mobile,
        // Bank/Cheque leg — Android populates these only in the "bank" branch
        // (CustomerMgmt_MakePayment_Fragment :1876-1879); cash sends empty.
        chequeNo:        isBank ? chequeNoCtrl.text.trim() : '',
        bank:            isBank ? bankNameCtrl.text.trim() : '',
        branch:          isBank ? branchCtrl.text.trim()   : '',
        chequeDate:      isBank ? _chequeDate              : '',
        discountPenaltyFlag: discountPenaltyFlag, // A-B3
        // Broadband leg — sent only for broadband customers (else 0/empty),
        // mirroring Android. broadband_due = the broadband pending as text.
        broadbandAmount: isBroadbandCustomer ? parsedBroadbandAmount : 0.0,
        broadbandUserId: isBroadbandCustomer ? customer.broadbandUserId : '',
        broadbandDue:    isBroadbandCustomer ? broadcasterPending.toString() : '',
        isForRenewal:    isBroadbandCustomer ? (_isForRenewal ? '1' : '0') : '',
        // Last-known GPS captured at screen open (Android parity; '0.0' fallback).
        latitude:        _latitude,
        longitude:       _longitude,
        timeout:         _payTimeout, // A1: 100 s mobile data · 200 s other
      );

      if (!result.isSuccess) {
        // Surface the server's status/message — do NOT build a receipt on
        // failure. R1: typed, so the screen shows Android's message.
        throw PaymentRejectedException(result.statusCode, result.statusMessage);
      }
      lastResult = result; // keep for the receipt (dealer name, bill month, …)

      // Build the receipt from the SERVER response — server-issued receipt number.
      final payment = Payment(
        customerId:     customer.lcoCustomerId,
        customerName:   result.customerName.isNotEmpty
            ? result.customerName
            : customer.name,
        customerMobile: mobile,
        amount:         result.amount != 0 ? result.amount : parsedAmount,
        paymentMethod:  _paymentMethod,
        paymentDate:    DateTime.now(),
        transactionId:  result.receiptNumber,    // server receipt no (never fabricated)
        status:         'completed',
        smsSent:        _sendSms,
        synced:         true,
        // The receipt screen's Bank Name / Cheque/DD / Branch / Instr. Date rows
        // (bank mode) show what was entered and sent — they were left blank.
        chequeNo:       isBank ? chequeNoCtrl.text.trim() : '',
        bankName:       isBank ? bankNameCtrl.text.trim() : '',
        branch:         isBank ? branchCtrl.text.trim()   : '',
        instrumentDate: isBank ? _chequeDate              : '',
      );

      // Fire notification (non-blocking)
      NotificationService.showPaymentNotification(
        title: 'Payment Successful',
        body: '₹${payment.amount.toStringAsFixed(2)} received from ${customer.name}',
      );

      return payment;
    } catch (e, s) {
      ErrorHandlerService.recordError(e, s, reason: 'PaymentController.pay');
      rethrow;
    } finally {
      _setStoring(false);
    }
  }

  // ── Pay Later (collection schedule) ─────────────────────────────────────────
  // Pay Later — server-side (Android parity: lookup → submit). The legacy local
  // CollectionSchedule path (DatabaseHelper.insert/searchCollectionSchedule) is kept
  // but unused; see OPERATIONAL_MODULES_PARITY.md.
  //
  // Step 1: look up this customer's schedule record (Android gethitapipaylater) —
  // gives the server customer_id, current values, is_editable, and the status LOV.
  Future<PayLaterListResult> lookupPayLater() {
    // System customer id = Android altCustId = JSON customer_id = lcoCustomerId
    // (NOT alt_cust_id, which the server rejects as a non-integer id).
    return PayLaterRepository.instance.getPayLaterList(
      customerId: customer.lcoCustomerId,
      scheduledStartDate: '',
      scheduledEndDate: '',
    );
  }

  // Step 2: create/update (Android gethitapipaylatersubmit → scheduled_collection_create).
  Future<PayLaterWriteResult> submitPayLater({
    required String customerId,
    required DateTime scheduleDate,
    required String status,
    required String remarks,
    required String isEdited,
  }) {
    final d = '${scheduleDate.year}-'
        '${scheduleDate.month.toString().padLeft(2, '0')}-'
        '${scheduleDate.day.toString().padLeft(2, '0')}';
    return PayLaterRepository.instance.submitPayLater(
      customerId: customerId,
      scheduledDate: d,
      status: status,
      remarks: remarks,
      isEdited: isEdited,
    );
  }

  // ── Dispose ─────────────────────────────────────────────────────────────────
  @override
  void dispose() {
    for (final c in [
      amountCtrl, discountCtrl, remarksCtrl, mobileCtrl,
      chequeNoCtrl, bankNameCtrl, branchCtrl,
      broadbandAmountCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }
}
