/// UI language preference persisted in SharedPreferences.
enum AppLanguageMode {
  /// Follow macOS language (maps to en / ko / ja when supported).
  system,
  english,
  korean,
  japanese;

  static const String prefKey = 'ui_language_mode';

  String get storageValue => switch (this) {
        AppLanguageMode.system => 'system',
        AppLanguageMode.english => 'en',
        AppLanguageMode.korean => 'ko',
        AppLanguageMode.japanese => 'ja',
      };

  static AppLanguageMode fromStorage(String? raw) {
    switch (raw) {
      case 'en':
        return AppLanguageMode.english;
      case 'ko':
        return AppLanguageMode.korean;
      case 'ja':
        return AppLanguageMode.japanese;
      case 'system':
      default:
        return AppLanguageMode.system;
    }
  }
}
