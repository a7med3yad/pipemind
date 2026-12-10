import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../platform/files.dart';

enum ZButtonStyle { primary, outline, secondary, ghost, danger }

class ZButton extends StatelessWidget {
  const ZButton({
    super.key,
    required this.label,
    this.onPressed,
    this.style = ZButtonStyle.primary,
    this.icon,
    this.loading = false,
    this.height = 44,
    this.expand = false,
    this.tooltip,
  });

  final String label;
  final VoidCallback? onPressed;
  final ZButtonStyle style;
  final IconData? icon;
  final bool loading;
  final double height;
  final bool expand;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final enabled = onPressed != null && !loading;
    final (bg, fg, border) = switch (style) {
      ZButtonStyle.primary => (z.brand, z.onBrand, Colors.transparent),
      ZButtonStyle.outline => (z.outlineBg, z.text, z.brand),
      ZButtonStyle.secondary => (z.surface2, z.text, z.inputBorder),
      ZButtonStyle.ghost => (Colors.transparent, z.link, Colors.transparent),
      ZButtonStyle.danger => (z.errorBg, z.errorFg, z.errorFg.withValues(alpha: 0.5)),
    };
    Widget child = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (loading)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg)),
          )
        else if (icon != null)
          Padding(padding: const EdgeInsets.only(right: 8), child: Icon(icon, size: 18, color: fg)),
        Flexible(
          child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600)),
        ),
      ],
    );
    child = Opacity(
      opacity: enabled || loading ? 1 : 0.45,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: border == Colors.transparent ? BorderSide.none : BorderSide(color: border, width: style == ZButtonStyle.outline ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: Container(
            height: height,
            padding: EdgeInsets.symmetric(horizontal: style == ZButtonStyle.ghost ? 8 : 18),
            // Only fill the available width when asked to; inside a Wrap an
            // aligned Container would otherwise stretch to the full row.
            alignment: expand ? Alignment.center : null,
            child: child,
          ),
        ),
      ),
    );
    if (tooltip != null) child = Tooltip(message: tooltip!, child: child);
    return child;
  }
}

class ZIconButton extends StatelessWidget {
  const ZIconButton({super.key, required this.icon, required this.label, this.onPressed, this.outlined = true, this.badge = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool outlined;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: Material(
          color: outlined ? z.outlineBg : Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: outlined ? BorderSide(color: z.brand, width: 1.5) : BorderSide.none),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Stack(alignment: Alignment.center, children: [
                Icon(icon, size: 20, color: z.text),
                if (badge) Positioned(top: 10, right: 11, child: Container(width: 8, height: 8, decoration: BoxDecoration(color: z.link, shape: BoxShape.circle))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class ZCard extends StatelessWidget {
  const ZCard({super.key, required this.child, this.padding = const EdgeInsets.all(20), this.color, this.radius = 16});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? z.surface,
        borderRadius: BorderRadius.circular(radius),
        border: color == null ? Border.all(color: z.border) : null,
      ),
      child: child,
    );
  }
}

enum Tone { success, warn, error, neutral, brand }

Tone toneFrom(String s) => switch (s) { 'success' => Tone.success, 'warn' => Tone.warn, 'error' => Tone.error, 'brand' => Tone.brand, _ => Tone.neutral };

class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, this.tone = Tone.neutral, this.icon});
  final String label;
  final Tone tone;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final (fg, bg) = switch (tone) {
      Tone.success => (z.successFg, z.successBg),
      Tone.warn => (z.warnFg, z.warnBg),
      Tone.error => (z.errorFg, z.errorBg),
      Tone.brand => (z.link, z.brandSoft),
      Tone.neutral => (z.textSecondary, z.chip),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text('${icon != null ? '$icon ' : ''}$label', style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

/// Small rounded tag: KPI chips on module cards, source tags (◆) in Copilot.
class Tag extends StatelessWidget {
  const Tag(this.label, {super.key, this.color, this.background});
  final String label;
  final Color? color;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: background ?? z.chip, borderRadius: BorderRadius.circular(999), border: Border.all(color: z.border)),
      child: Text(label, style: TextStyle(color: color ?? z.textSecondary, fontSize: 12, fontWeight: FontWeight.w500)),
    );
  }
}

