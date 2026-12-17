import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/image_edit/image_edit_ops.dart' show CropAspect;
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../core/widgets/profile_banner.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../family/domain/family_models.dart';
import '../../family/presentation/family_providers.dart';
import '../../family_tree/presentation/tree_photo.dart' show PhotoAction, choosePhotoAction, pickTreeImage;
import '../data/profile_repository.dart';
import '../domain/profile_details.dart';

final profileCardProvider = FutureProvider.autoDispose.family<ProfileCard, String>(
  (ref, userId) => ref.watch(profileRepositoryProvider).card(userId),
);

final myDetailsProvider = FutureProvider.autoDispose<ProfileDetails>(
  (ref) => ref.watch(profileRepositoryProvider).details(),
);

String profileThemeLabel(AppLocalizations l, ProfileTheme t) => switch (t) {
  ProfileTheme.none => l.profileThemeNone,
  ProfileTheme.songket => l.profileThemeSongket,
  ProfileTheme.batik => l.profileThemeBatik,
  ProfileTheme.bunga => l.profileThemeBunga,
  ProfileTheme.senja => l.profileThemeSenja,
  ProfileTheme.pantai => l.profileThemePantai,
  ProfileTheme.emerald => l.profileThemeEmerald,
  ProfileTheme.violet => l.profileThemeViolet,
  ProfileTheme.ocean => l.profileThemeOcean,
};

String privacyLabel(AppLocalizations l, DetailPrivacy p) => switch (p) {
  DetailPrivacy.family => l.privacyFamily,
  DetailPrivacy.admins => l.privacyAdmins,
  DetailPrivacy.me => l.privacyMe,
};

/// Banner + avatar + name + status, used on my profile and on members.
class ProfileHeader extends StatelessWidget {
  const ProfileHeader({required this.profile, this.trailing, this.onAvatarTap, this.onBannerTap, super.key});

