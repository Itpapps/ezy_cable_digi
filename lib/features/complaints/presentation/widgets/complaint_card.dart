import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/theme/theme_constants.dart';
import '../../../../core/widgets/app_primary_button.dart';
import '../../../../core/widgets/premium_dialog.dart';
import '../complaint_details_screen.dart';

enum ComplaintStatus { assigned, inProcess }

/// Colours of the Complaints tab. Blue theme (Theme 1) by default, Premium
/// Light (Theme 2) when [isLight], and dark when the phone is in dark mode.
/// All colours come from [AppColors].
class ComplaintsPalette {
  const ComplaintsPalette._(this.isDark, this.isLight);

  factory ComplaintsPalette.of(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return ComplaintsPalette._(dark, !dark && AppThemeConst.of(context).isLight);
  }

  /// Phone is in dark mode.
  final bool isDark;

  /// Premium Light theme and the phone is not in dark mode.
  final bool isLight;

  /// Page background (null = keep the theme's own scaffold colour).
  Color? get pageBg => isDark ? AppColors.dashDarkPage : null;

  /// Text drawn straight on the page (title, subtitle, messages).
  Color get heading => isLight ? AppColors.navy : Colors.white;
  Color get subheading => isLight
      ? AppColors.dashCardLabel
      : Colors.white.withValues(alpha: 0.75);
  Color get iconButtonBg => isLight
      ? AppColors.navy.withValues(alpha: 0.08)
      : Colors.white.withValues(alpha: isDark ? 0.12 : 0.18);

  // Cards
  Color get surface => isDark ? AppColors.dashDarkSurface : Colors.white;
  Border? get surfaceBorder {
    if (isDark) return Border.all(color: AppColors.dashDarkBorder);
    return isLight ? Border.all(color: AppColors.dashLightBorder) : null;
  }

  Color get shadow => isDark
      ? Colors.black.withValues(alpha: 0.35)
      : Colors.black.withValues(alpha: 0.10);
  Color get ink => isDark ? AppColors.dashDarkInk : AppColors.dashCardText;
  Color get label => isDark ? AppColors.dashDarkLabel : AppColors.dashCardLabel;
  Color get panel => isDark ? AppColors.dashDarkPanel : AppColors.dashCardPanel;

  // Status filter chips
  Color get chipSelectedBg => isDark ? AppColors.dashDarkTabSelected : Colors.white;
  Color get chipSelectedText =>
      isDark ? Colors.white : AppColors.dashCardText;
  Color get chipBg => isLight
      ? AppColors.navy.withValues(alpha: 0.08)
      : Colors.white.withValues(alpha: isDark ? 0.10 : 0.16);
  Color get chipText => isLight ? AppColors.navy : Colors.white;

  // Map button
  Color get mapButtonBg =>
      isDark ? AppColors.dashDarkPanel : AppColors.dashMapButtonBg;
  Color get mapButtonBorder =>
      isDark ? AppColors.dashDarkPanelBorder : AppColors.dashMapButtonBorder;
  Color get mapIcon => isDark ? AppColors.dashDarkLink : AppColors.primary;
}

/// Status → colour. Same mapping as the dashboard complaint card.
Color complaintStatusColor(String s) {
  final u = s.toUpperCase();
  if (u.contains('ASSIGN')) return AppColors.statusAssigned; // blue
  if (u.contains('PROCESS') || u.contains('PROGRESS')) {
    return AppColors.statusInProcess; // amber
  }
  if (u.contains('HOLD')) return AppColors.statusHold; // red
  if (u.contains('RESOLV')) return AppColors.statusResolved; // green
  if (u.contains('CLOS')) return AppColors.statusClosed; // grey
  return AppColors.statusAssigned; // default → blue
}

