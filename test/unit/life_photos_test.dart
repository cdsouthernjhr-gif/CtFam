import 'package:familysync/features/family_tree/domain/life_photos.dart';
import 'package:familysync/features/family_tree/domain/tree_models.dart';
import 'package:flutter_test/flutter_test.dart';

LifePhoto _p(String id, int year, {DatePrecision precision = DatePrecision.year, DateTime? on, List<String>? people}) =>
    LifePhoto(
      id: id,
      familyId: 'F1',
      path: 'F1/$id.jpg',
      year: year,
      precision: precision,
      takenOn: on,
      personIds: people ?? const ['hasan'],
    );

void main() {
  final hasan = TreePerson(
    id: 'hasan',
    familyId: 'F1',
    fullName: 'Hasan',
    gender: Gender.male,
    birthDate: DateTime(1980, 5, 5),
  );

  test('parses rows with their tags', () {
    final p = LifePhoto.fromJson({
      'id': 'a',
      'family_id': 'F1',
      'storage_path': 'F1/a.jpg',
      'year': 1995,
      'date_precision': 'day',
      'taken_on': '1995-08-31',
      'caption': 'Merdeka',
      'width': 800,
      'height': 600,
      'uploaded_by': 'u1',
      'created_at': '2026-12-17T00:00:00Z',
      'life_photo_people': [
        {'person_id': 'hasan'},
        {'person_id': 'siti'},
      ],
    });
    expect(p.precision, DatePrecision.day);
    expect(p.takenOn, DateTime(1995, 8, 31));
    expect(p.personIds, ['hasan', 'siti']);
    expect(p.aspect, closeTo(1.333, 0.01));
  });

  test('age in a photo: exact date, year, decade range, before birth', () {
    expect(ageInPhoto(hasan, _p('d', 1995, precision: DatePrecision.day, on: DateTime(1995, 5, 4))), (
      from: 14,
      to: 14,
    ));
    expect(ageInPhoto(hasan, _p('d', 1995, precision: DatePrecision.day, on: DateTime(1995, 5, 5))), (
      from: 15,
      to: 15,
    ));
    expect(ageInPhoto(hasan, _p('y', 2000)), (from: 20, to: 20));
    expect(ageInPhoto(hasan, _p('dec', 1980, precision: DatePrecision.decade)), (from: 0, to: 9));
    expect(ageInPhoto(hasan, _p('dec', 1990, precision: DatePrecision.decade)), (from: 10, to: 19));
    expect(ageInPhoto(hasan, _p('old', 1975)), isNull);
  });

  test('album: per person, oldest first; nearest photo to a year', () {
    final album = LifeAlbum([
      _p('c', 2020),
      _p('a', 1980, precision: DatePrecision.decade),
      _p('b', 2001, people: ['hasan', 'siti']),
    ]);
    expect(album.of('hasan').map((p) => p.id), ['a', 'b', 'c']);
    expect(album.of('siti').map((p) => p.id), ['b']);
    expect(album.of('nobody'), isEmpty);
    expect(album.nearest('hasan', 1983)?.id, 'a', reason: 'the 1980s sit around 1985');
    expect(album.nearest('hasan', 1995)?.id, 'b');
    expect(album.nearest('hasan', 2050)?.id, 'c');
    expect(album.nearest('nobody', 2000), isNull);
  });

  test('memories: same day in earlier years, and round years ago', () {
    final today = DateTime(2026, 12, 17);
    final album = LifeAlbum([
      _p('day', 2001, precision: DatePrecision.day, on: DateTime(2001, 12, 17)),
      _p('other', 2001, precision: DatePrecision.day, on: DateTime(2001, 12, 18)),
      _p('thisYear', 2026, precision: DatePrecision.day, on: DateTime(2026, 12, 17)),
      _p('round', 2006),
      _p('decade', 1996, precision: DatePrecision.decade),
    ]);
    expect(album.onThisDay(today).map((p) => p.id), ['day']);
    expect(album.roundYearsAgo(today).map((p) => p.id), ['round'], reason: 'decades are too vague; 2001 is 25 years');
  });

  test('tree by year: born, alive, passed; year range from the oldest birth', () {
    final late = TreePerson(
      id: 'tok',
      familyId: 'F1',
      fullName: 'Tok',
      gender: Gender.male,
      birthDate: DateTime(1930),
      deathDate: DateTime(1999),
    );
    expect(personInYear(hasan, 1979), YearState.unborn);
    expect(personInYear(hasan, 1980), YearState.alive);
    expect(personInYear(late, 1999), YearState.alive);
    expect(personInYear(late, 2000), YearState.passed);
    expect(treeYearRange([hasan, late], DateTime(2026)), (min: 1930, max: 2026));
  });
}
