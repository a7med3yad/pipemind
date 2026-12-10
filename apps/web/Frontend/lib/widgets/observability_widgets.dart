import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../core/format.dart';
import '../models/observability_models.dart';

/// Enterprise dark-navy / charcoal observability tokens inspired by Grafana, Datadog & CloudWatch.
abstract final class ObsColors {
  static const Color bg = Color(0xFF0B101B);
  static const Color surface = Color(0xFF111827);
  static const Color surfaceAlt = Color(0xFF161F2E);
  static const Color headerBg = Color(0xFF131C2B);
  static const Color border = Color(0xFF233044);
  static const Color borderStrong = Color(0xFF334155);

  static const Color text = Color(0xFFE2E8F0);
  static const Color textSecondary = Color(0xFFCBD5E1);
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color textFaint = Color(0xFF64748B);

  static const Color blue = Color(0xFF3B82F6);
  static const Color teal = Color(0xFF14B8A6);
  static const Color indigo = Color(0xFF6366F1);
  static const Color slate = Color(0xFF64748B);

  static const Color greenFg = Color(0xFF22C55E);
  static const Color greenBg = Color(0xFF0E291D);
  static const Color amberFg = Color(0xFFF59E0B);
  static const Color amberBg = Color(0xFF2B200B);
  static const Color redFg = Color(0xFFEF4444);
  static const Color redBg = Color(0xFF2C1216);
  static const Color infoFg = Color(0xFF60A5FA);
  static const Color infoBg = Color(0xFF12243D);

  static const List<Color> seriesPalette = [
    Color(0xFF3B82F6),
    Color(0xFF14B8A6),
    Color(0xFFF59E0B),
    Color(0xFF6366F1),
    Color(0xFFEC4899),
    Color(0xFF22C55E),
    Color(0xFF94A3B8),
  ];
}

const TextStyle obsMonoStyle = TextStyle(
  fontFamily: 'monospace',
  fontFeatures: [FontFeature.tabularFigures()],
  color: ObsColors.textSecondary,
  fontSize: 12,
);

const TextStyle obsNumStyle = TextStyle(
  fontFeatures: [FontFeature.tabularFigures()],
  color: ObsColors.text,
  fontWeight: FontWeight.w600,
);

class ObsCanvas extends StatelessWidget {
  const ObsCanvas({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ObsColors.bg,
      width: double.infinity,
      child: DefaultTextStyle(
        style: const TextStyle(color: ObsColors.text, fontSize: 13),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1520),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class ObsPanel extends StatelessWidget {
  const ObsPanel({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: ObsColors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ObsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                color: ObsColors.headerBg,
                border: Border(bottom: BorderSide(color: ObsColors.border)),
                borderRadius: BorderRadius.vertical(top: Radius.circular(5)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title!,
                          style: const TextStyle(
                            color: ObsColors.text,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.1,
                          ),
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(subtitle!, style: const TextStyle(color: ObsColors.textMuted, fontSize: 11.5)),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) trailing!,
                ],
              ),
            ),
          ],
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}

class ObsStatusBadge extends StatelessWidget {
  const ObsStatusBadge(this.label, {super.key, required this.status});
  final String label;
  final String status;

  @override
  Widget build(BuildContext context) {
    final norm = status.toLowerCase();
    final (fg, bg) = switch (norm) {
      'healthy' || 'connected' || 'up' || 'ready' || 'completed' || 'available' => (ObsColors.greenFg, ObsColors.greenBg),
      'warning' || 'degraded' || 'generating' || 'pending' || 'not_found' => (ObsColors.amberFg, ObsColors.amberBg),
      'critical' || 'unavailable' || 'timeout' || 'down' || 'failed' || 'error' || 'firing' => (ObsColors.redFg, ObsColors.redBg),
      'not_configured' || 'neutral' => (ObsColors.textMuted, ObsColors.surfaceAlt),
      _ => (ObsColors.infoFg, ObsColors.infoBg),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: fg, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.2),
          ),
        ],
      ),
    );
  }
}

