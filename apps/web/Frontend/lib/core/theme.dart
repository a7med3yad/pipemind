import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// PipeMind design tokens.
@immutable
class ZColors extends ThemeExtension<ZColors> {
  const ZColors({
    required this.bg,
    required this.sidebar,
    required this.sidebarBorder,
    required this.surface,
    required this.border,
    required this.surface2,
    required this.inputBorder,
    required this.chip,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.textFaint,
    required this.navInactive,
    required this.brand,
    required this.onBrand,
    required this.link,
    required this.brandSoft,
    required this.hero,
    required this.heroText,
    required this.heroTextMuted,
    required this.heroSoft,
    required this.heroField,
    required this.heroBorder,
    required this.heroIconBg,
    required this.heroIconFg,
    required this.outlineBg,
    required this.successFg,
    required this.successBg,
    required this.warnFg,
    required this.warnBg,
    required this.errorFg,
    required this.errorBg,
    required this.salesSoft,
    required this.hrSoft,
    required this.marketingSoft,
    this.onRed = false,
  });

  final Color bg;
  final Color sidebar;
  final Color sidebarBorder;
  final Color surface;
  final Color border;
  final Color surface2;
  final Color inputBorder;
  final Color chip;
  final Color text;
  final Color textSecondary;
  final Color textMuted;
  final Color textFaint;
  final Color navInactive;
  final Color brand;
  final Color onBrand;
  final Color link;
  final Color brandSoft;
  final Color hero;
  final Color heroText;
  final Color heroTextMuted;
  final Color heroSoft;
  final Color heroField;
  final Color heroBorder;
  final Color heroIconBg;
  final Color heroIconFg;
  final Color outlineBg;
  final Color successFg;
  final Color successBg;
  final Color warnFg;
  final Color warnBg;
  final Color errorFg;
  final Color errorBg;
  final Color salesSoft;
  final Color hrSoft;
  final Color marketingSoft;

  /// True for the red chrome palette (white content on red).
  final bool onRed;

  // Module accents harmonized with the PipeMind espresso palette.
  static const sales = Color(0xFFC97A40);
  static const hr = Color(0xFF4C7E8C);
  static const marketing = Color(0xFFB8862D);
  static const salesBadge = Color(0xFF5D3A24);
  static const hrBadge = Color(0xFF2E5663);
  static const marketingBadge = Color(0xFF7D5818);

  static const dark = ZColors(
    bg: Color(0xFF0B0B10),
    sidebar: Color(0xFF0B0B10),
    sidebarBorder: Color(0xFF292B43),
    surface: Color(0xFF1A1A2E),
    border: Color(0xFF343650),
    surface2: Color(0xFF16213E),
    inputBorder: Color(0xFF62647F),
    chip: Color(0xFF16213E),
    text: Color(0xFFF5E6C4),
    textSecondary: Color(0xFFE0D3B7),
    textMuted: Color(0xFFB9AFA0),
    textFaint: Color(0xFFA19AA4),
    navInactive: Color(0xFFD8CCB4),
    brand: Color(0xFFC9A227),
    onBrand: Color(0xFF0B0B10),
    link: Color(0xFFDDB94A),
    brandSoft: Color(0xFF393011),
    hero: Color(0xFF16213E),
    heroText: Color(0xFFF5E6C4),
    heroTextMuted: Color(0xFFD8CCB4),
    heroSoft: Color(0xFF1A1A2E),
    heroField: Color(0xFF1A1A2E),
    heroBorder: Color(0xFF3A4061),
    heroIconBg: Color(0xFF393011),
    heroIconFg: Color(0xFFF5E6C4),
    outlineBg: Color(0xFF16213E),
    successFg: Color(0xFF5CD6A8),
    successBg: Color(0xFF112C22),
    warnFg: Color(0xFFDDB94A),
    warnBg: Color(0xFF393011),
    errorFg: Color(0xFFFF887D),
    errorBg: Color(0xFF3C1917),
    salesSoft: Color(0xFF16213E),
    hrSoft: Color(0xFF16213E),
    marketingSoft: Color(0xFF16213E),
    onRed: false,
  );

