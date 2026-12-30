import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:ezy_cable_digi/core/config/app_config.dart';
import 'package:ezy_cable_digi/core/network/rest_client.dart';
import 'package:ezy_cable_digi/core/network/server_url_resolver.dart';
import 'package:ezy_cable_digi/core/network/soap_client.dart';
import 'package:ezy_cable_digi/core/services/common/error_handler_service.dart';
import 'package:ezy_cable_digi/core/services/offline/offline_mode_service.dart';
import 'package:ezy_cable_digi/core/services/common/secure_storage_service.dart';
import 'package:ezy_cable_digi/core/services/auth/session_service.dart';
import 'package:ezy_cable_digi/features/auth/data/models/common_employee_crf_result.dart';
import 'package:ezy_cable_digi/features/auth/data/models/login_response.dart';
import 'package:ezy_cable_digi/features/auth/data/models/login_result.dart';
import 'package:ezy_cable_digi/features/auth/data/models/remembered_credentials.dart';

class AuthService {
  AuthService._();

  static final AuthService instance = AuthService._();

  static const String _authTokenKey = 'auth_token';
  static const String _rememberMeKey = 'remember_me';
  // Remember-Me credentials — Android stores these plaintext in SharedPreferences
  // ("vidslogin": username/password). Flutter keeps the SAME behaviour (prefill
  // on next launch) but in flutter_secure_storage (encrypted) — no plaintext.
  static const String _rememberUserKey = 'remember_username';
  static const String _rememberPassKey = 'remember_password';

  static String get _imei => AppConfig.deviceImei;

  /// dealer_id / imei / authtoken — the form body of every post-login REST call.
  static Map<String, String> get _sessionForm => {
    'dealer_id': SessionService.instance.dealerId,
    'imei': _imei,
    'authtoken': SessionService.instance.authToken,
  };

