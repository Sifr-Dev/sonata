import 'package:material_ui/material_ui.dart';

import '../data/catalog.dart' show Failure, problem;

// Sifr brand tokens (sifr-brand-media-kit v1.0.0) — see tokens/sifr-tokens.json.
const paper = Color(0xfff7f6f2),
    midnight = Color(0xff0a0c12),
    gold = Color(0xfff59e0b),
    inkLight = Color(0xff0d0f17),
    ultraLight = Color(0xff2346f5),
    verdigrisLight = Color(0xff008484),
    ultraDark = Color(0xff2b4cff),
    verdigrisDark = Color(0xff00a3a3);
const nocturne = 'assets/plates/nocturne.jpg',
    overture = 'assets/plates/overture.jpg',
    pastoral = 'assets/plates/pastoral.jpg';

/// Brand motion: `--sifr-ease-out` / `--sifr-ease-in-out`.
const sifrEaseOut = Cubic(0.23, 1, 0.32, 1),
    sifrEaseInOut = Cubic(0.77, 0, 0.175, 1);
const sifrPressDuration = Duration(milliseconds: 140);

/// Maps a [SonataProfile.variant] name to the SDK scheme variant; unknown
/// names fall back to the default (tonalSpot).
DynamicSchemeVariant dynamicVariantForName(String name) => switch (name) {
  'fidelity' => DynamicSchemeVariant.fidelity,
  'monochrome' => DynamicSchemeVariant.monochrome,
  'neutral' => DynamicSchemeVariant.neutral,
  'vibrant' => DynamicSchemeVariant.vibrant,
  'expressive' => DynamicSchemeVariant.expressive,
  'content' => DynamicSchemeVariant.content,
  'rainbow' => DynamicSchemeVariant.rainbow,
  'fruitSalad' => DynamicSchemeVariant.fruitSalad,
  _ => DynamicSchemeVariant.tonalSpot,
};

ThemeData theme(
  bool dark, {
  bool black = false,
  Color? seed,
  DynamicSchemeVariant variant = DynamicSchemeVariant.tonalSpot,
  double contrastLevel = 0,
}) {
  final brightness = dark ? Brightness.dark : Brightness.light;
  final contrast = contrastLevel.isNaN
      ? 0.0
      : (contrastLevel < -1 ? -1.0 : (contrastLevel > 1 ? 1.0 : contrastLevel));
  final base = ColorScheme.fromSeed(
    seedColor: seed ?? (dark ? ultraDark : ultraLight),
    brightness: brightness,
    dynamicSchemeVariant: variant,
    contrastLevel: contrast,
  );
  // AMOLED: full surface ramp to blacks, scheme accents kept. Gated on dark
  // exactly as before (the light theme never requested black), so enabling
  // black only transforms the dark theme, as its label promises.
  final scheme = (black && dark)
      ? base.copyWith(
          surface: Colors.black,
          surfaceDim: Colors.black,
          surfaceBright: const Color(0xff101010),
          surfaceContainerLowest: const Color(0xff0a0a0a),
          surfaceContainerLow: const Color(0xff101010),
          surfaceContainer: const Color(0xff181818),
          surfaceContainerHigh: const Color(0xff1f1f1f),
          surfaceContainerHighest: const Color(0xff2a2a2a),
        )
      : base;
  final ink = scheme.onSurface;
  final background = scheme.surface;
  TextStyle display(double size, FontWeight weight) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    height: 1.14,
    letterSpacing: -0.4,
    color: ink,
  );
  TextStyle text(
    double size,
    FontWeight weight, {
    double height = 1.45,
    Color? color,
  }) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    height: height,
    color: color ?? ink,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    textTheme: TextTheme(
      displayLarge: display(52, FontWeight.w800),
      headlineLarge: display(34, FontWeight.w700),
      headlineMedium: display(27, FontWeight.w700),
      titleLarge: display(21, FontWeight.w700),
      titleMedium: text(15, FontWeight.w700, height: 1.3),
      titleSmall: text(14, FontWeight.w600, height: 1.3),
      bodyLarge: text(16, FontWeight.w400),
      bodyMedium: text(14.5, FontWeight.w400),
      bodySmall: text(12.5, FontWeight.w400),
      labelLarge: text(14, FontWeight.w700, height: 1.2),
      labelMedium: text(13, FontWeight.w600, height: 1.2),
      labelSmall: const TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.6,
      ).copyWith(color: scheme.primary),
    ),
    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: display(24, FontWeight.w700),
      backgroundColor: background,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainer,
      border: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        borderSide: BorderSide.none,
      ),
      enabledBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      labelStyle: text(13, FontWeight.w600, height: 1.2),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      backgroundColor: dark ? scheme.surface : Colors.white,
      indicatorColor: scheme.primary.withValues(alpha: 0.14),
      labelTextStyle: WidgetStatePropertyAll(
        text(12, FontWeight.w600, height: 1.2),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      showDragHandle: true,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
    sliderTheme: SliderThemeData(
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
    ),
  );
}

extension Edition on BuildContext {
  bool get arabic => Localizations.localeOf(this).languageCode == 'ar';
  String tr(String en, String ar) => arabic ? ar : en;
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get type => Theme.of(this).textTheme;
  String get retry => tr('Try again', 'حاول مجدداً');
  String error(Object e) => switch (problem(e)) {
    Failure.offline => tr(
      'No connection. Check your network.',
      'لا يوجد اتصال. تحقق من الشبكة.',
    ),
    Failure.access => tr(
      'Access denied. Check your permissions or account.',
      'تم رفض الوصول. تحقق من الأذونات أو الحساب.',
    ),
    Failure.timeout => tr('The connection timed out.', 'انتهت مهلة الاتصال.'),
    Failure.limit => tr(
      'Too many requests. Try again later.',
      'طلبات كثيرة، حاول لاحقاً.',
    ),
    Failure.missing => tr(
      'This item is no longer available.',
      'هذا العنصر لم يعد متاحاً.',
    ),
    Failure.server => tr(
      'The music service is unavailable.',
      'خدمة الموسيقى غير متاحة.',
    ),
    Failure.format => tr(
      'Could not read the response.',
      'تعذرت قراءة الاستجابة.',
    ),
    Failure.playback => tr(
      'Unable to play. Check access or skip this track.',
      'تعذر التشغيل. تحقق من الصلاحيات أو تخطّ المقطع.',
    ),
    Failure.storage => tr('Unable to save changes.', 'تعذر حفظ التغييرات.'),
  };
  void notice(String text) => ScaffoldMessenger.of(this)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

class Heading extends StatelessWidget {
  const Heading(this.title, {super.key, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 16, 12),
    child: Row(
      children: [
        Expanded(child: Text(title, style: context.type.titleLarge)),
        ?action,
      ],
    ),
  );
}

class Message extends StatelessWidget {
  const Message(this.text, {super.key, this.retry});
  final String text;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, textAlign: TextAlign.center),
        if (retry != null)
          TextButton.icon(
            onPressed: retry,
            icon: const Icon(Icons.refresh),
            label: Text(context.retry),
          ),
      ],
    ),
  );
}
