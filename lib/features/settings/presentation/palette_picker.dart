import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/l10n_ext.dart';
import '../../../l10n/generated/app_localizations.dart';
import 'app_settings.dart';

String paletteLabel(AppLocalizations l, AppPalette p) => switch (p) {
  AppPalette.navy => l.paletteNavy,
  AppPalette.emerald => l.paletteEmerald,
  AppPalette.lavender => l.paletteLavender,
  AppPalette.blossom => l.paletteBlossom,
  AppPalette.sunset => l.paletteSunset,
  AppPalette.coffee => l.paletteCoffee,
  AppPalette.ocean => l.paletteOcean,
  AppPalette.wallpaper => l.paletteWallpaper,
};

String paletteEmoji(AppPalette p) => switch (p) {
  AppPalette.navy => '🌙',
  AppPalette.emerald => '🌿',
  AppPalette.lavender => '💜',
  AppPalette.blossom => '🌸',
  AppPalette.sunset => '🌅',
  AppPalette.coffee => '☕',
  AppPalette.ocean => '🌊',
  AppPalette.wallpaper => '🎨',
};

/// Profile tile: current colour theme; opens the picker.
class PaletteTile extends ConsumerWidget {
  const PaletteTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(appPaletteProvider);
    return ListTile(
      key: const Key('profile.palette'),
      leading: const Icon(Icons.palette_outlined),
      title: Text(l10n.paletteTitle),
      subtitle: Text('${paletteEmoji(current)} ${paletteLabel(l10n, current)}'),
      trailing: _Swatch(palette: current, size: 28),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => const _PaletteSheet(),
      ),
    );
  }
}

class _PaletteSheet extends ConsumerWidget {
  const _PaletteSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current = ref.watch(appPaletteProvider);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.paletteTitle, style: Theme.of(context).textTheme.titleLarge),
            Text(l10n.paletteHint, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: AppSpacing.md),
            GridView.count(
              crossAxisCount: 4,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: AppSpacing.md,
              childAspectRatio: 0.72,
              children: [
                for (final p in AppPalette.values)
                  InkWell(
                    key: ValueKey('palette-${p.name}'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => ref.read(appPaletteProvider.notifier).set(p),
                    child: Column(
                      children: [
                        Stack(
                          alignment: Alignment.center,
                          children: [
                            _Swatch(palette: p, size: 52),
                            if (p == current) const Icon(Icons.check_circle, color: Colors.white, size: 26),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${paletteEmoji(p)} ${paletteLabel(l10n, p)}',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(fontWeight: p == current ? FontWeight.w700 : null),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (current == AppPalette.wallpaper)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(l10n.paletteWallpaperHint, style: Theme.of(context).textTheme.bodySmall),
              ),
          ],
        ),
      ),
    );
  }
}

/// Two-colour circle: the theme's main colour and its accent.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.palette, required this.size});

  final AppPalette palette;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = palette == AppPalette.wallpaper
        ? const [Color(0xFFE57373), Color(0xFFFFD54F), Color(0xFF81C784), Color(0xFF64B5F6)]
        : [palette.seed, palette.seed, palette.accent];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: palette == AppPalette.wallpaper
            ? SweepGradient(colors: [...colors, colors.first])
            : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    );
  }
}
