import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

const blue = Color(0xff00378a);
const ink = Color(0xff112e57);
const gold = Color(0xffffb100);
const canvas = Color(0xfff4f6f9);

ThemeData electionTheme() {
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  final scheme = ColorScheme.fromSeed(seedColor: blue).copyWith(
    primary: blue,
    secondary: gold,
    surface: Colors.white,
    onSurface: ink,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      shape: Border(bottom: BorderSide(color: gold, width: 3)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: gold,
        foregroundColor: ink,
        minimumSize: const Size(64, 48),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: shape,
        side: const BorderSide(color: blue),
      ),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: Color(0xffdce9ff),
      height: 64,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
}

Widget section(String title) => Padding(
  padding: const EdgeInsets.only(top: 4, bottom: 14),
  child: Text(
    title,
    style: const TextStyle(
      color: ink,
      fontSize: 26,
      fontWeight: FontWeight.w700,
    ),
  ),
);

Widget panel(List<Widget> children) => Material(
  color: Colors.white,
  borderRadius: BorderRadius.circular(16),
  child: Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  ),
);

Widget bookMark({bool light = false}) => SvgPicture.asset(
  'assets/identidade/livro.svg',
  width: light ? 48 : 36,
  height: light ? 38 : 28,
  excludeFromSemantics: true,
  colorFilter: light
      ? const ColorFilter.mode(Colors.white, BlendMode.srcIn)
      : null,
);

Widget identity(
  String title,
  String subtitle, {
  Widget? emblem,
  bool school = false,
}) => Container(
  padding: const EdgeInsets.all(24),
  decoration: BoxDecoration(
    color: blue,
    borderRadius: BorderRadius.circular(16),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (emblem != null) ...[emblem, const SizedBox(height: 20)],
      Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 28,
          fontWeight: FontWeight.bold,
        ),
      ),
      Container(
        width: 48,
        height: 4,
        color: gold,
        margin: const EdgeInsets.symmetric(vertical: 14),
      ),
      Text(subtitle, style: const TextStyle(color: Colors.white, fontSize: 18)),
      if (school) ...[
        const SizedBox(height: 16),
        Image.asset(
          'assets/identidade/escola.png',
          width: double.infinity,
          height: 120,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
        ),
      ],
    ],
  ),
);

Widget columns(Widget left, Widget right) => LayoutBuilder(
  builder: (context, size) {
    if (size.maxWidth < 530) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [left, const SizedBox(height: 16), right],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 4, child: left),
        const SizedBox(width: 16),
        Expanded(flex: 6, child: right),
      ],
    );
  },
);

// Keep application routes horizontal even when the host forces a portrait window.
Widget landscapeWindow(BuildContext context, Widget? child) {
  final media = MediaQuery.of(context);
  if (media.size.width >= media.size.height) return child!;
  EdgeInsets rotate(EdgeInsets e) =>
      EdgeInsets.fromLTRB(e.top, e.right, e.bottom, e.left);
  return RotatedBox(
    quarterTurns: 1,
    child: MediaQuery(
      data: media.copyWith(
        size: Size(media.size.height, media.size.width),
        padding: rotate(media.padding),
        viewPadding: rotate(media.viewPadding),
        viewInsets: rotate(media.viewInsets),
        systemGestureInsets: rotate(media.systemGestureInsets),
      ),
      child: child!,
    ),
  );
}
