/// Photos by year ("gambar ikut tahun"): photos on family-tree records, each
/// with a year, a decade ("1980-an") or an exact date, tagged with everyone
/// in it.
library;

import 'tree_models.dart';

enum DatePrecision {
  decade,
  year,
  day;

  static DatePrecision parse(String? v) => values.firstWhere((p) => p.name == v, orElse: () => year);
}

class LifePhoto {
  const LifePhoto({
    required this.id,
    required this.familyId,
    required this.path,
    required this.year,
    required this.precision,
    required this.personIds,
    this.takenOn,
    this.caption,
    this.width,
    this.height,
    this.uploadedBy,
    this.createdAt,
  });

  factory LifePhoto.fromJson(Map<String, dynamic> j) => LifePhoto(
    id: j['id'] as String,
    familyId: j['family_id'] as String,
    path: j['storage_path'] as String,
    year: (j['year'] as num).toInt(),
    precision: DatePrecision.parse(j['date_precision'] as String?),
    takenOn: j['taken_on'] == null ? null : DateTime.parse(j['taken_on'] as String),
    caption: j['caption'] as String?,
    width: (j['width'] as num?)?.toInt(),
    height: (j['height'] as num?)?.toInt(),
    uploadedBy: j['uploaded_by'] as String?,
    createdAt: j['created_at'] == null ? null : DateTime.parse(j['created_at'] as String),
    personIds: [for (final t in (j['life_photo_people'] as List?) ?? const []) (t as Map)['person_id'] as String],
  );

  static const select =
      'id, family_id, storage_path, year, date_precision, taken_on, caption, width, height, uploaded_by, created_at, '
      'life_photo_people(person_id)';

  final String id;
  final String familyId;

  /// In the private bucket `life-photos` ({family}/{file}).
  final String path;
  final int year;
  final DatePrecision precision;
  final DateTime? takenOn;
  final String? caption;
  final int? width;
  final int? height;
  final String? uploadedBy;
  final DateTime? createdAt;
  final List<String> personIds;

  /// Position on a time line (middle of the decade / year; the exact day).
  double get when => switch (precision) {
    DatePrecision.decade => year + 5.0,
    DatePrecision.year => year + 0.5,
    DatePrecision.day => year + (takenOn!.difference(DateTime(year)).inDays / 366),
  };

  double get aspect => (width != null && height != null && height! > 0) ? (width! / height!).clamp(0.5, 2.0) : 1;
}

/// Age (or age range for a decade) of [person] in [photo]; null when the
/// photo is from before they were born.
({int from, int to})? ageInPhoto(TreePerson person, LifePhoto photo) {
  final birth = person.birthDate;
  switch (photo.precision) {
    case DatePrecision.day:
      final d = photo.takenOn!;
      if (d.isBefore(birth)) return null;
      var a = d.year - birth.year;
      if (d.month < birth.month || (d.month == birth.month && d.day < birth.day)) a--;
      return (from: a, to: a);
    case DatePrecision.year:
      final a = photo.year - birth.year;
      if (a < 0) return null;
      return (from: a, to: a);
    case DatePrecision.decade:
      final to = photo.year + 9 - birth.year;
      if (to < 0) return null;
      final from = photo.year - birth.year;
      return (from: from < 0 ? 0 : from, to: to);
  }
}

/// Every visible photo, indexed by person.
class LifeAlbum {
  LifeAlbum(List<LifePhoto> photos) : photos = [...photos]..sort((a, b) => a.when.compareTo(b.when)) {
    for (final p in this.photos) {
      for (final id in p.personIds) {
        (_byPerson[id] ??= []).add(p);
      }
    }
  }

  static final empty = LifeAlbum(const []);

  /// Oldest first.
  final List<LifePhoto> photos;
  final Map<String, List<LifePhoto>> _byPerson = {};

  /// Photos of one person, oldest first.
  List<LifePhoto> of(String personId) => _byPerson[personId] ?? const [];

  LifePhoto? byId(String id) => photos.where((p) => p.id == id).firstOrNull;

  /// The photo of [personId] closest to [year] (ties: the earlier one).
  LifePhoto? nearest(String personId, int year) {
    final list = of(personId);
    if (list.isEmpty) return null;
    final target = year + 0.5;
    LifePhoto best = list.first;
    for (final p in list) {
      if ((p.when - target).abs() < (best.when - target).abs()) best = p;
    }
    return best;
  }

  /// Photos with an exact date on [today]'s day and month, from earlier years.
  List<LifePhoto> onThisDay(DateTime today) => [
    for (final p in photos.reversed)
      if (p.precision == DatePrecision.day &&
          p.takenOn!.month == today.month &&
          p.takenOn!.day == today.day &&
          p.year < today.year)
        p,
  ];

  /// Photos from exactly 10, 20, 30… years ago (year or exact date).
  List<LifePhoto> roundYearsAgo(DateTime today) => [
    for (final p in photos.reversed)
      if (p.precision != DatePrecision.decade && p.year < today.year && (today.year - p.year) % 10 == 0) p,
  ];
}

/// Years a person's tree can be shown at: from the earliest birth to [now].
({int min, int max}) treeYearRange(Iterable<TreePerson> persons, DateTime now) {
  var min = now.year;
  for (final p in persons) {
    if (p.birthDate.year < min) min = p.birthDate.year;
  }
  return (min: min, max: now.year);
}

/// How a person appears on the tree in [year]: not born yet, alive, or
/// already passed away.
enum YearState { unborn, alive, passed }

YearState personInYear(TreePerson p, int year) {
  if (p.birthDate.year > year) return YearState.unborn;
  if (p.deathDate != null && p.deathDate!.year < year) return YearState.passed;
  return YearState.alive;
}
