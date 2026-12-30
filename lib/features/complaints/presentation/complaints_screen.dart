import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import '../../../core/theme/theme_constants.dart';
import 'widgets/complaint_card.dart';
import '../../dashboard/presentation/dashboard_screen.dart' show DashboardScreenState;
import '../data/repositories/complaints_repository.dart';
import '../data/models/open_complaint.dart';
import '../data/models/complaint_option.dart';

// ─────────────────────────────────────────────────────────────────────────────
// OPEN COMPLAINTS (bottom-nav Complaints tab)
// Real `getopencomplaintslist` data. Tapping "Update Status" opens the real
// closeComplaint flow with the correct alt_cust_id / complaint_id / tkt_number,
// and the list refetches after a successful update. Defensive: loading / error /
// empty states; never crashes.
// ─────────────────────────────────────────────────────────────────────────────
class ComplaintsScreen extends StatefulWidget {
  const ComplaintsScreen({super.key});

  @override
  State<ComplaintsScreen> createState() => _ComplaintsScreenState();
}

class _ComplaintsScreenState extends State<ComplaintsScreen> {
  bool _loading = true;
  bool _error = false;
  String _message = '';
  List<OpenComplaint> _complaints = const [];

  // Dealer/business dropdown — Android parity (OpenComplaints_Fragment "Dealer"
  // spinner from getMappedDealers). "Choose" (id 0) is the default, like Android.
  List<ComplaintOption> _dealers = const [ComplaintOption(0, 'Choose')];
  ComplaintOption _selectedDealer = const ComplaintOption(0, 'Choose');
  bool _dealersLoading = true;

  @override
  void initState() {
    super.initState();
    _loadDealers();
  }

