import 'dart:async';

import 'package:familysync/features/authentication/data/auth_repository.dart';
import 'package:familysync/features/notifications/data/notification_repository.dart';
import 'package:familysync/features/notifications/domain/notification_models.dart';
import 'package:familysync/features/notifications/presentation/notification_settings_screen.dart';
import 'package:familysync/features/notifications/presentation/notifications_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../helpers/pump_app.dart';

class _MockRepo extends Mock implements NotificationRepository {}

class _MockClient extends Mock implements SupabaseClient {}

class _MockAuth extends Mock implements GoTrueClient {}

void main() {
  late _MockRepo repo;

  setUpAll(() => registerFallbackValue(SignOutScope.local));

  setUp(() {
    repo = _MockRepo();
    when(() => repo.watchInbox()).thenAnswer((_) => const Stream.empty());
  });

  testWidgets('inbox lists notifications and marks all as read', (tester) async {
    when(() => repo.list(limit: any(named: 'limit'))).thenAnswer(
      (_) async => [
        AppNotification(
          id: 'n1',
          type: 'announcement',
          title: 'Kenduri Ahad',
          body: 'Datang jam 12',
          createdAt: DateTime(2026, 11, 23, 9),
        ),
      ],
    );
    when(() => repo.unreadCount()).thenAnswer((_) async => 1);
    when(() => repo.markRead(any())).thenAnswer((_) async {});
    await pumpLocalized(
      tester,
      const NotificationsScreen(),
      overrides: [notificationRepositoryProvider.overrideWithValue(repo)],
    );

    expect(find.text('Kenduri Ahad'), findsOneWidget);
    await tester.tap(find.byTooltip('Tandakan semua dibaca'));
    await tester.pumpAndSettle();
    verify(() => repo.markRead()).called(1);
  });

  testWidgets('chat notifications of one conversation are shown as one row', (tester) async {
    AppNotification chat(String id, String conv, int minute) => AppNotification(
      id: id,
      type: 'private_message',
      title: 'Aminah',
      body: 'Mesej baharu daripada Aminah',
      data: {'tag': 'chat:$conv', 'route': '/chat/$conv'},
      createdAt: DateTime(2026, 12, 16, 9, minute),
    );
    when(() => repo.list(limit: any(named: 'limit'))).thenAnswer(
      (_) async => [
        chat('c3', 'A', 3),
        AppNotification(
          id: 'x',
          type: 'announcement',
          title: 'Kenduri',
          body: 'Ahad',
          createdAt: DateTime(2026, 12, 16, 9, 2),
        ),
        chat('c2', 'A', 1),
        chat('c1', 'A', 0),
        chat('d1', 'B', 0),
      ],
    );
    when(() => repo.unreadCount()).thenAnswer((_) async => 5);
    await pumpLocalized(
      tester,
      const NotificationsScreen(),
      overrides: [notificationRepositoryProvider.overrideWithValue(repo)],
    );
    expect(find.byKey(const ValueKey('notif-c3')), findsOneWidget);
    expect(find.byKey(const ValueKey('notif-c2')), findsNothing, reason: 'grouped under the newest');
    expect(find.textContaining('3 mesej'), findsOneWidget);
    expect(find.byKey(const ValueKey('notif-d1')), findsOneWidget, reason: 'another conversation is its own row');
    expect(find.text('Kenduri'), findsOneWidget);
  });

  testWidgets('settings: privacy default off, toggling preview saves it, push banner when not configured', (
    tester,
  ) async {
    when(() => repo.prefs()).thenAnswer((_) async => const NotificationPrefs());
    when(() => repo.updatePrefs(any())).thenAnswer((_) async {});
    await pumpLocalized(
      tester,
      const NotificationSettingsScreen(),
      overrides: [notificationRepositoryProvider.overrideWithValue(repo)],
    );

    expect(find.textContaining('belum disediakan'), findsOneWidget, reason: 'no Firebase config in tests');
    final preview = tester.widget<SwitchListTile>(find.byKey(const Key('prefs.preview')));
    expect(preview.value, isFalse);

    await tester.tap(find.byKey(const Key('prefs.preview')));
    await tester.pumpAndSettle();
    verify(() => repo.updatePrefs({'show_message_preview': true})).called(1);
  });

  test('sign-out runs registered hooks first (push token removal)', () async {
    final client = _MockClient();
    final auth = _MockAuth();
    when(() => client.auth).thenReturn(auth);
    final order = <String>[];
    when(() => auth.signOut(scope: any(named: 'scope'))).thenAnswer((_) async => order.add('signOut'));
    Future<void> hook() async => order.add('hook');
    AuthRepository.beforeSignOut.add(hook);
    addTearDown(() => AuthRepository.beforeSignOut.remove(hook));

    await AuthRepository(client).signOut();
    expect(order, ['hook', 'signOut']);
  });

  test('a failing hook never blocks sign-out', () async {
    final client = _MockClient();
    final auth = _MockAuth();
    when(() => client.auth).thenReturn(auth);
    var signedOut = false;
    when(() => auth.signOut(scope: any(named: 'scope'))).thenAnswer((_) async => signedOut = true);
    Future<void> broken() => Future.error(StateError('offline'));
    AuthRepository.beforeSignOut.add(broken);
    addTearDown(() => AuthRepository.beforeSignOut.remove(broken));

    await AuthRepository(client).signOut();
    expect(signedOut, isTrue);
  });
}
