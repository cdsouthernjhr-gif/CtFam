import 'package:familysync/features/about/about_screen.dart';
import 'package:familysync/features/about/app_features.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/pump_app.dart';

void main() {
  testWidgets('About shows name, version, what is new and all features', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'FamilySync',
      packageName: 'app.familysync',
      version: latestFeatureVersion,
      buildNumber: '99',
      buildSignature: '',
    );
    await pumpLocalized(tester, const AboutScreen());
    expect(find.text('FamilySync'), findsOneWidget);
    expect(find.textContaining('$latestFeatureVersion+99'), findsOneWidget);
    expect(find.text('Baharu dalam versi $latestFeatureVersion'), findsOneWidget);
    final newest = [
      for (final a in appFeatureAreas)
        for (final f in a.features)
          if (f.since == latestFeatureVersion) f.ms,
    ];
    expect(newest, isNotEmpty);
    expect(find.text(newest.first), findsWidgets, reason: 'listed under "new in this version"');

    final area = find.byKey(const ValueKey('about.area.Collections'));
    await tester.scrollUntilVisible(area, 200);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: area, matching: find.text('Kutipan')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Kutipan duit dengan tujuan'), findsOneWidget);
    expect(find.text('v0.9.8'), findsWidgets);
  });
}
