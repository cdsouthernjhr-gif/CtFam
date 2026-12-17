import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../data/life_photo_repository.dart';
import '../domain/life_photos.dart';
import '../domain/tree_models.dart';
import 'life_photo_providers.dart';
import 'life_photo_widgets.dart';
import 'tree_photo.dart';

/// Adds a photo (picks it first) or edits one ([photo]). [forPerson] is
/// tagged by default. Returns true when saved.
Future<bool> showLifePhotoForm(
  BuildContext context, {
  required String familyId,
  required TreeData tree,
  TreePerson? forPerson,
  LifePhoto? photo,
}) async {
  Uint8List? bytes;
  String? type;
  if (photo == null) {
    final action = await choosePhotoAction(context, hasPhoto: false);
    if (action == null || !context.mounted) return false;
    final picked = await pickTreeImage(context, action, maxWidth: 1600);
    if (picked == null || !context.mounted) return false;
    (bytes, type) = picked;
  }
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => LifePhotoFormScreen(
        familyId: familyId,
        tree: tree,
        forPerson: forPerson,
        photo: photo,
        bytes: bytes,
        contentType: type,
      ),
    ),
  );
  return saved ?? false;
}

class LifePhotoFormScreen extends ConsumerStatefulWidget {
  const LifePhotoFormScreen({
    required this.familyId,
    required this.tree,
    this.forPerson,
    this.photo,
    this.bytes,
    this.contentType,
    super.key,
  });

  final String familyId;
  final TreeData tree;
  final TreePerson? forPerson;
  final LifePhoto? photo;
  final Uint8List? bytes;
  final String? contentType;

  @override
  ConsumerState<LifePhotoFormScreen> createState() => _LifePhotoFormScreenState();
}

class _LifePhotoFormScreenState extends ConsumerState<LifePhotoFormScreen> {
  late DatePrecision _precision;
  late int _year;
  DateTime? _date;
  late final TextEditingController _caption;
  late final Set<String> _people;
  bool _busy = false;
  int? _width, _height;

