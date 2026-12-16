import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/config/app_config.dart';
import '../../core/theme/theme_constants.dart';
import '../../core/data/offline_customer.dart';
import '../../core/database/database_helper.dart';
import '../../core/services/real_bluetooth_service.dart';
import '../payment/printer_launcher.dart';

/// Offline Collections report — Android parity (Offline_Reports_Fragment +
/// Offline_ReportsResult_Fragment): pick a start/end date, query the offline
/// pay-queue by `last_paid_date`, show the record list with Total Count + total
/// amount, and Print All via the shared thermal-printer pipeline.
class OfflineCollectionsReportScreen extends StatefulWidget {
  const OfflineCollectionsReportScreen({super.key});

  @override
  State<OfflineCollectionsReportScreen> createState() =>
      _OfflineCollectionsReportScreenState();
}

class _OfflineCollectionsReportScreenState
    extends State<OfflineCollectionsReportScreen> {
  final _db = DatabaseHelper();
  final _printerService = RealBluetoothService();
  final _fmt = DateFormat('dd-MM-yyyy');

  DateTime _start = DateTime.now();
  DateTime _end = DateTime.now();

  List<OfflineCustomer>? _results; // null = not searched yet
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _printerService.disconnectPrinter();
    super.dispose();
  }

  double get _total {
    if (_results == null) return 0;
    var sum = 0.0;
    for (final r in _results!) {
      sum += double.tryParse(r.lastPaidAmount) ?? 0;
    }
    return sum;
  }

  Future<void> _pickDate({required bool isStart}) async {
    final initial = isStart ? _start : _end;
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 5),
      lastDate: now, // Android: not greater than current date
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _start = picked;
      } else {
        _end = picked;
      }
    });
  }

  Future<void> _search() async {
    // Android validates start <= end; clamp defensively.
    if (_start.isAfter(_end)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Start date must not be greater than end date')),
      );
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _db.getOfflinePaymentsBetweenDates(
        _fmt.format(_start),
        _fmt.format(_end),
      );
      if (!mounted) return;
      setState(() {
        _results = list;
        _loading = false;
      });
      if (list.isEmpty && mounted) {
        // Android: Toast "No Records Found."
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No Records Found.')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load report. Please try again.';
      });
    }
  }

  /// Thermal lines — Android parity (write_reportscollection): COLLECTION REPORT
  /// with S.NO / NAME / AMOUNT columns + TOTAL AMOUNT.
  List<String> _buildCollectionsLines(ReceiptFormat fmt) {
    final records = _results ?? const [];
    final w = fmt.is97bt; // 97BT widens NAME/AMOUNT to fill the 40-col paper.
    final nameW = w ? 18 : 12;
    final amtW = w ? 14 : 12;
    final lines = <String>[
      fmt.sep,
      w ? fitCenter('COLLECTION  REPORT', fmt.width) : '      COLLECTION  REPORT',
      fmt.sep,
      '${_fmt.format(_start)} to ${_fmt.format(_end)}',
      fmt.sep,
      w
          ? fitLeft('S.NO', 8) + fitLeft('NAME', nameW) + fitRight('AMOUNT', amtW)
          : 'S.NO    NAME                AMOUNT',
      fmt.sep,
    ];
    for (var i = 0; i < records.length; i++) {
      final r = records[i];
      lines.add(fitLeft('${i + 1}', 8) +
          fitLeft(r.name, nameW) +
          fitRight(r.lastPaidAmount.isEmpty ? '0' : r.lastPaidAmount, amtW));
    }
    lines.add(fmt.sep);
    lines.add(
        fitLeft('TOTAL AMOUNT', 8 + nameW) + fitRight(_total.toStringAsFixed(2), amtW));
    lines.add(fmt.sep);
    return lines;
  }

  Future<void> _printAll() async {
    if (_results == null || _results!.isEmpty) return;
    await launchThermalPrint(
      context: context,
      printerService: _printerService,
      buildLines: _buildCollectionsLines,
      batched: true, // long Offline Collection Report → Android write_reports batching
    );
  }

  // ── UI (theme-aware, same pattern as Mini Day / Monthly Report) ──────────
  // Presentation only: _pickDate, _search, _printAll, _total and the DB query
  // are unchanged.
  @override
  Widget build(BuildContext context) {
    final t = AppThemeConst.of(context);
    return Scaffold(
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
            child:
                Icon(Icons.arrow_back_ios_new, size: 16, color: t.backBtnIcon),
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('COLLECTIONS',
            style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: t.appBarFg)),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Filter card — date range + Search.
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: t.cardBg,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                      color: t.cardShadowColor,
                      blurRadius: 14,
                      offset: const Offset(0, 4)),
                ],
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: _dateButton('From', _start, true, t)),
                      const SizedBox(width: 10),
                      Expanded(child: _dateButton('To', _end, false, t)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: _loading ? null : _search,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: t.accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.search, size: 20),
                      label: const Text('SEARCH',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, letterSpacing: 0.5)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: _resultArea(t)),
        ],
      ),
    );
  }

  // Date field — tappable soft card; the tap still calls the same _pickDate.
  Widget _dateButton(
      String label, DateTime date, bool isStart, AppThemeConst t) {
    return GestureDetector(
      onTap: () => _pickDate(isStart: isStart),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: t.accent.withValues(alpha: 0.06),
          border: Border.all(color: t.inputBorderColor.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.calendar_month_rounded, size: 18, color: t.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: TextStyle(
                          fontSize: 10,
                          color: t.cardSubtitleText,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 1),
                  Text(_fmt.format(date),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: t.cardBodyText)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _message(String text, IconData icon, AppThemeConst t) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 44, color: t.emptyStateIconColor),
              const SizedBox(height: 10),
              Text(text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: t.subtitleText,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );

  Widget _resultArea(AppThemeConst t) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: t.loadingColor));
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: TextStyle(color: t.bodyText)),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _search,
              style: OutlinedButton.styleFrom(
                foregroundColor: t.accent,
                side: BorderSide(color: t.accent),
              ),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (_results == null) {
      return _message('Select a date range and tap Search.',
          Icons.date_range_rounded, t);
    }
    if (_results!.isEmpty) {
      return _message('No Records Found.', Icons.inbox_outlined, t);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Summary — count + total.
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [t.accent, t.accent.withValues(alpha: 0.8)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(Icons.receipt_long_rounded,
                    color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Text('Total Count - ${_results!.length}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700)),
                const Spacer(),
                Text('₹${_total.toStringAsFixed(2)}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w900)),
              ],
            ),
          ),
        ),
        // Whole Padding goes when printing is off — no empty band.
        if (AppConfig.bluetoothPrintingEnabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SizedBox(
              width: double.infinity,
              height: 42,
              child: OutlinedButton.icon(
                onPressed: _printAll,
                icon: const Icon(Icons.print, color: Colors.red),
                label: const Text('PRINT ALL',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                style: OutlinedButton.styleFrom(
                  backgroundColor: t.cardBg,
                  foregroundColor: t.accent,
                  side: BorderSide(color: t.accent.withValues(alpha: 0.4)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            itemCount: _results!.length,
            itemBuilder: (context, i) => _recordCard(_results![i], t),
          ),
        ),
      ],
    );
  }

  Widget _recordCard(OfflineCustomer r, AppThemeConst t) {
    final isCash = r.payMode == 'R';
    final modeColor =
        isCash ? const Color(0xFF16A34A) : const Color(0xFF2563EB);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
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
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: t.accent.withValues(alpha: 0.12),
            child: Icon(Icons.person_rounded, size: 20, color: t.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: t.cardHeadingText)),
                const SizedBox(height: 2),
                Text(r.lcoCustId.isEmpty ? r.customerId : r.lcoCustId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: t.cardSubtitleText)),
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
                      child: Text(isCash ? 'CASH' : 'BANK',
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
                      child: Text(r.lastPaidDate,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11,
                              color: t.cardSubtitleText,
                              fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text('₹${r.lastPaidAmount}',
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: t.cardHeadingText)),
        ],
      ),
    );
  }
}
