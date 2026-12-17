import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Donut chart of (value, colour) slices.
class DonutChart extends StatelessWidget {
  const DonutChart({required this.slices, this.size = 132, this.centre, super.key});

  final List<(int, Color)> slices;
  final double size;
  final Widget? centre;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: CustomPaint(
      painter: _DonutPainter(slices, Theme.of(context).colorScheme.surfaceContainerHighest),
      child: Center(child: centre),
    ),
  );
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.slices, this.empty);

  final List<(int, Color)> slices;
  final Color empty;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.16;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    final total = slices.fold<int>(0, (s, e) => s + e.$1);
    if (total <= 0) {
      canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = empty);
      return;
    }
    var start = -math.pi / 2;
    for (final (v, c) in slices) {
      if (v <= 0) continue;
      final sweep = math.pi * 2 * v / total;
      canvas.drawArc(rect, start, math.max(sweep - 0.02, 0.01), false, paint..color = c);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.slices != slices || old.empty != empty;
}

/// Vertical bars with a label under each; [highlight] marks one bar.
class BarChart extends StatelessWidget {
  const BarChart({required this.values, required this.labels, this.highlight, this.height = 120, super.key});

  final List<int> values;
  final List<String> labels;
  final int? highlight;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final max = values.fold<int>(0, math.max);
    return SizedBox(
      height: height + 20,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < values.length; i++)
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    height: max == 0 ? 2 : math.max(2, height * values[i] / max),
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: i == highlight ? scheme.primary : scheme.primary.withValues(alpha: 0.35),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(labels[i], style: Theme.of(context).textTheme.labelSmall, maxLines: 1),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
