import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Design tokens built around the Luxury Gold palette:
/// - `#0B0B10` Carbon (deepest dark canvas)
/// - `#1A1A2E` Midnight Carbon (elevated dark cards)
/// - `#16213E` Konjou Navy (chrome, secondary surfaces, hero cards)
/// - `#C9A227` Lemon Curry Gold (primary accent & actions)
/// - `#F5E6C4` Pale Peach (primary light text & warm cream highlights)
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

  /// True for the dark navy/gold chrome palette used on sidebar, top bar, and hero cards in light mode.
  final bool onRed;

  // Palette constants
  static const carbon = Color(0xFF0B0B10);
  static const midnight = Color(0xFF1A1A2E);
  static const konjou = Color(0xFF16213E);
  static const gold = Color(0xFFC9A227);
  static const palePeach = Color(0xFFF5E6C4);

  // Semantic chart / highlight accents harmonized with Luxury Gold.
  static const sales = gold;
  static const hr = Color(0xFF4C8EA8);
  static const marketing = palePeach;
  static const salesBadge = Color(0xFF3A2F12);
  static const hrBadge = Color(0xFF16213E);
  static const marketingBadge = Color(0xFF4A3D17);

  static const dark = ZColors(
    bg: carbon,
    sidebar: Color(0xFF11121D),
    sidebarBorder: Color(0xFF232742),
    surface: midnight,
    border: Color(0xFF272D4B),
    surface2: konjou,
    inputBorder: Color(0xFF343E66),
    chip: Color(0xFF1F2A4D),
    text: palePeach,
    textSecondary: Color(0xFFE0D1AE),
    textMuted: Color(0xFFAFA798),
    textFaint: Color(0xFF7B7F99),
    navInactive: Color(0xFFD2C4A5),
    brand: gold,
    onBrand: carbon,
    link: gold,
    brandSoft: Color(0xFF2A2618),
    hero: konjou,
    heroText: palePeach,
    heroTextMuted: Color(0xFFD5C8A8),
    heroSoft: Color(0xFF202F57),
    heroField: Color(0xFF10172D),
    heroBorder: gold,
    heroIconBg: gold,
    heroIconFg: carbon,
    outlineBg: midnight,
    successFg: Color(0xFF5CD6A8),
    successBg: Color(0xFF112C22),
    warnFg: Color(0xFFF2B65A),
    warnBg: Color(0xFF312412),
    errorFg: Color(0xFFFF887D),
    errorBg: Color(0xFF3C1917),
    salesSoft: Color(0xFF2A2618),
    hrSoft: konjou,
    marketingSoft: Color(0xFF262319),
    onRed: false,
  );

  static const light = ZColors(
    bg: Color(0xFFFCF8EE),
    sidebar: konjou,
    sidebarBorder: Color(0xFFE5D7B7),
    surface: Color(0xFFFFFFFF),
    border: Color(0xFFE6D8B8),
    surface2: palePeach,
    inputBorder: Color(0xFFD2C095),
    chip: palePeach,
    text: carbon,
    textSecondary: midnight,
    textMuted: Color(0xFF4F556E),
    textFaint: Color(0xFF7D8299),
    navInactive: midnight,
    brand: gold,
    onBrand: carbon,
    link: Color(0xFF967310),
    brandSoft: Color(0xFFF6ECCD),
    hero: konjou,
    heroText: palePeach,
    heroTextMuted: Color(0xFFD9CCA9),
    heroSoft: Color(0xFF202F57),
    heroField: Color(0xFF10172D),
    heroBorder: gold,
    heroIconBg: gold,
    heroIconFg: carbon,
    outlineBg: Color(0xFFFAF2DD),
    successFg: Color(0xFF0E7452),
    successBg: Color(0xFFDFF4EC),
    warnFg: Color(0xFF8B5A00),
    warnBg: Color(0xFFFBEFD6),
    errorFg: Color(0xFFB3261E),
    errorBg: Color(0xFFFCE3E1),
    salesSoft: Color(0xFFF8EED2),
    hrSoft: Color(0xFFE3ECF5),
    marketingSoft: palePeach,
    onRed: false,
  );

  /// Sidebar, top bar and hero cards in light mode: Pale Peach & Gold on Konjou Navy / Midnight Carbon.
  static const redChrome = ZColors(
    bg: midnight,
    sidebar: midnight,
    sidebarBorder: Color(0xFF283152),
    surface: konjou,
    border: Color(0xFF28365E),
    surface2: Color(0xFF202D52),
    inputBorder: Color(0xFF475785),
    chip: Color(0xFF202D52),
    text: palePeach,
    textSecondary: Color(0xFFE5D5B0),
    textMuted: Color(0xFFC2B79B),
    textFaint: Color(0xFF8D93AA),
    navInactive: Color(0xFFDCCEA9),
    brand: gold,
    onBrand: carbon,
    link: gold,
    brandSoft: Color(0xFF282D44),
    hero: konjou,
    heroText: palePeach,
    heroTextMuted: Color(0xFFD9CCA9),
    heroSoft: Color(0xFF202F57),
    heroField: Color(0xFF10172D),
    heroBorder: gold,
    heroIconBg: gold,
    heroIconFg: carbon,
    outlineBg: Color(0xFF202D52),
    successFg: Color(0xFF5CD6A8),
    successBg: Color(0xFF112C22),
    warnFg: Color(0xFFF2B65A),
    warnBg: Color(0xFF312412),
    errorFg: Color(0xFFFFB4AB),
    errorBg: Color(0xFF3C1917),
    salesSoft: Color(0xFF2A2618),
    hrSoft: Color(0xFF202D52),
    marketingSoft: Color(0xFF2A2618),
    onRed: true,
  );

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
      checkColor: WidgetStateProperty.all(c.onBrand),
      side: BorderSide(color: c.inputBorder, width: 1.5),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(c.onBrand),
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

/// In light mode, draws [child] with the dark Konjou/Gold chrome palette (sidebar,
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
