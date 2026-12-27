import 'package:shared_preferences/shared_preferences.dart';

/// The languages a meaning can be given in, by BCP 47 tag: the ones the
/// phone's translator knows, English left out.
const meaningLanguages = <String, String>{
  'af': 'Afrikaans',
  'sq': 'Albanian',
  'ar': 'Arabic',
  'be': 'Belarusian',
  'bn': 'Bengali',
  'bg': 'Bulgarian',
  'ca': 'Catalan',
  'zh': 'Chinese',
  'hr': 'Croatian',
  'cs': 'Czech',
  'da': 'Danish',
  'nl': 'Dutch',
  'eo': 'Esperanto',
  'et': 'Estonian',
  'fi': 'Finnish',
  'fr': 'French',
  'gl': 'Galician',
  'ka': 'Georgian',
  'de': 'German',
  'el': 'Greek',
  'gu': 'Gujarati',
  'ht': 'Haitian',
  'he': 'Hebrew',
  'hi': 'Hindi',
  'hu': 'Hungarian',
  'is': 'Icelandic',
  'id': 'Indonesian',
  'ga': 'Irish',
  'it': 'Italian',
  'ja': 'Japanese',
  'kn': 'Kannada',
  'ko': 'Korean',
  'lv': 'Latvian',
  'lt': 'Lithuanian',
  'mk': 'Macedonian',
  'ms': 'Malay',
  'mt': 'Maltese',
  'mr': 'Marathi',
  'no': 'Norwegian',
  'fa': 'Persian',
  'pl': 'Polish',
  'pt': 'Portuguese',
  'ro': 'Romanian',
  'ru': 'Russian',
  'sk': 'Slovak',
  'sl': 'Slovenian',
  'es': 'Spanish',
  'sw': 'Swahili',
  'sv': 'Swedish',
  'tl': 'Tagalog',
  'ta': 'Tamil',
  'te': 'Telugu',
  'th': 'Thai',
  'tr': 'Turkish',
  'uk': 'Ukrainian',
  'ur': 'Urdu',
  'vi': 'Vietnamese',
  'cy': 'Welsh',
};

/// Whether [language] is written from right to left.
bool isRightToLeft(String language) =>
    const {'ar', 'fa', 'he', 'ur'}.contains(language);

/// What happens before a new sentence's first scored round.
class MeaningSettings {
  MeaningSettings(this._prefs);

  final SharedPreferences _prefs;

  static const _language = 'meaning.language';
  static const _slowFirst = 'meaning.slowFirst';

  /// Null for no meanings, which is how the app starts: nothing is downloaded
  /// until a language is chosen.
  String? get language {
    final saved = _prefs.getString(_language);
    return meaningLanguages.containsKey(saved) ? saved : null;
  }

  Future<void> setLanguage(String? language) => language == null
      ? _prefs.remove(_language)
      : _prefs.setString(_language, language);

  bool get slowFirst => _prefs.getBool(_slowFirst) ?? true;

  Future<void> setSlowFirst(bool value) => _prefs.setBool(_slowFirst, value);
}
