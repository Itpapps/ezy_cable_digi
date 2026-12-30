import 'package:ezy_cable_digi/core/network/soap_client.dart';

/// Parsed `validateLogin` SOAP response (Android: LoginActivity's `login` task).
/// Every default below matches the Android app (missing / unparsable field →
/// the same fallback value it used before).
class LoginResponse {
  const LoginResponse({
    required this.statusCode,
    required this.statusMessage,
    required this.authToken,
    required this.dealerId,
    required this.userType,
    required this.employeeId,
    required this.enablePaymentDiscount,
    required this.maxDiscountPercentAllowed,
    required this.sendSms,
    required this.crfPrefixes,
    required this.boxWiseServiceExtension,
    required this.machineNumber,
    required this.offlineUserCode,
    required this.offlineStatus,
    required this.commonEmployee,
    required this.restrictPartialPayment,
    required this.amountRound,
    required this.isSyncBills,
    required this.gstCount,
    required this.useLcoDeposit,
    required this.showCustomPackages,
    required this.serverCurrentDate,
    required this.useCaf,
    required this.gpsPopupApp,
    required this.customerAppSearch,
    required this.employeeName,
    required this.lastLogin,
    required this.businessName,
  });

  /// `statusCode` — "0" = success; null when the field is missing.
  final String? statusCode;
  final String statusMessage;

  final String authToken;
  final String dealerId;
  final String userType;
  final String employeeId;

  /// Discount config (Android: enable_payment_discount default 0,
  /// max_discount_percent_allowed default 100).
  final int enablePaymentDiscount;
  final int maxDiscountPercentAllowed;

  /// send_sms: 1 = pre-check the payment-SMS box. Default 0 (off).
  final int sendSms;

  /// CRF prefixes for Search-by-CRF (from `usercode=`, comma-separated).
  /// Empty → CRF search keeps the single full-number field.
  final List<String> crfPrefixes;

  /// Gates the Package Hub's Service Extension tile (default "0").
  final bool boxWiseServiceExtension;

  // Offline-mode fields.
  final String machineNumber;
  final String offlineUserCode;
  final int offlineStatus;

  /// D-B6: Android LoginActivity :633-637 (missing/unparsable → 0).
  final int commonEmployee;

  /// B-B2 / Android LoginActivity :776.
  final int restrictPartialPayment;

  /// A-B4: dealer amount rounding (Android LoginActivity :645-651; missing →
  /// "ACTUAL"). Server: wsmodel checkAmountRound → lovtable AMOUNT_ROUND.
  final String amountRound;

  /// A-B5: GST receipt gate (Android LoginActivity :681-694; missing → 0).
  final int isSyncBills;
  final int gstCount;

  /// useLcoDeposit: 1 = LCO-deposit dealer → lock STB amount to full + show
  /// wallet card. Default 0 (feature off).
  final int useLcoDeposit;

  /// show_custom_packages → Custom Packages tile. Default hidden.
  final bool showCustomPackages;

  /// Server `current_date` (dd-MM-yyyy), used for the offline 2-day gate.
  final String serverCurrentDate;

  /// use_crf: 1 = dealer uses CRF → CRF row in search results / details.
  final int useCaf;

  /// gps_popup_app: 1 = prompt to update a customer's missing location.
  final int gpsPopupApp;

  /// customerAppSearch: comma-separated allowed searchType ids.
  final String customerAppSearch;

  final String employeeName;
  final String lastLogin;
  final String businessName;

  bool get isSuccess => statusCode == '0';

  /// Null-safe: never throws. Every missing / empty / non-number value falls
  /// back to its default (text → '' or the given default, number → its
  /// default, flag → false). An empty or broken [xml] gives a failed response
  /// ([isSuccess] false). [SoapClient.readField] already trims every value.
  factory LoginResponse.fromXml(String xml) {
    String? field(String key) => SoapClient.readField(xml, key);
    String text(String key, [String fallback = '']) => field(key) ?? fallback;
    int number(String key, int fallback) =>
        int.tryParse(field(key) ?? '') ?? fallback;
    bool flag(String key) => (field(key) ?? '0') == '1';

    final userCode = text('usercode');

    return LoginResponse(
      statusCode: field('statusCode'),
      statusMessage: text('statusMessage'),
      authToken: text('authToken'),
      dealerId: text('dealerId'),
      userType: text('userType'),
      employeeId: text('employeeId'),
      enablePaymentDiscount: number('enable_payment_discount', 0),
      maxDiscountPercentAllowed: number('max_discount_percent_allowed', 100),
      sendSms: number('send_sms', 0),
      crfPrefixes: userCode.isEmpty
          ? const <String>[]
          : userCode
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList(),
      boxWiseServiceExtension: flag('box_wise_service_extension'),
      machineNumber: text('machineNumber'),
      offlineUserCode: text('offline_user_code'),
      offlineStatus: number('offlineStatus', 0),
      commonEmployee: number('common_employee', 0),
      restrictPartialPayment: number('lovvalue_restrict_partial_payment', 0),
      amountRound: text('amount_round', 'ACTUAL'),
      isSyncBills: number('is_sync_bills', 0),
      gstCount: number('dealer_gst_count', 0),
      useLcoDeposit: number('useLcoDeposit', 0),
      showCustomPackages: flag('show_custom_packages'),
      serverCurrentDate: text('current_date'),
      useCaf: number('use_crf', 0),
      gpsPopupApp: number('gps_popup_app', 0),
      customerAppSearch: text('customerAppSearch'),
      employeeName: text('employeeName'),
      lastLogin: text('last_login', 'NA'),
      businessName: text('businessName', 'itp'),
    );
  }
}
