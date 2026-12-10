import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/dashboard_engine.dart';
import '../core/format.dart';
import '../core/theme.dart';

/// Horizontal bar list ("Revenue by region", "Headcount by department").
class HBarList extends StatelessWidget {
  const HBarList({super.key, required this.items, required this.color});
  final List<BarItem> items;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final max = items.fold<double>(0, (a, b) => math.max(a, b.value));
    return Column(children: [
      for (final i in items)
        Tooltip(
          message: '${i.label}: ${i.display}',
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(children: [
              SizedBox(width: 110, child: Text(i.label, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textSecondary, fontSize: 13))),
              const SizedBox(width: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => Container(
                    height: 12,
                    decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(6)),
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: max <= 0 ? 0 : c.maxWidth * (i.value / max).clamp(0, 1),
                      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(width: 64, child: Text(i.display, textAlign: TextAlign.right, style: TextStyle(color: z.text, fontSize: 13, fontWeight: FontWeight.w600))),
            ]),
          ),
        ),
    ]);
  }
}

/// Vertical bars with value labels ("Turnover by department", "Cost per lead").
class VBarChart extends StatelessWidget {
  const VBarChart({super.key, required this.items, required this.color, this.height = 180, this.highlightMax = true});
  final List<BarItem> items;
  final Color color;
  final double height;
  final bool highlightMax;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final max = items.fold<double>(0, (a, b) => math.max(a, b.value));
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final i in items)
            Expanded(
              child: Tooltip(
                message: '${i.label}: ${i.display}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Text(i.display, style: TextStyle(color: z.text, fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Flexible(
                      child: FractionallySizedBox(
                        heightFactor: max <= 0 ? 0 : (i.value / max).clamp(0.02, 1),
                        child: Container(
                          decoration: BoxDecoration(
                            color: highlightMax && i.value == max ? color : color.withValues(alpha: 0.55),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(i.label, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 12)),
                  ]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Time series as columns with a y-axis grid ("Monthly revenue").
class SeriesChart extends StatelessWidget {
  const SeriesChart({super.key, required this.items, required this.color, this.height = 240});
  final List<BarItem> items;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final rawMax = items.fold<double>(0, (a, b) => math.max(a, b.value));
    final step = _niceStep(rawMax / 3);
    final top = step * 3;
    final minIdx = items.isEmpty ? -1 : items.indexOf(items.reduce((a, b) => a.value <= b.value ? a : b));
    return SizedBox(
      height: height,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 44,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var g = 3; g >= 0; g--) Text(fmtCompact(step * g), style: TextStyle(color: z.textFaint, fontSize: 11)),
              const SizedBox(height: 14),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(children: [
            Expanded(
              child: Stack(children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [for (var g = 0; g < 4; g++) Container(height: 1, color: z.border)],
                ),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: Tooltip(
                        message: '${items[i].label}: ${items[i].display}',
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: FractionallySizedBox(
                            heightFactor: top <= 0 ? 0 : (items[i].value / top).clamp(0.01, 1),
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              decoration: BoxDecoration(
                                color: i == minIdx && items.length > 2 ? z.warnFg : color,
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ]),
              ]),
            ),
            const SizedBox(height: 8),
            Row(children: [
              for (final i in items) Expanded(child: Text(i.label, textAlign: TextAlign.center, overflow: TextOverflow.clip, maxLines: 1, style: TextStyle(color: z.textMuted, fontSize: 11.5))),
            ]),
          ]),
        ),
      ]),
    );
  }

  static double _niceStep(double raw) {
    if (raw <= 0) return 1;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final n = raw / mag;
    final nice = n <= 1 ? 1 : (n <= 2 ? 2 : (n <= 2.5 ? 2.5 : (n <= 5 ? 5 : 10)));
    return nice * mag;
  }
}

/// Donut with a legend ("Revenue by category"). Item values are percentages.
class DonutChart extends StatelessWidget {
  const DonutChart({super.key, required this.items, required this.centerTop, required this.centerBottom});
  final List<BarItem> items;
  final String centerTop;
  final String centerBottom;

  static const palette = [Color(0xFFC9A227), Color(0xFF7989AE), Color(0xFFBC9D66), Color(0xFF9C8BB0), Color(0xFF6F7892)];

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Wrap(
      spacing: 24,
      runSpacing: 16,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 140,
          height: 140,
          child: CustomPaint(
            painter: _DonutPainter([for (final i in items) i.value], palette, z.surface2),
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(centerTop, style: heading(24, color: z.text)),
                Text(centerBottom, style: TextStyle(color: z.textMuted, fontSize: 12)),
              ]),
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 140, maxWidth: 220),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: palette[i % palette.length], borderRadius: BorderRadius.circular(3))),
                  const SizedBox(width: 8),
                  Expanded(child: Text(items[i].label, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textSecondary, fontSize: 13))),
                  Text(items[i].display, style: TextStyle(color: z.text, fontSize: 13, fontWeight: FontWeight.w600)),
                ]),
              ),
          ]),
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.values, this.colors, this.track);
  final List<double> values;
  final List<Color> colors;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.16;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, p..color = track);
    final total = values.fold<double>(0, (a, b) => a + b);
    if (total <= 0) return;
    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * math.pi * 2;
      canvas.drawArc(rect, start, math.max(0, sweep - 0.03), false, p..color = colors[i % colors.length]);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => old.values != values;
}

/// Thin progress bar (quality score, KPI availability).
class ProgressLine extends StatelessWidget {
  const ProgressLine({super.key, required this.value, required this.color, this.height = 6});
  final double value;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: LinearProgressIndicator(value: value.clamp(0, 1), minHeight: height, backgroundColor: z.surface2, color: color),
    );
  }
}