  // Android: onCreateView runs getMappedDealers first; the spinner's default
  // "Choose"(0) selection then triggers the complaint fetch (dealer_id 0).
  Future<void> _loadDealers() async {
    final dealers = await ComplaintsRepository.instance.fetchMappedDealers();
    if (!mounted) return;
    setState(() {
      _dealers = dealers;
      _selectedDealer = dealers.first; // "Choose" (id 0)
      _dealersLoading = false;
    });
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    // Android Complaints tab sends the selected dealer_id + from_dashboard "0"
    // (the dashboard card uses dealer_id 0 + "1", left unchanged).
    final ComplaintsResult r;
    try {
      r = await ComplaintsRepository.instance.fetchOpenComplaints(
        dealerId: _selectedDealer.id,
        fromDashboard: '0',
      );
    } catch (_) {
      // C9 / Android OpenComplaints_Fragment :451-474: no server reply → stop
      // the loader and show "Server is busy or not reachable!"; OK goes back
      // (Android popBackStack → the Dashboard; Complaints is a dashboard tab).
      if (!mounted) return;
      setState(() => _loading = false);
      final dash = context.findAncestorStateOfType<DashboardScreenState>();
      showDialog<void>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Text('Server is busy or not reachable!'),
          content: const Text('Please try again after sometime'),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                dash?.setTab(0);
              },
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (r.statusCode == 0) {
        _complaints = r.complaints; // may be empty → empty-state
        _error = false;
      } else if (r.statusCode == 1) {
        _complaints = const []; // no records → empty-state
        _error = false;
      } else {
        _complaints = const [];
        _error = true; // status 2/3 → error message
        _message = r.statusMessage;
      }
    });
  }

  ComplaintStatus _mapStatus(String s) {
    final u = s.toUpperCase();
    if (u.contains('PROCESS') || u.contains('PROGRESS')) {
      return ComplaintStatus.inProcess;
    }
    return ComplaintStatus.assigned;
  }

  // Status chips above the list (display filter only; the loaded list and
  // every action stay the same). null = "All".
  String? _statusFilter;

  /// The chip filter in effect: falls back to "All" when the selected status
  /// is no longer in the list (e.g. after a refresh).
  String? get _activeFilter => (_statusFilter != null &&
          _complaints.any((c) => _statusKey(c.status) == _statusFilter))
      ? _statusFilter
      : null;

  /// Chip key for a status: same grouping as the status colours.
  static String _statusKey(String s) {
    final u = s.toUpperCase();
    if (u.contains('PROCESS') || u.contains('PROGRESS')) return 'In process';
    if (u.contains('HOLD')) return 'On hold';
    if (u.contains('RESOLV')) return 'Resolved';
    if (u.contains('CLOS')) return 'Closed';
    return 'Assigned';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeConst.of(context);
    final p = ComplaintsPalette.of(context);
    final count = _complaints.length;

    return Scaffold(
      backgroundColor: p.pageBg ?? t.scaffoldBg,
      // This screen is the dashboard's "Complaints" tab body (not a pushed
      // route), so it has no AppBar / back arrow — popping here would pop the
      // dashboard route itself. Navigation is via the bottom nav.
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Title + ticket count + refresh ──────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Open complaints',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: p.heading,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _loading
                            ? 'Loading…'
                            : '$count open ticket${count == 1 ? '' : 's'}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: p.subheading,
                        ),
                      ),
                    ],
                  ),
                ),
                Material(
                  color: p.iconButtonBg,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _loading ? null : _load,
                    child: Tooltip(
                      message: 'Refresh',
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(Icons.refresh_rounded, color: p.heading),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // ── Dealer dropdown — Android parity (OpenComplaints "Dealer" spinner)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Material(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: (_dealersLoading || _loading)
                    ? null
                    : () async {
                        final result = await _showDealerDialog(t);
                        if (result == null || result == _selectedDealer) return;
                        setState(() => _selectedDealer = result);
                        _load();
                      },
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: p.surfaceBorder,
                  ),
                  child: Row(
                    children: [
                      Icon(Iconsax.building, size: 18, color: p.label),
                      const SizedBox(width: 8),
                      Text(
                        'Dealer',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: p.label,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _selectedDealer.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: p.ink,
                          ),
                        ),
                      ),
                      Icon(Icons.keyboard_arrow_down_rounded, color: p.label),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // ── Status chips (All + one per status in the list) ──────────────
          if (!_loading && !_error && _complaints.isNotEmpty)
            _buildStatusChips(p),
          const SizedBox(height: 10),

          // ── List / states ────────────────────────────────────────────────
          Expanded(child: _buildBody(t)),
        ],
      ),
    );
  }

  Widget _buildStatusChips(ComplaintsPalette p) {
    final counts = <String, int>{};
    for (final c in _complaints) {
      final k = _statusKey(c.status);
      counts[k] = (counts[k] ?? 0) + 1;
    }
    const order = ['In process', 'Assigned', 'On hold', 'Resolved', 'Closed'];
    final keys = [for (final k in order) if (counts.containsKey(k)) k];

    Widget chip(String? key, String text, int n, Color? dot) {
      final selected = _activeFilter == key;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Material(
          color: selected ? p.chipSelectedBg : p.chipBg,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => setState(() => _statusFilter = key),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (dot != null) ...[
                    Container(
                      width: 6,
                      height: 6,
                      decoration:
                          BoxDecoration(color: dot, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    '$text $n',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? p.chipSelectedText : p.chipText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            chip(null, 'All', _complaints.length, null),
            for (final k in keys)
              chip(k, k, counts[k]!, complaintStatusColor(k)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(AppThemeConst t) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: t.loadingColor));
    }
    if (_error) {
      return _message_(
        Icons.error_outline_rounded,
        _message.isEmpty ? 'Could not load complaints' : _message,
      );
    }
    if (_complaints.isEmpty) {
      return _message_(Icons.check_circle_outline, 'No open complaints');
    }
    final filter = _activeFilter;
    final shown = filter == null
        ? _complaints
        : _complaints.where((c) => _statusKey(c.status) == filter).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        itemCount: shown.length,
        itemBuilder: (_, i) {
          final c = shown[i];
          return ComplaintCard(
            complaintId: c.tktNumber.isEmpty ? c.complaintId : c.tktNumber,
            name: c.name.isEmpty ? 'NA' : c.name,
            description: c.description.isEmpty ? c.des : c.description,
            status: _mapStatus(c.status),
            statusLabel: c.status.isEmpty ? null : c.status,
            altCustomerId: c.altCustId,
            realComplaintId: c.complaintId,
            onUpdated: _load,
            // LCO ID = alt_custom_number, as on Android's complaints list.
            lcoId: c.altCustomNumber,
            raisedDate: c.date,
            mapUri: c.mapUri,
          );
        },
      ),
    );
  }

  Future<ComplaintOption?> _showDealerDialog(AppThemeConst t) {
    return showGeneralDialog<ComplaintOption>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dealer',
      barrierColor: Colors.black38,
      transitionDuration: const Duration(milliseconds: 200),
      transitionBuilder: (ctx, anim, _, child) {
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(
                CurvedAnimation(parent: anim, curve: Curves.easeOut)),
            child: child,
          ),
        );
      },
      pageBuilder: (ctx, _, _) {
        return Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: MediaQuery.of(ctx).size.width * 0.85,
              constraints: const BoxConstraints(maxWidth: 400, maxHeight: 360),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _dealers.length,
                  itemBuilder: (_, i) {
                    final dealer = _dealers[i];
                    final isSelected = dealer == _selectedDealer;
                    return InkWell(
                      onTap: () => Navigator.pop(ctx, dealer),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14),
                        color: isSelected
                            ? const Color(0xFF0D47A1).withValues(alpha: 0.06)
                            : Colors.transparent,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                dealer.name,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (isSelected)
                              const Icon(Icons.check,
                                  size: 20, color: Color(0xFF0D47A1)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _message_(IconData icon, String text) {
    final t = AppThemeConst.of(context);
    final p = ComplaintsPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: t.emptyStateBg,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: t.emptyStateIconColor, size: 38),
            ),
            const SizedBox(height: 16),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: p.heading, fontWeight: FontWeight.w600, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
