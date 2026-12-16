import 'package:material_ui/material_ui.dart';

/// Colour themes the user can pick (Profile → Colour theme). Light, dark and
/// "follow system" still apply on top of each.
enum AppPalette {
  navy(Color(0xFF1B2A4A), Color(0xFF5BB98C)),
  emerald(Color(0xFF0E7C5A), Color(0xFFE0A93B)),
  lavender(Color(0xFF6E56CF), Color(0xFFE58FB4)),
  blossom(Color(0xFFC2407E), Color(0xFF7E9F5A)),
  sunset(Color(0xFFC4521E), Color(0xFF3D7EA6)),
  coffee(Color(0xFF7A4E2D), Color(0xFFC49A5A)),
  ocean(Color(0xFF00788A), Color(0xFFF2A65A)),

  /// Android 12+: colours taken from the phone's wallpaper (falls back to
  /// [navy] where the phone does not provide them).
  wallpaper(Color(0xFF1B2A4A), Color(0xFF5BB98C));

  const AppPalette(this.seed, this.accent);

  final Color seed;
  final Color accent;

  static AppPalette parse(String? v) => AppPalette.values.firstWhere((p) => p.name == v, orElse: () => AppPalette.navy);
}
