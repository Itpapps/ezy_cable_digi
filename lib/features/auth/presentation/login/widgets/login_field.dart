import 'package:ezy_cable_digi/features/auth/presentation/login/widgets/login_palette.dart';
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

/// Username / password field with a Lottie icon badge and inline error.
class LoginField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final bool obscureText;
  final String lottieAsset;
  final bool enabled;
  // Android parity: the login password TextInputLayout shows a password-toggle
  // eye by default for textPassword fields. Enabled only for the password field.
  final bool showPasswordToggle;
  final LoginPalette palette;

  /// Red message shown under the field (and a red border) when not null.
  final String? errorText;
  final ValueChanged<String>? onChanged;

  const LoginField({
    super.key,
    required this.controller,
    required this.hint,
    required this.lottieAsset,
    required this.palette,
    this.obscureText = false,
    this.enabled = true,
    this.showPasswordToggle = false,
    this.errorText,
    this.onChanged,
  });

  @override
  State<LoginField> createState() => _LoginFieldState();
}

class _LoginFieldState extends State<LoginField>
    with SingleTickerProviderStateMixin {
  late bool _obscure = widget.obscureText;
  bool _focused = false;

  // Drives the field's Lottie icon: it plays ONCE when the field gains focus
  // (the user taps it) instead of looping forever. Purely decorative — it does
  // not affect the text input in any way.
  final FocusNode _focus = FocusNode();
  late final AnimationController _lottieCtrl = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (_focus.hasFocus) _lottieCtrl.forward(from: 0);
    if (mounted && _focused != _focus.hasFocus) {
      setState(() => _focused = _focus.hasFocus); // focus border only
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _focus.dispose();
    _lottieCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final enabled = widget.enabled;
    const none = InputBorder.none;
    final errorRed = p.error;
    final error = widget.errorText;

    final field = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: enabled ? p.fieldFill : p.fieldFillDisabled,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: error != null
              ? errorRed
              : _focused
              ? p.accent.withValues(alpha: 0.85)
              : p.fieldEdge,
          width: error != null || _focused ? 1.6 : 1.4,
        ),
        // Soft raised look: dark shadow bottom-right, white light top-left.
        boxShadow: [
          BoxShadow(
            color: p.softDark,
            offset: const Offset(5, 6),
            blurRadius: 14,
          ),
          BoxShadow(
            color: p.softLight,
            offset: const Offset(-5, -5),
            blurRadius: 12,
          ),
          if (_focused)
            BoxShadow(color: p.accent.withValues(alpha: 0.12), spreadRadius: 3),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          // Soft round badge holding the field's Lottie icon.
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: p.badge,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              boxShadow: [
                BoxShadow(
                  color: p.softDark,
                  offset: const Offset(2, 3),
                  blurRadius: 6,
                ),
                BoxShadow(
                  color: p.softLight,
                  offset: const Offset(-2, -2),
                  blurRadius: 5,
                ),
              ],
            ),
            child: RepaintBoundary(
              child: Opacity(
                opacity: enabled ? 1 : 0.5,
                child: SizedBox(
                  height: 30,
                  width: 30,
                  child: Lottie.asset(
                    widget.lottieAsset,
                    fit: BoxFit.contain,
                    // Driven by our controller → no auto-loop; plays once on focus.
                    controller: _lottieCtrl,
                    onLoaded: (composition) =>
                        _lottieCtrl.duration = composition.duration,
                    renderCache: RenderCache.raster,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              obscureText: _obscure,
              enabled: enabled,
              onChanged: widget.onChanged,
              cursorColor: p.accent,
              style: TextStyle(
                color: enabled ? p.textPrimary : p.textMuted,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              // Every border set explicitly, so neither theme's input style
              // draws a second box inside the field.
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: TextStyle(
                  color: p.hint,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w500,
                ),
                border: none,
                enabledBorder: none,
                focusedBorder: none,
                disabledBorder: none,
                errorBorder: none,
                focusedErrorBorder: none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 20,
                  horizontal: 8,
                ),
              ),
            ),
          ),
          if (widget.showPasswordToggle)
            IconButton(
              icon: Icon(
                _obscure
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_rounded,
                size: 21,
                color: p.accent.withValues(alpha: 0.75),
              ),
              splashRadius: 22,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          const SizedBox(width: 6),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        field,
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topLeft,
          child: error == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 8, 0),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 16,
                        color: errorRed,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          error,
                          style: TextStyle(
                            color: errorRed,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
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
