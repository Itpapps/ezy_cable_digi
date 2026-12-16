import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/services/offline_mode_service.dart';

class OfflinePaymentResult {
  final double amount;
  final String method; // 'cash' or 'bank'
  final bool sendSms;
  final String chequeNo;
  final String bankName;
  final String branch;
  final String instrumentDate;
  final String discountPenaltyFlag; // "0000", "DM00", "DA00", "00PM", "00PA"

  OfflinePaymentResult({
    required this.amount,
    required this.method,
    required this.sendSms,
    required this.chequeNo,
    required this.bankName,
    required this.branch,
    required this.instrumentDate,
    this.discountPenaltyFlag = '0000',
  });
}

/// Offline payment dialog — Android parity (alertChangeAmountDialog).
/// Supports cash/bank, SMS toggle, discount/penalty display, partial pay guard.
class OfflinePaymentDialog extends StatefulWidget {
  final String customerName;
  final String initialAmount;
  final bool restrictPartial;
  final String discountPenaltyFlag;
  final String discountAmount;
  final String penaltyAmount;
  final String totalAfterDiscount;
  final String totalAfterPenalty;
  final String discountStartDate;
  final String discountEndDate;
  final String penaltyStartDate;
  final String penaltyEndDate;

  const OfflinePaymentDialog({
    super.key,
    required this.customerName,
    required this.initialAmount,
    this.restrictPartial = false,
    this.discountPenaltyFlag = '0000',
    this.discountAmount = '0.00',
    this.penaltyAmount = '0.00',
    this.totalAfterDiscount = '0.00',
    this.totalAfterPenalty = '0.00',
    this.discountStartDate = '',
    this.discountEndDate = '',
    this.penaltyStartDate = '',
    this.penaltyEndDate = '',
  });

  @override
  State<OfflinePaymentDialog> createState() => _OfflinePaymentDialogState();
}

class _OfflinePaymentDialogState extends State<OfflinePaymentDialog> {
  late final TextEditingController _amountCtrl;
  final _chequeCtrl = TextEditingController();
  final _bankCtrl = TextEditingController();
  final _branchCtrl = TextEditingController();
  String _method = 'cash';
  bool _sendSms = false;
  DateTime? _instrumentDate;
  bool _discountApplied = false;
  bool _penaltyApplied = false;

  // B-B2: Android Offline_Activity.partial_pay (saved at the last online login).
  late bool _restrictPartial = widget.restrictPartial;

  @override
  void initState() {
    super.initState();
    _resolveDiscountPenalty();
    _amountCtrl = TextEditingController(text: _getDisplayAmount());
    OfflineModeService.instance.partialPay.then((v) {
      if (v == 1) _restrictPartial = true;
    });
  }

  void _resolveDiscountPenalty() {
    final now = DateTime.now();
    final flag = widget.discountPenaltyFlag;

    // Check discount eligibility (first 2 chars "DM" or "DA")
    if (flag.length >= 2 && (flag.substring(0, 2) == 'DM' || flag.substring(0, 2) == 'DA')) {
      if (_isDateInRange(widget.discountStartDate, widget.discountEndDate, now)) {
        _discountApplied = true;
      }
    }
    // Check penalty eligibility (last 2 chars "PM" or "PA")
    if (flag.length >= 4 && (flag.substring(2, 4) == 'PM' || flag.substring(2, 4) == 'PA')) {
      if (_isDateInRange(widget.penaltyStartDate, widget.penaltyEndDate, now)) {
        _penaltyApplied = true;
      }
    }
    // Discount overrides penalty
    if (_discountApplied) _penaltyApplied = false;
  }

  bool _isDateInRange(String start, String end, DateTime now) {
    if (start.isEmpty || end.isEmpty) return false;
    try {
      final fmt = DateFormat('dd-MM-yyyy');
      final s = fmt.parse(start);
      final e = fmt.parse(end);
      return !now.isBefore(s) && !now.isAfter(e);
    } catch (_) {
      return false;
    }
  }

