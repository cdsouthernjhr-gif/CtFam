import 'package:familysync/features/invitation/data/invitation_repository.dart';
import 'package:familysync/features/invitation/domain/invitation_models.dart';
import 'package:familysync/features/invitation/presentation/join_family_screen.dart';
import 'package:familysync/shared/providers/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/pump_app.dart';

class _MockInvites extends Mock implements InvitationRepository {}

void main() {
  testWidgets('a branch code shows who you are and creates your branch family', (tester) async {
    final repo = _MockInvites();
    when(() => repo.preview(any())).thenAnswer((_) async => null);
    when(() => repo.previewBranch(any())).thenAnswer(
      (_) async => BranchPreview(
        familyName: 'Keluarga Besar',
        personName: 'Siti Aminah',
        birthYear: 1960,
        peopleCount: 6,
        expiresAt: DateTime(2027),
      ),
    );
    when(() => repo.redeemBranch(any(), any())).thenAnswer((_) async => (BranchRedeemStatus.used, null));
    await pumpLocalized(
      tester,
      const JoinFamilyScreen(),
      overrides: [
        invitationRepositoryProvider.overrideWithValue(repo),
        sessionControllerProvider.overrideWith(
          () => FixedSession(SessionState(status: SessionStatus.ready, user: fakeUser('u1'))),
        ),
      ],
    );
    await tester.enterText(find.byKey(const Key('join.code')), 'ABCD-EFGH-JKMN-PQRS');
    await tester.tap(find.text('Semak kod'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('join.branch')), findsOneWidget);
    expect(find.textContaining('Anda ialah Siti Aminah (1960) dalam salasilah Keluarga Besar'), findsOneWidget);
    expect(find.textContaining('6 rekod'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Keluarga Siti'), findsOneWidget, reason: 'suggested name');

    await tester.enterText(find.byKey(const Key('join.branchName')), 'Keluarga Siti Aminah');
    await tester.tap(find.text('Cipta cabang & sambung'));
    await tester.pumpAndSettle();
    verify(() => repo.redeemBranch('ABCDEFGHJKMNPQRS', 'Keluarga Siti Aminah')).called(1);
    expect(find.text('Kod ini sudah digunakan'), findsOneWidget, reason: 'server status is shown');
  });
}
