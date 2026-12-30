/// Remember-Me credentials used to prefill the login fields (Android restores
/// them into the EditTexts on every LoginActivity open). Empty when none saved.
class RememberedCredentials {
  const RememberedCredentials({this.username = '', this.password = ''});

  final String username;
  final String password;

  bool get isEmpty => username.isEmpty && password.isEmpty;
}
