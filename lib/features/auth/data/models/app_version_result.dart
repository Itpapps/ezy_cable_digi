/// Result of the force-update version check ([AppVersionService.check]).
class AppVersionResult {
  final bool forceUpdate;
  final String message;
  const AppVersionResult(this.forceUpdate, this.message);
  static const ok = AppVersionResult(false, '');
}
