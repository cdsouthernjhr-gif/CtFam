import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/offline/offline_store.dart';
import '../../../shared/providers/supabase_providers.dart';
import '../domain/life_photos.dart';

final lifePhotoRepositoryProvider = Provider<LifePhotoRepository>(
  (ref) => LifePhotoRepository(ref.watch(supabaseClientProvider), offline: ref.watch(offlineStoreProvider)),
);

String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Photos by year. Files live in the private bucket `life-photos`; every
/// change goes through RPCs that check who may add, tag and delete.
class LifePhotoRepository {
  LifePhotoRepository(this._client, {this._offline});

  static const bucket = 'life-photos';
  static const _uuid = Uuid();

  final SupabaseClient _client;
  final OfflineStore? _offline;

  /// Every photo the user may see (RLS: the clan, plus photos tagging people
  /// of the clan). Readable offline from the last copy.
  Future<LifeAlbum> load(String familyId) => _guard(() async {
    Future<List<dynamic>> fetch() => _client.from('life_photos').select(LifePhoto.select).order('year').limit(5000);
    final store = _offline;
    final rows = store == null
        ? [for (final r in await fetch()) Map<String, dynamic>.from(r as Map)]
        : await store.rows('life:$familyId', fetch);
    return LifeAlbum(rows.map(LifePhoto.fromJson).toList());
  });

  static String _ext(String contentType) => switch (contentType) {
    'image/png' => 'png',
    'image/webp' => 'webp',
    _ => 'jpg',
  };

  Future<LifePhoto> add({
    required String familyId,
    required Uint8List bytes,
    required String contentType,
    required int year,
    required DatePrecision precision,
    DateTime? takenOn,
    String? caption,
    required List<String> personIds,
    int? width,
    int? height,
  }) => _guard(() async {
    final id = _uuid.v4();
    final path = '$familyId/$id.${_ext(contentType)}';
    await _client.storage.from(bucket).uploadBinary(path, bytes, fileOptions: FileOptions(contentType: contentType));
    try {
      final row = await _client.rpc<Map<String, dynamic>>(
        'add_life_photo',
        params: {
          'p_id': id,
          'p_family_id': familyId,
          'p_path': path,
          'p_year': year,
          'p_precision': precision.name,
          'p_taken_on': takenOn == null ? null : _date(takenOn),
          'p_caption': caption,
          'p_person_ids': personIds,
          'p_width': width,
          'p_height': height,
        },
      );
      return LifePhoto.fromJson({
        ...row,
        'life_photo_people': personIds.map((p) => {'person_id': p}).toList(),
      });
    } catch (_) {
      await _removeQuietly(path);
      rethrow;
    }
  });

  Future<void> update(
    String id, {
    required int year,
    required DatePrecision precision,
    DateTime? takenOn,
    String? caption,
    required List<String> personIds,
  }) => _guard(
    () => _client.rpc<Map<String, dynamic>>(
      'update_life_photo',
      params: {
        'p_id': id,
        'p_year': year,
        'p_precision': precision.name,
        'p_taken_on': takenOn == null ? null : _date(takenOn),
        'p_caption': caption,
        'p_person_ids': personIds,
      },
    ),
  );

  Future<void> untag(String photoId, String personId) =>
      _guard(() => _client.rpc<void>('untag_life_photo', params: {'p_photo_id': photoId, 'p_person_id': personId}));

  /// Deletes the photo, then its file (allowed once no photo uses it).
  Future<void> delete(LifePhoto photo) => _guard(() async {
    final path = await _client.rpc<String?>('delete_life_photo', params: {'p_id': photo.id});
    await _removeQuietly(path ?? photo.path);
  });

  Future<Uint8List> download(String path) => _guard(() => _client.storage.from(bucket).download(path));

  /// Bytes for the PDF export; only JPEG/PNG (what PDF can embed).
  Future<Uint8List?> downloadForPdf(String path) async {
    try {
      final bytes = await _client.storage.from(bucket).download(path);
      final jpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
      final png = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50;
      return jpeg || png ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _removeQuietly(String? path) async {
    if (path == null) return;
    try {
      await _client.storage.from(bucket).remove([path]);
    } catch (_) {}
  }

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } catch (e) {
      throw AppFailure.from(e);
    }
  }
}
