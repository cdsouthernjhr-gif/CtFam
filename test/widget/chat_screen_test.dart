import 'dart:async';
import 'dart:typed_data';

import 'package:familysync/features/chat/data/chat_repository.dart';
import 'package:familysync/features/chat/domain/chat_logic.dart';
import 'package:familysync/features/chat/domain/chat_models.dart';
import 'package:familysync/features/chat/presentation/chat_download.dart';
import 'package:familysync/features/chat/presentation/chat_media_screen.dart';
import 'package:familysync/features/chat/presentation/conversation_screen.dart';
import 'package:familysync/features/chat/presentation/group_info_screen.dart';
import 'package:familysync/features/family/data/family_repository.dart';
import 'package:familysync/features/family/domain/family_models.dart';
import 'package:familysync/shared/providers/session_controller.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/pump_app.dart';

class _MockChat extends Mock implements ChatRepository {}

class _MockFamily extends Mock implements FamilyRepository {}

class _Channel implements ConversationChannel {
  final controller = StreamController<ConversationEvent>.broadcast();
  @override
  Stream<ConversationEvent> get events => controller.stream;
  @override
  Future<void> sendTyping(String userId, {required bool typing}) async {}
}

ChatMessage _m(String id, String sender, String body, int minute, {List<ChatAttachment> att = const []}) => ChatMessage(
  id: id,
  conversationId: 'C1',
  senderId: sender,
  kind: att.isEmpty ? MessageKind.text : MessageKind.file,
  body: body,
  attachments: att,
  createdAt: DateTime(2026, 12, 16, 9, minute),
);