  @override
  void initState() {
    super.initState();
    final p = widget.photo;
    final now = DateTime.now();
    _precision = p?.precision ?? DatePrecision.year;
    _year = p?.year ?? now.year;
    _date = p?.takenOn;
    _caption = TextEditingController(text: p?.caption ?? '');
    _people = {...?p?.personIds, if (p == null && widget.forPerson != null) widget.forPerson!.id};
    final b = widget.bytes;
    if (b != null) {
      decodeImageFromList(b)
          .then((img) {
            _width = img.width;
            _height = img.height;
            img.dispose();
          })
          .catchError((Object _) {});
    }
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  List<int> get _years {
    final now = DateTime.now().year;
    if (_precision == DatePrecision.decade) {
      return [for (var y = now - now % 10; y >= 1850; y -= 10) y];
    }
    return [for (var y = now; y >= 1850; y--) y];
  }

  Future<void> _pickPeople() async {
    final picked = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _PeoplePicker(tree: widget.tree, selected: _people),
    );
    if (picked == null) return;
    setState(() {
      _people
        ..clear()
        ..addAll(picked);
    });
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final rights = ref.read(lifePhotoRightsProvider);
    if (_people.isEmpty) {
      context.showMessage(l10n.lifeTagSomeone, error: true);
      return;
    }
    // Members publish photos of themselves (owners/admins: anyone).
    final ownerFamily = widget.photo?.familyId ?? widget.familyId;
    if (!rights.adminFamilies.contains(ownerFamily) &&
        !_people.any((id) => widget.tree.persons[id]?.userId == rights.me && rights.me != null)) {
      context.showMessage(l10n.lifeTagYourself, error: true);
      return;
    }
    if (_precision == DatePrecision.day && _date == null) {
      context.showMessage(l10n.lifePickDate, error: true);
      return;
    }
    setState(() => _busy = true);
    final repo = ref.read(lifePhotoRepositoryProvider);
    final caption = _caption.text.trim().isEmpty ? null : _caption.text.trim();
    final year = _precision == DatePrecision.day ? _date!.year : _year;
    try {
      if (widget.photo == null) {
        await repo.add(
          familyId: widget.familyId,
          bytes: widget.bytes!,
          contentType: widget.contentType!,
          year: year,
          precision: _precision,
          takenOn: _precision == DatePrecision.day ? _date : null,
          caption: caption,
          personIds: _people.toList(),
          width: _width,
          height: _height,
        );
      } else {
        await repo.update(
          widget.photo!.id,
          year: year,
          precision: _precision,
          takenOn: _precision == DatePrecision.day ? _date : null,
          caption: caption,
          personIds: _people.toList(),
        );
      }
      ref.invalidate(lifeAlbumProvider(widget.familyId));
      if (mounted) {
        context.showMessage(l10n.lifeSaved);
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        context.showError(e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final years = _years;
    if (_precision != DatePrecision.day && !years.contains(_year)) {
      _year = years.firstWhere((y) => y <= _year, orElse: () => years.last);
    }
    final people = [for (final id in _people) ?widget.tree.persons[id]]
      ..sort((a, b) => a.birthDate.compareTo(b.birthDate));
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.photo == null ? l10n.lifeAddTitle : l10n.lifeEditTitle),
        actions: [
          TextButton(key: const Key('life.save'), onPressed: _busy ? null : _save, child: Text(l10n.actionSave)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: widget.bytes != null
                  ? Image.memory(widget.bytes!, fit: BoxFit.contain)
                  : AspectRatio(
                      aspectRatio: widget.photo!.aspect,
                      child: LifeImage(path: widget.photo!.path),
                    ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(l10n.lifeWhenLabel, style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          SegmentedButton<DatePrecision>(
            key: const Key('life.precision'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: DatePrecision.decade, label: Text(l10n.lifePrecisionDecade)),
              ButtonSegment(value: DatePrecision.year, label: Text(l10n.lifePrecisionYear)),
              ButtonSegment(value: DatePrecision.day, label: Text(l10n.lifePrecisionDay)),
            ],
            selected: {_precision},
            onSelectionChanged: (v) => setState(() => _precision = v.first),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (_precision == DatePrecision.day)
            OutlinedButton.icon(
              key: const Key('life.date'),
              icon: const Icon(Icons.event_outlined),
              label: Text(_date == null ? l10n.lifePickDate : DateFormat.yMMMMd(l10n.localeName).format(_date!)),
              onPressed: () async {
                final now = DateTime.now();
                final d = await showDatePicker(
                  context: context,
                  firstDate: DateTime(1850),
                  lastDate: now,
                  initialDate: _date ?? DateTime(_year.clamp(1850, now.year), now.month.clamp(1, 12)),
                );
                if (d != null) setState(() => _date = d);
              },
            )
          else
            DropdownButtonFormField<int>(
              key: const Key('life.year'),
              initialValue: _year,
              decoration: InputDecoration(
                labelText: _precision == DatePrecision.decade ? l10n.lifePrecisionDecade : l10n.lifePrecisionYear,
              ),
              items: [
                for (final y in years)
                  DropdownMenuItem(
                    value: y,
                    child: Text(_precision == DatePrecision.decade ? l10n.lifeDecade(y) : '$y'),
                  ),
              ],
              onChanged: (v) => setState(() => _year = v ?? _year),
            ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            key: const Key('life.caption'),
            controller: _caption,
            maxLength: 300,
            maxLines: 2,
            decoration: InputDecoration(labelText: l10n.lifeCaption, hintText: l10n.lifeCaptionHint),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(child: Text(l10n.lifeWhoIsIn, style: theme.textTheme.titleSmall)),
              TextButton.icon(
                key: const Key('life.addPeople'),
                icon: const Icon(Icons.person_add_alt),
                label: Text(l10n.lifeTagPeople),
                onPressed: _pickPeople,
              ),
            ],
          ),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final p in people)
                InputChip(label: Text(p.fullName), onDeleted: () => setState(() => _people.remove(p.id))),
            ],
          ),
          if (people.isEmpty) Text(l10n.lifeTagSomeone, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
    );
  }
}

class _PeoplePicker extends StatefulWidget {
  const _PeoplePicker({required this.tree, required this.selected});

  final TreeData tree;
  final Set<String> selected;

  @override
  State<_PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends State<_PeoplePicker> {
  late final Set<String> _picked = {...widget.selected};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final all = widget.tree.persons.values.toList()..sort((a, b) => a.fullName.compareTo(b.fullName));
    final q = _q.toLowerCase();
    final shown = q.isEmpty ? all : all.where((p) => p.fullName.toLowerCase().contains(q)).toList();
    return AlertDialog(
      title: Text(l10n.lifeTagPeople),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: double.maxFinite,
        height: 420,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextField(
                key: const Key('life.peopleSearch'),
                decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.lifeSearchPeople),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final p in shown)
                    CheckboxListTile(
                      key: ValueKey('life-pick-${p.id}'),
                      value: _picked.contains(p.id),
                      title: Text(p.fullName),
                      subtitle: Text('${p.birthDate.year}${p.isDeceased ? ' – ${p.deathDate!.year}' : ''}'),
                      onChanged: (v) => setState(() => v == true ? _picked.add(p.id) : _picked.remove(p.id)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.actionCancel)),
        FilledButton(
          key: const Key('life.peopleDone'),
          style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.pop(context, _picked),
          child: Text(l10n.actionConfirm),
        ),
      ],
    );
  }
}