  static const light = ZColors(
    bg: Color(0xFFFCF8ED),
    sidebar: Color(0xFF0B0B10),
    sidebarBorder: Color(0xFFDCD1B5),
    surface: Color(0xFFFFFCF4),
    border: Color(0xFFDDD1B5),
    surface2: Color(0xFFF5E6C4),
    inputBorder: Color(0xFF9B8D6B),
    chip: Color(0xFFF5E6C4),
    text: Color(0xFF0B0B10),
    textSecondary: Color(0xFF26263D),
    textMuted: Color(0xFF545064),
    textFaint: Color(0xFF605D6C),
    navInactive: Color(0xFF333349),
    brand: Color(0xFFC9A227),
    onBrand: Color(0xFF0B0B10),
    link: Color(0xFF725706),
    brandSoft: Color(0xFFEFE1B5),
    hero: Color(0xFF16213E),
    heroText: Color(0xFFF5E6C4),
    heroTextMuted: Color(0xFFD8CCB4),
    heroSoft: Color(0xFF1A1A2E),
    heroField: Color(0xFF1A1A2E),
    heroBorder: Color(0xFF484A64),
    heroIconBg: Color(0xFFC9A227),
    heroIconFg: Color(0xFF0B0B10),
    outlineBg: Color(0xFFF7EDD4),
    successFg: Color(0xFF0E7452),
    successBg: Color(0xFFDFF4EC),
    warnFg: Color(0xFF725706),
    warnBg: Color(0xFFFBEFD6),
    errorFg: Color(0xFFB3261E),
    errorBg: Color(0xFFFCE3E1),
    salesSoft: Color(0xFFF7E9DD),
    hrSoft: Color(0xFFE1EEF2),
    marketingSoft: Color(0xFFF8EED9),
    onRed: false,
  );

  static const redChrome = dark;

  @override
  ZColors copyWith() => this;

  @override
  ZColors lerp(ThemeExtension<ZColors>? other, double t) => (other is ZColors && t > 0.5) ? other : this;
}

extension ZThemeContext on BuildContext {
  ZColors get z => Theme.of(this).extension<ZColors>() ?? ZColors.dark;
}

/// Set to false in widget tests (no network for font downloads).
bool useGoogleFonts = true;

/// Space Grotesk, used for headings throughout the design.
TextStyle heading(double size, {Color? color, FontWeight weight = FontWeight.w700}) {
  final style = TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color,
    letterSpacing: size >= 24 ? -0.01 * size : 0,
    height: 1.15,
  );
  return useGoogleFonts ? GoogleFonts.spaceGrotesk(textStyle: style) : style;
}

ThemeData buildTheme(ZColors c, Brightness brightness) {
  final base = ThemeData(
    brightness: brightness,
    useMaterial3: true,
    scaffoldBackgroundColor: c.bg,
    colorScheme: ColorScheme.fromSeed(
      seedColor: c.brand,
      brightness: brightness,
      primary: c.brand,
      onPrimary: c.onBrand,
      surface: c.surface,
    ),
    extensions: [c],
  );
  return base.copyWith(
    textTheme: (useGoogleFonts ? GoogleFonts.interTextTheme(base.textTheme) : base.textTheme).apply(
      bodyColor: c.text,
      displayColor: c.text,
    ),
    dividerColor: c.border,
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
      textStyle: TextStyle(color: c.text, fontSize: 12),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.border)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.surface2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: c.border)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.surface2,
      contentTextStyle: TextStyle(color: c.text),
      behavior: SnackBarBehavior.floating,
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.brand : Colors.transparent),
      side: BorderSide(color: c.inputBorder, width: 1.5),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.brand : c.inputBorder),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.brand),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(c.inputBorder),
      thickness: WidgetStateProperty.all(8),
      radius: const Radius.circular(4),
    ),
  );
}

/// In light mode, draws [child] with the red chrome palette (red sidebar,
/// top bar and hero cards). In dark mode it changes nothing.
class RedChrome extends StatelessWidget {
  const RedChrome({super.key, required this.child});
  final Widget child;

  static ThemeData? _theme;

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).brightness == Brightness.dark) return child;
    return Theme(data: _theme ??= buildTheme(ZColors.redChrome, Brightness.dark), child: child);
  }
}
