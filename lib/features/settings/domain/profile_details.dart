/// Who may see a group of profile details.
enum DetailPrivacy {
  family,
  admins,
  me;

  static DetailPrivacy parse(String? v, DetailPrivacy fallback) =>
      DetailPrivacy.values.firstWhere((p) => p.name == v, orElse: () => fallback);
}

/// Groups of details that share one privacy setting.
enum DetailGroup {
  birthDate('birth_date', DetailPrivacy.family),
  location('location', DetailPrivacy.family),
  occupation('occupation', DetailPrivacy.family),
  emergency('emergency', DetailPrivacy.admins);

  const DetailGroup(this.key, this.defaultPrivacy);

  final String key;
  final DetailPrivacy defaultPrivacy;
}

const bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

DateTime? _day(Object? v) {
  if (v == null) return null;
  final d = DateTime.parse(v as String);
  return DateTime(d.year, d.month, d.day);
}

/// The owner's own private details (table profile_details).
class ProfileDetails {
  const ProfileDetails({
    this.birthDate,
    this.city,
    this.state,
    this.occupation,
    this.bloodType,
    this.allergies,
    this.emergencyName,
    this.emergencyPhone,
    this.privacy = const {},
  });

  factory ProfileDetails.fromJson(Map<String, dynamic> j) => ProfileDetails(
    birthDate: _day(j['birth_date']),
    city: j['city'] as String?,
    state: j['state'] as String?,
    occupation: j['occupation'] as String?,
    bloodType: j['blood_type'] as String?,
    allergies: j['allergies'] as String?,
    emergencyName: j['emergency_name'] as String?,
    emergencyPhone: j['emergency_phone'] as String?,
    privacy: {
      for (final g in DetailGroup.values)
        g: DetailPrivacy.parse((j['privacy'] as Map?)?[g.key] as String?, g.defaultPrivacy),
    },
  );

  final DateTime? birthDate;
  final String? city;
  final String? state;
  final String? occupation;
  final String? bloodType;
  final String? allergies;
  final String? emergencyName;
  final String? emergencyPhone;
  final Map<DetailGroup, DetailPrivacy> privacy;

  DetailPrivacy privacyOf(DetailGroup g) => privacy[g] ?? g.defaultPrivacy;

  Map<String, dynamic> toRow(String userId) {
    String? t(String? v) => (v == null || v.trim().isEmpty) ? null : v.trim();
    final b = birthDate;
    return {
      'user_id': userId,
      'birth_date': b == null
          ? null
          : '${b.year.toString().padLeft(4, '0')}-${b.month.toString().padLeft(2, '0')}-${b.day.toString().padLeft(2, '0')}',
      'city': t(city),
      'state': t(state),
      'occupation': t(occupation),
      'blood_type': bloodType,
      'allergies': t(allergies),
      'emergency_name': t(emergencyName),
      'emergency_phone': t(emergencyPhone),
      'privacy': {for (final g in DetailGroup.values) g.key: privacyOf(g).name},
    };
  }
}

/// What the viewer may see of someone's profile (RPC profile_card).
class ProfileCard {
  const ProfileCard({
    required this.familiesCount,
    required this.tasksDone,
    this.memberSince,
    this.birthDate,
    this.birthDateFromTree = false,
    this.city,
    this.state,
    this.occupation,
    this.bloodType,
    this.allergies,
    this.emergencyName,
    this.emergencyPhone,
  });

  factory ProfileCard.fromJson(Map<String, dynamic> j) => ProfileCard(
    familiesCount: (j['families'] as num?)?.toInt() ?? 0,
    tasksDone: (j['tasks_done'] as num?)?.toInt() ?? 0,
    memberSince: j['member_since'] == null ? null : DateTime.parse(j['member_since'] as String).toLocal(),
    birthDate: _day(j['birth_date']),
    birthDateFromTree: (j['birth_date_from_tree'] as bool?) ?? false,
    city: j['city'] as String?,
    state: j['state'] as String?,
    occupation: j['occupation'] as String?,
    bloodType: j['blood_type'] as String?,
    allergies: j['allergies'] as String?,
    emergencyName: j['emergency_name'] as String?,
    emergencyPhone: j['emergency_phone'] as String?,
  );

  final int familiesCount;
  final int tasksDone;
  final DateTime? memberSince;
  final DateTime? birthDate;
  final bool birthDateFromTree;
  final String? city;
  final String? state;
  final String? occupation;
  final String? bloodType;
  final String? allergies;
  final String? emergencyName;
  final String? emergencyPhone;

  String? get location {
    final parts = [?city, ?state].where((s) => s.trim().isNotEmpty).toList();
    return parts.isEmpty ? null : parts.join(', ');
  }

  bool get hasEmergency => bloodType != null || allergies != null || emergencyName != null || emergencyPhone != null;
}
