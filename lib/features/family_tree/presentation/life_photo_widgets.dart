import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/l10n_ext.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../family/presentation/family_providers.dart';
import '../data/life_photo_repository.dart';
import '../domain/life_photos.dart';
import '../domain/tree_models.dart';

/// "1980-an", "1995" or "17 Ogo 1995".
String lifeWhenText(AppLocalizations l10n, LifePhoto p) => switch (p.precision) {
  DatePrecision.decade => l10n.lifeDecade(p.year),
  DatePrecision.year => '${p.year}',
  DatePrecision.day => DateFormat.yMMMd(l10n.localeName).format(p.takenOn!),
};

/// "Umur 15", "Umur 5–14"; null for photos from before the person was born.
String? lifeAgeText(AppLocalizations l10n, TreePerson person, LifePhoto p) {
  final a = ageInPhoto(person, p);
  if (a == null) return null;
  return a.from == a.to ? l10n.lifeAge(a.from) : l10n.lifeAgeRange(a.from, a.to);
}

/// "1995 · Umur 15".
String lifeCaptionLine(AppLocalizations l10n, LifePhoto p, TreePerson? person) {
  final age = person == null ? null : lifeAgeText(l10n, person, p);
  return [lifeWhenText(l10n, p), ?age].join(' · ');
}

/// A photo from the private bucket `life-photos` (signed link).
class LifeImage extends ConsumerWidget {
  const LifeImage({required this.path, this.fit = BoxFit.cover, super.key});

  final String path;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(signedUrlProvider((bucket: LifePhotoRepository.bucket, path: path)));
    final scheme = Theme.of(context).colorScheme;
    return url.maybeWhen(
      data: (u) => Image.network(
        u,
        fit: fit,
        errorBuilder: (_, _, _) => ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: Icon(Icons.broken_image_outlined, color: scheme.outline),
        ),
      ),
      orElse: () => ColoredBox(color: scheme.surfaceContainerHighest),
    );
  }
}

/// Square thumbnail with the year underneath.
class LifeThumb extends StatelessWidget {
  const LifeThumb({required this.photo, this.person, this.size = 96, this.onTap, this.selected = false, super.key});

  final LifePhoto photo;
  final TreePerson? person;
  final double size;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final age = person == null ? null : lifeAgeText(l10n, person!, photo);
    return SizedBox(
      width: size,
      child: InkWell(
        key: ValueKey('life-thumb-${photo.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: selected ? Border.all(color: scheme.primary, width: 3) : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(selected ? 7 : 10),
                child: LifeImage(path: photo.path),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              lifeWhenText(l10n, photo),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
            ),
            if (age != null) Text(age, maxLines: 1, style: TextStyle(fontSize: 11, color: scheme.outline)),
          ],
        ),
      ),
    );
  }
}
