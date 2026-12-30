import 'dart:convert';

/// D-B6 / Android LoginActivity.Commonempcrf() (:951-1020) result of
/// `packagelist/commonEmpCRF`.
/// [status] 0 → success ([crfs] = the `result` lco_code list); 1 → Android's
/// "No employee details found !" dialog; 3 → anything else (transport error,
/// other status).
class CommonEmployeeCrfResult {
  const CommonEmployeeCrfResult({
    required this.status,
    this.message = '',
    this.crfs = const <String>[],
  });

  /// Transport / parse failure.
  static const failed = CommonEmployeeCrfResult(status: 3);

  final int status;
  final String message;
  final List<String> crfs;

  /// Null-safe: a missing / null / wrong-type value never throws.
  /// status_code missing or not a number → 3; status_msg missing → ''.
  factory CommonEmployeeCrfResult.fromJson(Map<dynamic, dynamic> data) {
    final status = int.tryParse('${data['status_code']}'.trim()) ?? 3;
    final message = '${data['status_msg'] ?? ''}';
    if (status == 1) {
      return CommonEmployeeCrfResult(status: 1, message: message);
    }
    if (status != 0) {
      return CommonEmployeeCrfResult(status: 3, message: message);
    }

    // `result` may be a JSON string, a list, null, or broken text. A broken
    // string is a failed response (status 3) — never a crash.
    final raw = data['result'];
    final Object? list;
    try {
      list = raw is String ? jsonDecode(raw) : raw;
    } on FormatException {
      return CommonEmployeeCrfResult(status: 3, message: message);
    }
    final crfs = <String>[];
    if (list is List) {
      for (final e in list) {
        if (e is Map) {
          final code = '${e['lco_code'] ?? ''}'.trim();
          if (code.isNotEmpty) crfs.add(code);
        }
      }
    }
    return CommonEmployeeCrfResult(status: 0, message: message, crfs: crfs);
  }
}
