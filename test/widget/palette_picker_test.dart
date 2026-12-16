import 'package:familysync/core/theme/app_theme.dart';
import 'package:familysync/features/settings/presentation/app_settings.dart';
import 'package:familysync/features/settings/presentation/palette_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/pump_app.dart';

void main() {
  testWidgets('choosing a colour theme applies it and remembers it on the phone', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpLocalized(tester, const Scaffold(body: PaletteTile()));
    expect(find.textContaining('Biru Malam'), findsOneWidget, reason: 'default');
    await tester.tap(find.byKey(const Key('profile.palette')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('palette-wallpaper')), findsOneWidget, reason: '8 choices incl. wallpaper');
    await tester.tap(find.byKey(const ValueKey('palette-blossom')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(PaletteTile)));
    expect(container.read(appPaletteProvider), AppPalette.blossom);
    expect((await SharedPreferences.getInstance()).getString('app_palette'), 'blossom');
  });

  test('every palette gives readable buttons in light and dark', () {
    double lum(Color c) => c.computeLuminance();
    double contrast(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
    }

    for (final p in AppPalette.values) {
      for (final b in Brightness.values) {
        final s = AppTheme.schemeFor(p, b);
        expect(contrast(s.primary, s.onPrimary), greaterThanOrEqualTo(4.5), reason: '${p.name} $b');
      }
    }
  });
}