class SourceTag extends StatelessWidget {
  const SourceTag(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(6)),
      child: Text('◆ $label', style: TextStyle(color: z.link, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}

class ZTextField extends StatelessWidget {
  const ZTextField({
    super.key,
    this.label,
    this.hint,
    this.controller,
    this.obscure = false,
    this.keyboardType,
    this.onSubmitted,
    this.onChanged,
    this.prefixIcon,
    this.suffix,
    this.autofocus = false,
    this.maxLines = 1,
    this.height = 46,
    this.enabled = true,
  });

  final String? label;
  final String? hint;
  final TextEditingController? controller;
  final bool obscure;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final IconData? prefixIcon;
  final Widget? suffix;
  final bool autofocus;
  final int maxLines;
  final double height;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final field = TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      onSubmitted: onSubmitted,
      onChanged: onChanged,
      autofocus: autofocus,
      maxLines: maxLines,
      enabled: enabled,
      style: TextStyle(color: z.text, fontSize: 15),
      cursorColor: z.brand,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: z.textFaint, fontSize: 15),
        isDense: true,
        filled: true,
        fillColor: z.surface2,
        prefixIcon: prefixIcon == null ? null : Icon(prefixIcon, size: 18, color: z.textMuted),
        prefixIconConstraints: const BoxConstraints(minWidth: 40),
        suffixIcon: suffix,
        contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: maxLines > 1 ? 12 : (height - 20) / 2),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: z.inputBorder)),
        disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: z.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: z.brand, width: 1.5)),
      ),
    );
    if (label == null) return field;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label!, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        field,
      ],
    );
  }
}

class ZSelect<T> extends StatelessWidget {
  const ZSelect({super.key, this.label, required this.value, required this.items, required this.onChanged, this.itemLabel, this.width, this.tooltip, this.height = 40});
  final String? label;
  final T value;
  final List<T> items;
  final ValueChanged<T>? onChanged;
  final String Function(T)? itemLabel;
  final double? width;
  final String? tooltip;
  final double height;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    Widget box = Container(
      height: height,
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(10), border: Border.all(color: z.inputBorder)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: items.contains(value) ? value : null,
          isExpanded: width != null,
          dropdownColor: z.surface2,
          borderRadius: BorderRadius.circular(10),
          icon: Icon(Icons.expand_more_rounded, size: 18, color: z.textMuted),
          style: (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(color: z.text, fontSize: 14),
          onChanged: onChanged == null ? null : (v) => v == null ? null : onChanged!(v),
          items: [for (final i in items) DropdownMenuItem(value: i, child: Text(itemLabel?.call(i) ?? i.toString(), overflow: TextOverflow.ellipsis))],
        ),
      ),
    );
    if (tooltip != null) box = Tooltip(message: tooltip!, child: box);
    if (label == null) return box;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label!, style: TextStyle(color: z.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        box,
      ],
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.subtitle, this.trailing, this.size = 18});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final double size;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: heading(size, color: z.text)),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(subtitle!, style: TextStyle(color: z.textMuted, fontSize: 13)),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class ZLink extends StatelessWidget {
  const ZLink(this.label, {super.key, required this.onTap, this.size = 13});
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return MouseRegion(
      cursor: onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Text(label, style: TextStyle(color: onTap == null ? z.textFaint : z.link, fontSize: size, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class ErrorBanner extends StatelessWidget {
  const ErrorBanner(this.message, {super.key, this.onRetry, this.tone = Tone.error});
  final String message;
  final VoidCallback? onRetry;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final (fg, bg) = tone == Tone.warn ? (z.warnFg, z.warnBg) : (tone == Tone.neutral ? (z.textSecondary, z.surface2) : (z.errorFg, z.errorBg));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Icon(tone == Tone.neutral ? Icons.info_outline : Icons.warning_amber_rounded, color: fg, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: TextStyle(color: fg, fontSize: 13.5, height: 1.4))),
          if (onRetry != null) ...[const SizedBox(width: 12), ZLink('Retry', onTap: onRetry)],
        ],
      ),
    );
  }
}

