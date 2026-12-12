import 'package:material_ui/material_ui.dart';

import '../data/catalog.dart' show Failure, problem;

const midnight = Color(0xff102430),
    paper = Color(0xfffbf5e8),
    gold = Color(0xfff1cd89),
    wine = Color(0xff8e3424);
const nocturne = 'assets/plates/nocturne.jpg',
    overture = 'assets/plates/overture.jpg',
    pastoral = 'assets/plates/pastoral.jpg';
ThemeData theme(bool dark, {bool black = false}) {
  final ground = dark ? (black ? Colors.black : midnight) : paper;
  final accent = dark ? gold : wine;
  final ink = dark ? paper : midnight;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        surface: ground,
        onSurface: ink,
        primary: accent,
        onPrimary: dark ? midnight : paper,
        onSurfaceVariant: ink.withValues(alpha: .74),
        surfaceContainer: Color.alphaBlend(ink.withValues(alpha: .065), ground),
        outlineVariant: ink.withValues(alpha: .2),
      );
  TextStyle display(double size) => TextStyle(
    fontFamily: 'Folio',
    fontFamilyFallback: const ['Naskh'],
    height: 1.16,
    fontSize: size,
    color: ink,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: ground,
    fontFamily: 'Text',
    fontFamilyFallback: const ['Naskh'],
    textTheme: TextTheme(
      displayLarge: display(66),
      headlineLarge: display(41),
      headlineMedium: display(32),
      titleLarge: display(24),
      titleMedium: TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: 15,
        color: ink,
      ),
      labelSmall: TextStyle(
        fontSize: 11,
        letterSpacing: 1.8,
        fontWeight: FontWeight.bold,
        color: accent,
      ),
    ),
    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: display(27),
      backgroundColor: ground,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainer,
      border: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        textStyle: const TextStyle(
          fontWeight: FontWeight.bold,
          fontFamily: 'Text',
          fontFamilyFallback: ['Naskh'],
        ),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      backgroundColor: ground,
      indicatorColor: accent.withValues(alpha: .14),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: ground,
      showDragHandle: true,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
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
