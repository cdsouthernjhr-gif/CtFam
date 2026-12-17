import 'package:familysync/features/family/data/family_repository.dart';
import 'package:familysync/features/family/domain/family_models.dart';
import 'package:familysync/features/family_tree/data/life_photo_repository.dart';
import 'package:familysync/features/family_tree/data/tree_repository.dart';
import 'package:familysync/features/family_tree/domain/life_photos.dart';
import 'package:familysync/features/family_tree/domain/tree_models.dart';
import 'package:familysync/features/family_tree/presentation/family_tree_screen.dart';
import 'package:familysync/features/family_tree/presentation/life_photo_extras.dart';
import 'package:familysync/features/family_tree/presentation/life_photo_form.dart';
import 'package:familysync/features/family_tree/presentation/life_timeline_screen.dart';
import 'package:familysync/features/settings/data/profile_repository.dart';
import 'package:familysync/shared/providers/session_controller.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/pump_app.dart';

class _MockTree extends Mock implements TreeRepository {}

class _MockLife extends Mock implements LifePhotoRepository {}

class _MockFamily extends Mock implements FamilyRepository {}

class _MockProfile extends Mock implements ProfileRepository {}

LifePhoto _p(
  String id,
  int year, {
  DatePrecision precision = DatePrecision.year,
  DateTime? on,
  List<String>? people,
  String? by,
}) => LifePhoto(
  id: id,
  familyId: 'F1',
  path: 'F1/$id.jpg',
  year: year,
  precision: precision,
  takenOn: on,
  personIds: people ?? const ['amir'],
  uploadedBy: by,
);

