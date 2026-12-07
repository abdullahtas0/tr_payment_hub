import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the session of a checkout in progress, so the result can be
/// read after the app was killed or restarted during payment.
abstract interface class CheckoutResumeStore {
  /// The session id of an unfinished checkout, if any.
  Future<String?> read();

  /// Remembers [sessionId] as the unfinished checkout.
  Future<void> write(String sessionId);

  /// Forgets the unfinished checkout.
  Future<void> clear();
}

/// [CheckoutResumeStore] on `shared_preferences`. Only the session id is
/// stored; it is not a secret (reading it needs your backend's auth).
class SharedPreferencesResumeStore implements CheckoutResumeStore {
  /// Creates a store using [key].
  const SharedPreferencesResumeStore({this.key = 'trph.pending_session'});

  /// Preferences key.
  final String key;

  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String sessionId) async {
    await (await SharedPreferences.getInstance()).setString(key, sessionId);
  }

  @override
  Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(key);
  }
}

/// [CheckoutResumeStore] in memory (for tests).
class InMemoryResumeStore implements CheckoutResumeStore {
  String? _id;

  @override
  Future<String?> read() async => _id;

  @override
  Future<void> write(String sessionId) async => _id = sessionId;

  @override
  Future<void> clear() async => _id = null;
}
