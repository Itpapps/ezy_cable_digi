import 'package:ezy_cable_digi/core/services/common/error_handler_service.dart';
import 'package:ezy_cable_digi/features/auth/data/models/app_version_result.dart';
import 'package:ezy_cable_digi/features/auth/data/models/remembered_credentials.dart';
import 'package:ezy_cable_digi/features/auth/data/repositories/login_repository.dart';
import 'package:ezy_cable_digi/features/auth/data/repositories/login_repository_impl.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

/// What the screen must do after SIGN IN. The ViewModel decides; the screen
/// only shows dialogs / snackbars and navigates.
sealed class LoginOutcome {
  const LoginOutcome();
}

/// Nothing to show (validation errors are already on the fields, or the
/// screen was closed while waiting).
class LoginIgnored extends LoginOutcome {
  const LoginIgnored();
}

/// Online login succeeded → Dashboard.
class LoginSucceeded extends LoginOutcome {
  const LoginSucceeded();
}

/// Server rejected the login. [dialogTitle] set → non-cancellable dialog,
/// otherwise a snackbar with [message].
class LoginFailed extends LoginOutcome {
  const LoginFailed(this.message, {this.dialogTitle});
  final String message;
  final String? dialogTitle;
}

/// Unexpected error → "Login failed. Please try again." snackbar.
class LoginError extends LoginOutcome {
  const LoginError();
}

/// Outdated build → force-update dialog.
class LoginForceUpdate extends LoginOutcome {
  const LoginForceUpdate(this.message);
  final String message;
}

/// No network and last online login ≤ 2 days ago → Offline Dashboard.
class LoginOfflineAllowed extends LoginOutcome {
  const LoginOfflineAllowed();
}

/// No network and last online login > 2 days ago → "Sync Previous data".
class LoginOfflineBlocked extends LoginOutcome {
  const LoginOfflineBlocked();
}

/// State + actions of the login screen (MVVM ViewModel).
class LoginViewModel extends ChangeNotifier {
  LoginViewModel({LoginRepository repository = const LoginRepositoryImpl()})
    : _repository = repository;

  final LoginRepository _repository;

  // Android parity: cb_rememberMe defaults to android:checked="true"
  // (activity_login_new.xml:103) — the box is ticked on every open and stays
  // ticked (creds persist) until the user manually unticks and logs in.
  bool _rememberMe = true;
  bool _isLoading = false;
  // Inline validation messages shown in red under each field (null = none).
  String? _userError;
  String? _passwordError;
  // Android disables the username/password EditTexts when offline
  // (LoginActivity.java:248-251).
  bool _isOffline = false;
  // Device last-known location captured once at login-screen open (Android
  // parity: GPSTracker in LoginActivity.onCreate). Sent with the login request;
  // stays 0.0/0.0 when permission/GPS/last-known are unavailable — login never
  // blocks on location.
  double _lat = 0.0;
  double _lng = 0.0;
  bool _disposed = false;

  bool get rememberMe => _rememberMe;
  bool get isLoading => _isLoading;
  bool get isOffline => _isOffline;
  String? get userError => _userError;
  String? get passwordError => _passwordError;

  /// Called once when the screen opens.
  void init() {
    // The login screen never has an active offline session: clear any stale
    // offline flag (e.g. app killed inside the Offline Dashboard). The offline
    // login gate sets it again only when the user actually enters offline mode.
    _repository.setOfflineMode(false);
    _repository.onLoginScreenOpened();
    _repository.requestPermissions();
    _captureLoginLocation();
    // BMS URL resolved in the background so it is ready before SIGN IN.
    _repository.resolveServerUrl();
    refreshOfflineState();
  }

  /// Android parity (LoginActivity.java:226-227): remembered credentials for
  /// prefilling the fields on every open. Empty when none were saved.
  Future<RememberedCredentials> loadRememberedCredentials() =>
      _repository.loadRememberedCredentials();

  /// iOS + Android force update. Never blocks on error.
  Future<AppVersionResult> checkAppVersion() => _repository.checkAppVersion();

  /// Detect connectivity so the fields can be disabled offline (Android parity).
  Future<void> refreshOfflineState() async {
    final offline = await _repository.isOffline();
    if (offline != _isOffline) {
      _isOffline = offline;
      _notify();
    }
  }