void main() {
  late _MockChat repo;
  late _MockFamily family;
  late _Channel channel;

  setUp(() {
    repo = _MockChat();
    family = _MockFamily();
    channel = _Channel();
    when(() => repo.currentUserId).thenReturn('u1');
    when(() => repo.openConversation('C1')).thenReturn(channel);
    when(
      () => repo.messages(
        'C1',
        before: any(named: 'before'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer(
      (_) async => [
        _m('old', 'u2', 'Mesej lama', 0),
        _m('a', 'u1', 'Saya punya', 1),
        _m(
          'b',
          'u1',
          'Ada video',
          2,
          att: const [
            ChatAttachment(
              id: 'att1',
              storagePath: 'C1/b/v.mp4',
              mimeType: 'video/mp4',
              sizeBytes: 3000000,
              fileName: 'v.mp4',
            ),
          ],
        ),
        _m('c', 'u2', '😀🎉', 3),
      ],
    );
    when(() => repo.receipts('C1')).thenAnswer((_) async => const []);
    when(() => repo.members('C1')).thenAnswer(
      (_) async => [
        ConversationMember(userId: 'u1', role: 'member', clearedAt: DateTime(2026, 12, 16, 9, 0, 30)),
        const ConversationMember(userId: 'u2', role: 'member'),
      ],
    );
    when(() => repo.summaries('F1')).thenAnswer((_) async => const []);
    when(() => repo.markFamilyDelivered(any())).thenAnswer((_) async {});
    when(() => repo.watchFamilyChats(any())).thenAnswer((_) => const Stream.empty());
    when(() => repo.watchPresence(any(), any())).thenAnswer((_) => const Stream.empty());
    when(() => repo.markRead(any(), upTo: any(named: 'upTo'))).thenAnswer((_) async {});
    when(() => family.members('F1')).thenAnswer((_) async => const []);
    when(() => family.watchFamily(any())).thenAnswer((_) => const Stream.empty());
  });

  tearDown(() => channel.controller.close());

  List<Override> overrides() => [
    chatRepositoryProvider.overrideWithValue(repo),
    familyRepositoryProvider.overrideWithValue(family),
    sessionControllerProvider.overrideWith(
      () => FixedSession(
        SessionState(
          status: SessionStatus.ready,
          user: fakeUser('u1'),
          activeFamilyId: 'F1',
          memberships: const [MyMembership(familyId: 'F1', role: FamilyRole.member, status: MemberStatus.active)],
        ),
      ),
    ),
  ];

  testWidgets('messages before "delete chat" stay hidden; emoji-only text is large; video tile', (tester) async {
    await pumpLocalized(tester, const ConversationScreen(conversationId: 'C1'), overrides: overrides());
    expect(find.text('Mesej lama'), findsNothing, reason: 'cleared for me');
    expect(find.text('Saya punya'), findsOneWidget);
    expect(find.byKey(const ValueKey('video-C1/b/v.mp4')), findsOneWidget);
    final emoji = tester.widget<Text>(find.text('😀🎉'));
    expect(emoji.style!.fontSize, 40);
  });

  testWidgets('emoji button opens the emoji panel', (tester) async {
    await pumpLocalized(tester, const ConversationScreen(conversationId: 'C1'), overrides: overrides());
    expect(find.byKey(const Key('chat.emojiPicker')), findsNothing);
    await tester.tap(find.byKey(const Key('chat.emoji')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat.emojiPicker')), findsOneWidget);
  });

  testWidgets('select several own messages and delete them together (files freed too)', (tester) async {
    when(() => repo.deleteMany(any(), paths: any(named: 'paths'))).thenAnswer((_) async => 2);
    await pumpLocalized(tester, const ConversationScreen(conversationId: 'C1'), overrides: overrides());
    await tester.longPress(find.text('Saya punya'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('msg.select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ada video'));
    await tester.pumpAndSettle();
    expect(find.text('2 dipilih'), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat.deleteSelected')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Padam').last);
    await tester.pumpAndSettle();
    final call = verify(() => repo.deleteMany(captureAny(), paths: captureAny(named: 'paths')))..called(1);
    expect((call.captured[0] as List).toSet(), {'a', 'b'});
    expect(call.captured[1], ['C1/b/v.mp4']);
  });

  testWidgets('someone else\'s message cannot be deleted by a plain member', (tester) async {
    await pumpLocalized(tester, const ConversationScreen(conversationId: 'C1'), overrides: overrides());
    await tester.longPress(find.text('Saya punya'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('msg.select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('😀🎉'));
    await tester.pumpAndSettle();
    final button = tester.widget<IconButton>(find.byKey(const Key('chat.deleteSelected')));
    expect(button.onPressed, isNull);
  });

  testWidgets('Media & files lists sizes; members can only pick their own files', (tester) async {
    when(() => repo.media('C1')).thenAnswer(
      (_) async => [
        ChatMediaItem(
          id: 'x1',
          storagePath: 'C1/b/v.mp4',
          mimeType: 'video/mp4',
          sizeBytes: 3 * 1024 * 1024,
          fileName: 'v.mp4',
          createdAt: DateTime(2026, 12, 16),
          senderId: 'u1',
        ),
        ChatMediaItem(
          id: 'x2',
          storagePath: 'C1/c/d.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 1024 * 1024,
          fileName: 'd.pdf',
          createdAt: DateTime(2026, 12, 15),
          senderId: 'u2',
        ),
      ],
    );
    when(() => repo.deleteAttachments(any())).thenAnswer((_) async => 1);
    await pumpLocalized(tester, const ChatMediaScreen(conversationId: 'C1'), overrides: overrides());
    expect(find.textContaining('2 fail · 4.0 MB'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const ValueKey('media-x2')), matching: find.byType(Checkbox)),
      findsNothing,
      reason: 'not my file',
    );
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('media-x1')), matching: find.byType(Checkbox)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('media.delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Padam').last);
    await tester.pumpAndSettle();
    verify(() => repo.deleteAttachments(['x1'])).called(1);
  });

  group('download', () {
    late List<String> saved;
    List<Override> withSaver() => [
      ...overrides(),
      fileSaverProvider.overrideWithValue(({required fileName, required bytes, required mimeType}) async {
        saved.add('$fileName|$mimeType|${bytes.length}');
        return true;
      }),
    ];
    setUp(() {
      saved = [];
      when(() => repo.download(any())).thenAnswer((_) async => Uint8List.fromList([1, 2, 3]));
    });

    testWidgets('message menu saves its attachment on the phone (also someone else\'s)', (tester) async {
      await pumpLocalized(tester, const ConversationScreen(conversationId: 'C1'), overrides: withSaver());
      await tester.longPress(find.text('Ada video'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('msg.download')), findsOneWidget);
      await tester.tap(find.byKey(const Key('msg.download')));
      await tester.pumpAndSettle();
      verify(() => repo.download('C1/b/v.mp4')).called(1);
      expect(saved, ['v.mp4|video/mp4|3']);
      expect(find.text('1 fail disimpan di telefon'), findsOneWidget);
    });

    testWidgets('text-only messages have no download item', (tester) async {
      await pumpLocalized(tester, const ConversationScreen(conversationId: 'C1'), overrides: withSaver());
      await tester.longPress(find.text('Saya punya'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('msg.download')), findsNothing);
    });

    testWidgets('Media & files: every member can download any file', (tester) async {
      when(() => repo.media('C1')).thenAnswer(
        (_) async => [
          ChatMediaItem(
            id: 'x2',
            storagePath: 'C1/c/d.zip',
            mimeType: 'application/zip',
            sizeBytes: 1024,
            fileName: 'd.zip',
            createdAt: DateTime(2026, 12, 15),
            senderId: 'u2',
          ),
        ],
      );
      await pumpLocalized(tester, const ChatMediaScreen(conversationId: 'C1'), overrides: withSaver());
      await tester.tap(find.byKey(const ValueKey('media.download-x2')));
      await tester.pumpAndSettle();
      expect(saved, ['d.zip|application/zip|3']);
    });
  });

  group('group info: add members', () {
    FamilyMember fm(String uid, String name) => FamilyMember(
      id: 'm-$uid',
      familyId: 'F1',
      userId: uid,
      role: FamilyRole.member,
      status: MemberStatus.active,
      nickname: name,
    );

    testWidgets('button is always visible and explains when everyone is already in', (tester) async {
      when(() => repo.members('C1')).thenAnswer(
        (_) async => const [
          ConversationMember(userId: 'u1', role: 'admin'),
          ConversationMember(userId: 'u2', role: 'member'),
        ],
      );
      when(() => family.members('F1')).thenAnswer((_) async => [fm('u1', 'Saya'), fm('u2', 'Ali')]);
      await pumpLocalized(tester, const GroupInfoScreen(conversationId: 'C1'), overrides: overrides());
      expect(find.byKey(const Key('group.addMembers')), findsOneWidget);
      await tester.tap(find.byKey(const Key('group.addMembers')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Semua ahli keluarga sudah berada dalam kumpulan ini'), findsOneWidget);
      verifyNever(() => repo.addMembers(any(), any()));
    });

    testWidgets('admin picks a family member who is not in the group (incl. one who left)', (tester) async {
      when(() => repo.members('C1')).thenAnswer(
        (_) async => [
          const ConversationMember(userId: 'u1', role: 'admin'),
          ConversationMember(userId: 'u2', role: 'member', leftAt: DateTime(2026, 12, 1)),
        ],
      );
      when(() => family.members('F1')).thenAnswer((_) async => [fm('u1', 'Saya'), fm('u2', 'Ali'), fm('u3', 'Abu')]);
      when(() => repo.addMembers(any(), any())).thenAnswer((_) async {});
      await pumpLocalized(tester, const GroupInfoScreen(conversationId: 'C1'), overrides: overrides());
      await tester.tap(find.byKey(const Key('group.addMembers')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(CheckboxListTile, 'Ali'), findsOneWidget);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Abu'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Tambah ahli'));
      await tester.pumpAndSettle();
      verify(() => repo.addMembers('C1', ['u3'])).called(1);
    });
  });

  test('emoji detection', () {
    expect(isEmojiOnly('😀'), isTrue);
    expect(isEmojiOnly('👍🏽 🎉'), isTrue);
    expect(isEmojiOnly('👨‍👩‍👧‍👦'), isTrue);
    expect(isEmojiOnly('🇲🇾'), isTrue);
    expect(isEmojiOnly('hai 😀'), isFalse);
    expect(isEmojiOnly('123'), isFalse);
    expect(isEmojiOnly(':)'), isFalse);
  });
}
