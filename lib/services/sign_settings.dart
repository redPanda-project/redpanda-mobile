import 'package:shared_preferences/shared_preferences.dart';

/// The two switches, both on by default.
class SignSettings {
  static const String readKey = 'signs.read_receipts';
  static const String onlineKey = 'signs.show_online';

  Future<({bool readReceipts, bool showOnline})> load() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      readReceipts: prefs.getBool(readKey) ?? true,
      showOnline: prefs.getBool(onlineKey) ?? true,
    );
  }

  Future<void> setReadReceipts(bool on) async =>
      (await SharedPreferences.getInstance()).setBool(readKey, on);

  Future<void> setShowOnline(bool on) async =>
      (await SharedPreferences.getInstance()).setBool(onlineKey, on);
}