void main() {
  late _MockTree tree;
  late _MockLife life;
  late _MockFamily family;
  late _MockProfile profile;

  final data = TreeData(
    persons: [
      TreePerson(id: 'ayah', familyId: 'F1', fullName: 'Ayah', gender: Gender.male, birthDate: DateTime(1950)),
      TreePerson(
        id: 'amir',
        familyId: 'F1',
        fullName: 'Amir',
        gender: Gender.male,
        birthDate: DateTime(1985, 3, 3),
        userId: 'u1',
      ),
      TreePerson(id: 'faris', familyId: 'F1', fullName: 'Faris', gender: Gender.male, birthDate: DateTime(2010)),
    ],
    relations: const [
      TreeRelation(
        id: 'r1',
        familyId: 'F1',
        kind: RelationKind.parent,
        personA: 'ayah',
        personB: 'amir',
        status: RelationStatus.confirmed,
      ),
      TreeRelation(
        id: 'r2',
        familyId: 'F1',
        kind: RelationKind.parent,
        personA: 'amir',
        personB: 'faris',
        status: RelationStatus.confirmed,
      ),
    ],
  );

  final photos = [
    _p('kecil', 1980, precision: DatePrecision.decade, by: 'u1'),
    _p('raya', 2001, people: ['amir', 'ayah'], by: 'u2'),
    _p('kini', 2024, precision: DatePrecision.day, on: DateTime(2024, 12, 17), by: 'u1'),
  ];

  setUpAll(() {
    registerFallbackValue(DatePrecision.year);
    registerFallbackValue(DateTime(2000));
  });

  setUp(() {
    tree = _MockTree();
    life = _MockLife();
    family = _MockFamily();
    profile = _MockProfile();
    when(() => tree.watch(any())).thenAnswer((_) => const Stream.empty());
    when(() => tree.load('F1')).thenAnswer((_) async => data);
    when(() => life.load('F1')).thenAnswer((_) async => LifeAlbum(photos));
    when(() => family.watchFamily(any())).thenAnswer((_) => const Stream.empty());
    when(() => family.members('F1')).thenAnswer((_) async => const []);
    when(() => family.family('F1')).thenAnswer((_) async => const Family(id: 'F1', name: 'Keluarga'));
  });

  List<Override> overrides(FamilyRole role, {String user = 'u1'}) => [
    treeRepositoryProvider.overrideWithValue(tree),
    lifePhotoRepositoryProvider.overrideWithValue(life),
    familyRepositoryProvider.overrideWithValue(family),
    profileRepositoryProvider.overrideWithValue(profile),
    sessionControllerProvider.overrideWith(
      () => FixedSession(
        SessionState(
          status: SessionStatus.ready,
          user: fakeUser(user),
          activeFamilyId: 'F1',
          memberships: [
            MyMembership(
              familyId: 'F1',
              role: role,
              status: MemberStatus.active,
              family: const Family(id: 'F1', name: 'Keluarga'),
            ),
          ],
        ),
      ),
    ),
  ];

  testWidgets('timeline: grouped by decade with the age in each photo', (tester) async {
    await pumpLocalized(tester, const LifeTimelineScreen(personId: 'amir'), overrides: overrides(FamilyRole.member));
    expect(find.text('Gambar Amir'), findsOneWidget);
    expect(find.text('1980-an'), findsWidgets);
    expect(find.text('1980-an · Umur 0–4'), findsOneWidget, reason: 'born 1985: the 1980s span ages 0–4');
    await tester.scrollUntilVisible(find.text('2001 · Umur 16'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Bersama: Ayah'), findsOneWidget);
    expect(find.byKey(const Key('life.add')), findsOneWidget, reason: 'members add photos of themselves');
    expect(find.byKey(const Key('life.slideshow')), findsOneWidget);
    expect(find.byKey(const Key('life.thenNow')), findsOneWidget);
  });

  testWidgets('a member cannot add photos for someone else', (tester) async {
    await pumpLocalized(tester, const LifeTimelineScreen(personId: 'faris'), overrides: overrides(FamilyRole.member));
    expect(find.text('Belum ada gambar ikut tahun'), findsOneWidget);
    expect(find.byKey(const Key('life.add')), findsNothing);
  });

  testWidgets('viewer: own photo can be edited/deleted, someone else\'s only untagged', (tester) async {
    when(() => life.untag('raya', 'amir')).thenAnswer((_) async {});
    await pumpLocalized(tester, const LifeTimelineScreen(personId: 'amir'), overrides: overrides(FamilyRole.member));
    await tester.tap(find.byKey(const ValueKey('life-card-kecil')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('life.viewerMenu')));
    await tester.pumpAndSettle();
    expect(find.text('Sunting gambar'), findsOneWidget);
    expect(find.text('Padam'), findsOneWidget);
    expect(find.text('Buang tanda saya'), findsNothing, reason: 'the only person in it');
    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('life.viewerMenu')));
    await tester.pumpAndSettle();
    expect(find.text('Sunting gambar'), findsNothing, reason: 'uploaded by someone else');
    await tester.tap(find.text('Buang tanda saya'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buang tanda orang ini').last);
    await tester.pumpAndSettle();
    verify(() => life.untag('raya', 'amir')).called(1);
  });

  testWidgets('form: a member must tag themself; saving sends year and people', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    when(
      () => life.update(
        any(),
        year: any(named: 'year'),
        precision: any(named: 'precision'),
        takenOn: any(named: 'takenOn'),
        caption: any(named: 'caption'),
        personIds: any(named: 'personIds'),
      ),
    ).thenAnswer((_) async {});
    await pumpLocalized(
      tester,
      LifePhotoFormScreen(familyId: 'F1', tree: data, photo: photos.first),
      overrides: overrides(FamilyRole.member),
    );
    expect(find.text('1980-an'), findsOneWidget);
    await tester.tap(find.byKey(const Key('life.addPeople')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('life-pick-amir'))); // untick myself
    await tester.tap(find.byKey(const ValueKey('life-pick-faris')));
    await tester.tap(find.byKey(const Key('life.peopleDone')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('life.save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tandakan diri anda'), findsOneWidget);
    verifyNever(
      () => life.update(
        any(),
        year: any(named: 'year'),
        precision: any(named: 'precision'),
        takenOn: any(named: 'takenOn'),
        caption: any(named: 'caption'),
        personIds: any(named: 'personIds'),
      ),
    );

    await tester.tap(find.byKey(const Key('life.addPeople')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('life-pick-amir')));
    await tester.tap(find.byKey(const Key('life.peopleDone')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('life.save')));
    await tester.pumpAndSettle();
    final call = verify(
      () => life.update(
        'kecil',
        year: captureAny(named: 'year'),
        precision: captureAny(named: 'precision'),
        takenOn: any(named: 'takenOn'),
        caption: any(named: 'caption'),
        personIds: captureAny(named: 'personIds'),
      ),
    )..called(1);
    expect(call.captured[0], 1980);
    expect(call.captured[1], DatePrecision.decade);
    expect((call.captured[2] as List).toSet(), {'amir', 'faris'});
  });

  testWidgets('tree by year: ages then, people not born yet are marked', (tester) async {
    await pumpLocalized(tester, const FamilyTreeScreen(), overrides: overrides(FamilyRole.member));
    await tester.tap(find.byKey(const Key('tree.byYear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tree.yearSlider')), findsOneWidget);
    await tester.tap(find.byTooltip('Tahun sebelumnya'));
    await tester.pumpAndSettle();
    final y = DateTime.now().year - 1;
    expect(find.text('Keluarga pada tahun $y'), findsOneWidget);
    // Drag the slider far left (1950: only Ayah is born).
    await tester.drag(find.byKey(const Key('tree.yearSlider')), const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(find.text('Keluarga pada tahun 1950'), findsOneWidget);
    expect(find.text('Umur 0'), findsOneWidget, reason: 'Ayah in 1950');
    expect(find.text('Belum lahir'), findsNWidgets(2), reason: 'Amir and Faris');
    await tester.tap(find.byKey(const Key('tree.yearClose')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tree.yearSlider')), findsNothing);
  });

  testWidgets('then & now compares two photos; slideshow plays through them', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final amir = data.persons['amir']!;
    await pumpLocalized(
      tester,
      ThenNowScreen(person: amir, photos: photos),
      overrides: overrides(FamilyRole.member),
    );
    expect(find.text('1980-an · Umur 0–4'), findsWidgets);
    expect(find.textContaining('· Umur 39'), findsWidgets, reason: 'Dec 2024, born Mar 1985');
    await tester.tap(find.byKey(const ValueKey('now-raya')));
    await tester.pumpAndSettle();
    expect(find.text('2001 · Umur 16'), findsWidgets);

    await pumpLocalizedNoSettle(
      tester,
      GrowingUpScreen(person: amir, photos: photos),
      overrides: overrides(FamilyRole.member),
    );
    await tester.pump();
    expect(find.text('1980-an'), findsOneWidget);
    await tester.pump(GrowingUpScreen.interval);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2001'), findsOneWidget);
    await tester.tap(find.byKey(const Key('life.slideshowArea')));
    await tester.pump(GrowingUpScreen.interval * 2);
    expect(find.text('2001'), findsOneWidget, reason: 'paused');
  });

  testWidgets('memories: this day in earlier years and round years ago', (tester) async {
    when(() => life.load('F1')).thenAnswer((_) async => LifeAlbum([...photos, _p('sepuluh', 2016, by: 'u1')]));
    await pumpLocalized(tester, MemoriesScreen(today: DateTime(2026, 12, 17)), overrides: overrides(FamilyRole.member));
    expect(find.text('Pada hari ini, tahun-tahun lalu'), findsOneWidget);
    expect(find.text('2 tahun lalu'), findsOneWidget, reason: 'the 17 Dec 2024 photo');
    expect(find.text('10 tahun lalu'), findsOneWidget);
  });
}
