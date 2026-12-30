/// Result of a real login attempt: success flag + a user-facing message
/// (the server's statusMessage on failure).
class LoginResult {
  final bool success;
  final String message;
  // D-B6: when set, the login screen shows [message] in a dialog with this
  // title (Android's non-cancellable AlertDialog) instead of a snackbar.
  final String? dialogTitle;
  const LoginResult(this.success, this.message, {this.dialogTitle});
}
