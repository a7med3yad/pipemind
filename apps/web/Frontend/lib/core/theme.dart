import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Design tokens derived from the PipeMind MLOPS brand palette (#5D3A24).
///
/// Dark is warm roasted-espresso obsidian. Light pairs warm parchment surfaces
/// with deep espresso chrome on the sidebar, top bar and hero cards ([RedChrome]).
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
    bg: Color(0xFF100C09),
    sidebar: Color(0xFF16100C),
    sidebarBorder: Color(0xFF2B2018),
    surface: Color(0xFF1B140F),
    border: Color(0xFF33261D),
    surface2: Color(0xFF241B15),
    inputBorder: Color(0xFF453428),
    chip: Color(0xFF2B2018),
    text: Color(0xFFF7F1EB),
    textSecondary: Color(0xFFDCCEC2),
    textMuted: Color(0xFFB5A190),
    textFaint: Color(0xFF836F60),
    navInactive: Color(0xFFCBB8A8),
    brand: Color(0xFF8C5A3A),
    onBrand: Color(0xFFFFFFFF),
    link: Color(0xFFD99B66),
    brandSoft: Color(0xFF332216),
    hero: Color(0xFF21160F),
    heroText: Color(0xFFF7F1EB),
    heroTextMuted: Color(0xFFDCCEC2),
    heroSoft: Color(0xFF362418),
    heroField: Color(0xFF291B12),
    heroBorder: Color(0xFF5D3A24),
    heroIconBg: Color(0xFF5D3A24),
    heroIconFg: Color(0xFFF7EFE7),
    outlineBg: Color(0xFF261A12),
    successFg: Color(0xFF5CD6A8),
    successBg: Color(0xFF112C22),
    warnFg: Color(0xFFF2B65A),
    warnBg: Color(0xFF312412),
    errorFg: Color(0xFFFF887D),
    errorBg: Color(0xFF3C1917),
    salesSoft: Color(0xFF342116),
    hrSoft: Color(0xFF16282E),
    marketingSoft: Color(0xFF312614),
    onRed: false,
  );

  static const light = ZColors(
    bg: Color(0xFFFAF6F2),
    sidebar: Color(0xFF4A2E1D),
    sidebarBorder: Color(0xFFE7DBD0),
    surface: Color(0xFFFFFFFF),
    border: Color(0xFFE7DBD0),
    surface2: Color(0xFFF4ECE4),
    inputBorder: Color(0xFFD6C2B2),
    chip: Color(0xFFF1E6DC),
    text: Color(0xFF23160D),
    textSecondary: Color(0xFF4E3728),
    textMuted: Color(0xFF7A5E4B),
    textFaint: Color(0xFF987D6B),
    navInactive: Color(0xFF4E3728),
    brand: Color(0xFF5D3A24),
    onBrand: Color(0xFFFFFFFF),
    link: Color(0xFF7A4C2F),
    brandSoft: Color(0xFFEFE1D4),
    hero: Color(0xFF5D3A24),
    heroText: Color(0xFFFFFFFF),
    heroTextMuted: Color(0xFFF1E4D8),
    heroSoft: Color(0xFF4A2E1D),
    heroField: Color(0xFF4A2E1D),
    heroBorder: Color(0xFFFFFFFF),
    heroIconBg: Color(0xFFFFFFFF),
    heroIconFg: Color(0xFF5D3A24),
    outlineBg: Color(0xFFF5EDE5),
    successFg: Color(0xFF0E7452),
    successBg: Color(0xFFDFF4EC),
    warnFg: Color(0xFF8B5A00),
    warnBg: Color(0xFFFBEFD6),
    errorFg: Color(0xFFB3261E),
    errorBg: Color(0xFFFCE3E1),
    salesSoft: Color(0xFFF7E9DD),
    hrSoft: Color(0xFFE1EEF2),
    marketingSoft: Color(0xFFF8EED9),
    onRed: false,
  );

  /// Sidebar, top bar and hero cards in light mode: warm ivory on espresso (#5D3A24 / #4A2E1D).
  static const redChrome = ZColors(
    bg: Color(0xFF4A2E1D),
    sidebar: Color(0xFF4A2E1D),
    sidebarBorder: Color(0xFF3B2315),
    surface: Color(0xFF5D3A24),
    border: Color(0xFF4A2E1D),
    surface2: Color(0xFF533320),
    inputBorder: Color(0xFF9D7860),
    chip: Color(0xFF533320),
    text: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFF3E8DE),
    textMuted: Color(0xFFE3CEBE),
    textFaint: Color(0xFFC9AF9B),
    navInactive: Color(0xFFEDE0D4),
    brand: Color(0xFFFFFFFF),
    onBrand: Color(0xFF5D3A24),
    link: Color(0xFFFFFFFF),
    brandSoft: Color(0xFF785038),
    hero: Color(0xFF5D3A24),
    heroText: Color(0xFFFFFFFF),
    heroTextMuted: Color(0xFFF3E8DE),
    heroSoft: Color(0xFF4A2E1D),
    heroField: Color(0xFF4A2E1D),
    heroBorder: Color(0xFFFFFFFF),
    heroIconBg: Color(0xFFFFFFFF),
    heroIconFg: Color(0xFF5D3A24),
    outlineBg: Color(0xFF533320),
    successFg: Color(0xFF0E7452),
    successBg: Color(0xFFFFFFFF),
    warnFg: Color(0xFF8B5A00),
    warnBg: Color(0xFFFBEFD6),
    errorFg: Color(0xFFFFE1DF),
    errorBg: Color(0xFF3B2315),
    salesSoft: Color(0xFF533320),
    hrSoft: Color(0xFF533320),
    marketingSoft: Color(0xFF533320),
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
