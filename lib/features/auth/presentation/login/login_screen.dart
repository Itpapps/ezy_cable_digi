import 'dart:math' as math;

import 'package:ezy_cable_digi/core/config/app_config.dart';
import 'package:ezy_cable_digi/core/theme/theme_constants.dart';
import 'package:ezy_cable_digi/core/widgets/app_primary_button.dart';
import 'package:ezy_cable_digi/features/auth/presentation/login/login_view_model.dart';
import 'package:ezy_cable_digi/features/auth/presentation/login/widgets/login_bubble.dart';
import 'package:ezy_cable_digi/features/auth/presentation/login/widgets/login_card_logo.dart';
import 'package:ezy_cable_digi/features/auth/presentation/login/widgets/login_field.dart';
import 'package:ezy_cable_digi/features/auth/presentation/login/widgets/login_palette.dart';
import 'package:ezy_cable_digi/features/customers/customer_list_provider.dart';
import 'package:ezy_cable_digi/features/dashboard/presentation/dashboard_screen.dart';
import 'package:ezy_cable_digi/features/offline/offline_dashboard_screen.dart';
import 'package:ezy_cable_digi/features/update/force_update_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// Login View — UI only. State and logic live in [LoginViewModel]; this
/// widget shows dialogs / snackbars and navigates based on its results.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _userController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final LoginViewModel _vm = LoginViewModel();
  bool _forceUpdateShown = false;

  @override
  void initState() {
    super.initState();
    _vm.init();
    _prefillRememberedCredentials();
    // D3 / Android parity (logout finishes MainActivity): every way back to
    // login drops the previous session's Customer List, so the next user
    // never sees it. Post-frame: notifying listeners inside initState is unsafe.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<CustomerListProvider>().reset();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAppVersion());
  }

  @override
  void dispose() {
    _vm.dispose();
    _userController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _prefillRememberedCredentials() async {
    final creds = await _vm.loadRememberedCredentials();
    if (!mounted || creds.isEmpty) return;
    _userController.text = creds.username;
    _passwordController.text = creds.password;
  }

  Future<void> _checkAppVersion() async {
    final version = await _vm.checkAppVersion();
    if (!mounted || !version.forceUpdate) return;
    _openForceUpdate(version.message);
  }

  void _openForceUpdate(String message) {
    if (_forceUpdateShown) return;
    _forceUpdateShown = true;
    showForceUpdateDialog(context, message);
  }

  Future<void> _handleLogin() async {
    final outcome = await _vm.login(
      _userController.text,
      _passwordController.text,
    );
    if (!mounted) return;

    switch (outcome) {
      case LoginIgnored():
        return;
      case LoginForceUpdate(:final message):
        _openForceUpdate(message);
      case LoginSucceeded():
        _replaceWith(const DashboardScreen());
      case LoginOfflineAllowed():
        _replaceWith(const OfflineDashboardScreen());
      case LoginOfflineBlocked():
        await _showSyncPreviousDataDialog();
      case LoginFailed(:final message, :final dialogTitle):
        if (dialogTitle != null) {
          _showBlockingDialog(dialogTitle, message);
        } else {
          _showSnack(message);
        }
      case LoginError():
        _showSnack('Login failed. Please try again.');
    }
  }

  void _replaceWith(Widget screen) {
    Navigator.of(
      context,
    ).pushReplacement(MaterialPageRoute<void>(builder: (_) => screen));
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// D-B6 / Android Commonempcrf status 1 (LoginActivity :989-1000):
  /// non-cancellable dialog with the server message; stays on login.
  void _showBlockingDialog(String title, String message) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      // Android setCancelable(false): Back can't close it either.
      builder: (dialogCtx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
  }

  /// Offline and last online login > 2 days ago (LoginActivity.java:270-305).
  Future<void> _showSyncPreviousDataDialog() {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Sync Previous data'),
        content: const Text(
          'Please go online and sync previous offline collections data',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              SystemNavigator.pop(); // Android: finish() + System.exit(0)
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  // ── UI only ───────────────────────────────────────────────────────────────
  // Same fields, texts, flags and callbacks as before; only the look changed.
  // Soft (neumorphic) surfaces with light + dark shadows. Follows the user's
  // theme (Theme 1 blue / Theme 2 premium light) for both flavors.
  @override
  Widget build(BuildContext context) {
    final p = LoginPalette(
      AppThemeConst.of(context).isLight,
      dark: MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    );
    final isMagik = AppConfig.instance.flavor == Flavor.magik;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: p.statusBar,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Background sits outside the Scaffold, so it does not squeeze or
          // jump when the keyboard opens.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: p.background,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          Positioned(
            top: -110,
            right: -80,
            child: LoginBubble(size: 260, color: p.bubble),
          ),
          Positioned(
            bottom: -130,
            left: -90,
            child: LoginBubble(size: 300, color: p.bubble),
          ),
          Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 24,
                          ),
                          child: ConstrainedBox(
                            // Centred when it fits, scrolls when it doesn't
                            // (small phones, big fonts, keyboard open).
                            constraints: BoxConstraints(
                              minHeight: math.max(
                                0,
                                constraints.maxHeight - 48,
                              ),
                            ),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 520,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // Only the card depends on the
                                    // ViewModel, so only it rebuilds.
                                    ListenableBuilder(
                                      listenable: _vm,
                                      builder: (_, _) => _buildCard(p, isMagik),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 12),
                    child: Text(
                      'itpworld.com, All Rights Reserved',
                      style: TextStyle(
                        color: p.footer,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(LoginPalette p, bool isMagik) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 30),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: p.cardGradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: p.cardEdge, width: 1.2),
        boxShadow: p.cardShadows,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Logo inside the card, at the top (like the registration screen).
          Center(
            child: LoginCardLogo(isMagik: isMagik, palette: p),
          ),
          const SizedBox(height: 22),
          LoginField(
            controller: _userController,
            hint: 'Username',
            enabled: !_vm.isOffline,
            lottieAsset: 'assets/Profile Icon.json',
            palette: p,
            errorText: _vm.userError,
            onChanged: (_) => _vm.clearUserError(),
          ),
          const SizedBox(height: 20),
          LoginField(
            controller: _passwordController,
            hint: 'Password',
            obscureText: true,
            enabled: !_vm.isOffline,
            lottieAsset: 'assets/Login.json',
            showPasswordToggle: true,
            palette: p,
            errorText: _vm.passwordError,
            onChanged: (_) => _vm.clearPasswordError(),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Checkbox(
                value: _vm.rememberMe,
                onChanged: _vm.setRememberMe,
                activeColor: p.accent,
                side: BorderSide(color: p.checkboxBorder, width: 1.5),
              ),
              Text(
                'Remember Me',
                style: TextStyle(
                  color: p.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          AppPrimaryButton(
            label: 'SIGN IN',
            isLoading: _vm.isLoading,
            onPressed: _handleLogin,
            height: 58,
            borderRadius: 30,
            fontSize: 17,
            letterSpacing: 1.3,
          ),
        ],
      ),
    );
  }
}
