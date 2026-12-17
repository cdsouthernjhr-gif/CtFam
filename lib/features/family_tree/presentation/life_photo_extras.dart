import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../core/widgets/state_views.dart';
import '../../../shared/providers/session_controller.dart';
import '../domain/life_photos.dart';
import '../domain/tree_models.dart';
import 'life_photo_providers.dart';
import 'life_photo_viewer.dart';
import 'life_photo_widgets.dart';
import 'tree_providers.dart';

// ---------------------------------------------------------------- slideshow

/// "Membesar": every photo of a person, oldest first, one every few seconds.
Future<void> showGrowingUp(BuildContext context, {required TreePerson person, required List<LifePhoto> photos}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => GrowingUpScreen(person: person, photos: photos),
      ),
    );

class GrowingUpScreen extends StatefulWidget {
  const GrowingUpScreen({required this.person, required this.photos, super.key});

  static const interval = Duration(seconds: 3);

  final TreePerson person;
  final List<LifePhoto> photos;

  @override
  State<GrowingUpScreen> createState() => _GrowingUpScreenState();
}

class _GrowingUpScreenState extends State<GrowingUpScreen> {
  int _i = 0;
  bool _playing = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(GrowingUpScreen.interval, (_) {
      if (!mounted) return;
      setState(() {
        if (_i < widget.photos.length - 1) {
          _i++;
        } else {
          _playing = false;
          _timer?.cancel();
        }
      });
    });
  }

  void _toggle() {
    setState(() {
      if (_playing) {
        _playing = false;
        _timer?.cancel();
      } else {
        _playing = true;
        if (_i >= widget.photos.length - 1) _i = 0;
        _start();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final photo = widget.photos[_i];
    final age = lifeAgeText(l10n, widget.person, photo);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(l10n.lifeSlideshowOf(widget.person.fullName)),
      ),
      body: GestureDetector(
        key: const Key('life.slideshowArea'),
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 700),
                child: LifeImage(key: ValueKey(photo.id), path: photo.path, fit: BoxFit.contain),
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: 40,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    lifeWhenText(l10n, photo),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 40,
                      fontWeight: FontWeight.w800,
                      shadows: [Shadow(blurRadius: 8)],
                    ),
                  ),
                  if (age != null)
                    Text(
                      age,
                      style: const TextStyle(color: Colors.white, fontSize: 20, shadows: [Shadow(blurRadius: 8)]),
                    ),
                  if (photo.caption != null)
                    Text(
                      photo.caption!,
                      style: const TextStyle(color: Colors.white70, shadows: [Shadow(blurRadius: 8)]),
                    ),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: (_i + 1) / widget.photos.length,
                    color: Colors.white,
                    backgroundColor: Colors.white24,
                  ),
                ],
              ),
            ),
            if (!_playing) const Center(child: Icon(Icons.play_circle_outline, color: Colors.white70, size: 80)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- then & now

/// "Dulu & Kini": two photos of one person, compared with a slider.
Future<void> showThenNow(BuildContext context, {required TreePerson person, required List<LifePhoto> photos}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ThenNowScreen(person: person, photos: photos),
      ),
    );

class ThenNowScreen extends StatefulWidget {
  const ThenNowScreen({required this.person, required this.photos, super.key});

  final TreePerson person;

  /// Oldest first.
  final List<LifePhoto> photos;

  @override
  State<ThenNowScreen> createState() => _ThenNowScreenState();
}

