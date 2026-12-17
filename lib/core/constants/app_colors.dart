import 'package:flutter/material.dart';

class AppColors {
  // Primary blue theme similar to reference app
  static const Color primary = Color(0xFF0D47A1);
  static const Color secondary = Color(0xFF1976D2);
  static const Color accent = Color(0xFF00BFA5);

  static const Color background = Color(0xFFEFF3FF);
  static const Color surface = Colors.white;

  static const Color textPrimary = Color(0xFF1B1F3B);
  static const Color textSecondary = Color(0xFF6B7280);

  static const Color border = Color(0xFFCBD5F5);

  static const Color success = Color(0xFF2E7D32);
  static const Color warning = Color(0xFFEF6C00);

  // Navy used for light-theme tints (same as the theme's heading text).
  static const Color navy = Color(0xFF1A3C6E);

  // ── Dashboard ──────────────────────────────────────────────────────────────
  // Every colour the dashboard uses lives here, so the screen has no hex codes
  // and a theme (e.g. dark mode) can be changed in one place.

  // Collections card
  static const List<Color> dashHeroGradient = [
    Color(0xFF1E3A8A),
    Color(0xFF2F4FD0),
    Color(0xFF5B5FEF),
  ];

  // Dots on the Due / Month Billing / Onetime / LCO Wallet tiles
  static const Color dashTileDue = Color(0xFFF87171);
  static const Color dashTileBilling = Color(0xFFFBBF24);
  static const Color dashTileOnetime = Color(0xFF22D3EE);
  static const Color dashTileWallet = Color(0xFF4ADE80);
  static const Color dashWalletIcon = Color(0xFF16A34A);

  // Dots on the collapsed summary line
  static const Color dashDotDue = Color(0xFFEF4444);
  static const Color dashDotBilling = Color(0xFFF97316);
  static const Color dashDotOnetime = Color(0xFF26C6DA);
  static const Color dashDotWallet = Color(0xFF22C55E);
  static const Color dashDotCollections = Color(0xFF8B5CF6);

  // Quick-action icon gradients
  static const List<Color> qaCustomerList = [
    Color(0xFF60A5FA),
    Color(0xFF1D4ED8),
  ];
  static const List<Color> qaDownloadData = [
    Color(0xFF4ADE80),
    Color(0xFF15803D),
  ];
  static const List<Color> qaOfflineSearch = [
    Color(0xFFFDBA74),
    Color(0xFFEA580C),
  ];
  static const List<Color> qaMinidayReport = [
    Color(0xFFC4B5FD),
    Color(0xFF7C3AED),
  ];
  static const List<Color> qaMonthlyReport = [
    Color(0xFFF9A8D4),
    Color(0xFFDB2777),
  ];
  static const List<Color> qaSettings = [Color(0xFF5EEAD4), Color(0xFF0F766E)];

  // Tabs (Complaints / Unpaid / Nearest / PayLater)
  static const Color dashTabSelectedBg = Color(0xFFEAF0FB);
  static const Color dashTabUnselectedText = Color(0xFF6B7385);
  static const Color dashCountBadge = Color(0xFF1E3A8A);

  // Feed cards
  static const Color dashCardText = Color(0xFF14213D);
  static const Color dashCardLabel = Color(0xFF8A93A6);
  static const Color dashCardBorder = Color(0xFFE6ECF5);
  static const Color dashCardPanel = Color(0xFFF4F6FA);
  static const List<Color> dashAvatarGradient = [
    Color(0xFFFDBA74),
    Color(0xFFEA580C),
  ];
  static const List<Color> dashButtonGradient = [
    Color(0xFF1E40AF),
    Color(0xFF3B6FE0),
  ];
  static const Color dashButtonBlue = Color(0xFF1E40AF);
  static const Color dashMapButtonBg = Color(0xFFF1F4FA);
  static const Color dashMapButtonBorder = Color(0xFFDDE3F0);

  // Loading skeleton
  static const Color dashSkeletonBorder = Color(0xFFE2E8F5);
  static const Color dashSkeletonBar = Color(0xFFD9E1F2);

  // Complaint status colours (Android badge colours)
  static const Color statusAssigned = Color(0xFF1565C0);
  static const Color statusInProcess = Color(0xFFF59E0B);
  static const Color statusHold = Color(0xFFE53935);
  static const Color statusResolved = Color(0xFF43A047);
  static const Color statusClosed = Color(0xFF757575);

  // ── Dashboard — dark mode (phone in dark mode) ────────────────────────────
  static const Color dashDarkPage = Color(0xFF0D172C);
  static const Color dashDarkSurface = Color(0xFF16213A);
  static const Color dashDarkBorder = Color(0xFF24314F);
  static const Color dashDarkPanel = Color(0xFF1E2A45);
  static const Color dashDarkPanelBorder = Color(0xFF2A3856);
  static const Color dashDarkInk = Color(0xFFE8EEFA);
  static const Color dashDarkLabel = Color(0xFFA9B6D3);
  static const Color dashDarkTabSelected = Color(0xFF1E3A8A);
  static const Color dashDarkBadge = Color(0xFF3B6FE0);
  static const Color dashDarkLink = Color(0xFF7DB2FF);
  static const List<Color> dashDarkHeroGradient = [
    Color(0xFF1D4ED8),
    Color(0xFF3B6FE0),
  ];

  // Premium Light hairline border for white cards on the light page.
  static const Color dashLightBorder = Color(0xFFDDE3F5);
}
