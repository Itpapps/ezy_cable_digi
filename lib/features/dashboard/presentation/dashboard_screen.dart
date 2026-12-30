import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:ezy_cable_digi/features/offline/offline_dashboard_screen.dart';
import 'package:ezy_cable_digi/features/offline/download_records_screen.dart';
import 'package:ezy_cable_digi/features/reports/mini_day_report_screen.dart';
import 'package:ezy_cable_digi/features/reports/monthly_report_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/data/customer.dart';
import '../../payment/payment_options_screen.dart';
import '../../complaints/presentation/complaints_screen.dart';
import '../../complaints/presentation/complaint_details_screen.dart';
import '../../analytics/analytics_screen.dart';
import '../../expenses/add_expenses_screen.dart';
import '../../offline/static_content_screen.dart';
import '../../notifications/data/notification_repository.dart';
import '../../notifications/login_notification_dialog.dart';
import '../../../core/services/auth/session_service.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/services/common/error_handler_service.dart';
import '../../../core/services/offline/offline_sync_service.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/theme/theme_constants.dart';
import '../../../core/widgets/premium_dialog.dart';
import '../../../core/services/location/location_sync_service.dart';
import '../../../main.dart';
import '../../auth/presentation/login/login_screen.dart';
import '../../../widgets/app_drawer.dart';
import '../../../widgets/bottom_nav_bar.dart';
import '../../../widgets/main_frame.dart';
import '../../../widgets/main_header.dart';
import '../../customers/customer_list_screen.dart';
import '../../settings/printer_settings_screen.dart';
import 'dashboard_controller.dart';
import 'dashboard_refresh_signal.dart';
import '../data/repositories/nearest_repository.dart';
import '../../collections/data/pay_later.dart';

enum _FeedType { complaints, unpaid, nearest, payLater }

/// D8: RouteAware listener for [pageRouteObserver] — calls [onReturn] when a
/// full screen above the dashboard is closed back to it.
class _PageReturnWatcher with RouteAware {
  final VoidCallback onReturn;
  _PageReturnWatcher(this.onReturn);

  @override
  void didPopNext() => onReturn();
}

enum _TicketStatus { assigned, inprocess }

class _TicketItem {
  final String ticketId;
  final String name;
  final String description;
  final String customerId;
  final _TicketStatus status;
  final String? statusLabel; // real status text (complaints); null → use enum
  final String
  altCustomerId; // alt_cust_id from OpenComplaint (complaints feed)
  final String
  realComplaintId; // complaint_id from OpenComplaint (complaints feed)
  final Uri? mapUri; // OpenComplaint.mapUri — null: no customer location

