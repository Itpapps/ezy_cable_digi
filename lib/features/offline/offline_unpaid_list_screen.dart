import 'package:flutter/material.dart';
import '../../core/theme/theme_constants.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_sizes.dart';
import '../../core/data/offline_customer.dart';
import '../../core/database/database_helper.dart';
import '../../core/services/offline_data_service.dart';
import 'offline_payment_flow.dart';
import 'widgets/offline_payment_dialog.dart';

class OfflineUnpaidListScreen extends StatefulWidget {
  const OfflineUnpaidListScreen({super.key});

  @override
  State<OfflineUnpaidListScreen> createState() =>
      _OfflineUnpaidListScreenState();
}

class _OfflineUnpaidListScreenState extends State<OfflineUnpaidListScreen> {
  final _db = DatabaseHelper();
  bool _loading = true;
  // true = current month, false = non-current month
  // (Offline_unPaidCustomer_Fragment :120 / :300-306). Starts TRUE: Android's
  // "Only Current Month" checkbox is checked by default
  // (offline_tabfragment1.xml:56), so the screen opens on the current-month list.
  bool? _monthFilter = true;
  // Full unpaid set (flag=0), loaded ONCE — Android keeps `custList` in memory
  // and filters it synchronously on the checkbox toggle (:294-344). [_filtered]
  // is the in-memory month-filtered view shown in the list.
  List<OfflineCustomer> _all = [];
  List<OfflineCustomer> _filtered = [];

  // Client-side pagination — Android parity (Offline_unPaidCustomer_Fragment
  // :312-343): 25 per page with Prev/Next; the page bar shows only when the
  // filtered list exceeds one page. All rows are already in memory (offline).
  static const int _pageSize = 25;
  int _page = 0; // Android `page_position`

  int get _totalPages =>
      _filtered.isEmpty ? 1 : ((_filtered.length + _pageSize - 1) ~/ _pageSize);

  List<OfflineCustomer> get _pageItems {
    final start = _page * _pageSize;
    if (start >= _filtered.length) return const [];
    final end = (start + _pageSize) < _filtered.length
        ? start + _pageSize
        : _filtered.length;
    return _filtered.sublist(start, end);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // Load the FULL unpaid list once; the month filter is applied in memory.
    final all = await _db.getUnpaidOfflineCustomers();
    if (!mounted) return;
    setState(() {
      _all = all;
      _filtered = _computeFiltered();
      _page = 0;
      _loading = false;
    });
  }

  /// Android parity (onCheckedChanged :298-307): filter the in-memory list.
  /// true → current month (payment_flag "000") · false → non-current.
  List<OfflineCustomer> _computeFiltered() {
    if (_monthFilter == true) {
      return _all.where((c) => c.paymentFlag.trim() == '000').toList();
    }
    if (_monthFilter == false) {
      return _all.where((c) => c.paymentFlag.trim() != '000').toList();
    }
    return List<OfflineCustomer>.from(_all);
  }

  /// Synchronous filter + count update from the SAME list, in one setState —
  /// mirrors Android's onCheckedChanged. No DB round-trip, so count and list
  /// can never desync and there is no async race.
  void _applyMonthFilter(bool v) {
    setState(() {
      _monthFilter = v;
      _filtered = _computeFiltered();
      _page = 0;
    });
  }

