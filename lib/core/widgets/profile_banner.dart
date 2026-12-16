import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/family/presentation/family_providers.dart';

/// Profile background patterns ("profile themes"), drawn by the app so they
/// add nothing to the download size. Keys match `profiles.profile_theme`.
enum ProfileTheme {
  none,
  songket,
  batik,
  bunga,
  senja,
  pantai,
  emerald,
  violet,
  ocean;

  static ProfileTheme parse(String? v) =>
      ProfileTheme.values.firstWhere((t) => t.name == v, orElse: () => ProfileTheme.none);
}

/// Profile banner: the cover photo if there is one, otherwise the pattern.
class ProfileBanner extends ConsumerWidget {
  const ProfileBanner({required this.theme, this.coverPath, this.height = 140, this.radius = 16, super.key});

  final ProfileTheme theme;
  final String? coverPath;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pattern = ProfilePattern(theme: theme);
    final path = coverPath;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: path == null
            ? pattern
            : ref
                  .watch(signedUrlProvider((bucket: 'avatars', path: path)))
                  .maybeWhen(
                    data: (u) => Image.network(u, fit: BoxFit.cover, errorBuilder: (_, _, _) => pattern),
                    orElse: () => pattern,
                  ),
      ),
    );
  }
}

/// Just the pattern (fills its box).
class ProfilePattern extends StatelessWidget {
  const ProfilePattern({required this.theme, super.key});

  final ProfileTheme theme;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CustomPaint(painter: _PatternPainter(theme, scheme), child: const SizedBox.expand());
  }
}

/// Two representative colours of a pattern (e.g. for an avatar ring).
List<Color> profileThemeColors(ProfileTheme t, ColorScheme scheme) => switch (t) {
  ProfileTheme.none => [scheme.primaryContainer, scheme.secondaryContainer],
  ProfileTheme.songket => const [Color(0xFF6B0F1A), Color(0xFFE2B33C)],
  ProfileTheme.batik => const [Color(0xFF1F3A68), Color(0xFF8EC3E6)],
  ProfileTheme.bunga => const [Color(0xFFF8C8DC), Color(0xFFD6457A)],
  ProfileTheme.senja => const [Color(0xFFFF8A3D), Color(0xFF6A3093)],
  ProfileTheme.pantai => const [Color(0xFF4FC3F7), Color(0xFFF3D9A4)],
  ProfileTheme.emerald => const [Color(0xFF0E7C5A), Color(0xFF7ED6A6)],
  ProfileTheme.violet => const [Color(0xFF5B3FC4), Color(0xFFC09BFF)],
  ProfileTheme.ocean => const [Color(0xFF005C7A), Color(0xFF59C3C3)],
};

class _PatternPainter extends CustomPainter {
  _PatternPainter(this.theme, this.scheme);

  final ProfileTheme theme;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.clipRect(rect); // repeating patterns overrun the edges
    final c = profileThemeColors(theme, scheme);
    switch (theme) {
      case ProfileTheme.songket:
        canvas.drawRect(rect, Paint()..color = c[0]);
        final gold = Paint()
          ..color = c[1]
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        final fill = Paint()..color = c[1].withValues(alpha: 0.85);
        const step = 28.0;
        for (var y = -step; y < size.height + step; y += step) {
          for (var x = -step; x < size.width + step; x += step) {
            final cx = x + ((y / step).round().isOdd ? step / 2 : 0);
            final d = Path()
              ..moveTo(cx, y - step / 2)
              ..lineTo(cx + step / 2, y)
              ..lineTo(cx, y + step / 2)
              ..lineTo(cx - step / 2, y)
              ..close();
            canvas.drawPath(d, gold);
            final s = Path()
              ..moveTo(cx, y - 4)
              ..lineTo(cx + 4, y)
              ..lineTo(cx, y + 4)
              ..lineTo(cx - 4, y)
              ..close();
            canvas.drawPath(s, fill);
          }
        }
      case ProfileTheme.batik:
        canvas.drawRect(rect, Paint()..color = c[0]);
        final p = Paint()
          ..color = c[1].withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2;
        const step = 46.0;
        for (var y = 0.0; y < size.height + step; y += step) {
          for (var x = 0.0; x < size.width + step; x += step) {
            final o = Offset(x + ((y / step).round().isOdd ? step / 2 : 0), y);
            for (var r = 6.0; r <= 20; r += 7) {
              canvas.drawCircle(o, r, p);
            }
            for (var k = 0; k < 8; k++) {
              final a = k * math.pi / 4;
              canvas.drawCircle(
                o + Offset(math.cos(a), math.sin(a)) * 24,
                2.2,
                Paint()..color = c[1].withValues(alpha: 0.7),
              );
            }
          }
        }
      case ProfileTheme.bunga:
        canvas.drawRect(rect, Paint()..color = c[0]);
        final rnd = math.Random(7);
        for (var i = 0; i < (size.width * size.height / 1800).clamp(8, 80); i++) {
          final o = Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height);
          final r = 6 + rnd.nextDouble() * 8;
          final petal = Paint()..color = (i.isEven ? c[1] : Colors.white).withValues(alpha: 0.85);
          for (var k = 0; k < 5; k++) {
            final a = k * 2 * math.pi / 5;
            canvas.drawCircle(o + Offset(math.cos(a), math.sin(a)) * r * 0.7, r * 0.55, petal);
          }
          canvas.drawCircle(o, r * 0.35, Paint()..color = const Color(0xFFFFD54F));
        }
      case ProfileTheme.senja:
        canvas.drawRect(
          rect,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF6A3093), Color(0xFFFF5E62), Color(0xFFFF9966)],
            ).createShader(rect),
        );
        final sun = Offset(size.width * 0.72, size.height * 0.72);
        canvas.drawCircle(sun, size.height * 0.28, Paint()..color = const Color(0xFFFFE29A).withValues(alpha: 0.9));
        canvas.drawRect(
          Rect.fromLTWH(0, size.height * 0.78, size.width, size.height * 0.22),
          Paint()..color = const Color(0xFF3B1E54).withValues(alpha: 0.55),
        );
      case ProfileTheme.pantai:
        canvas.drawRect(
          rect,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF81D4FA), Color(0xFF29B6F6)],
            ).createShader(rect),
        );
        final sand = Path()..moveTo(0, size.height * 0.8);
        final wave = Paint()
          ..color = Colors.white.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5;
        for (var row = 0; row < 3; row++) {
          final y0 = size.height * (0.35 + row * 0.14);
          final w = Path()..moveTo(0, y0);
          for (var x = 0.0; x <= size.width; x += 8) {
            w.lineTo(x, y0 + math.sin(x / 18 + row) * 4);
          }
          canvas.drawPath(w, wave);
        }
        for (var x = 0.0; x <= size.width; x += 8) {
          sand.lineTo(x, size.height * 0.8 + math.sin(x / 30) * 5);
        }
        sand
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
        canvas.drawPath(sand, Paint()..color = c[1]);
      case ProfileTheme.none || ProfileTheme.emerald || ProfileTheme.violet || ProfileTheme.ocean:
        canvas.drawRect(
          rect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: c,
            ).createShader(rect),
        );
    }
  }

  @override
  bool shouldRepaint(_PatternPainter old) => old.theme != theme || old.scheme != scheme;
}
