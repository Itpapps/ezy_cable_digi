import 'package:ezy_cable_digi/core/constants/app_colors.dart';
import 'package:flutter/material.dart';

/// App-wide solid blue (no gradient) primary button — same style as the
/// complaints "Update Status" button.
///
/// While [isLoading] is true, taps are ignored and a white spinner replaces
/// the label (the button stays blue).
///
/// ```dart
/// AppPrimaryButton(label: 'SIGN IN', isLoading: busy, onPressed: submit)
/// ```
class AppPrimaryButton extends StatelessWidget {
  const AppPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.icon,
    this.color = AppColors.primary,
    this.height = 52,
    this.borderRadius = 14,
    this.fontSize = 15,
    this.fontWeight = FontWeight.w700,
    this.letterSpacing = 0.2,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;

  /// Optional leading icon (e.g. `Icon(Iconsax.edit_2, size: 17)`).
  final Widget? icon;
  final Color color;
  final double height;
  final double borderRadius;
  final double fontSize;
  final FontWeight fontWeight;
  final double letterSpacing;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final style = ElevatedButton.styleFrom(
      backgroundColor: color,
      foregroundColor: Colors.white,
      // Stays blue while loading (the button is disabled then).
      disabledBackgroundColor: color,
      disabledForegroundColor: Colors.white,
      elevation: 0,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      textStyle: TextStyle(
        fontSize: fontSize,
        fontWeight: fontWeight,
        letterSpacing: letterSpacing,
      ),
    );

    final child = AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: isLoading
          ? const SizedBox(
              key: ValueKey('loading'),
              height: 22,
              width: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: Colors.white,
              ),
            )
          : Row(
              key: const ValueKey('label'),
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[icon!, const SizedBox(width: 8)],
                Text(label),
              ],
            ),
    );

    return SizedBox(
      width: fullWidth ? double.infinity : null,
      height: height,
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: style,
        child: child,
      ),
    );
  }
}
