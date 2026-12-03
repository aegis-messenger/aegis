import 'package:material_ui/material_ui.dart';

const accents = {
  'Olive': Color(0xff92b95b),
  'Ocean': Color(0xff3784ad),
  'Violet': Color(0xff896ccd),
  'Rose': Color(0xffc76386),
};

ThemeData aegisTheme(Brightness brightness, [String accent = 'Olive']) {
  final dark = brightness == Brightness.dark;
  final olive =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff92b95b),
        brightness: brightness,
      ).copyWith(
        surface: dark ? const Color(0xff101110) : const Color(0xfffaf9fd),
        surfaceContainer: dark
            ? const Color(0xff1c1e1b)
            : const Color(0xffefedf5),
        surfaceContainerHigh: dark
            ? const Color(0xff252823)
            : const Color(0xffeae8f0),
        primary: dark ? const Color(0xffb6db81) : const Color(0xff43671e),
        primaryContainer: dark
            ? const Color(0xff35432a)
            : const Color(0xffe1edcf),
        onPrimaryContainer: dark
            ? const Color(0xffe2f1d0)
            : const Color(0xff213615),
        tertiary: dark ? const Color(0xffa4e8d6) : const Color(0xff236b5c),
      );
  final scheme = accent == 'Olive'
      ? olive
      : ColorScheme.fromSeed(
          seedColor: accents[accent] ?? accents.values.first,
          brightness: brightness,
        );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dividerColor: scheme.outlineVariant.withValues(alpha: .5),
  );
}

class AegisMark extends StatelessWidget {
  final double size;
  const AegisMark({super.key, this.size = 34});
  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/aegis-mark.png',
    width: size,
    height: size,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
  );
}

class ChatAvatar extends StatelessWidget {
  final String name, id;
  final double radius;
  const ChatAvatar(this.name, this.id, {super.key, this.radius = 24});
  @override
  Widget build(BuildContext context) {
    const tones = [
      Color(0xff625a98),
      Color(0xff326e78),
      Color(0xff896447),
      Color(0xff4b715e),
      Color(0xff885c78),
    ];
    final shade =
        tones[id.codeUnits.fold<int>(0, (v, c) => v + c) % tones.length];
    final words = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2);
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: radius,
        backgroundColor: shade,
        child: Text(
          words.map((w) => w.characters.first.toUpperCase()).join(),
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: radius * .77,
          ),
        ),
      ),
    );
  }
}

class ChatBackdrop extends StatelessWidget {
  final Widget child;
  const ChatBackdrop({super.key, required this.child});
  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: Theme.of(context).colorScheme.surface, child: child);
}
