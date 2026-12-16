import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
import 'chat_video_screen.dart';

final chatMediaProvider = FutureProvider.autoDispose.family<List<ChatMediaItem>, String>(
  (ref, conversationId) => ref.watch(chatRepositoryProvider).media(conversationId),
);

/// Every photo, video and file in a chat, with sizes; delete several to
/// free space (own files, or any file for group admins/moderators).
class ChatMediaScreen extends ConsumerStatefulWidget {
  const ChatMediaScreen({required this.conversationId, super.key});

  final String conversationId;

  @override
  ConsumerState<ChatMediaScreen> createState() => _ChatMediaScreenState();
}

class _ChatMediaScreenState extends ConsumerState<ChatMediaScreen> {
  final _picked = <String>{};
  bool _busy = false;

  Future<void> _delete(List<ChatMediaItem> items) async {
    final l10n = context.l10n;
    final size = items.fold<int>(0, (n, i) => n + i.sizeBytes);
    final ok = await confirmDialog(
      context,
      title: l10n.chatMediaDeleteTitle(items.length),
      message: l10n.chatMediaDeleteBody(formatBytes(size)),
      destructive: true,
      confirmLabel: l10n.actionDelete,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(chatRepositoryProvider).deleteAttachments([for (final i in items) i.id]);
      setState(_picked.clear);
      ref.invalidate(chatMediaProvider(widget.conversationId));
      ref.invalidate(conversationControllerProvider(widget.conversationId));
      if (mounted) context.showMessage(l10n.chatMediaFreed(formatBytes(size)));
    } catch (e) {
      if (mounted) context.showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final media = ref.watch(chatMediaProvider(widget.conversationId));
    final me = ref.watch(currentUserIdProvider);
    final familyRole = ref.watch(myRoleProvider);
    final members = ref.watch(conversationControllerProvider(widget.conversationId)).value?.members ?? const [];
    final groupAdmin = members.any((m) => m.userId == me && m.isAdmin);
    final moderator =
        groupAdmin ||
        familyRole == FamilyRole.owner ||
        familyRole == FamilyRole.admin ||
        familyRole == FamilyRole.moderator;
    final familyId = ref.watch(activeFamilyIdProvider) ?? '';
    final names = {
      for (final m in ref.watch(familyMembersProvider(familyId)).value ?? const <FamilyMember>[])
        m.userId: m.displayName,
    };
    bool canDelete(ChatMediaItem i) => moderator || i.senderId == me;

    return Scaffold(
      appBar: AppBar(
        title: Text(_picked.isEmpty ? l10n.chatMediaTitle : l10n.chatSelectedCount(_picked.length)),
        actions: [
          if (_picked.isNotEmpty)
            IconButton(
              key: const Key('media.downloadSelected'),
              tooltip: l10n.chatDownload,
              icon: const Icon(Icons.download_outlined),
              onPressed: () => downloadChatFiles(context, ref, [
                for (final i in media.value ?? const <ChatMediaItem>[])
                  if (_picked.contains(i.id)) (path: i.storagePath, fileName: i.fileName, mimeType: i.mimeType),
              ]),
            ),
          if (_picked.isNotEmpty)
            IconButton(
              key: const Key('media.delete'),
              tooltip: l10n.actionDelete,
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy
                  ? null
                  : () => _delete([
                      for (final i in media.value ?? const <ChatMediaItem>[])
                        if (_picked.contains(i.id)) i,
                    ]),
            ),
        ],
      ),
      body: AsyncValueView(
        value: media,
        onRetry: () => ref.invalidate(chatMediaProvider(widget.conversationId)),
        data: (items) {
          if (items.isEmpty) return MessageView(icon: Icons.perm_media_outlined, title: l10n.chatMediaEmpty);
          final total = items.fold<int>(0, (n, i) => n + i.sizeBytes);
          final mine = items.where(canDelete).toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
            children: [
              ListTile(
                leading: const Icon(Icons.storage_outlined),
                title: Text(l10n.chatMediaTotal(items.length, formatBytes(total))),
                subtitle: Text(moderator ? l10n.chatMediaHintModerator : l10n.chatMediaHintMember),
                trailing: mine.isEmpty
                    ? null
                    : TextButton(
                        key: const Key('media.selectAll'),
                        onPressed: () => setState(() {
                          if (_picked.length == mine.length) {
                            _picked.clear();
                          } else {
                            _picked
                              ..clear()
                              ..addAll(mine.map((i) => i.id));
                          }
                        }),
                        child: Text(_picked.length == mine.length ? l10n.chatMediaSelectNone : l10n.chatMediaSelectAll),
                      ),
              ),
              const Divider(height: 1),
              for (final i in items)
                ListTile(
                  key: ValueKey('media-${i.id}'),
                  leading: SizedBox(
                    width: 56,
                    height: 56,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: i.isImage
                          ? _Thumb(path: i.storagePath)
                          : ColoredBox(
                              color: i.isVideo ? Colors.black87 : theme.colorScheme.surfaceContainerHighest,
                              child: Icon(
                                i.isVideo ? Icons.play_circle_fill : chatFileIcon(i.mimeType),
                                color: i.isVideo ? Colors.white : theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                    ),
                  ),
                  title: Text(i.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [
                      formatBytes(i.sizeBytes),
                      names[i.senderId] ?? l10n.someone,
                      context.formatDate(i.createdAt),
                    ].join(' · '),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: ValueKey('media.download-${i.id}'),
                        tooltip: l10n.chatDownload,
                        icon: const Icon(Icons.download_outlined),
                        onPressed: () => downloadChatFiles(context, ref, [
                          (path: i.storagePath, fileName: i.fileName, mimeType: i.mimeType),
                        ]),
                      ),
                      if (canDelete(i))
                        Checkbox(
                          value: _picked.contains(i.id),
                          onChanged: (v) => setState(() => v! ? _picked.add(i.id) : _picked.remove(i.id)),
                        ),
                    ],
                  ),
                  onTap: i.isVideo
                      ? () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            fullscreenDialog: true,
                            builder: (_) => ChatVideoScreen(path: i.storagePath, title: i.fileName),
                          ),
                        )
                      : canDelete(i)
                      ? () => setState(() => _picked.contains(i.id) ? _picked.remove(i.id) : _picked.add(i.id))
                      : null,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Thumb extends ConsumerWidget {
  const _Thumb({required this.path});

  final String path;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(signedUrlProvider((bucket: ChatRepository.attachmentBucket, path: path)));
    return url.maybeWhen(
      data: (u) =>
          Image.network(u, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined)),
      orElse: () => const ColoredBox(color: Colors.black12),
    );
  }
}
