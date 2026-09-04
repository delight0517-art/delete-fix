import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_language_mode.dart';

/// Drives [MaterialApp.locale] and [DeleteFixStrings] from one preference.
class LocaleController extends ChangeNotifier {
  LocaleController._();
  static final LocaleController instance = LocaleController._();

  AppLanguageMode _mode = AppLanguageMode.system;

  AppLanguageMode get mode => _mode;

  /// `null` means defer to the OS (MaterialApp default).
  Locale? get effectiveLocale {
    return switch (_mode) {
      AppLanguageMode.system => null,
      AppLanguageMode.english => const Locale('en'),
      AppLanguageMode.korean => const Locale('ko'),
      AppLanguageMode.japanese => const Locale('ja'),
    };
  }

  /// Resolved BCP-47 language code for in-app copy.
  String resolveLangCode() {
    return switch (_mode) {
      AppLanguageMode.system => _platformUiLang(),
      AppLanguageMode.english => 'en',
      AppLanguageMode.korean => 'ko',
      AppLanguageMode.japanese => 'ja',
    };
  }

  static String _platformUiLang() {
    try {
      final Locale loc = WidgetsBinding.instance.platformDispatcher.locale;
      final String c = loc.languageCode.toLowerCase();
      if (c == 'ko') return 'ko';
      if (c == 'ja') return 'ja';
      return 'en';
    } catch (_) {
      return 'en';
    }
  }

  Future<void> load() async {
    final SharedPreferences p = await SharedPreferences.getInstance();
    _mode = AppLanguageMode.fromStorage(
      p.getString(AppLanguageMode.prefKey),
    );
    notifyListeners();
  }

  Future<void> setMode(AppLanguageMode next) async {
    if (_mode == next) return;
    _mode = next;
    notifyListeners();
    final SharedPreferences p = await SharedPreferences.getInstance();
    await p.setString(AppLanguageMode.prefKey, next.storageValue);
  }
}