  final Profile profile;
  final Widget? trailing;
  final VoidCallback? onAvatarTap;
  final VoidCallback? onBannerTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        SizedBox(
          height: 184,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              GestureDetector(
                key: const Key('profile.banner'),
                onTap: onBannerTap,
                child: ProfileBanner(theme: ProfileTheme.parse(profile.profileTheme), coverPath: profile.coverPath),
              ),
              if (trailing != null) Positioned(right: 8, top: 8, child: trailing!),
              Positioned(
                left: 16,
                bottom: 0,
                child: GestureDetector(
                  onTap: onAvatarTap,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(color: theme.colorScheme.surface, shape: BoxShape.circle),
                    child: StorageAvatar(initials: profile.initials, path: profile.avatarPath, radius: 40),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(profile.displayName, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                if (profile.status != null)
                  Text(profile.status!, key: const Key('profile.status'), style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Cover photo + profile theme for my profile.
Future<void> showAppearanceSheet(BuildContext context, WidgetRef ref, Profile p) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _AppearanceSheet(profile: p),
);

class _AppearanceSheet extends ConsumerStatefulWidget {
  const _AppearanceSheet({required this.profile});

  final Profile profile;

  @override
  ConsumerState<_AppearanceSheet> createState() => _AppearanceSheetState();
}

class _AppearanceSheetState extends ConsumerState<_AppearanceSheet> {
  late var _theme = ProfileTheme.parse(widget.profile.profileTheme);
  late String? _cover = widget.profile.coverPath;
  bool _busy = false;

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
      ref.invalidate(myProfileProvider);
    } catch (e) {
      if (mounted) context.showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final repo = ref.read(profileRepositoryProvider);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.profileAppearance, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.sm),
            ProfileBanner(theme: _theme, coverPath: _cover, height: 110),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('profile.cover'),
                    icon: const Icon(Icons.image_outlined),
                    label: Text(_cover == null ? l10n.profileCoverAdd : l10n.profileCoverChange),
                    onPressed: _busy
                        ? null
                        : () async {
                            final action = await choosePhotoAction(context, hasPhoto: _cover != null);
                            if (action == null || !context.mounted) return;
                            if (action == PhotoAction.remove) {
                              await _run(() => repo.setCover(null, null, previousPath: _cover));
                              setState(() => _cover = null);
                              return;
                            }
                            final picked = await pickTreeImage(
                              context,
                              action,
                              maxWidth: 1600,
                              aspect: CropAspect.wide169,
                            );
                            if (picked == null) return;
                            await _run(() => repo.setCover(picked.$1, picked.$2, previousPath: _cover));
                            final fresh = await ref.read(myProfileProvider.future);
                            if (mounted) setState(() => _cover = fresh.coverPath);
                          },
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(l10n.profileThemeTitle, style: Theme.of(context).textTheme.titleSmall),
            Text(
              _cover == null ? l10n.profileThemeHint : l10n.profileThemeHintCover,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.sm),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: AppSpacing.sm,
              crossAxisSpacing: AppSpacing.sm,
              childAspectRatio: 1.15,
              children: [
                for (final t in ProfileTheme.values)
                  InkWell(
                    key: ValueKey('ptheme-${t.name}'),
                    onTap: _busy
                        ? null
                        : () async {
                            setState(() => _theme = t);
                            await _run(() => repo.setProfileTheme(t.name));
                          },
                    child: Column(
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: ProfilePattern(theme: t),
                              ),
                              if (t == _theme)
                                const Center(child: Icon(Icons.check_circle, color: Colors.white, size: 28)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(profileThemeLabel(l10n, t), style: Theme.of(context).textTheme.labelSmall),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Quick statuses.
const _presets = [
  ('🏠', 'statusHome'),
  ('🚗', 'statusTravelling'),
  ('💼', 'statusWorking'),
  ('📚', 'statusStudying'),
  ('🕌', 'statusMosque'),
  ('🤒', 'statusUnwell'),
  ('✈️', 'statusHoliday'),
  ('😴', 'statusResting'),
];

String _presetText(AppLocalizations l, String key) => switch (key) {
  'statusHome' => l.statusHome,
  'statusTravelling' => l.statusTravelling,
  'statusWorking' => l.statusWorking,
  'statusStudying' => l.statusStudying,
  'statusMosque' => l.statusMosque,
  'statusUnwell' => l.statusUnwell,
  'statusHoliday' => l.statusHoliday,
  _ => l.statusResting,
};

Future<void> showStatusSheet(BuildContext context, WidgetRef ref, Profile p) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _StatusSheet(profile: p),
);

class _StatusSheet extends ConsumerStatefulWidget {
  const _StatusSheet({required this.profile});

  final Profile profile;

  @override
  ConsumerState<_StatusSheet> createState() => _StatusSheetState();
}

class _StatusSheetState extends ConsumerState<_StatusSheet> {
  late final _text = TextEditingController(text: widget.profile.statusText ?? '');
  late String? _emoji = widget.profile.statusEmoji;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save({bool clear = false}) async {
    final nav = Navigator.of(context);
    try {
      await ref
          .read(profileRepositoryProvider)
          .setStatus(emoji: clear ? null : _emoji, text: clear ? null : _text.text);
      ref.invalidate(myProfileProvider);
      nav.pop();
    } catch (e) {
      if (mounted) context.showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.profileStatus, style: Theme.of(context).textTheme.titleLarge),
              Text(l10n.profileStatusHint, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final (emoji, key) in _presets)
                    ChoiceChip(
                      label: Text('$emoji ${_presetText(l10n, key)}'),
                      selected: _emoji == emoji && _text.text == _presetText(l10n, key),
                      onSelected: (_) => setState(() {
                        _emoji = emoji;
                        _text.text = _presetText(l10n, key);
                      }),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  DropdownButton<String>(
                    value: _emoji ?? '🙂',
                    items: [
                      for (final e in {
                        '🙂',
                        '😀',
                        '🥳',
                        '🤲',
                        '❤️',
                        '🎉',
                        '⚽',
                        '🍲',
                        '🛒',
                        '🏥',
                        ..._presets.map((p) => p.$1),
                      })
                        DropdownMenuItem(
                          value: e,
                          child: Text(e, style: const TextStyle(fontSize: 22)),
                        ),
                    ],
                    onChanged: (v) => setState(() => _emoji = v),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: TextField(
                      key: const Key('status.text'),
                      controller: _text,
                      maxLength: 80,
                      decoration: InputDecoration(labelText: l10n.profileStatusText),
                    ),
                  ),
                ],
              ),
              FilledButton(key: const Key('status.save'), onPressed: _save, child: Text(l10n.actionSave)),
              if (widget.profile.status != null)
                TextButton(onPressed: () => _save(clear: true), child: Text(l10n.profileStatusClear)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Summary line: families · tasks done · using since.
class ProfileSummary extends StatelessWidget {
  const ProfileSummary({required this.card, super.key});

  final ProfileCard card;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    Widget item(IconData i, String v, String label) => Expanded(
      child: Column(
        children: [
          Icon(i, color: theme.colorScheme.primary),
          Text(v, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          Text(label, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
        ],
      ),
    );
    return Row(
      children: [
        item(Icons.family_restroom, '${card.familiesCount}', l10n.summaryFamilies),
        item(Icons.task_alt, '${card.tasksDone}', l10n.summaryTasksDone),
        item(
          Icons.calendar_month_outlined,
          card.memberSince == null ? '-' : '${card.memberSince!.year}',
          l10n.summarySince,
        ),
      ],
    );
  }
}

/// Details someone may see (already filtered by the server).
class ProfileCardDetails extends StatelessWidget {
  const ProfileCardDetails({required this.card, super.key});

  final ProfileCard card;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final rows = <(IconData, String, String)>[
      if (card.birthDate != null)
        (
          Icons.cake_outlined,
          l10n.profileBirthDate,
          context.formatDate(card.birthDate!) + (card.birthDateFromTree ? ' · ${l10n.profileFromTree}' : ''),
        ),
      if (card.location != null) (Icons.place_outlined, l10n.profileLocation, card.location!),
      if (card.occupation != null) (Icons.work_outline, l10n.profileOccupation, card.occupation!),
      if (card.bloodType != null) (Icons.bloodtype_outlined, l10n.profileBloodType, card.bloodType!),
      if (card.allergies != null) (Icons.warning_amber_outlined, l10n.profileAllergies, card.allergies!),
      if (card.emergencyName != null || card.emergencyPhone != null)
        (
          Icons.emergency_outlined,
          l10n.profileEmergencyContact,
          [?card.emergencyName, ?card.emergencyPhone].join(' · '),
        ),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (final (icon, label, value) in rows)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon),
            title: Text(value),
            subtitle: Text(label),
          ),
      ],
    );
  }
}

/// Entry tile on my profile.
class ProfileDetailsTile extends StatelessWidget {
  const ProfileDetailsTile({super.key});

  @override
  Widget build(BuildContext context) => ListTile(
    key: const Key('profile.details'),
    leading: const Icon(Icons.badge_outlined),
    title: Text(context.l10n.profileDetailsTitle),
    subtitle: Text(context.l10n.profileDetailsHint),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => context.push('/profile/details'),
  );
}