  /// Real login against the Digi backend — Android: LoginActivity `validateLogin`.
  /// Reuses the login_serverUrl resolved by BMS (ServerUrlResolver) and the
  /// shared SoapClient. On success it fills SessionService (the Flutter twin of
  /// LoginActivity's static authToken/dealerId/userType).
  Future<LoginResult> login({
    required String username,
    required String password,
    bool rememberMe = false,
    // Device last-known location, captured by the login UI (Android parity:
    // GPSTracker → userInfo.lat/lang). Defaults to 0.0/0.0 when unavailable so
    // existing callers and location-failure paths behave exactly as before.
    double lat = 0.0,
    double lang = 0.0,
  }) async {
    final url = ServerUrlResolver
        .instance
        .loginServerUrl; // NAMESPACE + "/wsController" (or BMS override)
    final ns = ServerUrlResolver.instance.namespace;
    if (url.isEmpty || ns.isEmpty) {
      return const LoginResult(
        false,
        'Server not ready. Please restart the app.',
      );
    }

    // Guard: never send an empty IMEI. If the native device id wasn't cached
    // yet (race / earlier failure), (re)initialise it before login.
    var imei = AppConfig.deviceImei;
    if (imei.isEmpty) {
      await AppConfig.initDeviceImei();
      imei = AppConfig.deviceImei;
    }

    try {
      final xml = await SoapClient.instance.call(
        url: url, // login_serverUrl (…/wsController)
        namespace: ns, // login_serverUrl with /wsController removed
        soapAction: '$ns/validateLogin',
        methodName: 'validateLogin',
        wrapper: 'userInfo',
        wrapperType: 'validateLoginInfo',
        fields: {
          'UserName': username,
          'PassWord': password,
          'imei': imei,
          // Android's `login` task leaves these at the int default 0
          // (LoginActivity.java:492-497) — production log confirms 0/0.
          'appTypeId': 0,
          'appTypeAutoId': 0,
          'lat': lat.toString(),
          'lang': lang.toString(),
        },
      );

      // Debug only: validateLogin response in the Android Studio Run console,
      // one field per line (never printed in release builds).
      if (kDebugMode) {
        debugPrint('===== LOGIN RESPONSE (validateLogin) =====');
        for (final m in RegExp(r'<(\w+)>([^<]*)</\1>').allMatches(xml)) {
          debugPrint('  ${m.group(1)}: ${m.group(2)}');
        }
        debugPrint('===== END LOGIN RESPONSE =====');
      }

      final response = LoginResponse.fromXml(xml);
      if (!response.isSuccess) {
        final message = response.statusMessage;
        return LoginResult(false, message.isEmpty ? 'Login failed' : message);
      }

      // B-B2 / B-B6 (Android LoginActivity :776, :813): persisted for offline mode.
      await OfflineModeService.instance.savePartialPay(
        response.restrictPartialPayment,
      );
      await OfflineModeService.instance.saveAmountRound(response.amountRound);

      _saveSession(response, username);

      // Role permissions (getRolePermissions) — needed for the Package Hub gating.
      // Loaded once here; failures keep safe (deny) defaults and never block login.
      await _fetchRolePermissions();

      // Android parity (LoginActivity.java:791-798): on a successful ONLINE login,
      // save credentials if Remember-Me is checked, else clear them. Stored in
      // secure storage (not plaintext prefs) — same behaviour, no security downgrade.
      await _persistRememberMe(
        username: username,
        password: password,
        rememberMe: rememberMe,
      );

      // D-B6 / Android LoginActivity :800-803 + Commonempcrf() :951-1020: a
      // common employee enters the app ONLY after packagelist/commonEmpCRF
      // succeeds, and its lco_code list is their CRF prefix list (Android uses
      // LoginActivity.crfs instead of userCode for them). Remember-Me is already
      // saved above, as Android does before this branch; the offline-entry date
      // below is saved only on success, as in Android's success branch.
      if (response.commonEmployee == 1) {
        final gate = await _fetchCommonEmployeeCrf();
        if (gate.status != 0) {
          // Android stays on the login screen; also drop the half-filled
          // session so nothing (e.g. offline "Back to online") can use it.
          SessionService.instance.clear();
          if (gate.status == 1) {
            return LoginResult(
              false,
              gate.message,
              dialogTitle: 'No employee details found !',
            );
          }
          return const LoginResult(false, 'Failed.'); // Android Toast "Failed."
        }
        SessionService.instance.crfPrefixes = gate.crfs;
      }

      // Android parity (LoginActivity.java:812): persist the server `current_date`
      // for the offline-entry 2-day gate (survives process death).
      await OfflineModeService.instance.saveLastOnlineLoginDate(
        response.serverCurrentDate,
      );

      return LoginResult(true, response.statusMessage);
    } on SoapException catch (error, stackTrace) {
      ErrorHandlerService.recordError(
        error,
        stackTrace,
        reason: 'AuthService.login',
      );
      return LoginResult(false, 'Server error (${error.statusCode ?? '-'})');
    } catch (error, stackTrace) {
      ErrorHandlerService.recordError(
        error,
        stackTrace,
        reason: 'AuthService.login',
      );
      return const LoginResult(false, 'Server is busy or not reachable.');
    }
  }

  /// Fill the in-memory session from a successful validateLogin response.
  void _saveSession(LoginResponse r, String username) {
    SessionService.instance.setFromLogin(
      authToken: r.authToken,
      dealerId: r.dealerId,
      userType: r.userType,
      employeeId: r.employeeId,
      enablePaymentDiscount: r.enablePaymentDiscount,
      maxDiscountPercentAllowed: r.maxDiscountPercentAllowed,
      sendSms: r.sendSms,
      crfPrefixes: r.crfPrefixes,
      boxWiseServiceExtension: r.boxWiseServiceExtension,
      machineNumber: r.machineNumber,
      offlineUserCode: r.offlineUserCode,
      offlineStatus: r.offlineStatus,
      commonEmployee: r.commonEmployee,
      restrictPartialPayment: r.restrictPartialPayment,
      amountRound: r.amountRound,
      isSyncBills: r.isSyncBills,
      gstCount: r.gstCount,
      useLcoDeposit: r.useLcoDeposit,
      serverCurrentDate: r.serverCurrentDate,
      useCaf: r.useCaf,
      gpsPopupApp: r.gpsPopupApp,
      customerAppSearch: r.customerAppSearch,
      showCustomPackages: r.showCustomPackages,
      username: username,
      employeeName: r.employeeName,
      lastLogin: r.lastLogin,
      businessName: r.businessName,
    );
  }

