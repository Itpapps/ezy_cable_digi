import 'package:ezy_cable_digi/core/constants/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Colours and soft shadows for the login screen. [light] = Theme 2
/// (Premium Light); otherwise Theme 1 (Default Blue). [dark] = the phone is in
/// dark mode (wins over both themes).
class LoginPalette {
  const LoginPalette(bool light, {this.dark = false}) : light = light && !dark;

  final bool light;
  final bool dark;

  static const Color _navy = Color(0xFF1A3C6E);
  static const Color _deepBlue = Color(0xFF06245A);

  List<Color> get background => dark
      ? const [Color(0xFF070E1E), Color(0xFF0B1630), Color(0xFF0F1D3D)]
      : light
      ? const [Color(0xFFF5F7FF), Color(0xFFE6ECFB)]
      : const [Color(0xFF0D47A1), Color(0xFF1565C0), Color(0xFF1E88E5)];

  Color get bubble => dark
      ? const Color(0xFF1E88E5).withValues(alpha: 0.06)
      : light
      ? _navy.withValues(alpha: 0.05)
      : Colors.white.withValues(alpha: 0.07);

  /// Focus border, checkbox, cursor.
  Color get accent => dark
      ? const Color(0xFF7DB2FF)
      : light
      ? _navy
      : AppColors.primary;

  Color get error => dark ? const Color(0xFFFF6B6B) : const Color(0xFFD32F2F);

  // ── Card ────────────────────────────────────────────────────────────────
  List<Color> get cardGradient => dark
      ? const [Color(0xFF17223D), Color(0xFF121B33)]
      : const [Color(0xFFFBFCFF), Color(0xFFEDF1FA)];
  Color get cardEdge => dark
      ? const Color(0xFF26355A)
      : light
      ? Colors.white
      : Colors.white.withValues(alpha: 0.75);
  List<BoxShadow> get cardShadows => dark
      ? [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            offset: const Offset(0, 20),
            blurRadius: 40,
          ),
        ]
      : light
      ? [
          const BoxShadow(
            color: Colors.white,
            offset: Offset(-10, -10),
            blurRadius: 28,
          ),
          BoxShadow(
            color: _navy.withValues(alpha: 0.14),
            offset: const Offset(12, 14),
            blurRadius: 32,
          ),
        ]
      : [
          BoxShadow(
            color: _deepBlue.withValues(alpha: 0.38),
            offset: const Offset(0, 20),
            blurRadius: 40,
          ),
          BoxShadow(
            color: Colors.white.withValues(alpha: 0.10),
            offset: const Offset(0, -2),
            blurRadius: 14,
          ),
        ];

  // ── Soft (raised) elements inside the card ──────────────────────────────
  Color get softDark => dark
      ? Colors.black.withValues(alpha: 0.45)
      : const Color(0xFFB6C2DA).withValues(alpha: 0.55);
  Color get softLight =>
      dark ? Colors.white.withValues(alpha: 0.04) : Colors.white;

  Color get fieldFill =>
      dark ? const Color(0xFF1C2847) : const Color(0xFFF6F8FE);
  Color get fieldFillDisabled =>
      dark ? const Color(0xFF162038) : const Color(0xFFE9EDF4);
  Color get fieldEdge => dark ? const Color(0xFF2A3A60) : Colors.white;
  Color get checkboxBorder =>
      dark ? const Color(0xFF6F7E9E) : const Color(0xFF9AA6BF);

  /// Round badge behind the Lottie icon (kept light in dark mode so the
  /// dark line icon stays visible).
  List<Color> get badge => dark
      ? const [Color(0xFFDCE5F7), Color(0xFFB9C7E3)]
      : const [Colors.white, Color(0xFFE9EEF8)];

  Color get textPrimary =>
      dark ? const Color(0xFFE8EEFA) : AppColors.textPrimary;
  Color get textMuted =>
      dark ? const Color(0xFF8E9CBC) : AppColors.textSecondary;
  Color get hint => dark ? const Color(0xFF6F7E9E) : const Color(0xFF8A94A6);

  Color get footer => dark
      ? Colors.white.withValues(alpha: 0.55)
      : light
      ? AppColors.textSecondary
      : Colors.white.withValues(alpha: 0.85);

  /// Dark status-bar icons on the light theme, white icons on blue / dark.
  SystemUiOverlayStyle get statusBar => SystemUiOverlayStyle(
    statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
    statusBarBrightness: light ? Brightness.light : Brightness.dark,
  );
}