  String _getDisplayAmount() {
    if (_discountApplied) return widget.totalAfterDiscount;
    if (_penaltyApplied) return widget.totalAfterPenalty;
    return widget.initialAmount;
  }

  String _computeDpFlag() {
    if (_discountApplied) {
      return '${widget.discountPenaltyFlag.substring(0, 2)}00';
    }
    if (_penaltyApplied) {
      return '00${widget.discountPenaltyFlag.substring(2, 4)}';
    }
    return '0000';
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _chequeCtrl.dispose();
    _bankCtrl.dispose();
    _branchCtrl.dispose();
    super.dispose();
  }

  /// A-B6 / Android Offline_searchItemList_Fragment :385-393, :885-925 (same in
  /// Offline_unPaidCustomer_Fragment): the picker opens only after a Cheque/DD
  /// number is entered (otherwise the date goes back to "Select"); a date
  /// before today shows "Cheque Date Error!" and keeps the previous date.
  Future<void> _pickDate() async {
    if (_chequeCtrl.text.isEmpty) {
      setState(() => _instrumentDate = null);
      return;
    }
    final d = await showDatePicker(
      context: context,
      initialDate: _instrumentDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d == null || !mounted) return;
    final now = DateTime.now();
    if (d.isBefore(DateTime(now.year, now.month, now.day))) {
      await _showAlert(
          'Cheque Date Error!', 'Cheque date should not be before today.');
      return;
    }
    setState(() => _instrumentDate = d);
  }

