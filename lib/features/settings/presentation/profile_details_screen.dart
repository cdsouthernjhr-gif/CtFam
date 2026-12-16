import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/state_views.dart';
import '../../../shared/providers/session_controller.dart';
import '../data/profile_repository.dart';
import '../domain/profile_details.dart';
import 'profile_extras.dart';

const malaysianStates = [
  'Johor',
  'Kedah',
  'Kelantan',
  'Melaka',
  'Negeri Sembilan',
  'Pahang',
  'Perak',
  'Perlis',
  'Pulau Pinang',
  'Sabah',
  'Sarawak',
  'Selangor',
  'Terengganu',
  'W.P. Kuala Lumpur',
  'W.P. Labuan',
  'W.P. Putrajaya',
];

/// My private details, each group with its own privacy setting.
class ProfileDetailsScreen extends ConsumerWidget {
  const ProfileDetailsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final details = ref.watch(myDetailsProvider);
    final me = ref.watch(currentUserIdProvider);
    final card = me == null ? null : ref.watch(profileCardProvider(me)).value;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.profileDetailsTitle)),
      body: AsyncValueView(
        value: details,
        onRetry: () => ref.invalidate(myDetailsProvider),
        data: (d) => _DetailsForm(initial: d, treeBirthDate: card?.birthDateFromTree == true ? card!.birthDate : null),
      ),
    );
  }
}

class _DetailsForm extends ConsumerStatefulWidget {
  const _DetailsForm({required this.initial, this.treeBirthDate});

  final ProfileDetails initial;
  final DateTime? treeBirthDate;

  @override
  ConsumerState<_DetailsForm> createState() => _DetailsFormState();
}

class _DetailsFormState extends ConsumerState<_DetailsForm> {
  final _form = GlobalKey<FormState>();
  late DateTime? _birth = widget.initial.birthDate;
  late final _city = TextEditingController(text: widget.initial.city ?? '');
  late String? _state = widget.initial.state;
  late final _occupation = TextEditingController(text: widget.initial.occupation ?? '');
  late String? _blood = widget.initial.bloodType;
  late final _allergies = TextEditingController(text: widget.initial.allergies ?? '');
  late final _eName = TextEditingController(text: widget.initial.emergencyName ?? '');
  late final _ePhone = TextEditingController(text: widget.initial.emergencyPhone ?? '');
  late final Map<DetailGroup, DetailPrivacy> _privacy = {
    for (final g in DetailGroup.values) g: widget.initial.privacyOf(g),
  };
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_city, _occupation, _allergies, _eName, _ePhone]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(profileRepositoryProvider)
          .saveDetails(
            ProfileDetails(
              birthDate: _birth,
              city: _city.text,
              state: _state,
              occupation: _occupation.text,
              bloodType: _blood,
              allergies: _allergies.text,
              emergencyName: _eName.text,
              emergencyPhone: _ePhone.text,
              privacy: _privacy,
            ),
          );
      ref.invalidate(myDetailsProvider);
      ref.invalidate(profileCardProvider);
      if (mounted) context.showMessage(context.l10n.saved);
    } catch (e) {
      if (mounted) context.showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _group(DetailGroup g, String title, List<Widget> fields) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Card(
      key: ValueKey('details.${g.key}'),
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
                Icon(Icons.visibility_outlined, size: 18, color: theme.colorScheme.outline),
                const SizedBox(width: 4),
                DropdownButton<DetailPrivacy>(
                  key: ValueKey('privacy.${g.key}'),
                  value: _privacy[g],
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final p in DetailPrivacy.values)
                      DropdownMenuItem(value: p, child: Text(privacyLabel(l10n, p))),
                  ],
                  onChanged: (v) => setState(() => _privacy[g] = v ?? g.defaultPrivacy),
                ),
              ],
            ),
            ...fields,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tree = widget.treeBirthDate;
    return Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Text(l10n.profileDetailsIntro, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpacing.md),
          _group(DetailGroup.birthDate, l10n.profileBirthDate, [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cake_outlined),
              title: Text(
                _birth != null
                    ? context.formatDate(_birth!)
                    : tree != null
                    ? '${context.formatDate(tree)} · ${l10n.profileFromTree}'
                    : l10n.profileNotSet,
              ),
              subtitle: _birth == null && tree != null ? Text(l10n.profileFromTreeHint) : null,
              trailing: _birth == null
                  ? null
                  : IconButton(
                      tooltip: l10n.clearDueDate,
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _birth = null),
                    ),
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: _birth ?? tree ?? DateTime(1990),
                  firstDate: DateTime(1900),
                  lastDate: DateTime.now(),
                );
                if (d != null) setState(() => _birth = d);
              },
            ),
          ]),
          _group(DetailGroup.location, l10n.profileLocation, [
            TextFormField(
              key: const Key('details.city'),
              controller: _city,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: l10n.profileCity),
            ),
            DropdownButtonFormField<String?>(
              key: const Key('details.state'),
              initialValue: malaysianStates.contains(_state) ? _state : null,
              decoration: InputDecoration(labelText: l10n.profileState),
              items: [
                DropdownMenuItem(value: null, child: Text(l10n.profileNotSet)),
                for (final s in malaysianStates) DropdownMenuItem(value: s, child: Text(s)),
              ],
              onChanged: (v) => setState(() => _state = v),
            ),
          ]),
          _group(DetailGroup.occupation, l10n.profileOccupation, [
            TextFormField(
              key: const Key('details.occupation'),
              controller: _occupation,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: l10n.profileOccupationHint),
            ),
          ]),
          _group(DetailGroup.emergency, l10n.profileEmergency, [
            DropdownButtonFormField<String?>(
              key: const Key('details.blood'),
              initialValue: _blood,
              decoration: InputDecoration(labelText: l10n.profileBloodType),
              items: [
                DropdownMenuItem(value: null, child: Text(l10n.profileNotSet)),
                for (final b in bloodTypes) DropdownMenuItem(value: b, child: Text(b)),
              ],
              onChanged: (v) => setState(() => _blood = v),
            ),
            TextFormField(
              controller: _allergies,
              maxLength: 200,
              decoration: InputDecoration(labelText: l10n.profileAllergies),
            ),
            TextFormField(
              controller: _eName,
              maxLength: 60,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: l10n.profileEmergencyName),
            ),
            TextFormField(
              key: const Key('details.ephone'),
              controller: _ePhone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: l10n.profileEmergencyPhone),
              validator: (v) => l10n.validation(Validators.optionalPhone(v)),
            ),
          ]),
          FilledButton(
            key: const Key('details.save'),
            onPressed: _busy ? null : _save,
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Text(l10n.actionSave),
          ),
        ],
      ),
    );
  }
}