  const _TicketItem({
    required this.ticketId,
    required this.name,
    required this.description,
    required this.customerId,
    required this.status,
    this.statusLabel,
    this.altCustomerId = '',
    this.realComplaintId = '',
    this.mapUri,
  });
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends State<DashboardScreen> with RouteAware {
  Widget _getScreen() {
    if (_selectedTab == 1) return const ComplaintsScreen();
    if (_selectedTab == 2) return const AnalyticsScreen();
    if (_selectedTab == 3) {
      return AddExpensesScreen(
        isTab: true,
        onSuccess: () => setState(() => _selectedTab = 0),
      );
    }
    if (_selectedTab == 4) {
      return const StaticContentScreen(
        title: 'About Us',
        body: kDummyAboutUs,
        hideAppBar: true,
      );
    }
    return const SizedBox();
  }

  void setTab(int index) {
    if (mounted) {
      setState(() {
        _selectedTab = index;
      });
    }
  }

  /// The live Dashboard — the root route of an online session. MainFrame
  /// screens (pushed routes, so findAncestorStateOfType cannot see it) use it
  /// for their bottom bar, logo and drawer "Dashboard". Set in initState and
  /// cleared only by the same instance (an old and a new Dashboard can be
  /// mounted together for one transition).
  static DashboardScreenState? current;

  /// The selected bottom-bar tab (MainFrame highlights the same one).
  int get selectedTab => _selectedTab;

  int _selectedTab = 0;
  bool _statsCollapsed = false;

  /// "Tue, 24 Nov · Good afternoon" — the small line above the business name.
  static String _greetingLine() {
    final now = DateTime.now();
    final h = now.hour;
    final part = h < 12
        ? 'Good morning'
        : h < 17
        ? 'Good afternoon'
        : 'Good evening';
    return '${DateFormat('EEE, d MMM').format(now)} · $part';
  }

  // D-B1 / Android DashboardHomeFragment :261-283 — user-type gating.
  //  DEALER/ADMIN: everything. EMPLOYEE: hides ll1 (Due / Month Billing /
  //  Onetime). SERVICE: no DashboardDetails call; hides ll1 + ll2 (all money
  //  cards), ll_operations (quick actions) and the Unpaid/PayLater tabs.
  String get _userType =>
      SessionService.instance.userType.trim().toUpperCase();
  bool get _isService => _userType == 'SERVICE';
  bool get _showMoneyCards => !_isService;
  bool get _showRow1Cards => !_isService && _userType != 'EMPLOYEE';
  _FeedType _feed = _FeedType.complaints;

  // Client-side "Load more" — the APIs return the full list (no server paging,
  // same as Android); we just cap how many cards are BUILT to keep the feed
  // fast (shrinkWrap lists build every item). Resets to 30 on feed switch.
  static const int _feedPage = 30;
  int _feedShown = _feedPage;

  /// Text/outline colour for things drawn straight on the feed background
  /// (blue in the classic theme, light in Premium Light).
  Color get _feedFg => _DashPalette.of(context).feedFg;

  /// Wraps a feed list with a display cap + a "Load more" footer.
  /// [cap] — Android hard-caps some dashboard feeds (unpaid + complaints at 10,
  /// `getItemCount → size>9?10:size`) with NO Load More. When set, show
  /// `min(total, cap)` and no footer. Uncapped feeds keep the 30 + Load More.
  Widget _pagedListView({
    required int total,
    required IndexedWidgetBuilder itemBuilder,
    int? cap,
  }) {
    final limit = cap ?? _feedShown;
    final shown = total <= limit ? total : limit;
    final hasMore = cap == null && total > shown;
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: shown + (hasMore ? 1 : 0),
      itemBuilder: (ctx, i) {
        if (hasMore && i == shown) {
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Center(
              child: OutlinedButton.icon(
                onPressed: () => setState(() => _feedShown += _feedPage),
                icon: const Icon(Icons.expand_more, size: 18),
                label: Text('Load more (${total - shown} more)'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _feedFg,
                  side: BorderSide(color: _feedFg.withValues(alpha: 0.4)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ),
          );
        }
        return itemBuilder(ctx, i);
      },
    );
  }

  // KPI cards (Section 1: dashBoardDetails). Defensive — never crashes the screen.
  final DashboardController _dash = DashboardController();
  void _onDash() {
    if (mounted) setState(() {});
  }

  // Android parity (DashboardHomeFragment.java:1364-1386, 1541-1558):
  // on KPI failure, show a dialog and redirect to LoginScreen.
  void _handleKpiResult() {
    if (!mounted || !_dash.hasError) return;
    final code = _dash.kpiStatusCode;
    if (code == 1) {
      _showKpiErrorDialog(
        title: 'No Details Found!',
        message: _dash.errorMessage ?? 'No Details Found',
      );
    } else if (code == 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${_dash.errorMessage ?? 'Error'}: Contact Support',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    } else {
      _showKpiErrorDialog(
        title: 'Server is busy or Un reachable!',
        message: 'Please login again after sometime',
      );
    }
  }

  // D8: KPIs now reload on every return, so never stack a second KPI error
  // dialog on top of one that is still open.
  bool _kpiDialogOpen = false;

  void _showKpiErrorDialog({required String title, required String message}) {
    if (!mounted || _kpiDialogOpen) return;
    _kpiDialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              if (!mounted) return;
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const LoginScreen()),
                (route) => false,
              );
            },
            child: const Text('OK'),
          ),
        ],
      ),
    ).whenComplete(() => _kpiDialogOpen = false);
  }

  // DUMMY login-notification popup — one-shot guard so it shows only once.
  bool _notificationShown = false;

  // ── Lifecycle ──────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    current = this;
    LocationSyncService.instance.onScreenOpened(TrackingScreen.dashboard);
    _dash.addListener(_onDash);
    // D-B1: Android never calls DashboardDetails for SERVICE users.
    if (!_isService) {
      _dash.loadKpis().then((_) => _handleKpiResult());
    }
    _dash
        .loadWallet(); // Android: lcowallet() on dashboard create (DEALER/ADMIN)
    _dash.loadComplaints(); // Complaints is the default feed tab.
    // DUMMY login notification popup (demo only). Comment out this line to
    // disable it until the real API is ready.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _showLoginNotification(),
    );
    _autoSyncOfflinePayments(); // B-B1
  }

  /// B-B1 / Android MainActivity.onCreate → synvkkm() (:423, :910-919): when the
  /// online dashboard opens with pending offline payments and a network, send
  /// them in the background. Same single-flight sync as Sync/Clear (rejected
  /// payments stay pending). No machine-ID check, exactly like Android (user's
  /// decision). Never throws; silent when nothing is pending or offline.
  Future<void> _autoSyncOfflinePayments() async {
    try {
      final pending = await DatabaseHelper().getOfflinePaidCount();
      if (pending == 0) return;
      final conn = await Connectivity().checkConnectivity();
      if (conn.contains(ConnectivityResult.none)) return;
      final r = await OfflineSyncService.instance.syncPendingToServer();
      if (!mounted) return;
      if (r.failed > 0) {
        showPremiumSnackBar(
            context, 'Synced ${r.synced} record(s), ${r.failed} not synced',
            isError: true);
      } else if (r.synced > 0) {
        showPremiumSnackBar(context, 'Synced ${r.synced} record(s)',
            isSuccess: true);
      }
    } catch (error, stackTrace) {
      ErrorHandlerService.recordError(error, stackTrace,
          reason: 'Dashboard offline auto-sync');
    }
  }

  // DUMMY login notification popup — runs once after the first frame, over the
  // painted dashboard. To go live later, only NotificationRepository
  // .fetchLoginNotification()'s body changes (dummy → API); this stays the same.
  Future<void> _showLoginNotification() async {
    if (_notificationShown || !mounted) return;
    _notificationShown = true;
    // ALL notifications in ONE scrollable popup (not multiple popups).
    final list = await NotificationRepository.instance
        .fetchLoginNotifications();
    if (list.isEmpty || !mounted) return;
    await showPremiumDialog<void>(
      context: context,
      barrierDismissible: false,
      child: LoginNotificationDialog(notifications: list),
    );
  }

  // D8: separate listener on the page-only observer, so only a full screen
  // closing back to the dashboard reloads it (dialogs / sheets never do).
  late final _PageReturnWatcher _pageWatcher =
      _PageReturnWatcher(_onReturnedFromScreen);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)!;
    routeObserver.subscribe(this, route);
    if (route is PageRoute) pageRouteObserver.subscribe(_pageWatcher, route);
  }

  @override
  void dispose() {
    if (identical(current, this)) current = null;
    routeObserver.unsubscribe(this);
    pageRouteObserver.unsubscribe(_pageWatcher);
    LocationSyncService.instance.stopDashboardTracking();
    _dash.removeListener(_onDash);
    _dash.dispose();
    super.dispose();
  }

  @override
  void didPushNext() =>
      LocationSyncService.instance.onScreenOpened(TrackingScreen.other);

  @override
  void didPopNext() {
    LocationSyncService.instance.onScreenOpened(TrackingScreen.dashboard);
  }

  /// D8 / Android DashboardHomeFragment.onCreateView (:262-283): every return
  /// to the dashboard (changeFragment replace) RE-CREATES it, so the KPIs,
  /// the wallet and the COMPLAINTS feed reload and the feed resets to the
  /// default (Complaints); getunpaiddata stays lazy (re-tapping Unpaid
  /// force-refetches). Previously Flutter did this only after a payment.
  /// Called only when a full screen is popped back to the dashboard (never
  /// for dialogs/sheets). Every load below is crash-safe (never throws, keeps
  /// ₹0.00/empty on failure) and single-flight (a call while the same load is
  /// running is skipped), so quick back-and-forth can't stack requests.
  void _onReturnedFromScreen() {
    if (!mounted) return;
    // The payment flag is now covered by this reload — clear it so it can't
    // linger and fire later.
    DashboardRefreshSignal.instance.consumeKpiDirty();
    try {
      if (!_isService) {
        _dash.loadKpis().then((_) => _handleKpiResult()); // D-B1
      }
      _dash.loadWallet();
      setState(() {
        _feed = _FeedType.complaints;
        _feedShown = _feedPage;
      });
      _dash.loadComplaints(force: true);
    } catch (error, stackTrace) {
      // Defensive only — the loads above never throw synchronously.
      ErrorHandlerService.recordError(error, stackTrace,
          reason: 'Dashboard reload on return');
    }
  }

  // ── Build ──────
  @override
  Widget build(BuildContext context) {
    final t = AppThemeConst.of(context);
    final p = _DashPalette.of(context);
    // Dark header / bottom bar only on the Dashboard tab (the other tabs are
    // not dark-mode screens yet).
    final darkChrome = p.isDark && (_selectedTab == 0 || _selectedTab == 1);
    // Back on a sub-tab returns to the Dashboard tab; back on the Dashboard tab
    // shows Android's "Close Application?" confirm before exiting the app
    // (DashboardHomeFragment OnBackPressedCallback:172-209 parity).
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_selectedTab != 0) {
          setState(() => _selectedTab = 0);
          return;
        }
        // Android parity: "Yes" → EXIT=true → the app closes (LoginActivity
        // finishes the cleared task); "No" → stay.
        final leave = await showPremiumConfirm(
          context: context,
          title: 'Close Application?',
          body: 'Are you sure you want to logout? \n Click \'Yes\' to Logout!',
          confirmLabel: 'Yes',
          cancelLabel: 'No',
        );
        if (leave) {
          await SystemNavigator.pop();
        }
      },
      child: Scaffold(
        drawer: const AppDrawer(),
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(62),
          // Android parity (MainActivity toolbar_logo): the logo returns to
          // the Dashboard tab. Same header as every MainFrame screen.
          child: MainHeader(onLogoTap: () => setTab(0), dark: darkChrome),
        ),
        bottomNavigationBar: BottomNavBar(
          dark: darkChrome,
          currentIndex: _selectedTab,
          onChanged: (i) {
            // D-B3 / Android MainActivity :186-200: Expenses opens only with
            // the role's `expenses` permission; otherwise "No Access".
            if (!MainNav.tabAllowed(context, i)) return;
            setState(() => _selectedTab = i);
          },
        ),
        body: _selectedTab == 0
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Fixed-blue hero: business header + KPI + Quick Actions.
                  //    Full-bleed blue in BOTH themes (3-B2 will NOT touch this).
                  Container(
                    color: p.pageBg ?? t.scaffoldBg,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // ── Date + greeting, then the business name ──────────
                          Text(
                            _greetingLine(),
                            style: TextStyle(
                              color: p.heading.withValues(alpha: 0.75),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              // Name first, the collapse toggle right after it
                              // (Flexible: a long name still ellipsizes).
                              Flexible(
                                child: Text(
                                  SessionService
                                          .instance.businessName.isNotEmpty
                                      ? SessionService.instance.businessName
                                      : 'itp',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: p.heading,
                                    fontSize: 24,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ),
                              if (_showMoneyCards) ...[ // D-B1: no cards → no toggle
                              const SizedBox(width: 8),
                              IconButton(
                                onPressed: () => setState(
                                  () => _statsCollapsed = !_statsCollapsed,
                                ),
                                icon: Icon(
                                  _statsCollapsed
                                      ? Icons.keyboard_arrow_down
                                      : Icons.keyboard_arrow_up,
                                  color: p.heading,
                                  size: 20,
                                ),
                                tooltip: _statsCollapsed
                                    ? 'Show summary'
                                    : 'Hide summary',
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints.tightFor(
                                  width: 26,
                                  height: 26,
                                ),
                                padding: EdgeInsets.zero,
                                style: IconButton.styleFrom(
                                  backgroundColor: p.iconButtonBg,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                              ],
                            ],
                          ),
                          // Collapsible gradient stat cards (Row 1 + Row 2).
                          // D-B1: SERVICE sees no money cards (Android ll1+ll2).
                          if (_showMoneyCards)
                          AnimatedSize(
                            duration: const Duration(milliseconds: 250),
                            curve: Curves.easeInOut,
                            alignment: Alignment.topCenter,
                            child: _statsCollapsed
                                ? SingleChildScrollView(
                                    // Compact summary when collapsed — a horizontally
                                    // scrollable ticker (swipe if it overflows), so
                                    // big amounts stay full-size. Read-only.
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: [
                                        for (final chip
                                            in <(String, String, Color)>[
                                              // D-B1: Due/Bill/Onetime hidden
                                              // for EMPLOYEE (Android ll1).
                                              if (_showRow1Cards) ...[
                                              (
                                                'Due',
                                                _dash.dueAmountText,
                                                AppColors.dashDotDue,
                                              ),
                                              (
                                                'Bill',
                                                _dash.monthBillingText,
                                                AppColors.dashDotBilling,
                                              ),
                                              (
                                                'Onetime',
                                                _dash.onetimeChargesText,
                                                AppColors.dashDotOnetime,
                                              ),
                                              ],
                                              if (_dash.showLcoWallet)
                                                (
                                                  'Wallet',
                                                  _dash.lcoWalletText,
                                                  AppColors.dashDotWallet,
                                                ),
                                              (
                                                'Coll',
                                                _dash.collectionsText,
                                                AppColors.dashDotCollections,
                                              ),
                                            ])
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              right: 14,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Container(
                                                  width: 6,
                                                  height: 6,
                                                  decoration: BoxDecoration(
                                                    color: chip.$3,
                                                    shape: BoxShape.circle,
                                                  ),
                                                ),
                                                const SizedBox(width: 5),
                                                Text(
                                                  '${chip.$1}: ${chip.$2}',
                                                  style: TextStyle(
                                                    color: p.heading,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  )
                                : Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    // One hero card: Collections on top, the
                                    // other amounts as small tiles inside it.
                                    // Same values, titles and visibility rules
                                    // as the old separate cards.
                                    child: _KpiHeroCard(
                                      title: 'Collections',
                                      amount: _dash.collectionsText,
                                      // Android parity: Collections card tap opens the
                                      // Employee Collection report (Report_EmpCollect →
                                      // MonthlyReportScreen), same target as the Monthly
                                      // Report quick-action and Reports Home tile.
                                      onTap: () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const MonthlyReportScreen(),
                                        ),
                                      ),
                                      stats: [
                                        // D-B1: Due / Month Billing / Onetime
                                        // hidden for EMPLOYEE (Android ll1).
                                        if (_showRow1Cards) ...[
                                          _MiniStatData(
                                            'Due Amount',
                                            _dash.dueAmountText,
                                            '',
                                            AppColors.dashTileDue,
                                          ),
                                          _MiniStatData(
                                            'Month Billing',
                                            _dash.monthBillingText,
                                            'This month',
                                            AppColors.dashTileBilling,
                                          ),
                                          _MiniStatData(
                                            'Onetime Ch...',
                                            _dash.onetimeChargesText,
                                            'Installations',
                                            AppColors.dashTileOnetime,
                                          ),
                                        ],
                                      ],
                                      // LCO Wallet — Android shows it only
                                      // when useLcoDeposit==1 (ll_lcowallet).
                                      // Full-width glassy green tile.
                                      wallet: _dash.showLcoWallet
                                          ? _MiniStatData(
                                              'LCO Wallet',
                                              _dash.lcoWalletText,
                                              'Available',
                                              AppColors.dashTileWallet,
                                            )
                                          : null,
                                    ),
                                  ),
                          ),

                          // D-B1: SERVICE has no quick actions (Android
                          // ll_operations GONE).
                          if (!_isService) ...[
                          const SizedBox(height: 10),

                          // ── Row 3: Quick Actions — horizontal scroll ───────────────────
                          Container(
                            decoration: BoxDecoration(
                              color: p.surface,
                              borderRadius: BorderRadius.circular(20),
                              // Premium Light / dark: a hairline border so the
                              // card separates from the page.
                              border: p.surfaceBorder,
                              boxShadow: [
                                BoxShadow(
                                  color: p.shadow,
                                  blurRadius: 18,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 6,
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              child: Row(
                                // Top-align so one-line labels (Settings)
                                // keep their icon level with the others.
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _QuickActionTile(
                                    icon: Iconsax.user_tag,
                                    label: 'Customer List',
                                    colors: AppColors.qaCustomerList,
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            const CustomerListScreen(),
                                      ),
                                    ),
                                  ),
                                  _QuickActionTile(
                                    icon: Iconsax.document_download,
                                    label: 'Download Data',
                                    colors: AppColors.qaDownloadData,
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) =>
                                            const DownloadRecordsScreen(),
                                      ),
                                    ),
                                  ),
                                  _QuickActionTile(
                                    icon: Iconsax.search_status,
                                    label: 'Offline Search',
                                    colors: AppColors.qaOfflineSearch,
                                    onTap: () async {
                                      if (!await offlineDataMatchesDealer()) {
                                        if (!context.mounted) return;
                                        await showIdMismatch(context);
                                        return;
                                      }
                                      // Same as the drawer's "Switch to Offline
                                      // Mode": Android "Internet Connected" info
                                      // dialog before entering.
                                      final conn =
                                          await Connectivity().checkConnectivity();
                                      final online = !conn
                                          .contains(ConnectivityResult.none);
                                      if (!context.mounted) return;
                                      if (online) {
                                        final ok = await showPremiumConfirm(
                                          context: context,
                                          title: 'Internet Connected',
                                          body:
                                              'You are connected to internet. You can turn off internet connection in OFFLINE MODE.',
                                          confirmLabel: 'OK',
                                          cancelLabel: 'Cancel',
                                        );
                                        if (!ok || !context.mounted) return;
                                      }
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const OfflineDashboardScreen(),
                                        ),
                                      );
                                    },
                                  ),
                                  _QuickActionTile(
                                    icon: Iconsax.calendar_1,
                                    label: 'Miniday Report',
                                    colors: AppColors.qaMinidayReport,
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const MiniDayReportScreen(),
                                        ),
                                      );
                                    },
                                  ),
                                  _QuickActionTile(
                                    icon: Iconsax.chart_2,
                                    label: 'Monthly Report',
                                    colors: AppColors.qaMonthlyReport,
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const MonthlyReportScreen(),
                                        ),
                                      );
                                    },
                                  ),
                                  _QuickActionTile(
                                    icon: Iconsax.setting_2,
                                    label: 'Settings',
                                    colors: AppColors.qaSettings,
                                    onTap: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              const PrinterSettingsScreen(),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                          ],
                        ], // close hero inner Column children (A,B,C,D)
                      ), // close hero inner Column
                    ), // close hero Padding
                  ), // close hero Container
                  // ── Blue feed backdrop — the ONLY thing 3-B2 will re-theme.
                  //    3-B1: still AppColors.primary → no visual change.
                  Expanded(
                    child: Container(
                      color: p.pageBg ?? t.scaffoldBg,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                        child: _buildFeedSection(),
                      ),
                    ),
                  ),
                ], // close outer Column children
              ) // close outer Column
            : _getScreen(),
      ),
    );
  }

  // The white feed card (filter chips + divider + the selected feed list),
  // extracted verbatim from the dashboard body — behaviour is UNCHANGED. Step 2
  // will place this inside an Expanded so only the feed scrolls under a fixed
  // header (the KPI cards + quick actions), matching Android's dashboard.
  /// True while the CURRENTLY SELECTED feed is re-fetching after its first
  /// successful load — i.e. a refresh, not the initial load.
  ///
  /// Read-only: derived purely from the loading/loaded flags the controller
  /// already maintains and already broadcasts via notifyListeners(). It adds no
  /// state, and deliberately ignores loadKpis()/loadWallet() — those run
  /// concurrently but render in the cards above this one, so letting them drive
  /// this bar would point it at content it does not describe.
  ///
  /// The `loaded` half is what preserves the first-load experience: on the very
  /// first fetch `loaded` is false, so this stays false and _FeedSkeleton owns
  /// the feedback exactly as before.
  bool get _selectedFeedRefreshing {
    switch (_feed) {
      case _FeedType.complaints:
        return _dash.complaintsLoading && _dash.complaintsLoaded;
      case _FeedType.unpaid:
        return _dash.unpaidLoading && _dash.unpaidLoaded;
      case _FeedType.nearest:
        return _dash.nearestLoading && _dash.nearestLoaded;
      case _FeedType.payLater:
        return _dash.payLaterLoading && _dash.payLaterLoaded;
    }
  }

  Widget _buildFeedSection() {
    final p = _DashPalette.of(context);
    void select(_FeedType f, VoidCallback load) {
      setState(() {
        _feed = f;
        _feedShown = _feedPage;
      });
      load();
    }

    final chips = <Widget>[
      _FeedChip(
        label: 'Complaints',
        selected: _feed == _FeedType.complaints,
        count: _dash.complaintsLoaded ? _dash.complaints.length : null,
        onTap: () => select(
          _FeedType.complaints,
          () => _dash.loadComplaints(force: true),
        ),
      ),
      // D-B1: SERVICE gets Complaints + Nearest only (Android ll_tabs GONE →
      // ll_tabs1).
      if (!_isService)
        _FeedChip(
          label: 'Unpaid',
          selected: _feed == _FeedType.unpaid,
          // Dashboard-owned fetch (force = fresh each tap, like Complaints).
          // Decoupled from CustomerListProvider so the Customer List screen's
          // filters never bleed in.
          onTap: () =>
              select(_FeedType.unpaid, () => _dash.loadUnpaid(force: true)),
        ),
      _FeedChip(
        label: 'Nearest',
        selected: _feed == _FeedType.nearest,
        onTap: () =>
            select(_FeedType.nearest, () => _dash.loadNearest(force: true)),
      ),
      if (!_isService) // D-B1
        _FeedChip(
          label: 'PayLater',
          selected: _feed == _FeedType.payLater,
          onTap: () =>
              select(_FeedType.payLater, () => _dash.loadPayLater(force: true)),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Segmented tab bar — its own white card; equal-width tabs.
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(16),
            border: p.surfaceBorder,
            boxShadow: [
              BoxShadow(
                color: p.shadow,
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              for (var i = 0; i < chips.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(child: chips[i]),
              ],
            ],
          ),
        ),
        // Refresh feedback: a 2px slot that never moves the list. Driven only
        // by the SELECTED feed's own loading flag; first load still shows the
        // _FeedSkeleton.
        SizedBox(
          height: 2,
          child: _selectedFeedRefreshing
              ? LinearProgressIndicator(
                  minHeight: 2,
                  backgroundColor: Colors.transparent,
                  color: p.feedFg,
                  semanticsLabel: 'Refreshing',
                )
              : null,
        ),
        if (_feed == _FeedType.complaints)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 8, 2, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Open complaints',
                    style: TextStyle(
                      color: p.heading,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                // Opens the Complaints tab (same as the bottom bar).
                GestureDetector(
                  onTap: () {
                    if (MainNav.tabAllowed(context, 1)) setTab(1);
                  },
                  child: Text(
                    'View all',
                    style: TextStyle(
                      color: p.link,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          const SizedBox(height: 10),
        // The feed fills the remaining height and is the ONLY thing that
        // scrolls (the tabs above stay fixed). LayoutBuilder + a viewport
        // min-height keeps the empty/error messages vertically centred.
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: _feed == _FeedType.unpaid
                      ? _buildUnpaidFeed()
                      : _feed == _FeedType.complaints
                      ? _buildComplaintsFeed()
                      : _feed == _FeedType.payLater
                      ? _buildPayLaterFeed()
                      : _buildNearestFeed(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Unpaid feed (real `unpaidCustomers` via DashboardController.loadUnpaid) ──
  // Defensive: loading / error / empty states; never crashes. One feed failing
  // does not affect the KPI cards or the other tabs.
  Widget _buildUnpaidFeed() {
    if (_dash.unpaidLoading && !_dash.unpaidLoaded) {
      return const _FeedSkeleton();
    }
    if (_dash.unpaidError) {
      return _feedMessage(
        Iconsax.warning_2,
        _dash.unpaidMessage.isEmpty
            ? 'Could not load unpaid customers'
            : _dash.unpaidMessage,
        onRetry: () => _dash.loadUnpaid(force: true),
      );
    }
    final list = _dash.unpaidCustomers;
    if (list.isEmpty) {
      return _feedMessage(Iconsax.tick_circle, 'No unpaid customers');
    }
    // The customers shown on the dashboard (max 10) — Payment Details ◄ / ►
    // moves through exactly these.
    final shownList = list.take(10).toList();
    return _pagedListView(
      total: list.length,
      cap: 10, // Android UnpaidNewAdapter caps the dashboard preview at 10.
      itemBuilder: (_, i) => _UnpaidCard(
        customer: list[i],
        isLast: i == list.length - 1,
        unpaidList: shownList,
        index: i,
      ),
    );
  }

  // ── Complaints feed (real `getopencomplaintslist` via DashboardController) ──
  // Reuses _TicketCard (status badge + Update Status → ComplaintDetailsScreen),
  // which fits a complaint. Defensive: loading / error / empty; never crashes.
  Widget _buildComplaintsFeed() {
    if (_dash.complaintsLoading && !_dash.complaintsLoaded) {
      return const _FeedSkeleton();
    }
    if (_dash.complaintsError) {
      return _feedMessage(
        Iconsax.warning_2,
        _dash.complaintsMessage.isEmpty
            ? 'Could not load complaints'
            : _dash.complaintsMessage,
        onRetry: () => _dash.loadComplaints(force: true),
      );
    }
    final list = _dash.complaints;
    if (list.isEmpty) {
      return _feedMessage(Iconsax.tick_circle, 'No complaints');
    }
    return _pagedListView(
      total: list.length,
      cap:
          10, // Android OpenComplaints adapter caps the dashboard preview at 10.
      itemBuilder: (_, i) {
        final c = list[i];
        final desc = c.description.isEmpty ? c.des : c.description;
        final item = _TicketItem(
          ticketId: c.tktNumber.isEmpty ? c.complaintId : c.tktNumber,
          name: c.name.isEmpty ? 'NA' : c.name,
          description: 'Description : $desc',
          // "LCO Customer ID" = alt_custom_number, matching Android
          // OpenComplaints_RecyclerView_Adapter:57 (getAltCustomNumber()) — NOT
          // the internal customer_id, which is a different number.
          customerId: c.altCustomNumber,
          status: _mapComplaintStatus(c.status),
          statusLabel: c.status.isEmpty ? null : c.status,
          altCustomerId: c.altCustId,
          realComplaintId: c.complaintId,
          mapUri: c.mapUri,
        );
        return _TicketCard(
          item: item,
          isLast: i == list.length - 1,
          onRefresh: () {
            _dash.loadComplaints(force: true);
            setState(() {});
          },
        );
      },
    );
  }

  _TicketStatus _mapComplaintStatus(String status) {
    final s = status.toUpperCase();
    if (s.contains('PROCESS') || s.contains('PROGRESS')) {
      return _TicketStatus.inprocess;
    }
    return _TicketStatus.assigned;
  }

  // ── Pay Later feed (real scheduled_collection_data via DashboardController) ─
  Widget _buildPayLaterFeed() {
    if (_dash.payLaterLoading && !_dash.payLaterLoaded) {
      return const _FeedSkeleton();
    }
    if (_dash.payLaterError) {
      return _feedMessage(
        Iconsax.warning_2,
        _dash.payLaterMessage.isEmpty
            ? 'Could not load pay later'
            : _dash.payLaterMessage,
        onRetry: () => _dash.loadPayLater(force: true),
      );
    }
    final list = _dash.payLaterItems;
    if (list.isEmpty) {
      return _feedMessage(Iconsax.tick_circle, 'No scheduled collections');
    }
    return _pagedListView(
      total: list.length,
      itemBuilder: (_, i) =>
          _PayLaterCard(item: list[i], isLast: i == list.length - 1),
    );
  }

  // ── Nearest feed (real NearestNextCustomer via DashboardController) ─────────
  Widget _buildNearestFeed() {
    if (_dash.nearestLoading && !_dash.nearestLoaded) {
      return const _FeedSkeleton();
    }
    if (_dash.nearestError) {
      return _feedMessage(
        Iconsax.warning_2,
        _dash.nearestMessage.isEmpty
            ? 'Could not load nearest customers'
            : _dash.nearestMessage,
        onRetry: () => _dash.loadNearest(force: true),
      );
    }
    final list = _dash.nearestItems;
    if (list.isEmpty) {
      return _feedMessage(Iconsax.location, 'No nearby customers found');
    }
    return _pagedListView(
      total: list.length,
      itemBuilder: (_, i) {
        final n = list[i];
        return _NearestCard(item: n, isLast: i == list.length - 1);
      },
    );
  }

  Widget _feedMessage(IconData icon, String text, {VoidCallback? onRetry}) {
    // The feed now sits on the page background (blue in the classic theme).
    final light = _DashPalette.of(context).isLight;
    final fg = _feedFg;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Center(
        child: Column(
          children: [
            Icon(
              icon,
              color: light ? Colors.black26 : Colors.white54,
              size: 34,
            ),
            const SizedBox(height: 8),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: light ? Colors.black45 : Colors.white70,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Retry'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: fg,
                  side: BorderSide(color: fg.withValues(alpha: 0.4)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Dashboard palette — picks the light or dark colour for each part. Dark
// follows the phone's dark mode (same as Collection Schedule). Every colour
// comes from AppColors.
// ─────────────────────────────────────────────────────────────────────────────
class _DashPalette {
  /// Phone is in dark mode.
  final bool isDark;

  /// Premium Light theme (Theme 2) and the phone is not in dark mode.
  final bool isLight;

  const _DashPalette._(this.isDark, this.isLight);

  factory _DashPalette.of(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return _DashPalette._(dark, !dark && AppThemeConst.of(context).isLight);
  }

  /// Page background (null = keep the theme's own scaffold colour).
  Color? get pageBg => isDark ? AppColors.dashDarkPage : null;

  /// Text drawn straight on the page (greeting, headings).
  Color get heading => isLight ? AppColors.navy : Colors.white;
  Color get link => isDark ? AppColors.dashDarkLink : heading;
  Color get iconButtonBg => isLight
      ? AppColors.navy.withValues(alpha: 0.08)
      : Colors.white.withValues(alpha: isDark ? 0.12 : 0.18);

  /// White cards in light, dark surface in dark.
  Color get surface => isDark ? AppColors.dashDarkSurface : Colors.white;
  Border? get surfaceBorder {
    if (isDark) return Border.all(color: AppColors.dashDarkBorder);
    return isLight ? Border.all(color: AppColors.dashLightBorder) : null;
  }

  Color get shadow => isLight
      ? AppColors.navy.withValues(alpha: 0.08)
      : Colors.black.withValues(alpha: isDark ? 0.35 : 0.10);

  // Card text
  Color get ink => isDark ? AppColors.dashDarkInk : AppColors.dashCardText;
  Color get label => isDark ? AppColors.dashDarkLabel : AppColors.dashCardLabel;
  Color get quickActionLabel =>
      isDark ? AppColors.dashDarkInk : AppColors.textPrimary;
  Color get panel => isDark ? AppColors.dashDarkPanel : AppColors.dashCardPanel;

  // Tabs
  Color get tabSelectedBg =>
      isDark ? AppColors.dashDarkTabSelected : AppColors.dashTabSelectedBg;
  Color get tabSelectedText =>
      isDark ? Colors.white : AppColors.dashCardText;
  Color get tabUnselectedText =>
      isDark ? AppColors.dashDarkLabel : AppColors.dashTabUnselectedText;
  Color get badge => isDark ? AppColors.dashDarkBadge : AppColors.dashCountBadge;

  // Collections card: glass on the blue page, solid gradient otherwise.
  bool get heroGlass => !isDark && !isLight;
  List<Color> get heroGradient =>
      isDark ? AppColors.dashDarkHeroGradient : AppColors.dashHeroGradient;

  // Map button
  Color get mapButtonBg =>
      isDark ? AppColors.dashDarkPanel : AppColors.dashMapButtonBg;
  Color get mapButtonBorder =>
      isDark ? AppColors.dashDarkPanelBorder : AppColors.dashMapButtonBorder;
  Color get mapIcon => isDark ? AppColors.dashDarkLink : AppColors.dashButtonBlue;

  /// Status pill text — darker on white, lighter on the dark card.
  Color statusText(Color c) =>
      Color.lerp(c, isDark ? Colors.white : Colors.black, isDark ? 0.35 : 0.25)!;
  double get statusPillAlpha => isDark ? 0.20 : 0.12;

  // Loading skeleton
  Color get skeletonBg =>
      isDark ? AppColors.dashDarkSurface : Colors.white.withValues(alpha: 0.92);
  Color get skeletonBorder =>
      isDark ? AppColors.dashDarkBorder : AppColors.dashSkeletonBorder;
  Color get skeletonBar =>
      isDark ? AppColors.dashDarkPanel : AppColors.dashSkeletonBar;

  /// Messages / Load more drawn on the page background.
  Color get feedFg => isLight ? AppColors.primary : Colors.white;
}

// ─────────────────────────────────────────────────────────────────────────────
// Feed skeleton — lightweight placeholder cards while a feed's API is loading.
// ─────────────────────────────────────────────────────────────────────────────
class _FeedSkeleton extends StatelessWidget {
  const _FeedSkeleton();
  @override
  Widget build(BuildContext context) {
    final p = _DashPalette.of(context);
    return Column(
      children: List.generate(3, (_) {
        return Container(
          height: 78,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: p.skeletonBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: p.skeletonBorder),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _bar(140, 12, p.skeletonBar),
              const SizedBox(height: 10),
              _bar(90, 10, p.skeletonBar),
            ],
          ),
        );
      }),
    );
  }

  Widget _bar(double w, double h, Color color) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(6),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// KPI hero card — Collections (big, tappable, trend line) + the other amounts as
// small glass tiles inside the same card. Presentation only: titles, values
// and visibility rules come from the dashboard exactly as before.
// ─────────────────────────────────────────────────────────────────────────────
class _MiniStatData {
  final String title;
  final String amount;
  final String subtitle;
  final Color dot;
  const _MiniStatData(this.title, this.amount, this.subtitle, this.dot);
}

class _KpiHeroCard extends StatelessWidget {
  final String title;
  final String amount;
  final VoidCallback onTap;
  final List<_MiniStatData> stats;

  /// LCO Wallet (null = hidden) — its own full-width tile under the others.
  final _MiniStatData? wallet;

  const _KpiHeroCard({
    required this.title,
    required this.amount,
    required this.onTap,
    required this.stats,
    this.wallet,
  });

  /// "₹2683.00" → bold "₹2683" + smaller ".00". Text is unchanged.
  static TextSpan _amountSpan(String amount) {
    const big = TextStyle(
      fontSize: 28,
      color: Colors.white,
      fontWeight: FontWeight.w900,
      letterSpacing: 0.2,
    );
    final dot = amount.lastIndexOf('.');
    if (dot <= 0 || dot == amount.length - 1) {
      return TextSpan(text: amount, style: big);
    }
    return TextSpan(
      style: big,
      children: [
        TextSpan(text: amount.substring(0, dot)),
        TextSpan(
          text: amount.substring(dot),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Colors.white.withValues(alpha: 0.80),
          ),
        ),
      ],
    );
  }

  Widget _tiles() {
    final tiles = [for (final s in stats) _MiniStat(data: s)];
    Widget row(List<Widget> items) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: items[i]),
          ],
        ],
      ),
    );
    // Up to 3 tiles share one row; more become 2 × 2 so the amounts stay
    // readable on small phones.
    if (tiles.length <= 3) return row(tiles);
    return Column(
      children: [
        row(tiles.sublist(0, 2)),
        const SizedBox(height: 8),
        row(tiles.sublist(2)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _DashPalette.of(context);
    const radius = 22.0;
    return Container(
      decoration: BoxDecoration(
        // Blue theme: frosted glass on the blue page. Premium Light and dark
        // mode use a solid blue gradient so the card stands out on the page.
        gradient: p.heroGlass
            ? LinearGradient(
                colors: [
                  Colors.white.withValues(alpha: 0.20),
                  Colors.white.withValues(alpha: 0.08),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : LinearGradient(
                colors: p.heroGradient,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Collections — only this part is tappable (the Due / Billing /
          // Onetime / Wallet amounts have no action, as before).
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.white.withValues(alpha: 0.85),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      // Large amounts truncate with "…" (Android parity);
                      // only the decimals are drawn smaller.
                      Text.rich(
                        _amountSpan(amount),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // Decorative trend line (replaces the old Lottie chart).
                const SizedBox(
                  width: 92,
                  height: 36,
                  child: CustomPaint(painter: _SparklinePainter()),
                ),
              ],
            ),
          ),
          if (stats.isNotEmpty) ...[const SizedBox(height: 14), _tiles()],
          if (wallet != null) ...[
            const SizedBox(height: 8),
            _WalletTile(data: wallet!),
          ],
        ],
      ),
    );
  }
}

/// Soft white trend line with an end dot (decoration only, not real data).
class _SparklinePainter extends CustomPainter {
  const _SparklinePainter();

  static const _ys = [0.80, 0.62, 0.70, 0.50, 0.58, 0.40, 0.46, 0.12];

  @override
  void paint(Canvas canvas, Size size) {
    final pts = [
      for (var i = 0; i < _ys.length; i++)
        Offset(size.width * i / (_ys.length - 1), size.height * _ys[i]),
    ];
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final p = pts[i - 1];
      final c = pts[i];
      final mx = (p.dx + c.dx) / 2;
      path.cubicTo(mx, p.dy, mx, c.dy, c.dx, c.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(pts.last, 3.5, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SparklinePainter oldDelegate) => false;
}

/// LCO Wallet — full-width glass tile: wallet badge, title + amount and the
/// "Available" pill.
class _WalletTile extends StatelessWidget {
  final _MiniStatData data;
  const _WalletTile({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.account_balance_wallet_outlined,
              color: AppColors.dashWalletIcon,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  data.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    data.amount,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (data.subtitle.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: data.dot,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    data.subtitle,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Due Amount / Month Billing / Onetime Charges — small glass tile: coloured
/// dot + title, white amount underneath.
class _MiniStat extends StatelessWidget {
  final _MiniStatData data;
  const _MiniStat({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 9),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: data.dot,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  data.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.15,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              data.amount,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Quick Action Tile — coloured gradient icon square + label (same actions).
// ─────────────────────────────────────────────────────────────────────────────
class _QuickActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final List<Color> colors;
  final VoidCallback onTap;

  const _QuickActionTile({
    required this.icon,
    required this.label,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 70,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: colors,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: colors.last.withValues(alpha: 0.30),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Icon(icon, color: Colors.white, size: 22),
            ),
            const SizedBox(height: 6),
            // Two lines like the design ("Download / Data").
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: _DashPalette.of(context).quickActionLabel,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feed Filter Chip — one tab of the segmented bar (selected = soft pill,
// optional count badge).
// ─────────────────────────────────────────────────────────────────────────────
class _FeedChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  const _FeedChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  @override
  Widget build(BuildContext context) {
    final p = _DashPalette.of(context);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? p.tabSelectedBg : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? p.tabSelectedText : p.tabUnselectedText,
                ),
              ),
              if (count != null && count! > 0) ...[
                const SizedBox(width: 6),
                Container(
                  constraints: const BoxConstraints(minWidth: 18),
                  height: 18,
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.badge,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    '$count',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Ticket Card
// ─────────────────────────────────────────────────────────────────────────────
class _TicketCard extends StatelessWidget {
  final _TicketItem item;
  final bool isLast;
  final VoidCallback? onRefresh; // called after a successful status update

  const _TicketCard({required this.item, required this.isLast, this.onRefresh});

  /// Maps the real backend status string to its display colour.
  /// Mirrors the Android app badge colours for each known status value.
  static Color _statusColor(String s) {
    final u = s.toUpperCase();
    if (u.contains('ASSIGN')) return AppColors.statusAssigned; // blue
    if (u.contains('PROCESS') || u.contains('PROGRESS'))
      return AppColors.statusInProcess; // amber
    if (u.contains('HOLD')) return AppColors.statusHold; // red
    if (u.contains('RESOLV')) return AppColors.statusResolved; // green
    if (u.contains('CLOS')) return AppColors.statusClosed; // grey
    return AppColors.statusAssigned; // default → blue
  }

  /// Android OpenComplaints_RecyclerView_Adapter :78-117 (map icon): Google
  /// Maps directions to the customer, or "Location details not found.".
  void _openMap(BuildContext context) {
    final uri = item.mapUri;
    if (uri == null) {
      showPremiumSnackBar(context, 'Location details not found.');
      return;
    }
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final isAssigned = item.status == _TicketStatus.assigned;
    final statusText =
        item.statusLabel ?? (isAssigned ? 'ASSIGNED' : 'INPROCESS');
    final statusColor = _statusColor(statusText);
    final p = _DashPalette.of(context);

    // "Hrithik Test" → "HT"; one word → first letter.
    final words = item.name
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final initials = words.isEmpty
        ? '?'
        : words.take(2).map((w) => w[0].toUpperCase()).join();

    // "INPROCESS" → "Inprocess", "ASSIGNED" → "Assigned" (same text, softer case).
    final pillText = statusText.isEmpty
        ? statusText
        : statusText[0].toUpperCase() + statusText.substring(1).toLowerCase();

    // Description is stored as "Description : …" (also sent to the details
    // screen); the card shows the value under its own label.
    const descPrefix = 'Description : ';
    final desc = item.description.startsWith(descPrefix)
        ? item.description.substring(descPrefix.length)
        : item.description;

    Widget detail(String label, String value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            // Wide enough for "LCO Customer ID" on one line.
            width: 122,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: p.label,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '-' : value,
              style: TextStyle(
                fontSize: 12.5,
                color: p.ink,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    return Container(
      margin: EdgeInsets.only(bottom: isLast ? 0 : 12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(20),
        border: p.isDark ? p.surfaceBorder : null,
        boxShadow: [
          BoxShadow(
            color: p.isDark ? p.shadow : Colors.black.withValues(alpha: 0.10),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Avatar + name + status pill
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: AppColors.dashAvatarGradient,
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          initials,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15.5,
                            color: p.ink,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(
                            alpha: p.statusPillAlpha,
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              pillText,
                              style: TextStyle(
                                color: p.statusText(statusColor),
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Details panel: description, LCO customer id, ticket no.
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                    decoration: BoxDecoration(
                      color: p.panel,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        detail('Description', desc, bold: true),
                        detail('LCO Customer ID', item.customerId, bold: true),
                        detail('CTS No.', item.ticketId, bold: true),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Update Status (gradient pill) + map button
                  Row(
                    children: [
                      Expanded(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: AppColors.dashButtonGradient,
                            ),
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(
                                  0xFF1E40AF,
                                ).withValues(alpha: 0.28),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: ElevatedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ComplaintDetailsScreen(
                                    complaintId: item.ticketId,
                                    customerName: item.name,
                                    complaint: item.description,
                                    currentStatus:
                                        item.statusLabel ??
                                        (item.status == _TicketStatus.assigned
                                            ? 'ASSIGNED'
                                            : 'INPROCESS'),
                                    altCustomerId: item.altCustomerId,
                                    realComplaintId: item.realComplaintId,
                                  ),
                                ),
                              ).then((ok) {
                                if (ok == true) onRefresh?.call();
                              });
                            },
                            icon: const Icon(Iconsax.edit_2, size: 17),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              textStyle: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                letterSpacing: 0.2,
                              ),
                            ),
                            label: const Text('Update Status'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      // Android map icon: directions to the customer.
                      Material(
                        color: p.mapButtonBg,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _openMap(context),
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: p.mapButtonBorder,
                              ),
                            ),
                            child: Icon(
                              Iconsax.location,
                              color: p.mapIcon,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // Status colour stripe on the left edge (decoration only).
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Container(width: 4, color: statusColor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Unpaid Customer Card — real `unpaidCustomers` row. Tap → customer details
// (same target as the Customer List screen). No complaint status / update button.
// ─────────────────────────────────────────────────────────────────────────────
class _UnpaidCard extends StatelessWidget {
  final Customer customer;
  final bool isLast;
  final List<Customer> unpaidList;
  final int index;
  const _UnpaidCard({
    required this.customer,
    required this.isLast,
    required this.unpaidList,
    required this.index,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppThemeConst.of(context);
    final pending =
        customer.pendingAmount; // already '₹…' from Customer.fromJson
    final account = customer.altCustomerId.isEmpty
        ? 'NA'
        : customer.altCustomerId;
    // "LCO Customer ID" = Android alt_custom_number (customer-facing LCO id), NOT
    // lcoCustomerId (== customer_id, the internal operation key).
    final lcoId = customer.altCustomNumber.isEmpty
        ? 'NA'
        : customer.altCustomNumber;

    return Container(
      margin: EdgeInsets.only(bottom: isLast ? 0 : 12),
      decoration: BoxDecoration(
        color: t.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.dashCardBorder),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            // Android parity (UnpaidNewAdapter:103-179, hit_from==1): the
            // dashboard Unpaid row is a collection shortcut — tap opens Make
            // Payment directly, gated by the make_payment permission (SERVICE /
            // make_payment=="0" → "Access denied!"). It does NOT open Customer
            // Details. The Customer is the same object that already reached
            // payment via Details, so it is payment-compatible.
            if (!SessionService.instance.canMakePayment) {
              showPremiumConfirm(
                context: context,
                title: 'Access denied!',
                body: 'You have no access to do payments.',
                confirmLabel: 'OK',
                cancelLabel: 'Close',
              );
              return;
            }
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PaymentOptionsScreen(
                  customer: customer,
                  unpaidList: unpaidList,
                  unpaidIndex: index,
                ),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        customer.name.isEmpty ? 'NA' : customer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                          color: t.cardBodyText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Text(
                        pending,
                        style: TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w900,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Account : $account',
                  style: TextStyle(
                    fontSize: 12,
                    color: t.cardSubtitleText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'LCO Customer ID : $lcoId',
                  style: TextStyle(
                    fontSize: 12,
                    color: t.cardSubtitleText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Nearest Customer Card — real `NearestNextCustomer` row (parallel-array API).
// Shows name, alt_custom_number, and distance from the REST response.
// ─────────────────────────────────────────────────────────────────────────────
class _NearestCard extends StatelessWidget {
  final NearestCustomerItem item;
  final bool isLast;
  const _NearestCard({required this.item, required this.isLast});
  //google maps direction to the customer's lat/lang
  void _openDirections(BuildContext context) {
    if (item.latitude == 0 && item.longitude == 0) return;
    launchUrl(
      Uri.parse(
        'http://maps.google.com/maps?daddr=${item.latitude},${item.longitude}',
      ),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppThemeConst.of(context);
    return GestureDetector(
      onTap: () => _openDirections(context),
      child: Container(
        margin: EdgeInsets.only(bottom: isLast ? 0 : 12),
        decoration: BoxDecoration(
          color: t.cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.dashCardBorder),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.06),
              blurRadius: 12,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
          child: Row(
            children: [
              // Avatar
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: Text(
                    item.name.isNotEmpty ? item.name[0].toUpperCase() : '?',
                    style: TextStyle(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w900,
                      fontSize: 17,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // Name + Account
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.name.isEmpty ? 'NA' : item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: t.cardBodyText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.altCustomNumber.isEmpty
                          ? 'NA'
                          : item.altCustomNumber,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: t.cardSubtitleText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Distance badge
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.statusResolved.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.statusResolved.withValues(alpha: 0.30),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Iconsax.location,
                      size: 13,
                      color: AppColors.statusResolved,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${item.distance} km',
                      style: const TextStyle(
                        color: AppColors.statusResolved,
                        fontWeight: FontWeight.w900,
                        fontSize: 11,
                      ),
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Pay Later Card — real `scheduled_collection_data` row. Android parity
// (PayLaterAdapter: tv_custname / tv_crf / tv_lastpaiddate=status /
// tv_Amount=scheduled_date) — a plain collection row, NOT the complaint ticket
// card. Shows name + schedule date + status/CRF + amount.
// ─────────────────────────────────────────────────────────────────────────────
class _PayLaterCard extends StatelessWidget {
  final PayLaterSchedule item;
  final bool isLast;
  const _PayLaterCard({required this.item, required this.isLast});

  @override
  Widget build(BuildContext context) {
    final name = item.customerName.trim().isEmpty
        ? 'NA'
        : item.customerName.trim();
    final date = item.scheduledDate.trim().isEmpty
        ? 'NA'
        : item.scheduledDate.trim();
    final status = item.status.trim();
    final crf = item.crfno.trim();
    final amount = item.amount.trim();
    final showAmount = amount.isNotEmpty && amount != '0' && amount != '0.0';

    final t = AppThemeConst.of(context);
    return Container(
      margin: EdgeInsets.only(bottom: isLast ? 0 : 12),
      decoration: BoxDecoration(
        color: t.cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.dashCardBorder),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Avatar
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Text(
                  name != 'NA' ? name[0].toUpperCase() : '?',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w900,
                    fontSize: 17,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            // Name + schedule date + status/CRF
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: t.cardBodyText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(Icons.event, size: 13, color: t.cardSubtitleText),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Schedule: $date',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: t.cardSubtitleText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (status.isNotEmpty || crf.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (status.isNotEmpty) 'Status: $status',
                        if (crf.isNotEmpty) 'CRF: $crf',
                      ].join('    '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: t.cardSubtitleText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // Amount badge (when present)
            if (showAmount) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.25),
                  ),
                ),
                child: Text(
                  '₹$amount',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w900,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