  void setRememberMe(bool? value) {
    _rememberMe = value ?? false;
    _notify();
  }

  void clearUserError() {
    if (_userError == null) return;
    _userError = null;
    _notify();
  }

  void clearPasswordError() {
    if (_passwordError == null) return;
    _passwordError = null;
    _notify();
  }

  /// SIGN IN.
  Future<LoginOutcome> login(String usernameText, String passwordText) async {
    // Re-check connectivity at press time (Android: isNetworkAvailable()).
    final noNetwork = await _repository.isOffline();
    if (_disposed) return const LoginIgnored();
    if (noNetwork != _isOffline) {
      _isOffline = noNetwork;
      _notify();
    }

    // OFFLINE: Android does NOT validate username/password — it applies the
    // 2-day offline gate and either opens the offline dashboard or shows the
    // "Sync Previous data" dialog (LoginActivity.java:270-305).
    if (noNetwork) return _enterOfflineMode();

    // ONLINE: validate, then real login.
    final username = usernameText.trim();
    final password = passwordText.trim();

    if (username.isEmpty || password.isEmpty) {
      _userError = username.isEmpty ? 'Please enter username' : null;
      _passwordError = password.isEmpty ? 'Please enter password' : null;
      _notify();
      return const LoginIgnored();
    }
    if (_userError != null || _passwordError != null) {
      _userError = _passwordError = null;
      _notify();
    }

    _setLoading(true);
    try {
      // Outdated build (iOS/Android) cannot log in even if Sign In is tapped quickly.
      final version = await _repository.checkAppVersion();
      if (_disposed) return const LoginIgnored();
      if (version.forceUpdate) return LoginForceUpdate(version.message);

      final result = await _repository.login(
        username: username,
        password: password,
        rememberMe: _rememberMe,
        lat: _lat,
        lng: _lng,
      );
      if (_disposed) return const LoginIgnored();
      if (!result.success) {
        return LoginFailed(result.message, dialogTitle: result.dialogTitle);
      }

      await _repository.setOfflineMode(false);
      if (_disposed) return const LoginIgnored();
      return const LoginSucceeded();
    } catch (error, stackTrace) {
      ErrorHandlerService.recordError(
        error,
        stackTrace,
        reason: 'LoginViewModel.login',
      );
      return _disposed ? const LoginIgnored() : const LoginError();
    } finally {
      _setLoading(false);
    }
  }

  /// Offline-entry gate — Android parity (LoginActivity.java:270-305).
  /// Allows the offline dashboard only when the last ONLINE login was ≤ 2 days
  /// ago. Reproduces Android's `datediff` exactly: a missing/unparseable saved
  /// date leaves the difference at 0 (allow) — so a fresh install opens an empty
  /// offline dashboard, matching production. A valid date > 2 days → block dialog.
  Future<LoginOutcome> _enterOfflineMode() async {
    final savedDate = await _repository.lastOnlineLoginDate();
    if (_disposed) return const LoginIgnored();
    if (_dayDifference(savedDate) > 2) return const LoginOfflineBlocked();

    await _repository.setOfflineMode(true);
    if (_disposed) return const LoginIgnored();
    return const LoginOfflineAllowed();
  }

  /// Whole-day gap between the saved server date and today, parsed with Android's
  /// `dd-MM-yyyy` format. On any parse failure returns 0 (Android's `datediff`
  /// swallows the exception and leaves the difference at its 0 default).
  static int _dayDifference(String savedDate) {
    try {
      final fmt = DateFormat('dd-MM-yyyy');
      final saved = fmt.parse(savedDate);
      final today = fmt.parse(fmt.format(DateTime.now()));
      return today.difference(saved).inDays.abs();
    } catch (_) {
      return 0;
    }
  }

  Future<void> _captureLoginLocation() async {
    final pos = await _repository.lastKnownLocation();
    if (pos != null && !_disposed) {
      _lat = pos.lat;
      _lng = pos.lng;
    }
  }

  void _setLoading(bool value) {
    _isLoading = value;
    _notify();
  }

  /// notifyListeners, but never after the screen is gone.
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