  void _submit() {
    // B-B4 / Android Offline_searchItemList_Fragment :444-447 & :521-523,
    // Offline_unPaidCustomer_Fragment :581-584 & :656-658: empty, "." or an
    // amount below 1 is blocked. Android's text has a full stop for Cash and
    // none for Bank/Cheque.
    final amt = double.tryParse(_amountCtrl.text.trim());
    if (amt == null || amt < 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_method == 'bank'
              ? 'Amount cannot be 0.00 or empty'
              : 'Amount cannot be 0.00 or empty.'),
        ),
      );
      return;
    }
    // B-B2 / Android Offline_searchItemList_Fragment :451 & :526,
    // Offline_unPaidCustomer_Fragment :586 & :660: with partial_pay == 1 the
    // amount must be >= the customer's total_amount (the downloaded total,
    // not the discounted one — Android compares with getTotal_amount()).
    if (_restrictPartial) {
      final total = double.tryParse(widget.initialAmount) ?? 0;
      if (amt < total) {
        _showAlert(
            'Invalid Amount!',
            'Entered payable amount should be greater '
                'than or equal to your pending amount');
        return;
      }
    }
    if (_method == 'bank') {
      if (_chequeCtrl.text.trim().isEmpty ||
          _bankCtrl.text.trim().isEmpty ||
          _branchCtrl.text.trim().isEmpty ||
          _instrumentDate == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fill all bank fields')),
        );
        return;
      }
    }
    Navigator.pop(
      context,
      OfflinePaymentResult(
        amount: amt,
        method: _method,
        sendSms: _sendSms,
        chequeNo: _chequeCtrl.text.trim(),
        bankName: _bankCtrl.text.trim(),
        branch: _branchCtrl.text.trim(),
        instrumentDate: _instrumentDate != null
            ? DateFormat('ddMMyyyy').format(_instrumentDate!)
            : '',
        discountPenaltyFlag: _computeDpFlag(),
      ),
    );
  }

  // ── UI (presentation only — same style as the online Payment Confirmation
  // dialog). State, validation and the returned OfflinePaymentResult are
  // unchanged. ────────────────────────────────────────────────────────────────
  static const _navy = Color(0xFF333399);
  static const _red = Color(0xFFC60000);

  /// Styled replacement for the two plain AlertDialogs (same title, message
  /// and single OK button).
  Future<void> _showAlert(String title, String message) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: _red.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.warning_amber_rounded,
                    color: _red, size: 26),
              ),
              const SizedBox(height: 12),
              Text(title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.black)),
              const SizedBox(height: 6),
              Text(message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 13.5, color: Colors.black87, height: 1.35)),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _navy,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('OK',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _fieldDecoration(String label, IconData icon) =>
      InputDecoration(
        labelText: label,
        isDense: true,
        prefixIcon: Icon(icon, size: 18, color: _navy),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _navy, width: 1.5),
        ),
      );

  /// CASH / BANK selector — sets the same `_method` as the old radios.
  Widget _methodChip(String value, String label, IconData icon) {
    final selected = _method == value;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _method = value),
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: selected ? _navy : _navy.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: selected ? _navy : _navy.withValues(alpha: 0.2)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: selected ? Colors.white : _navy),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: selected ? Colors.white : _navy)),
              if (selected) ...[
                const SizedBox(width: 6),
                const Icon(Icons.check_circle, size: 16, color: Colors.white),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _schemeCard(String text, MaterialColor color, IconData icon) =>
      Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.shade200),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color.shade700),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text,
                  style: TextStyle(
                      color: color.shade800,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      height: 1.35)),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header ──
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _navy.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.payments_outlined,
                      color: _navy, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Payment: ${widget.customerName}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Colors.black),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Please select an option and enter amount below',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_discountApplied)
              _schemeCard(
                  'Discount: ₹${widget.discountAmount} applied\n'
                  'Amount after discount: ₹${widget.totalAfterDiscount}',
                  Colors.green,
                  Icons.local_offer_outlined),
            if (_penaltyApplied)
              _schemeCard(
                  'Penalty: ₹${widget.penaltyAmount} added\n'
                  'Amount after penalty: ₹${widget.totalAfterPenalty}',
                  Colors.red,
                  Icons.error_outline),
            const SizedBox(height: 14),
            // ── Method ──
            Row(
              children: [
                _methodChip('cash', 'CASH', Icons.money_rounded),
                const SizedBox(width: 10),
                _methodChip('bank', 'BANK', Icons.account_balance_outlined),
              ],
            ),
            const SizedBox(height: 14),
            // ── Amount ──
            const Text('Please enter amount below:',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.black87)),
            const SizedBox(height: 6),
            TextField(
              controller: _amountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w800, color: _navy),
              decoration: InputDecoration(
                isDense: true,
                prefixText: '₹ ',
                prefixStyle: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w800, color: _navy),
                filled: true,
                fillColor: _navy.withValues(alpha: 0.04),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12)),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: _navy.withValues(alpha: 0.25)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _navy, width: 1.5),
                ),
              ),
            ),
            // ── Bank fields ──
            if (_method == 'bank') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _chequeCtrl,
                decoration: _fieldDecoration(
                    '* Cheque/DD No', Icons.confirmation_number_outlined),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _bankCtrl,
                decoration: _fieldDecoration(
                    '* Bank Name', Icons.account_balance_outlined),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _branchCtrl,
                decoration:
                    _fieldDecoration('* Branch', Icons.location_city_outlined),
              ),
              const SizedBox(height: 10),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.calendar_today, size: 16, color: _navy),
                      const SizedBox(width: 10),
                      const Text('* Instrument Date: ',
                          style: TextStyle(
                              fontSize: 13, color: Colors.black87)),
                      const Spacer(),
                      Text(
                        _instrumentDate != null
                            ? DateFormat('dd-MM-yyyy').format(_instrumentDate!)
                            : 'SELECT',
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: _navy),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 6),
            // ── SMS ──
            CheckboxListTile(
              value: _sendSms,
              onChanged: (v) => setState(() => _sendSms = v ?? false),
              title: const Text('Send SMS',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              secondary: const Icon(Icons.sms_outlined, color: _navy),
              activeColor: _navy,
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
            ),
            const SizedBox(height: 8),
            // ── Actions ──
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _red,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('CANCEL',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _navy,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('DONE AND PAY',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
