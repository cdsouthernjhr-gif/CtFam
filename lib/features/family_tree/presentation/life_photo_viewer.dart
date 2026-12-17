import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/l10n_ext.dart';
import '../../../core/widgets/dialogs.dart';
import '../../chat/presentation/chat_download.dart' show fileSaverProvider;
import '../data/life_photo_repository.dart';
import '../data/tree_repository.dart';
import '../domain/life_photos.dart';
import '../domain/tree_models.dart';
import 'life_photo_form.dart';
import 'life_photo_providers.dart';
import 'life_photo_widgets.dart';
import 'tree_providers.dart';

/// Full-screen photos (swipe between them). Ages are shown for [person].
Future<void> showLifePhotoViewer(
  BuildContext context, {
  required String familyId,
  required List<LifePhoto> photos,
  required int index,
  TreePerson? person,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) =>
        LifePhotoViewer(familyId: familyId, photoIds: [for (final p in photos) p.id], index: index, person: person),
  ),
);

class LifePhotoViewer extends ConsumerStatefulWidget {
  const LifePhotoViewer({required this.familyId, required this.photoIds, required this.index, this.person, super.key});

  final String familyId;
  final List<String> photoIds;
  final int index;
  final TreePerson? person;

  @override
  ConsumerState<LifePhotoViewer> createState() => _LifePhotoViewerState();
}

class _LifePhotoViewerState extends ConsumerState<LifePhotoViewer> {
  late final PageController _pages = PageController(initialPage: widget.index);
  late int _index = widget.index;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _action(String action, LifePhoto photo, TreeData tree) async {
    final l10n = context.l10n;
    final repo = ref.read(lifePhotoRepositoryProvider);
    try {
      switch (action) {
        case 'download':
          context.showMessage(l10n.chatDownloading);
          final bytes = await repo.download(photo.path);
          final ok = await ref.read(fileSaverProvider)(
            fileName: 'FamilySync-${photo.year}-${photo.id.substring(0, 8)}.${photo.path.split('.').last}',
            bytes: bytes,
            mimeType: photo.path.endsWith('.png')
                ? 'image/png'
                : photo.path.endsWith('.webp')
                ? 'image/webp'
                : 'image/jpeg',
          );
          if (ok && mounted) context.showMessage(l10n.chatDownloaded(1));
        case 'main':
          final p = widget.person!;
          final bytes = await repo.download(photo.path);
          final type = photo.path.endsWith('.png')
              ? 'image/png'
              : photo.path.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
          await ref.read(treeRepositoryProvider).setPersonPhoto(p, bytes, type);
          ref.invalidate(treeDataProvider(widget.familyId));
          if (mounted) context.showMessage(l10n.lifeMainPhotoSet);
        case 'edit':
          await showLifePhotoForm(context, familyId: widget.familyId, tree: tree, photo: photo);
        case 'untag':
          final p = widget.person!;
          final ok = await confirmDialog(
            context,
            title: l10n.lifeUntagTitle,
            message: l10n.lifeUntagBody(p.fullName),
            confirmLabel: l10n.lifeUntag,
          );
          if (!ok) return;
          await repo.untag(photo.id, p.id);
          ref.invalidate(lifeAlbumProvider(widget.familyId));
          if (mounted) Navigator.of(context).pop();
        case 'delete':
          final ok = await confirmDialog(
            context,
            title: l10n.lifeDeleteTitle,
            message: l10n.lifeDeleteBody,
            destructive: true,
            confirmLabel: l10n.actionDelete,
          );
          if (!ok) return;
          await repo.delete(photo);
          ref.invalidate(lifeAlbumProvider(widget.familyId));
          if (mounted) Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) context.showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final album = ref.watch(lifeAlbumOrEmptyProvider(widget.familyId));
    final tree = ref.watch(treeDataProvider(widget.familyId)).value;
    final rights = ref.watch(lifePhotoRightsProvider);
    final photos = [for (final id in widget.photoIds) ?album.byId(id)];
    if (photos.isEmpty || tree == null) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final i = _index.clamp(0, photos.length - 1);
    final photo = photos[i];
    final person = widget.person == null ? null : tree.persons[widget.person!.id] ?? widget.person;
    final others = [
      for (final id in photo.personIds)
        if (id != person?.id) ?tree.persons[id],
    ];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(lifeCaptionLine(l10n, photo, person)),
        actions: [
          PopupMenuButton<String>(
            key: const Key('life.viewerMenu'),
            onSelected: (v) => _action(v, photo, tree),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'download', child: Text(l10n.chatDownload)),
              if (person != null && rights.canSetMainPhoto(person))
                PopupMenuItem(value: 'main', child: Text(l10n.lifeSetMainPhoto)),
              if (rights.canEdit(photo)) PopupMenuItem(value: 'edit', child: Text(l10n.lifeEditTitle)),
              if (person != null && rights.canUntag(photo, person) && photo.personIds.length > 1)
                PopupMenuItem(
                  value: 'untag',
                  child: Text(person.userId == rights.me ? l10n.lifeUntagMe : l10n.lifeUntag),
                ),
              if (rights.canEdit(photo))
                PopupMenuItem(
                  value: 'delete',
                  child: Text(l10n.actionDelete, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _pages,
              itemCount: photos.length,
              onPageChanged: (v) => setState(() => _index = v),
              itemBuilder: (_, k) => InteractiveViewer(
                child: Center(
                  child: LifeImage(path: photos[k].path, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
          Container(
            width: double.infinity,
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (photo.caption != null)
                  Text(photo.caption!, style: const TextStyle(color: Colors.white, fontSize: 16)),
                if (others.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      l10n.lifeAlsoIn(others.map((p) => p.fullName).join(', ')),
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                if (photos.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('${i + 1} / ${photos.length}', style: const TextStyle(color: Colors.white54)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
