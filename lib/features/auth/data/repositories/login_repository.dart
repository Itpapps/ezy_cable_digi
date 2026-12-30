import 'package:ezy_cable_digi/features/auth/data/models/app_version_result.dart';
import 'package:ezy_cable_digi/features/auth/data/models/login_result.dart';
import 'package:ezy_cable_digi/features/auth/data/models/remembered_credentials.dart';

/// Everything the login screen needs from outside the UI: APIs, storage,
/// connectivity, device location and permissions. The ViewModel depends only
/// on this contract, so the real implementation can be swapped (e.g. a fake
/// in tests) without touching the screen or the ViewModel.
abstract class LoginRepository {
  /// validateLogin + role permissions + common-employee gate + Remember-Me.
  Future<LoginResult> login({
    required String username,
    required String password,
    required bool rememberMe,
    required double lat,
    required double lng,
  });

  Future<RememberedCredentials> loadRememberedCredentials();

  /// Force-update check (runs once per launch; later calls reuse the result).
  Future<AppVersionResult> checkAppVersion();

  /// Resolve the data-server URL (BMS) before the user taps SIGN IN.
  Future<void> resolveServerUrl();

  /// True when the device has no network connection.
  Future<bool> isOffline();

  Future<void> setOfflineMode(bool value);

  /// Server `current_date` of the last ONLINE login (dd-MM-yyyy), or ''.
  Future<String> lastOnlineLoginDate();

  /// Location tracking hook for the login screen.
  Future<void> onLoginScreenOpened();

  /// Location, Nearby devices (Bluetooth) and notification permissions.
  Future<void> requestPermissions();

  /// Device last-known location (never a fresh GPS fix), or null.
  Future<({double lat, double lng})?> lastKnownLocation();
}
