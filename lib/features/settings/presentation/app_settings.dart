import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_palette.dart';

import '../../../shared/providers/session_controller.dart';
import '../data/profile_repository.dart';

const supportedLocales = [Locale('ms'), Locale('en')];

/// UI language. Malay is the primary language; the user's choice is stored in
/// `profiles.locale` and restored after sign-in.
final localeProvider = NotifierProvider<LocaleController, Locale>(LocaleController.new);

class LocaleController extends Notifier<Locale> {
  @override
  Locale build() {
    final status = ref.watch(sessionControllerProvider.select((s) => s.status));
    if (status == SessionStatus.ready || status == SessionStatus.needsFamily) {
      ref.read(profileRepositoryProvider).me().then((p) {
        if (p.locale != state.languageCode) state = Locale(p.locale);
      }, onError: (_) {});
    }
    return stateOrNull ?? const Locale('ms');
  }

  Future<void> set(Locale locale) async {
    state = locale;
    final signedIn = ref.read(currentUserIdProvider) != null;
    if (signedIn) {
      await ref.read(profileRepositoryProvider).update(locale: locale.languageCode);
    }
  }
}

final themeModeProvider = NotifierProvider<ThemeModeController, ThemeMode>(ThemeModeController.new);

class ThemeModeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final status = ref.watch(sessionControllerProvider.select((s) => s.status));
    if (status == SessionStatus.ready || status == SessionStatus.needsFamily) {
      ref.read(profileRepositoryProvider).themeMode().then((m) {
        state = _parse(m);
      }, onError: (_) {});
    }
    return stateOrNull ?? ThemeMode.system;
  }

  Future<void> set(ThemeMode mode) async {
    state = mode;
    await ref.read(profileRepositoryProvider).setThemeMode(mode.name);
  }

  static ThemeMode _parse(String v) => switch (v) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
}

/// Colour theme, kept on this phone (it also applies before signing in).
final appPaletteProvider = NotifierProvider<AppPaletteController, AppPalette>(AppPaletteController.new);

class AppPaletteController extends Notifier<AppPalette> {
  static const _key = 'app_palette';

  @override
  AppPalette build() {
    SharedPreferences.getInstance()
        .then((p) {
          final saved = AppPalette.parse(p.getString(_key));
          if (saved != state) state = saved;
        })
        .catchError((Object _) {});
    return stateOrNull ?? AppPalette.navy;
  }

  Future<void> set(AppPalette palette) async {
    state = palette;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, palette.name);
    } catch (_) {
      // Not saved: it applies until the app restarts.
    }
  }
}
