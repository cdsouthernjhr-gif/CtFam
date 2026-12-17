import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../core/widgets/state_views.dart';
import '../../../shared/providers/session_controller.dart';
import '../domain/life_photos.dart';
import '../domain/tree_models.dart';
import 'life_photo_extras.dart';
import 'life_photo_form.dart';
import 'life_photo_providers.dart';
import 'life_photo_viewer.dart';
import 'life_photo_widgets.dart';
import 'tree_providers.dart';

/// One person's photos by year, oldest first, grouped by decade.
class LifeTimelineScreen extends ConsumerWidget {
  const LifeTimelineScreen({required this.personId, super.key});

  final String personId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(activeFamilyIdProvider);
    if (familyId == null) return const Scaffold(body: LoadingView());
    final l10n = context.l10n;
    final tree = ref.watch(treeDataProvider(familyId)).value;
    final albumAsync = ref.watch(lifeAlbumProvider(familyId));
    final rights = ref.watch(lifePhotoRightsProvider);
    final person = tree?.persons[personId];
    final photos = albumAsync.value?.of(personId) ?? const <LifePhoto>[];
    final canAdd = person != null && rights.canAddFor(person);

    return Scaffold(
      appBar: AppBar(
        title: Text(person == null ? l10n.lifeTitle : l10n.lifeTitleOf(person.fullName)),
        actions: [
          if (photos.length >= 2 && person != null) ...[
            IconButton(
              key: const Key('life.slideshow'),
              tooltip: l10n.lifeSlideshow,
              icon: const Icon(Icons.slideshow_outlined),
              onPressed: () => showGrowingUp(context, person: person, photos: photos),
            ),
            IconButton(
              key: const Key('life.thenNow'),
              tooltip: l10n.lifeThenNow,
              icon: const Icon(Icons.compare_outlined),
              onPressed: () => showThenNow(context, person: person, photos: photos),
            ),
          ],
        ],
      ),
      floatingActionButton: canAdd && tree != null
          ? FloatingActionButton.extended(
              key: const Key('life.add'),
              heroTag: 'life-add',
              icon: const Icon(Icons.add_a_photo_outlined),
              label: Text(l10n.lifeAdd),
              onPressed: () => showLifePhotoForm(context, familyId: familyId, tree: tree, forPerson: person),
            )
          : null,
      body: AsyncValueView(
        value: albumAsync,
        onRetry: () => ref.invalidate(lifeAlbumProvider(familyId)),
        data: (_) {
          if (person == null || tree == null) return const LoadingView();
          if (photos.isEmpty) {
            return MessageView(
              icon: Icons.photo_library_outlined,
              title: l10n.lifeEmpty,
              message: canAdd ? l10n.lifeEmptyHint : null,
            );
          }
          final groups = <int, List<LifePhoto>>{};
          for (final p in photos) {
            (groups[p.year - p.year % 10] ??= []).add(p);
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, 96),
            children: [
              for (final e in groups.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.xs),
                  child: Text(l10n.lifeDecade(e.key), style: Theme.of(context).textTheme.titleMedium),
                ),
                for (final p in e.value)
                  _TimelineCard(
                    photo: p,
                    person: person,
                    tree: tree,
                    onTap: () => showLifePhotoViewer(
                      context,
                      familyId: familyId,
                      photos: photos,
                      index: photos.indexOf(p),
                      person: person,
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _TimelineCard extends StatelessWidget {
  const _TimelineCard({required this.photo, required this.person, required this.tree, required this.onTap});

  final LifePhoto photo;
  final TreePerson person;
  final TreeData tree;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final others = [
      for (final id in photo.personIds)
        if (id != person.id)
          if (tree.persons[id] case final p?) p.fullName,
    ];
    return Card(
      key: ValueKey('life-card-${photo.id}'),
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: photo.aspect,
              child: LifeImage(path: photo.path),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(lifeCaptionLine(l10n, photo, person), style: theme.textTheme.titleSmall),
                  if (photo.caption != null) Text(photo.caption!),
                  if (others.isNotEmpty)
                    Text(
                      l10n.lifeAlsoIn(others.join(', ')),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Gambar ikut tahun" strip on the person page.
class PersonLifeStrip extends ConsumerWidget {
  const PersonLifeStrip({required this.familyId, required this.tree, required this.person, super.key});

  final String familyId;
  final TreeData tree;
  final TreePerson person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final photos = ref.watch(lifeAlbumOrEmptyProvider(familyId)).of(person.id);
    final rights = ref.watch(lifePhotoRightsProvider);
    final canAdd = rights.canAddFor(person);
    if (photos.isEmpty && !canAdd) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.photo_library_outlined, size: 20),
            const SizedBox(width: AppSpacing.xs),
            Expanded(child: Text(l10n.lifeTitle, style: Theme.of(context).textTheme.titleSmall)),
            if (photos.isNotEmpty)
              TextButton(
                key: const Key('life.seeAll'),
                onPressed: () => context.push(Routes.lifePhotos(person.id)),
                child: Text(l10n.lifeSeeAll(photos.length)),
              ),
          ],
        ),
        SizedBox(
          height: 136,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              if (canAdd)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: SizedBox(
                    width: 96,
                    height: 96,
                    child: OutlinedButton(
                      key: const Key('life.stripAdd'),
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        fixedSize: const Size(96, 96),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () => showLifePhotoForm(context, familyId: familyId, tree: tree, forPerson: person),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.add_a_photo_outlined),
                          const SizedBox(height: 4),
                          Text(l10n.lifeAdd, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
                ),
              for (final p in photos.reversed)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: LifeThumb(
                    photo: p,
                    person: person,
                    onTap: () => showLifePhotoViewer(
                      context,
                      familyId: familyId,
                      photos: photos,
                      index: photos.indexOf(p),
                      person: person,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
