import 'dart:async';

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/image_edit/image_editor_screen.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../core/widgets/dialogs.dart';
import '../../../core/widgets/state_views.dart';
import '../../../shared/providers/session_controller.dart';
import '../../family/domain/family_models.dart';
import '../../family/presentation/family_providers.dart';
import '../data/chat_repository.dart';
import '../domain/chat_logic.dart';
import '../domain/chat_models.dart';
import 'chat_download.dart';
import 'chat_providers.dart';
import 'chat_screen.dart';
import 'message_bubble.dart';

class ConversationScreen extends ConsumerStatefulWidget {
  const ConversationScreen({required this.conversationId, super.key});

  final String conversationId;

  @override
  ConsumerState<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends ConsumerState<ConversationScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  ChatMessage? _replyTo;
  ChatMessage? _editing;
  Timer? _readDebounce;

  /// Message ids picked in selection mode (to delete several at once).
  final _selected = <String>{};

  ConversationController get _ctrl => ref.read(conversationControllerProvider(widget.conversationId).notifier);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) {
        _ctrl.loadOlder().catchError((_) {});
      }
    });
  }

  @override
  void dispose() {
    _readDebounce?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) context.showError(e);
    }
  }

  void _scheduleMarkRead() {
    _readDebounce?.cancel();
    _readDebounce = Timer(const Duration(milliseconds: 600), () => _ctrl.markRead().catchError((_) {}));
  }

  Future<void> _submit() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final editing = _editing;
    final reply = _replyTo;
    _input.clear();
    setState(() {
      _editing = null;
      _replyTo = null;
    });
    if (editing != null) {
      await _guard(() => _ctrl.edit(editing, text));
    } else {
      await _guard(() => _ctrl.send(body: text, replyToId: reply?.id));
    }
  }

  Future<void> _attach() async {
    final l10n = context.l10n;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: Text(l10n.attachPhoto),
                onTap: () => Navigator.pop(ctx, 'photo'),
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: Text(l10n.attachCamera),
                onTap: () => Navigator.pop(ctx, 'camera'),
              ),
              ListTile(
                key: const Key('attach.video'),
                leading: const Icon(Icons.video_library_outlined),
                title: Text(l10n.attachVideo),
                subtitle: Text(l10n.attachVideoHint),
                onTap: () => Navigator.pop(ctx, 'video'),
              ),
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: Text(l10n.attachRecordVideo),
                onTap: () => Navigator.pop(ctx, 'record'),
              ),
              ListTile(
                key: const Key('attach.gif'),
                leading: const Icon(Icons.gif_box_outlined),
                title: Text(l10n.attachGif),
                subtitle: Text(l10n.attachGifHint),
                onTap: () => Navigator.pop(ctx, 'gif'),
              ),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(l10n.attachDocument),
                onTap: () => Navigator.pop(ctx, 'doc'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final uploads = <PendingUpload>[];
    bool reject([String? message]) {
      if (mounted) context.showMessage(message ?? l10n.attachmentRejected, error: true);
      return false;
    }

    switch (choice) {
      case 'doc' || 'gif':
        final files = choice == 'gif'
            ? await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['gif'])
            : await FilePicker.pickFiles(type: FileType.any);
        for (final f in files) {
          final mime = chatMimeForFileName(f.name);
          if ((f.lengthSync() ?? 0) > maxBytesFor(mime)) {
            reject(l10n.attachmentTooLarge(f.name, maxBytesFor(mime) ~/ (1024 * 1024)));
            return;
          }
          final bytes = await f.readAsBytes();
          if (bytes.isEmpty || bytes.length > maxBytesFor(mime)) {
            reject();
            return;
          }
          uploads.add(PendingUpload(fileName: f.name, mimeType: mime, bytes: bytes));
        }
      case 'video' || 'record':
        final v = await ImagePicker().pickVideo(
          source: choice == 'record' ? ImageSource.camera : ImageSource.gallery,
          maxDuration: const Duration(minutes: 5),
        );
        if (v == null) return;
        final name = v.name.contains('.') ? v.name : '${v.name}.mp4';
        final picked = chatMimeForFileName(name);
        final mime = picked.startsWith('video/') ? picked : 'video/mp4';
        final size = await v.length();
        if (!mime.startsWith('video/') || size > maxVideoBytes) {
          reject(l10n.videoTooLarge);
          return;
        }
        uploads.add(PendingUpload(fileName: name, mimeType: mime, bytes: await v.readAsBytes()));
      default:
        final img = await ImagePicker().pickImage(
          source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 1920,
          imageQuality: 80,
        );
        if (img == null) return;
        var bytes = await img.readAsBytes();
        final byName = chatMimeForFileName(img.name);
        var mime = byName.startsWith('image/') ? byName : (img.mimeType ?? byName);
        if (!mime.startsWith('image/') || bytes.length > maxAttachmentBytes) {
          reject();
          return;
        }
        var fileName = img.name;
        if (mime != 'image/gif') {
          if (!mounted) return;
          final edited = await showImageEditor(context, bytes, mime, maxSide: 1920);
          if (edited == null) return;
          if (!identical(edited.$1, bytes)) {
            (bytes, mime) = edited;
            final base = fileName.contains('.') ? fileName.substring(0, fileName.lastIndexOf('.')) : fileName;
            fileName = '$base.${mime == 'image/png' ? 'png' : 'jpg'}';
          }
          if (bytes.length > maxAttachmentBytes) {
            reject();
            return;
          }
        }
        int? width, height;
        try {
          final decoded = await decodeImageFromList(bytes);
          width = decoded.width;
          height = decoded.height;
          decoded.dispose();
        } catch (_) {
          // Dimensions are optional (layout hint only).
        }
        uploads.add(PendingUpload(fileName: fileName, mimeType: mime, bytes: bytes, width: width, height: height));
    }
    await _sendUploads(uploads);
  }

  Future<void> _sendUploads(List<PendingUpload> uploads) async {
    if (uploads.isEmpty) return;
    final caption = _input.text.trim();
    _input.clear();
    final reply = _replyTo;
    setState(() => _replyTo = null);
    await _guard(() => _ctrl.send(body: caption.isEmpty ? null : caption, replyToId: reply?.id, uploads: uploads));
  }

  /// A GIF, sticker or image inserted from the keyboard (e.g. Gboard).
  Future<void> _keyboardContent(KeyboardInsertedContent c) async {
    final bytes = c.data;
    if (bytes == null || bytes.isEmpty) return;
    final mime = c.mimeType;
    if (!mime.startsWith('image/') || bytes.length > maxAttachmentBytes) {
      if (mounted) context.showMessage(context.l10n.attachmentRejected, error: true);
      return;
    }
    final ext = switch (mime) {
      'image/gif' => 'gif',
      'image/webp' => 'webp',
      'image/png' => 'png',
      _ => 'jpg',
    };
    await _sendUploads([
      PendingUpload(fileName: 'keyboard-${DateTime.now().millisecondsSinceEpoch}.$ext', mimeType: mime, bytes: bytes),
    ]);
  }

  Future<void> _actions(ChatMessage m, {required bool isMine, required bool canModerate, required bool isGroup}) async {
    final l10n = context.l10n;
    final canPin = !isGroup || canModerate;
    final downloadable = m.attachments.where((a) => a.storagePath.isNotEmpty).toList();
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.reply),
                title: Text(l10n.reply),
                onTap: () => Navigator.pop(ctx, 'reply'),
              ),
              if ((m.body ?? '').isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.copy),
                  title: Text(l10n.actionCopy),
                  onTap: () => Navigator.pop(ctx, 'copy'),
                ),
              if (isMine && (m.body ?? '').isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: Text(l10n.editMessage),
                  onTap: () => Navigator.pop(ctx, 'edit'),
                ),
              if (canPin)
                ListTile(
                  leading: Icon(m.pinnedAt == null ? Icons.push_pin_outlined : Icons.push_pin),
                  title: Text(m.pinnedAt == null ? l10n.pinMessage : l10n.unpinMessage),
                  onTap: () => Navigator.pop(ctx, 'pin'),
                ),
              if (downloadable.isNotEmpty)
                ListTile(
                  key: const Key('msg.download'),
                  leading: const Icon(Icons.download_outlined),
                  title: Text(l10n.chatDownload),
                  subtitle: Text(
                    downloadable.length == 1 ? downloadable.first.fileName : l10n.chatFilesCount(downloadable.length),
                  ),
                  onTap: () => Navigator.pop(ctx, 'download'),
                ),
              if (isMine || canModerate)
                ListTile(
                  key: const Key('msg.select'),
                  leading: const Icon(Icons.checklist),
                  title: Text(l10n.chatSelectMessages),
                  onTap: () => Navigator.pop(ctx, 'select'),
                ),
              if ((isMine || canModerate) && m.attachments.any((a) => a.id != null) && (m.body ?? '').isNotEmpty)
                ListTile(
                  key: const Key('msg.deleteAttachments'),
                  leading: const Icon(Icons.hide_image_outlined),
                  title: Text(l10n.chatDeleteAttachmentsOnly),
                  subtitle: Text(l10n.chatDeleteAttachmentsHint),
                  onTap: () => Navigator.pop(ctx, 'attachments'),
                ),
              if (isMine || canModerate)
                ListTile(
                  leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
                  title: Text(l10n.deleteMessage, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'reply':
        setState(() {
          _replyTo = m;
          _editing = null;
        });
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.body ?? ''));
        if (mounted) context.showMessage(l10n.copied);
      case 'edit':
        setState(() {
          _editing = m;
          _replyTo = null;
          _input.text = m.body ?? '';
        });
      case 'pin':
        await _guard(() => _ctrl.setPinned(m, pinned: m.pinnedAt == null));
      case 'download':
        await downloadChatFiles(context, ref, [
          for (final a in downloadable) (path: a.storagePath, fileName: a.fileName, mimeType: a.mimeType),
        ]);
      case 'select':
        setState(() => _selected.add(m.id));
      case 'attachments':
        final ok = await confirmDialog(
          context,
          title: l10n.chatDeleteAttachmentsOnly,
          message: l10n.chatDeleteAttachmentsHint,
          destructive: true,
          confirmLabel: l10n.actionDelete,
        );
        if (ok) await _guard(() => _ctrl.deleteAttachments(m));
      case 'delete':
        final ok = await confirmDialog(
          context,
          title: l10n.deleteMessageTitle,
          message: l10n.deleteMessageBody,
          destructive: true,
          confirmLabel: l10n.actionDelete,
        );
        if (ok) await _guard(() => _ctrl.delete(m));
    }
  }

  Future<void> _mute(ConversationSummary? summary) async {
    final l10n = context.l10n;
    final until = await showModalBottomSheet<DateTime?>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(l10n.mute8h),
              onTap: () => Navigator.pop(ctx, DateTime.now().add(const Duration(hours: 8))),
            ),
            ListTile(
              title: Text(l10n.mute1w),
              onTap: () => Navigator.pop(ctx, DateTime.now().add(const Duration(days: 7))),
            ),
            ListTile(title: Text(l10n.muteAlways), onTap: () => Navigator.pop(ctx, DateTime(2100))),
            if (summary?.isMuted(DateTime.now()) ?? false)
              ListTile(title: Text(l10n.unmute), onTap: () => Navigator.pop(ctx, DateTime(1970))),
          ],
        ),
      ),
    );
    if (until == null) return;
    await _guard(
      () => ref.read(chatRepositoryProvider).setMuted(widget.conversationId, until.year == 1970 ? null : until),
    );
    final familyId = ref.read(activeFamilyIdProvider);
    if (familyId != null) ref.invalidate(conversationSummariesProvider(familyId));
  }

  Future<void> _clearForMe() async {
    final l10n = context.l10n;
    final ok = await confirmDialog(
      context,
      title: l10n.chatClearTitle,
      message: l10n.chatClearBody,
      destructive: true,
      confirmLabel: l10n.actionDelete,
    );
    if (!ok || !mounted) return;
    await _guard(() async {
      await ref.read(chatRepositoryProvider).clearForMe(widget.conversationId);
      final familyId = ref.read(activeFamilyIdProvider);
      if (familyId != null) ref.invalidate(conversationSummariesProvider(familyId));
      if (mounted) context.go('/chat');
    });
  }

  Future<void> _deleteSelected(List<ChatMessage> picked) async {
    final l10n = context.l10n;
    final ok = await confirmDialog(
      context,
      title: l10n.chatDeleteSelectedTitle(picked.length),
      message: l10n.deleteMessageBody,
      destructive: true,
      confirmLabel: l10n.actionDelete,
    );
    if (!ok || !mounted) return;
    setState(_selected.clear);
    await _guard(() => _ctrl.deleteMany(picked));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final familyId = ref.watch(activeFamilyIdProvider) ?? '';
    final me = ref.watch(currentUserIdProvider) ?? '';
    final familyRole = ref.watch(myRoleProvider);
    final async = ref.watch(conversationControllerProvider(widget.conversationId));
    final familyMembers = ref.watch(familyMembersProvider(familyId)).value ?? const <FamilyMember>[];
    final memberById = {for (final m in familyMembers) m.userId: m};
    final summary = ref
        .watch(conversationSummariesProvider(familyId))
        .value
        ?.where((c) => c.id == widget.conversationId)
        .firstOrNull;
    final online = ref.watch(onlineUsersProvider).value ?? const <String>{};

    ref.listen(conversationControllerProvider(widget.conversationId).select((s) => s.value?.messages.length), (_, _) {
      _scheduleMarkRead();
    });

    String nameOf(String? id) => id == me ? l10n.you : (memberById[id]?.displayName ?? l10n.someone);

    return async.when(
      loading: () => Scaffold(appBar: AppBar(), body: const LoadingView()),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: ErrorView(error: e, onRetry: () => ref.invalidate(conversationControllerProvider(widget.conversationId))),
      ),
      data: (state) {
        final isGroup = summary?.isGroup ?? state.members.length > 2;
        final myMember = state.members.where((m) => m.userId == me).firstOrNull;
        final canModerate =
            (myMember?.isAdmin ?? false) ||
            familyRole == FamilyRole.owner ||
            familyRole == FamilyRole.admin ||
            familyRole == FamilyRole.moderator;
        final title = summary != null ? conversationTitle(l10n, summary, memberById) : l10n.navChat;
        final typingNames = state.typing.keys.map(nameOf).toList();
        final otherId = summary?.otherUserId;
        final subtitle = typingNames.isNotEmpty
            ? (isGroup ? l10n.typingNamed(typingNames.join(', ')) : l10n.typing)
            : isGroup
            ? l10n.membersCount(state.members.length)
            : (online.contains(otherId) ? l10n.online : null);
        final receipts = state.receipts.values.toList();
        // "Deleted for me": older messages stay hidden.
        final cleared = myMember?.clearedAt;
        final msgs = state.messages.reversed
            .where((m) => cleared == null || m.createdAt.isAfter(cleared))
            .toList(); // newest first for reverse list
        final picked = [
          for (final m in state.messages)
            if (_selected.contains(m.id)) m,
        ];
        final canDeletePicked = picked.isNotEmpty && picked.every((m) => m.senderId == me || canModerate);
        final pinned = state.messages.where((m) => m.pinnedAt != null && !m.isDeleted).toList()
          ..sort((a, b) => b.pinnedAt!.compareTo(a.pinnedAt!));

        return Scaffold(
          appBar: _selected.isNotEmpty
              ? AppBar(
                  leading: IconButton(
                    tooltip: l10n.actionCancel,
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_selected.clear),
                  ),
                  title: Text(l10n.chatSelectedCount(_selected.length)),
                  actions: [
                    IconButton(
                      key: const Key('chat.deleteSelected'),
                      tooltip: l10n.actionDelete,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: canDeletePicked ? () => _deleteSelected(picked) : null,
                    ),
                  ],
                )
              : AppBar(
                  titleSpacing: 0,
                  title: InkWell(
                    onTap: isGroup ? () => context.go('/chat/${widget.conversationId}/info') : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, overflow: TextOverflow.ellipsis),
                        if (subtitle != null)
                          Text(
                            subtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: typingNames.isNotEmpty ? theme.colorScheme.secondary : null,
                            ),
                          ),
                      ],
                    ),
                  ),
                  actions: [
                    IconButton(
                      tooltip: (summary?.isMuted(DateTime.now()) ?? false) ? l10n.unmute : l10n.mute,
                      icon: Icon(
                        (summary?.isMuted(DateTime.now()) ?? false)
                            ? Icons.notifications_off_outlined
                            : Icons.notifications_none,
                      ),
                      onPressed: () => _mute(summary),
                    ),
                    if (isGroup)
                      IconButton(
                        tooltip: l10n.groupInfo,
                        icon: const Icon(Icons.info_outline),
                        onPressed: () => context.go('/chat/${widget.conversationId}/info'),
                      ),
                    PopupMenuButton<String>(
                      key: const Key('chat.menu'),
                      onSelected: (v) {
                        switch (v) {
                          case 'members':
                            context.go('/chat/${widget.conversationId}/info');
                          case 'media':
                            context.go('/chat/${widget.conversationId}/media');
                          case 'clear':
                            _clearForMe();
                        }
                      },
                      itemBuilder: (_) => [
                        if (isGroup) PopupMenuItem(value: 'members', child: Text(l10n.groupMembersMenu)),
                        PopupMenuItem(value: 'media', child: Text(l10n.chatMediaTitle)),
                        PopupMenuItem(value: 'clear', child: Text(l10n.chatClearTitle)),
                      ],
                    ),
                  ],
                ),
          body: Column(
            children: [
              if (pinned.isNotEmpty)
                Material(
                  color: theme.colorScheme.secondaryContainer,
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.push_pin, size: 18),
                    title: Text(
                      pinned.first.body ??
                          (pinned.first.attachments.isNotEmpty ? pinned.first.attachments.first.fileName : ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: pinned.length > 1 ? Text('+${pinned.length - 1}') : null,
                  ),
                ),
              Expanded(
                child: msgs.isEmpty
                    ? MessageView(icon: Icons.waving_hand_outlined, title: l10n.sayHello)
                    : ListView.builder(
                        controller: _scroll,
                        reverse: true,
                        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                        itemCount: msgs.length + (state.hasMore ? 1 : 0),
                        itemBuilder: (_, i) {
                          if (i == msgs.length) {
                            return const Padding(
                              padding: EdgeInsets.all(AppSpacing.md),
                              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                            );
                          }
                          final m = msgs[i];
                          final older = i + 1 < msgs.length ? msgs[i + 1] : null;
                          final newDay = older == null || !isSameDay(older.createdAt, m.createdAt);
                          final children = <Widget>[
                            if (newDay)
                              SystemMessageChip(text: DateFormat.yMMMMEEEEd(l10n.localeName).format(m.createdAt)),
                          ];
                          if (m.isSystem) {
                            children.add(
                              SystemMessageChip(text: systemMessageText(l10n, m, nameOf(m.senderId), nameOf)),
                            );
                          } else {
                            final isMine = m.senderId == me;
                            final reply = state.byId(m.replyToId);
                            children.add(
                              MessageBubble(
                                key: ValueKey('msg-${m.id}'),
                                message: m,
                                isMine: isMine,
                                showSender: isGroup && (older == null || newDay || !groupsWith(older, m)),
                                senderName: nameOf(m.senderId),
                                receipt: receiptStateFor(m, me, receipts),
                                readBy: isGroup ? readByCount(m, me, receipts) : null,
                                reply: reply,
                                replySenderName: reply == null ? null : nameOf(reply.senderId),
                                onLongPress: () => _selected.isNotEmpty
                                    ? setState(() => _selected.add(m.id))
                                    : _actions(m, isMine: isMine, canModerate: canModerate, isGroup: isGroup),
                                onRetry: () => _guard(() => _ctrl.retry(m.id)),
                                selected: _selected.contains(m.id),
                                onSelectTap: _selected.isEmpty || m.isDeleted
                                    ? null
                                    : () => setState(() {
                                        if (!_selected.remove(m.id)) _selected.add(m.id);
                                      }),
                              ),
                            );
                          }
                          return Column(mainAxisSize: MainAxisSize.min, children: children);
                        },
                      ),
              ),
              _Composer(
                controller: _input,
                replyTo: _replyTo,
                editing: _editing,
                replyName: _replyTo == null ? null : nameOf(_replyTo!.senderId),
                onCancel: () => setState(() {
                  if (_editing != null) _input.clear();
                  _replyTo = null;
                  _editing = null;
                }),
                onAttach: _attach,
                onSend: _submit,
                onKeyboardContent: _keyboardContent,
                onTyping: () => _ctrl.sendTyping(true),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    required this.onCancel,
    required this.onAttach,
    required this.onSend,
    required this.onTyping,
    required this.onKeyboardContent,
    this.replyTo,
    this.editing,
    this.replyName,
  });

  final TextEditingController controller;
  final ChatMessage? replyTo;
  final ChatMessage? editing;
  final String? replyName;
  final VoidCallback onCancel;
  final VoidCallback onAttach;
  final VoidCallback onSend;
  final VoidCallback onTyping;
  final ValueChanged<KeyboardInsertedContent> onKeyboardContent;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final _focus = FocusNode();
  bool _emoji = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _toggleEmoji() {
    setState(() => _emoji = !_emoji);
    if (_emoji) {
      _focus.unfocus();
    } else {
      _focus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final editing = widget.editing;
    final replyTo = widget.replyTo;
    final banner = editing != null
        ? (Icons.edit_outlined, l10n.editingMessage, editing.body ?? '')
        : replyTo != null
        ? (
            Icons.reply,
            l10n.replyingTo(widget.replyName ?? ''),
            replyTo.body ?? replyTo.attachments.firstOrNull?.fileName ?? '',
          )
        : null;
    return Material(
      elevation: 4,
      color: theme.colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (banner != null)
              ListTile(
                dense: true,
                leading: Icon(banner.$1, size: 20),
                title: Text(banner.$2, style: theme.textTheme.labelMedium),
                subtitle: Text(banner.$3, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: l10n.actionCancel,
                  icon: const Icon(Icons.close),
                  onPressed: widget.onCancel,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.xs, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    key: const Key('chat.emoji'),
                    tooltip: l10n.chatEmoji,
                    icon: Icon(_emoji ? Icons.keyboard_outlined : Icons.emoji_emotions_outlined),
                    onPressed: _toggleEmoji,
                  ),
                  if (editing == null)
                    IconButton(tooltip: l10n.attach, icon: const Icon(Icons.attach_file), onPressed: widget.onAttach),
                  Expanded(
                    child: TextField(
                      key: const Key('chat.input'),
                      controller: widget.controller,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(hintText: l10n.typeMessage, counterText: ''),
                      onTap: () {
                        if (_emoji) setState(() => _emoji = false);
                      },
                      onChanged: (_) => widget.onTyping(),
                      // GIFs and stickers from the keyboard (e.g. Gboard).
                      contentInsertionConfiguration: ContentInsertionConfiguration(
                        allowedMimeTypes: const ['image/gif', 'image/png', 'image/webp', 'image/jpeg'],
                        onContentInserted: widget.onKeyboardContent,
                      ),
                    ),
                  ),
                  IconButton.filled(
                    key: const Key('chat.send'),
                    tooltip: l10n.send,
                    icon: Icon(editing != null ? Icons.check : Icons.send),
                    onPressed: widget.onSend,
                  ),
                ],
              ),
            ),
            if (_emoji)
              SizedBox(
                key: const Key('chat.emojiPicker'),
                height: 280,
                child: EmojiPicker(
                  textEditingController: widget.controller,
                  onEmojiSelected: (_, _) => widget.onTyping(),
                  config: Config(
                    height: 280,
                    checkPlatformCompatibility: true,
                    emojiViewConfig: EmojiViewConfig(backgroundColor: theme.colorScheme.surface, emojiSizeMax: 28),
                    categoryViewConfig: CategoryViewConfig(
                      backgroundColor: theme.colorScheme.surface,
                      iconColorSelected: theme.colorScheme.primary,
                      indicatorColor: theme.colorScheme.primary,
                    ),
                    bottomActionBarConfig: BottomActionBarConfig(
                      backgroundColor: theme.colorScheme.surfaceContainer,
                      buttonColor: theme.colorScheme.surfaceContainer,
                      buttonIconColor: theme.colorScheme.onSurfaceVariant,
                    ),
                    searchViewConfig: SearchViewConfig(
                      backgroundColor: theme.colorScheme.surface,
                      hintText: l10n.chatEmojiSearch,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