class ComplaintCard extends StatelessWidget {
  final String complaintId;
  final String name;
  final String description;
  final ComplaintStatus status;
  // Complaint identifiers for the real closeComplaint API.
  final String altCustomerId;
  final String realComplaintId;
  // Real status text (e.g. ONHOLD/RESOLVED/CLOSED); null → fall back to the enum.
  final String? statusLabel;
  // Called after the Update screen returns success, so the caller can refetch.
  final VoidCallback? onUpdated;
  // LCO ID shown in the details panel (alt_custom_number, as on Android).
  final String lcoId;
  // Server `date` of the complaint, shown as "Raised …" under the name.
  final String raisedDate;
  // Directions to the customer (null → "Location details not found.").
  final Uri? mapUri;

  const ComplaintCard({
    super.key,
    required this.complaintId,
    required this.name,
    required this.description,
    required this.status,
    this.altCustomerId = '',
    this.realComplaintId = '',
    this.statusLabel,
    this.onUpdated,
    this.lcoId = '',
    this.raisedDate = '',
    this.mapUri,
  });

  /// Android OpenComplaints_RecyclerView_Adapter map icon: Google Maps
  /// directions to the customer, or "Location details not found.".
  void _openMap(BuildContext context) {
    final uri = mapUri;
    if (uri == null) {
      showPremiumSnackBar(context, 'Location details not found.');
      return;
    }
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// "Raised 2h ago" from the server date; the raw date when it can't be read.
  static String? _raisedText(String date) {
    final raw = date.trim();
    if (raw.isEmpty) return null;
    DateTime? at = DateTime.tryParse(raw);
    for (final f in const [
      'dd-MM-yyyy HH:mm:ss',
      'dd-MM-yyyy hh:mm a',
      'dd-MM-yyyy HH:mm',
      'dd-MM-yyyy',
      'dd/MM/yyyy HH:mm:ss',
      'dd/MM/yyyy',
    ]) {
      if (at != null) break;
      try {
        at = DateFormat(f).parseStrict(raw);
      } catch (_) {}
    }
    if (at == null) return 'Raised $raw';
    final diff = DateTime.now().difference(at);
    if (diff.isNegative || diff.inMinutes < 1) return 'Raised just now';
    if (diff.inMinutes < 60) return 'Raised ${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Raised ${diff.inHours}h ago';
    return 'Raised ${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final statusText = statusLabel ??
        (status == ComplaintStatus.assigned ? 'ASSIGNED' : 'INPROCESS');
    final statusColor = complaintStatusColor(statusText);
    final p = ComplaintsPalette.of(context);
    final raised = _raisedText(raisedDate);

    // "Hrithik Test" → "HT"; one word → first letter.
    final words = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final initials = words.isEmpty
        ? '?'
        : words.take(2).map((w) => w[0].toUpperCase()).join();

    Widget detail(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 92,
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
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        );

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(20),
        border: p.surfaceBorder,
        boxShadow: [
          BoxShadow(
            color: p.shadow,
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
                  // Avatar + name / raised + status pill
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15.5,
                                color: p.ink,
                              ),
                            ),
                            if (raised != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                raised,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.label,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Status pill — same look as the old Complaints card.
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.13),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: statusColor.withValues(alpha: 0.30)),
                        ),
                        child: Text(
                          'Status : $statusText',
                          style: TextStyle(
                            color: statusColor,
                            fontWeight: FontWeight.w900,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Details panel: description, LCO id, ticket no.
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                    decoration: BoxDecoration(
                      color: p.panel,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        detail('Description', description),
                        detail('LCO ID', lcoId),
                        detail('CTS No.', complaintId),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Update Status (solid blue, as before) + map button
                  Row(
                    children: [
                      Expanded(
                        child: AppPrimaryButton(
                          label: 'Update Status',
                          icon: const Icon(Iconsax.edit_2, size: 17),
                          height: 48,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ComplaintDetailsScreen(
                                  complaintId: complaintId,
                                  customerName: name,
                                  complaint: description,
                                  currentStatus: statusText,
                                  altCustomerId: altCustomerId,
                                  realComplaintId: realComplaintId,
                                ),
                              ),
                            ).then((ok) {
                              if (ok == true) onUpdated?.call();
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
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
                              border: Border.all(color: p.mapButtonBorder),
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