  /// Prev page — Android prevBtn (:348-368): at page 1 it just notifies.
  void _prevPage() {
    if (_page == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Page-1, Press 'Next' ")),
      );
      return;
    }
    setState(() => _page--);
  }

  /// Next page — Android nextBtn (:370-393): at the last page it just notifies.
  void _nextPage() {
    if (_page >= _totalPages - 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No data available.')),
      );
      return;
    }
    setState(() => _page++);
  }

  Future<void> _onPayCustomer(OfflineCustomer customer) async {
    // B-B4: Android blocks a due of 0.00 or less before the popup.
    if (!offlineDueAllowsPayment(context, customer)) return;
    final initial = customer.totalAmount;
    final result = await showDialog<OfflinePaymentResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => OfflinePaymentDialog(
        customerName: customer.name,
        initialAmount: initial,
        discountPenaltyFlag: customer.discountPenaltyFlag,
        discountAmount: customer.discountAmount,
        penaltyAmount: customer.penaltyAmount,
        totalAfterDiscount: customer.totalAfterDiscount,
        totalAfterPenalty: customer.totalAfterPenalty,
        discountStartDate: customer.discountStartDate,
        discountEndDate: customer.discountEndDate,
        penaltyStartDate: customer.penaltyStartDate,
        penaltyEndDate: customer.penaltyEndDate,
      ),
    );
    if (result == null || !mounted) return;

    try {
      final updated = await OfflineDataService.instance.commitPayment(
        customer: customer,
        amount: result.amount,
        payMode: result.method == 'cash' ? 'R' : 'B',
        sendSms: result.sendSms,
        chequeNumber: result.chequeNo,
        bankName: result.bankName,
        branchName: result.branch,
        insDate: result.instrumentDate,
        discountPenaltyFlag: result.discountPenaltyFlag,
      );
      if (!mounted) return;
      // Android parity: after the offline payment, show the printable receipt
      // (offline receipt number + bill/due/out), then refresh the list.
      await showOfflineReceipt(context, updated,
          paid: result.amount, sendSms: result.sendSms);
      if (!mounted) return;
      await _load();
    } on OfflineDataException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: Colors.red),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Payment failed: $e'), backgroundColor: Colors.red),
      );
    }
  }

  // ── UI (theme-aware, same pattern as Mini Day) ───────────────────────────
  // Presentation only: _load, month filter, paging, _onPayCustomer and the
  // tab order/labels are unchanged.
  @override
  Widget build(BuildContext context) {
    final t = AppThemeConst.of(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: t.scaffoldBg,
        appBar: AppBar(
          backgroundColor: t.appBarBg,
          foregroundColor: t.appBarFg,
          elevation: 0,
          centerTitle: true,
          leading: IconButton(
            icon: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                  color: t.backBtnBg, borderRadius: BorderRadius.circular(10)),
              child: Icon(Icons.arrow_back_ios_new,
                  size: 16, color: t.backBtnIcon),
            ),
            onPressed: () => Navigator.pop(context),
          ),
          title: Text('CUSTOMER LIST',
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  color: t.appBarFg)),
          bottom: TabBar(
            indicatorColor: Colors.redAccent,
            indicatorWeight: 3,
            labelColor: t.appBarFg,
            unselectedLabelColor: t.appBarFg.withValues(alpha: 0.7),
            labelStyle:
                const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            unselectedLabelStyle:
                const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            tabs: const [
              Tab(text: 'Un-Paid Customer-List'),
              Tab(text: 'Paid Customer-List(Day Report)'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildUnpaidTab(t),
            const _PaidTodayTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildUnpaidTab(AppThemeConst t) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: t.loadingColor));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Count + page + month filter, in one themed card.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 4),
            decoration: BoxDecoration(
              color: t.cardBg,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                    color: t.cardShadowColor,
                    blurRadius: 10,
                    offset: const Offset(0, 3)),
              ],
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(Icons.people_alt_rounded, size: 18, color: t.accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Total Customer Count - ${_filtered.length}',
                        style: TextStyle(
                            color: t.cardHeadingText,
                            fontSize: 13,
                            fontWeight: FontWeight.w800),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        'Page - ${_page + 1}/$_totalPages',
                        style: TextStyle(
                            color: t.cardSubtitleText,
                            fontSize: 12,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Checkbox(
                      value: _monthFilter ?? false,
                      onChanged: (v) => _applyMonthFilter(v ?? false),
                      activeColor: t.accent,
                      checkColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    Text(
                      'Only Current Month',
                      style: TextStyle(
                          color: t.cardBodyText,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(AppSizes.paddingM),
            itemCount: _pageItems.length,
            itemBuilder: (context, i) {
              final c = _pageItems[i];
              return _OfflineCustomerPayCard(
                customer: c,
                onProceedPayment: () => _onPayCustomer(c),
              );
            },
          ),
        ),
        // Android parity (:312-343): Prev/Next page bar, shown only when the
        // filtered list spans more than one page (25 rows).
        if (_filtered.length > _pageSize)
          Container(
            decoration: BoxDecoration(
              color: t.cardBg,
              boxShadow: [
                BoxShadow(
                    color: t.cardShadowColor,
                    blurRadius: 10,
                    offset: const Offset(0, -2)),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    onPressed: _prevPage,
                    style: TextButton.styleFrom(foregroundColor: t.accent),
                    icon: const Icon(Icons.chevron_left),
                    label: const Text('Prev',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  Text(
                    'Page - ${_page + 1} / $_totalPages',
                    style: TextStyle(
                        color: t.cardBodyText,
                        fontSize: 13,
                        fontWeight: FontWeight.w700),
                  ),
                  TextButton(
                    onPressed: _nextPage,
                    style: TextButton.styleFrom(foregroundColor: t.accent),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Next',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        Icon(Icons.chevron_right),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _OfflineCustomerPayCard extends StatelessWidget {
  final OfflineCustomer customer;
  final VoidCallback onProceedPayment;

  const _OfflineCustomerPayCard({
    required this.customer,
    required this.onProceedPayment,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppThemeConst.of(context);
    final name = customer.name.trim();
    final initial = name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();
    final radius = BorderRadius.circular(16);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
              color: t.cardShadowColor,
              blurRadius: 12,
              offset: const Offset(0, 4)),
        ],
      ),
      child: Material(
        color: t.cardBg,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onProceedPayment,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Header: avatar · name · LCO ID / CRF ──
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: t.accent.withValues(alpha: 0.12),
                      child: Text(initial,
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: t.accent)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(customer.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: t.cardHeadingText)),
                          const SizedBox(height: 3),
                          _meta('LCO Customer ID', customer.lcoCustId, t),
                          _meta('CRF Number', customer.crfNumber, t),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                // ── Contact ──
                _iconRow(Icons.location_on_outlined, 'Address',
                    customer.address, t),
                _iconRow(Icons.phone_outlined, 'Mobile Number',
                    customer.mobileNum, t),
                const SizedBox(height: 10),
                // ── Amounts ──
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: t.accent.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          _amount('Bill Amount', customer.billAmount, t),
                          _amount('Tax Amount', customer.taxAmount, t),
                          _amount('Pending Amount', customer.pendingAmount, t),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Divider(height: 1, color: t.dividerColor),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text('Total Amount',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: t.cardSubtitleText)),
                          const Spacer(),
                          Text('₹${customer.totalAmount}',
                              style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: t.accent)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                // ── Last paid ──
                Row(
                  children: [
                    Icon(Icons.history_rounded,
                        size: 14, color: t.cardSubtitleText),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Last Paid Amount: ₹${customer.lastPaidAmount}   ·   '
                        'Last Paid Date: ${customer.lastPaidDate}',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: t.cardSubtitleText),
                      ),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: onProceedPayment,
                    style: TextButton.styleFrom(foregroundColor: t.accent),
                    icon: const Icon(Icons.payments_outlined, size: 18),
                    label: const Text(
                      'Click to proceed for payment.',
                      style: TextStyle(
                        fontStyle: FontStyle.italic,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _meta(String k, String v, AppThemeConst t) => Padding(
        padding: const EdgeInsets.only(top: 1),
        child: Text('$k: $v',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: t.cardSubtitleText)),
      );

  Widget _iconRow(IconData icon, String k, String v, AppThemeConst t) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 15, color: t.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: '$k: ',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: t.cardSubtitleText)),
                  TextSpan(
                      text: v,
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: t.cardBodyText)),
                ]),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      );

  Widget _amount(String k, String v, AppThemeConst t) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: t.cardSubtitleText)),
            const SizedBox(height: 2),
            Text('₹$v',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: t.cardBodyText)),
          ],
        ),
      );
}

