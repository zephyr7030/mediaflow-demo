import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/models.dart';

class SessionStore extends ChangeNotifier {
  SessionStore({
    required this._prefs,
    required this._demoUserId,
    required this._locale,
    required this._qualityPreference,
  });

  static const _kDemoUserId = 'demo_user_id';
  static const _kLocaleCode = 'locale_code';
  static const _kQualityPref = 'quality_pref';

  final SharedPreferences _prefs;
  final String _demoUserId;
  Locale _locale;
  QualityPreference _qualityPreference;

  String get demoUserId => _demoUserId;
  Locale get locale => _locale;
  QualityPreference get qualityPreference => _qualityPreference;

  static Future<SessionStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    var uid = prefs.getString(_kDemoUserId);
    if (uid == null || uid.isEmpty) {
      uid = const Uuid().v4();
      await prefs.setString(_kDemoUserId, uid);
    }
    final localeCode = prefs.getString(_kLocaleCode) ?? 'zh';
    final qualityRaw = prefs.getString(_kQualityPref);
    return SessionStore(
      prefs: prefs,
      demoUserId: uid,
      locale: Locale(localeCode == 'en' ? 'en' : 'zh'),
      qualityPreference: QualityPreference.fromString(qualityRaw),
    );
  }

  Future<void> setLocale(Locale next) async {
    if (_locale.languageCode == next.languageCode) return;
    _locale = Locale(next.languageCode == 'en' ? 'en' : 'zh');
    await _prefs.setString(_kLocaleCode, _locale.languageCode);
    notifyListeners();
  }

  Future<void> toggleLocale() {
    return setLocale(_locale.languageCode == 'zh' ? const Locale('en') : const Locale('zh'));
  }

  Future<void> setQualityPreference(QualityPreference pref) async {
    if (_qualityPreference == pref) return;
    _qualityPreference = pref;
    await _prefs.setString(_kQualityPref, pref.name);
    notifyListeners();
  }
}
