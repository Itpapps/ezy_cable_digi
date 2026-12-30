import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:ezy_cable_digi/core/config/app_config.dart';
import 'package:ezy_cable_digi/core/network/server_url_resolver.dart';
import 'package:ezy_cable_digi/core/services/auth/app_version_service.dart';
import 'package:ezy_cable_digi/core/services/auth/auth_service.dart';
import 'package:ezy_cable_digi/core/services/location/location_sync_service.dart';
import 'package:ezy_cable_digi/core/services/offline/offline_mode_service.dart';
import 'package:ezy_cable_digi/features/auth/data/models/app_version_result.dart';
import 'package:ezy_cable_digi/features/auth/data/models/login_result.dart';
import 'package:ezy_cable_digi/features/auth/data/models/remembered_credentials.dart';
import 'package:ezy_cable_digi/features/auth/data/repositories/login_repository.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

/// Real [LoginRepository] backed by the app-wide services in `core/services`.
class LoginRepositoryImpl implements LoginRepository {
  const LoginRepositoryImpl();

  @override
  Future<LoginResult> login({
    required String username,
    required String password,
    required bool rememberMe,
    required double lat,
    required double lng,
  }) {
    return AuthService.instance.login(
      username: username,
      password: password,
      rememberMe: rememberMe,
      lat: lat,
      lang: lng,
    );
  }

  @override
  Future<RememberedCredentials> loadRememberedCredentials() =>
      AuthService.instance.loadRememberedCredentials();

  @override
  Future<AppVersionResult> checkAppVersion() =>
      AppVersionService.instance.check();

  @override
  Future<void> resolveServerUrl() async {
    final resolver = ServerUrlResolver.instance;
    // Ezy: EzyStartGate already did the BMS check at start-up, and native Ezy's
    // LoginActivity never calls the BMS. Only load the saved logo.
    if (AppConfig.instance.flavor == Flavor.ezy) {
      await resolver.loadCached();
      return;
    }
    try {
      if (!await resolver.resolve()) await resolver.loadCached();
    } catch (_) {
      await resolver.loadCached();
    }
  }

  @override
  Future<bool> isOffline() async {
    final connectivity = await Connectivity().checkConnectivity();
    return connectivity.contains(ConnectivityResult.none);
  }

  @override
  Future<void> setOfflineMode(bool value) =>
      OfflineModeService.instance.setOfflineMode(value);

  @override
  Future<String> lastOnlineLoginDate() =>
      OfflineModeService.instance.lastOnlineLoginDate;

  @override
  Future<void> onLoginScreenOpened() =>
      LocationSyncService.instance.onScreenOpened(TrackingScreen.login);

  @override
  Future<void> requestPermissions() async {
    await [
      Permission.locationWhenInUse, // shows Location dialog
      Permission.bluetoothScan, // shows "Nearby devices" dialog on Android 12+
      Permission.bluetoothConnect,
      Permission.notification, // ask at login, not after the first payment
    ].request();
  }

  /// Android parity: GPSTracker — cached, non-blocking, never a fresh GPS fix.
  /// Does NOT prompt for permission (getLastKnownPosition returns null when not
  /// granted). Any failure → null, and login proceeds with 0.0/0.0.
  @override
  Future<({double lat, double lng})?> lastKnownLocation() async {
    try {
      final pos = await Geolocator.getLastKnownPosition();
      return pos == null ? null : (lat: pos.latitude, lng: pos.longitude);
    } catch (_) {
      return null;
    }
  }
}