class _ThenNowScreenState extends State<ThenNowScreen> {
  late LifePhoto _then = widget.photos.first;
  late LifePhoto _now = widget.photos.last;
  double _split = 0.5;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    Widget label(String text, Alignment at) => Align(
      alignment: at,
      child: Container(
        margin: const EdgeInsets.all(8),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
        child: Text(
          text,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
        ),
      ),
    );
    Widget strip(LifePhoto selected, void Function(LifePhoto) pick, String keyPrefix) => SizedBox(
      height: 120,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        children: [
          for (final p in widget.photos)
            Padding(
              key: ValueKey('$keyPrefix-${p.id}'),
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: LifeThumb(
                photo: p,
                person: widget.person,
                size: 72,
                selected: p.id == selected.id,
                onTap: () => setState(() => pick(p)),
              ),
            ),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.lifeThenNow)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: LayoutBuilder(
                builder: (context, c) => GestureDetector(
                  key: const Key('life.compare'),
                  onHorizontalDragUpdate: (d) =>
                      setState(() => _split = (d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0)),
                  onTapDown: (d) => setState(() => _split = (d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0)),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        LifeImage(path: _now.path),
                        ClipRect(
                          clipper: _LeftClipper(_split),
                          child: LifeImage(path: _then.path),
                        ),
                        Positioned(
                          left: c.maxWidth * _split - 1.5,
                          top: 0,
                          bottom: 0,
                          child: Container(width: 3, color: Colors.white),
                        ),
                        Positioned(
                          left: c.maxWidth * _split - 18,
                          top: c.maxHeight / 2 - 18,
                          child: const CircleAvatar(
                            radius: 18,
                            backgroundColor: Colors.white,
                            child: Icon(Icons.compare_arrows, color: Colors.black87),
                          ),
                        ),
                        label(lifeCaptionLine(l10n, _then, widget.person), Alignment.topLeft),
                        label(lifeCaptionLine(l10n, _now, widget.person), Alignment.topRight),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text(l10n.lifeThen, style: theme.textTheme.titleSmall),
          ),
          strip(_then, (p) => _then = p, 'then'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text(l10n.lifeNow, style: theme.textTheme.titleSmall),
          ),
          strip(_now, (p) => _now = p, 'now'),
        ],
      ),
    );
  }
}

class _LeftClipper extends CustomClipper<Rect> {
  const _LeftClipper(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_LeftClipper old) => old.fraction != fraction;
}

// ---------------------------------------------------------------- memories

/// "Kenangan": photos taken on this day in earlier years, and photos from
/// exactly 10, 20, 30… years ago.
class MemoriesScreen extends ConsumerWidget {
  const MemoriesScreen({this.today, super.key});

  /// For tests; defaults to now.
  final DateTime? today;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(activeFamilyIdProvider);
    if (familyId == null) return const Scaffold(body: LoadingView());
    final l10n = context.l10n;
    final now = today ?? DateTime.now();
    final albumAsync = ref.watch(lifeAlbumProvider(familyId));
    final tree = ref.watch(treeDataProvider(familyId)).value;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.lifeMemories)),
      body: AsyncValueView(
        value: albumAsync,
        onRetry: () => ref.invalidate(lifeAlbumProvider(familyId)),
        data: (album) {
          final day = album.onThisDay(now);
          final round = album.roundYearsAgo(now).where((p) => !day.contains(p)).toList();
          if (day.isEmpty && round.isEmpty) {
            return MessageView(
              icon: Icons.auto_awesome_outlined,
              title: l10n.lifeNoMemories,
              message: l10n.lifeNoMemoriesHint,
            );
          }
          Widget tile(LifePhoto p, List<LifePhoto> list) {
            final names = [
              for (final id in p.personIds)
                if (tree?.persons[id] case final x?) x.fullName,
            ];
            final first = tree?.persons[p.personIds.firstOrNull];
            return ListTile(
              key: ValueKey('memory-${p.id}'),
              leading: SizedBox(
                width: 64,
                height: 64,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LifeImage(path: p.path),
                ),
              ),
              title: Text(l10n.lifeYearsAgo(now.year - p.year)),
              subtitle: Text(
                [lifeWhenText(l10n, p), if (names.isNotEmpty) names.join(', '), ?p.caption].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () =>
                  showLifePhotoViewer(context, familyId: familyId, photos: list, index: list.indexOf(p), person: first),
            );
          }

          return ListView(
            children: [
              if (day.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, 0),
                  child: Text(l10n.lifeOnThisDay, style: Theme.of(context).textTheme.titleMedium),
                ),
                for (final p in day) tile(p, day),
              ],
              if (round.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, 0),
                  child: Text(l10n.lifeRoundYears, style: Theme.of(context).textTheme.titleMedium),
                ),
                for (final p in round) tile(p, round),
              ],
            ],
          );
        },
      ),
    );
  }
}