class _PaidTodayTab extends StatefulWidget {
  const _PaidTodayTab();

  @override
  State<_PaidTodayTab> createState() => _PaidTodayTabState();
}

class _PaidTodayTabState extends State<_PaidTodayTab> {
  final _db = DatabaseHelper();
  bool _loading = true;
  var _items = <OfflineCustomer>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final today = DateFormat('dd-MM-yyyy').format(DateTime.now());
    final p = await _db.getTodayOfflinePayments(today);
    setState(() {
      _items = p;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeConst.of(context);
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: t.loadingColor));
    }
    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inbox_outlined, size: 44, color: t.emptyStateIconColor),
            const SizedBox(height: 10),
            Text(
              'No payments today',
              style: TextStyle(
                  color: t.subtitleText,
                  fontSize: 13,
                  fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _items.length,
      itemBuilder: (context, i) {
        final pay = _items[i];
        final synced = pay.flag == 2;
        final syncedText = synced ? 'Synced' : 'Pending';
        final statusColor = synced ? Colors.green : Colors.redAccent;
        final isCash = pay.payMode == 'R';
        final method = isCash ? 'CASH' : 'BANK';
        final modeColor =
            isCash ? const Color(0xFF16A34A) : const Color(0xFF2563EB);
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: t.cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border(left: BorderSide(color: statusColor, width: 4)),
            boxShadow: [
              BoxShadow(
                  color: t.cardShadowColor,
                  blurRadius: 10,
                  offset: const Offset(0, 3)),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(pay.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: t.cardHeadingText)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: modeColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(method,
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: modeColor)),
                        ),
                        const SizedBox(width: 8),
                        Icon(Icons.event_rounded,
                            size: 13, color: t.cardSubtitleText),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(pay.paymentDate,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: t.cardSubtitleText)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('₹${pay.amount}',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: t.cardHeadingText)),
                  const SizedBox(height: 4),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      syncedText,
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        color: statusColor,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