class ObsButton extends StatelessWidget {
  const ObsButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.primary = false,
    this.loading = false,
    this.compact = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool loading;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    return Material(
      color: primary ? ObsColors.blue : ObsColors.surfaceAlt,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        onTap: enabled ? onPressed : null,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          height: compact ? 30 : 34,
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: primary ? ObsColors.blue : ObsColors.borderStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 2, color: ObsColors.text),
                )
              else if (icon != null)
                Icon(icon, size: 15, color: enabled ? ObsColors.text : ObsColors.textFaint),
              if (icon != null || loading) const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: enabled ? ObsColors.text : ObsColors.textFaint,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ObsKpiTile extends StatelessWidget {
  const ObsKpiTile({super.key, required this.kpi});
  final InfrastructureKpi kpi;

  @override
  Widget build(BuildContext context) {
    final accent = switch (kpi.status) {
      'healthy' => ObsColors.greenFg,
      'warning' => ObsColors.amberFg,
      'critical' => ObsColors.redFg,
      _ => ObsColors.slate,
    };

    return Tooltip(
      message: kpi.unavailableReason ?? kpi.thresholdNote ?? kpi.label,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: ObsColors.surface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: ObsColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    kpi.label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ObsColors.textMuted,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(
                    kpi.available ? kpi.formattedValue : 'Unavailable',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: obsNumStyle.copyWith(
                      fontSize: kpi.available ? 19 : 13,
                      color: kpi.available ? ObsColors.text : ObsColors.textFaint,
                    ),
                  ),
                ),
                if (kpi.sparkline.length >= 2)
                  SizedBox(
                    width: 68,
                    height: 24,
                    child: CustomPaint(painter: _SparklinePainter(kpi.sparkline, accent)),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              kpi.available ? (kpi.thresholdNote ?? '') : (kpi.unavailableReason ?? 'Metric unavailable'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: ObsColors.textFaint, fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter(this.points, this.color);
  final List<MetricPoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    double minV = points.first.value;
    double maxV = points.first.value;
    for (final p in points) {
      if (p.value < minV) minV = p.value;
      if (p.value > maxV) maxV = p.value;
    }
    final span = (maxV - minV).abs() < 1e-9 ? 1.0 : (maxV - minV);
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = size.width * i / (points.length - 1);
      final y = size.height - ((points[i].value - minV) / span) * (size.height - 4) - 2;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..isAntiAlias = true;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.color != color;
}

class ObsTimeSeriesChart extends StatefulWidget {
  const ObsTimeSeriesChart({
    super.key,
    required this.series,
    this.height = 175,
    this.unitSuffix = '',
    this.emptyMessage = 'No samples returned in selected time window.',
  });

  final List<MetricSeries> series;
  final double height;
  final String unitSuffix;
  final String emptyMessage;

  @override
  State<ObsTimeSeriesChart> createState() => _ObsTimeSeriesChartState();
}

class _ObsTimeSeriesChartState extends State<ObsTimeSeriesChart> {
  int? _hoverIndex;

  @override
  Widget build(BuildContext context) {
    final activeSeries = widget.series.where((s) => s.points.isNotEmpty).toList();
    if (activeSeries.isEmpty) {
      return Container(
        height: widget.height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ObsColors.surfaceAlt.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: ObsColors.border),
        ),
        child: Text(widget.emptyMessage, style: const TextStyle(color: ObsColors.textFaint, fontSize: 12)),
      );
    }

    var minTs = activeSeries.first.points.first.timestampUnix;
    var maxTs = activeSeries.first.points.last.timestampUnix;
    var minV = activeSeries.first.points.first.value;
    var maxV = activeSeries.first.points.first.value;

    for (final s in activeSeries) {
      for (final p in s.points) {
        if (p.timestampUnix < minTs) minTs = p.timestampUnix;
        if (p.timestampUnix > maxTs) maxTs = p.timestampUnix;
        if (p.value < minV) minV = p.value;
        if (p.value > maxV) maxV = p.value;
      }
    }
    if (minV > 0 && minV < maxV * 0.2) minV = 0;
    if ((maxV - minV).abs() < 1e-6) maxV = minV + 1.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              const leftAxisW = 54.0;
              final plotW = math.max(60.0, constraints.maxWidth - leftAxisW);
              final refLen = activeSeries.first.points.length;

              return MouseRegion(
                onExit: (_) => setState(() => _hoverIndex = null),
                onHover: (ev) {
                  if (refLen < 2) return;
                  final dx = (ev.localPosition.dx - leftAxisW).clamp(0.0, plotW);
                  final idx = ((dx / plotW) * (refLen - 1)).round().clamp(0, refLen - 1);
                  if (idx != _hoverIndex) setState(() => _hoverIndex = idx);
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: leftAxisW,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8, bottom: 18),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('${fmtCompact(maxV)}${widget.unitSuffix}', style: obsMonoStyle.copyWith(fontSize: 10, color: ObsColors.textFaint)),
                            Text('${fmtCompact((maxV + minV) / 2)}${widget.unitSuffix}', style: obsMonoStyle.copyWith(fontSize: 10, color: ObsColors.textFaint)),
                            Text('${fmtCompact(minV)}${widget.unitSuffix}', style: obsMonoStyle.copyWith(fontSize: 10, color: ObsColors.textFaint)),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: CustomPaint(
                              painter: _TimeSeriesPainter(
                                series: activeSeries,
                                minTs: minTs,
                                maxTs: maxTs,
                                minV: minV,
                                maxV: maxV,
                                hoverIndex: _hoverIndex,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(_fmtTs(minTs), style: obsMonoStyle.copyWith(fontSize: 10, color: ObsColors.textFaint)),
                              if (_hoverIndex != null && _hoverIndex! < refLen)
                                Text(
                                  'Cursor: ${_fmtTs(activeSeries.first.points[_hoverIndex!].timestampUnix)}',
                                  style: obsMonoStyle.copyWith(fontSize: 10, color: ObsColors.infoFg),
                                ),
                              Text(_fmtTs(maxTs), style: obsMonoStyle.copyWith(fontSize: 10, color: ObsColors.textFaint)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            for (var i = 0; i < activeSeries.length; i++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 3,
                    color: ObsColors.seriesPalette[i % ObsColors.seriesPalette.length],
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${activeSeries[i].name}: ${_seriesReadout(activeSeries[i], _hoverIndex)}${widget.unitSuffix}',
                    style: obsMonoStyle.copyWith(fontSize: 11, color: ObsColors.textMuted),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  static String _seriesReadout(MetricSeries s, int? idx) {
    if (s.points.isEmpty) return '—';
    final p = (idx != null && idx >= 0 && idx < s.points.length) ? s.points[idx] : s.points.last;
    return fmtNum(p.value, decimals: 2);
  }

  static String _fmtTs(int unixSec) {
    final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000, isUtc: true).toLocal();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

class _TimeSeriesPainter extends CustomPainter {
  _TimeSeriesPainter({
    required this.series,
    required this.minTs,
    required this.maxTs,
    required this.minV,
    required this.maxV,
    this.hoverIndex,
  });

  final List<MetricSeries> series;
  final int minTs;
  final int maxTs;
  final double minV;
  final double maxV;
  final int? hoverIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = ObsColors.border
      ..strokeWidth = 0.7;

    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final tsSpan = math.max(1, maxTs - minTs).toDouble();
    final vSpan = math.max(1e-6, maxV - minV);

    for (var si = 0; si < series.length; si++) {
      final pts = series[si].points;
      if (pts.isEmpty) continue;
      final color = ObsColors.seriesPalette[si % ObsColors.seriesPalette.length];

      final linePath = Path();
      for (var i = 0; i < pts.length; i++) {
        final x = ((pts[i].timestampUnix - minTs) / tsSpan).clamp(0.0, 1.0) * size.width;
        final y = size.height - ((pts[i].value - minV) / vSpan).clamp(0.0, 1.0) * size.height;
        if (i == 0) {
          linePath.moveTo(x, y);
        } else {
          linePath.lineTo(x, y);
        }
      }

      if (si == 0 && pts.length >= 2) {
        final fillPath = Path.from(linePath)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
        canvas.drawPath(
          fillPath,
          Paint()
            ..color = color.withValues(alpha: 0.10)
            ..style = PaintingStyle.fill,
        );
      }

      canvas.drawPath(
        linePath,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..isAntiAlias = true,
      );
    }

    if (hoverIndex != null && series.first.points.isNotEmpty) {
      final idx = hoverIndex!.clamp(0, series.first.points.length - 1);
      final ts = series.first.points[idx].timestampUnix;
      final x = ((ts - minTs) / tsSpan).clamp(0.0, 1.0) * size.width;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = ObsColors.borderStrong
          ..strokeWidth = 1.0,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TimeSeriesPainter oldDelegate) =>
      oldDelegate.series != series || oldDelegate.hoverIndex != hoverIndex;
}

class ObsUnavailableNotice extends StatelessWidget {
  const ObsUnavailableNotice({
    super.key,
    required this.title,
    required this.message,
    this.onRetry,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ObsColors.redBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ObsColors.redFg.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: ObsColors.redFg, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(color: ObsColors.text, fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(height: 2),
                Text(message, style: const TextStyle(color: ObsColors.textMuted, fontSize: 12)),
              ],
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: 12),
            ObsButton(label: 'Retry', icon: Icons.refresh_rounded, compact: true, onPressed: onRetry),
          ],
        ],
      ),
    );
  }
}