class LoadingBox extends StatelessWidget {
  const LoadingBox({super.key, this.label, this.height = 240});
  final String? label;
  final double height;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return SizedBox(
      height: height,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
          if (label != null) ...[const SizedBox(height: 14), Text(label!, style: TextStyle(color: z.textMuted, fontSize: 14))],
        ]),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(14)),
              child: Icon(icon, color: z.link, size: 26),
            ),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: heading(20, color: z.text)),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center, style: TextStyle(color: z.textMuted, fontSize: 14, height: 1.5)),
            if (action != null) ...[const SizedBox(height: 20), action!],
          ]),
        ),
      ),
    );
  }
}

class ToggleRow extends StatelessWidget {
  const ToggleRow({super.key, required this.title, required this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(subtitle, style: TextStyle(color: z.textMuted, fontSize: 13)),
          ]),
        ),
        Switch(value: value, onChanged: onChanged),
      ]),
    );
  }
}

/// A simple data table in the design's style.
class ZTable extends StatelessWidget {
  const ZTable({super.key, required this.columns, required this.rows, this.numericColumns = const {}, this.minWidth = 0, this.onRowTap});
  final List<String> columns;
  final List<List<Widget>> rows;
  final Set<int> numericColumns;
  final double minWidth;
  final void Function(int)? onRowTap;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    Widget cell(Widget child, int i, {bool header = false}) => Expanded(
          flex: i == 0 ? 3 : 2,
          child: Align(alignment: numericColumns.contains(i) ? Alignment.centerRight : Alignment.centerLeft, child: child),
        );
    final table = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: z.surface2,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: [
            for (var i = 0; i < columns.length; i++)
              cell(Text(columns[i], style: TextStyle(color: z.textMuted, fontSize: 12, fontWeight: FontWeight.w600)), i, header: true),
          ]),
        ),
        for (var r = 0; r < rows.length; r++)
          InkWell(
            onTap: onRowTap == null ? null : () => onRowTap!(r),
            child: Container(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: z.sidebarBorder))),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(children: [for (var i = 0; i < rows[r].length; i++) cell(rows[r][i], i)]),
            ),
          ),
      ],
    );
    if (minWidth <= 0) return table;
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= minWidth) return table;
      return SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: minWidth, child: table));
    });
  }
}

TextStyle cellText(BuildContext context, {bool strong = false, Color? color, double size = 14}) =>
    TextStyle(color: color ?? (strong ? context.z.text : context.z.textSecondary), fontSize: size, fontWeight: strong ? FontWeight.w500 : FontWeight.w400);

void toast(BuildContext context, String message, {bool error = false}) {
  final z = context.z;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message, style: TextStyle(color: error ? z.errorFg : z.text)),
      width: 520,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: error ? z.errorFg.withValues(alpha: 0.4) : z.border)),
    ));
}

Future<bool> confirm(BuildContext context, {required String title, required String message, String confirmLabel = 'Confirm', bool danger = false}) async {
  final z = context.z;
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title, style: heading(20, color: z.text)),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(message, style: TextStyle(color: z.textSecondary, height: 1.5))),
      actions: [
        ZButton(label: 'Cancel', style: ZButtonStyle.secondary, onPressed: () => Navigator.pop(ctx, false), height: 40),
        ZButton(label: confirmLabel, style: danger ? ZButtonStyle.danger : ZButtonStyle.primary, onPressed: () => Navigator.pop(ctx, true), height: 40),
      ],
    ),
  );
  return r == true;
}

/// Saves [bytes]: a save dialog on Windows, a download in the browser.
Future<String?> saveBytes(BuildContext context, Uint8List bytes, String fileName, {List<String>? extensions}) async {
  final where = await saveDownload(bytes, fileName, extensions: extensions);
  if (where != null && context.mounted) toast(context, kIsWeb ? 'Downloaded $where' : 'Saved to $where');
  return where;
}

/// "Feature not available from the server" hint used for design items the
/// backend doesn't support yet.
const notInBackend = 'Not available yet — the PipeMind API has no endpoint for this.';

class PipeMindBrand extends StatelessWidget {
  const PipeMindBrand({super.key});

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.hub_outlined, color: z.link, size: 27),
        const SizedBox(width: 10),
        Text('PipeMind', style: heading(25, color: z.text)),
      ]),
    );
  }
}