  /// D-B6 / Android LoginActivity.Commonempcrf() (:951-1020): REST POST
  /// `packagelist/commonEmpCRF` (dealer_id, imei, authtoken), 100 s like
  /// Android's retry policy. Never throws (failure → status 3).
  Future<CommonEmployeeCrfResult> _fetchCommonEmployeeCrf() async {
    try {
      final data = await RestClient.instance.postForm(
        '${ServerUrlResolver.instance.namespace}/packagelist/commonEmpCRF',
        _sessionForm,
        timeout: const Duration(seconds: 100),
      );
      return CommonEmployeeCrfResult.fromJson(data);
    } catch (error, stackTrace) {
      ErrorHandlerService.recordError(
        error,
        stackTrace,
        reason: 'AuthService.commonEmpCRF',
      );
      return CommonEmployeeCrfResult.failed;
    }
  }

  /// Fetch role permissions (Android: `getRolePermissions`, key `grp`) and store
  /// the package-operation flags in SessionService. REST form-POST
  /// `dealer_id, imei, authtoken` → `{status_code, status_msg, rolePermission}`
  /// where `rolePermission` is a JSON STRING of `{ name: { permission: "1"/"0" } }`.
  /// Defensive: any failure / missing flag leaves the safe `false` (deny) default.
  Future<void> _fetchRolePermissions() async {
    try {
      final data = await RestClient.instance.postForm(
        '${ServerUrlResolver.instance.namespace}/packagelist/getRolePermissions',
        _sessionForm,
      );
      if ('${data['status_code']}' != '0') return; // keep deny defaults
      final raw = data['rolePermission'];
      final rp = raw is String ? jsonDecode(raw) : raw;
      if (rp is! Map) return;

      String? value(String key) {
        final node = rp[key];
        return node is Map ? '${node['permission']}' : null;
      }

      // Deny unless explicitly "1".
      bool perm(String key) => value(key) == '1';
      // Allow unless explicitly "0" (Android default-allow flags).
      bool allowed(String key) => value(key) != '0';

      SessionService.instance.setRolePermissions(
        packageActivation: perm('package_activation'),
        packageDeactivation: perm('package_deactivation'),
        scheduleService: perm('schedule_service'),
        serviceExtension: perm('service_extension'),
        // Customer Operations grid flags (Android reads these same keys).
        renew: perm('renew'),
        onetimeCharges: perm('onetime_charges'),
        unpaidCustomerDeactivation: perm('unpaid_customer_deactivation'),
        unpaidCustomerActivation: perm('unpaid_customer_activation'),
        // Android blocks Make Payment only on an explicit make_payment=="0".
        makePaymentAllowed: allowed('make_payment'),
        // share_option (Android default "1"; hide Share icon only on "0").
        shareOption: allowed('share_option'),
        // A-B2: Android customer_discount (deny unless "1", LoginActivity :1083).
        customerDiscount: perm('customer_discount'),
        // D-B3: Android addexpense (deny unless "1", LoginActivity :1126).
        addExpense: perm('expenses'),
      );
    } catch (_) {
      // keep safe deny defaults (all false)
    }
  }

  /// Save (Remember-Me on) or clear (off) the stored credentials.
  /// Mirrors Android: checked → save username+password; unchecked → clear both.
  Future<void> _persistRememberMe({
    required String username,
    required String password,
    required bool rememberMe,
  }) async {
    final storage = SecureStorageService.instance;
    if (rememberMe) {
      await storage.write(_rememberMeKey, 'true');
      await storage.write(_rememberUserKey, username);
      await storage.write(_rememberPassKey, password);
    } else {
      await storage.delete(_rememberMeKey);
      await storage.delete(_rememberUserKey);
      await storage.delete(_rememberPassKey);
    }
  }

  /// Remembered credentials for prefilling the login fields (Android restores
  /// these into the EditTexts on every LoginActivity open). Empty when none saved.
  Future<RememberedCredentials> loadRememberedCredentials() async {
    final storage = SecureStorageService.instance;
    return RememberedCredentials(
      username: await storage.read(_rememberUserKey) ?? '',
      password: await storage.read(_rememberPassKey) ?? '',
    );
  }

  /// Logout — Android parity (MainActivity.java:238-240): clear only the active
  /// session. Remembered credentials, the last-online-login date, and the offline
  /// database are intentionally PRESERVED (Android does not clear them on logout).
  Future<void> logout() async {
    SessionService.instance.clear();
    await SecureStorageService.instance.delete(_authTokenKey);
  }
}
