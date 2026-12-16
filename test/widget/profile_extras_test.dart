import 'package:familysync/core/widgets/profile_banner.dart';
import 'package:familysync/features/family/domain/family_models.dart';
import 'package:familysync/features/settings/data/profile_repository.dart';
import 'package:familysync/features/settings/domain/profile_details.dart';
import 'package:familysync/features/settings/presentation/profile_details_screen.dart';
import 'package:familysync/features/settings/presentation/profile_extras.dart';
import 'package:familysync/shared/providers/session_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/pump_app.dart';

class _MockProfile extends Mock implements ProfileRepository {}

void main() {
  late _MockProfile repo;

  setUpAll(() => registerFallbackValue(const ProfileDetails()));

  setUp(() {
    repo = _MockProfile();
    when(() => repo.card(any())).thenAnswer(
      (_) async =>
          ProfileCard(familiesCount: 2, tasksDone: 7, birthDate: DateTime(1985, 3, 3), birthDateFromTree: true),
    );
    when(() => repo.saveDetails(any())).thenAnswer((_) async {});
  });

  List<Override> overrides() => [
    profileRepositoryProvider.overrideWithValue(repo),
    sessionControllerProvider.overrideWith(
      () => FixedSession(SessionState(status: SessionStatus.ready, user: fakeUser('u1'))),
    ),
  ];

  test('privacy defaults and saved row', () {
    const d = ProfileDetails(city: ' Shah Alam ', bloodType: 'O+');
    final row = d.toRow('u1');
    expect(row['city'], 'Shah Alam');
    expect(row['state'], isNull);
    expect(row['privacy'], {
      'birth_date': 'family',
      'location': 'family',
      'occupation': 'family',
      'emergency': 'admins',
    });
    final parsed = ProfileDetails.fromJson({
      'privacy': {'location': 'me'},
    });
    expect(parsed.privacyOf(DetailGroup.location), DetailPrivacy.me);
    expect(parsed.privacyOf(DetailGroup.emergency), DetailPrivacy.admins, reason: 'default');
  });

  testWidgets('details: tree birth date shown; privacy per group is saved', (tester) async {
    when(() => repo.details()).thenAnswer((_) async => const ProfileDetails(city: 'Shah Alam'));
    await pumpLocalized(tester, const ProfileDetailsScreen(), overrides: overrides());
    expect(find.textContaining('dari salasilah'), findsOneWidget, reason: 'birth date from the tree');
    expect(find.text('Shah Alam'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('privacy.location')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saya sahaja').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('details.ephone')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byKey(const Key('details.ephone')), 'abc');
    await tester.scrollUntilVisible(
      find.byKey(const Key('details.save')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('details.save')));
    await tester.pumpAndSettle();
    verifyNever(() => repo.saveDetails(any()));

    await tester.scrollUntilVisible(
      find.byKey(const Key('details.ephone')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byKey(const Key('details.ephone')), '+60123456789');
    await tester.scrollUntilVisible(
      find.byKey(const Key('details.save')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('details.save')));
    await tester.pumpAndSettle();
    final saved = verify(() => repo.saveDetails(captureAny())).captured.single as ProfileDetails;
    expect(saved.privacyOf(DetailGroup.location), DetailPrivacy.me);
    expect(saved.emergencyPhone, '+60123456789');
  });

  testWidgets('header shows the pattern, name and status; summary counts', (tester) async {
    const p = Profile(
      id: 'u2',
      displayName: 'Badrul',
      statusEmoji: '🚗',
      statusText: 'Dalam perjalanan',
      profileTheme: 'songket',
    );
    await pumpLocalized(
      tester,
      Scaffold(
        body: ListView(
          children: [
            const ProfileHeader(profile: p),
            ProfileSummary(card: ProfileCard(familiesCount: 2, tasksDone: 7, memberSince: DateTime(2026))),
          ],
        ),
      ),
      overrides: overrides(),
    );
    expect(find.text('Badrul'), findsOneWidget);
    expect(find.text('🚗 Dalam perjalanan'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is ProfilePattern && w.theme == ProfileTheme.songket), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets('status presets fill the status and save it', (tester) async {
    when(
      () => repo.setStatus(
        emoji: any(named: 'emoji'),
        text: any(named: 'text'),
      ),
    ).thenAnswer((_) async {});
    when(() => repo.me()).thenAnswer((_) async => const Profile(id: 'u1', displayName: 'Saya'));
    await pumpLocalized(
      tester,
      Consumer(
        builder: (context, ref, _) => Scaffold(
          body: TextButton(
            onPressed: () => showStatusSheet(context, ref, const Profile(id: 'u1', displayName: 'Saya')),
            child: const Text('open'),
          ),
        ),
      ),
      overrides: overrides(),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('🕌 Di masjid'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('status.save')));
    await tester.pumpAndSettle();
    verify(() => repo.setStatus(emoji: '🕌', text: 'Di masjid')).called(1);
  });
}
