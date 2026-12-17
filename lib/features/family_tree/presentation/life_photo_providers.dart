import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/providers/session_controller.dart';
import '../data/life_photo_repository.dart';
import '../domain/life_photos.dart';
import '../domain/tree_models.dart';
import 'person_screen.dart' show isTreeAdmin;

/// Every photo by year the user may see (refreshed after each change).
final lifeAlbumProvider = FutureProvider.autoDispose.family<LifeAlbum, String>((ref, familyId) {
  final link = ref.keepAlive();
  ref.onCancel(link.close);
  return ref.watch(lifePhotoRepositoryProvider).load(familyId);
});

/// The album, or empty while loading / on error (for optional decorations).
final lifeAlbumOrEmptyProvider = Provider.autoDispose.family<LifeAlbum, String>(
  (ref, familyId) => ref.watch(lifeAlbumProvider(familyId)).value ?? LifeAlbum.empty,
);

/// Year the tree is shown at ("Salasilah ikut tahun"); null = today, normal view.
class TreeYearNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void set(int? year) => state = year;
}

final treeYearProvider = NotifierProvider<TreeYearNotifier, int?>(TreeYearNotifier.new);

/// Who may do what with photos by year (mirrors the server rules, 4a).
class LifePhotoRights {
  const LifePhotoRights({required this.me, required this.activeFamilyId, required this.adminFamilies});

  final String? me;
  final String activeFamilyId;

  /// Families where I am owner/admin.
  final Set<String> adminFamilies;

  bool get adminHere => adminFamilies.contains(activeFamilyId);

  /// New photos belong to the active family: admins tag anyone, members themselves.
  bool canAddFor(TreePerson p) => adminHere || (me != null && p.userId == me);

  bool canEdit(LifePhoto ph) => ph.uploadedBy == me || adminFamilies.contains(ph.familyId);

  bool canUntag(LifePhoto ph, TreePerson p) =>
      (me != null && p.userId == me) || adminFamilies.contains(p.familyId) || canEdit(ph);

  /// The record's main photo: admins of its family, or the person themself.
  bool canSetMainPhoto(TreePerson p) => adminFamilies.contains(p.familyId) || (me != null && p.userId == me);
}

final lifePhotoRightsProvider = Provider.autoDispose<LifePhotoRights>((ref) {
  final memberships = ref.watch(sessionControllerProvider.select((s) => s.activeMemberships));
  return LifePhotoRights(
    me: ref.watch(currentUserIdProvider),
    activeFamilyId: ref.watch(activeFamilyIdProvider) ?? '',
    adminFamilies: {
      for (final m in memberships)
        if (isTreeAdmin(m.role)) m.familyId,
    },
  );
});
