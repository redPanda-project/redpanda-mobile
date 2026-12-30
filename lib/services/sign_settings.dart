import 'package:shared_preferences/shared_preferences.dart';

/// The two switches, both on by default.
class SignSettings {
  SignSettings({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  static const String readKey = 'signs.read_receipts';
  static const String onlineKey = 'signs.show_online';

  final Future<SharedPreferences> Function() _preferences;

  Future<({bool readReceipts, bool showOnline})> load() async {
    final prefs = await _preferences();
    return (
      readReceipts: prefs.getBool(readKey) ?? true,
      showOnline: prefs.getBool(onlineKey) ?? true,
    );
  }

  Future<void> setReadReceipts(bool on) => _set(readKey, on);

  Future<void> setShowOnline(bool on) => _set(onlineKey, on);

  /// Throws if the platform did not store it.
  Future<void> _set(String key, bool on) async {
    if (!await (await _preferences()).setBool(key, on)) {
      throw StateError('not stored');
    }
  }
}
