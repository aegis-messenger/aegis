import 'dart:io';

import 'android_design.dart';

import 'package:material_ui/material_ui.dart';

const accents = {
  'Jade': Color(0xff176954),
  'Olive': Color(0xff92b95b),
  'Ocean': Color(0xff288bc0),
  'Violet': Color(0xff896ccd),
  'Rose': Color(0xffc76386),
};

ThemeData aegisTheme(Brightness brightness, [String accent = 'Jade']) {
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
          seedColor: accents[accent] ?? accents['Ocean']!,
          brightness: brightness,
        );
  final palette = dark && Platform.isAndroid && accent == 'Jade'
      ? AndroidDesign.apply(scheme)
      : accent == 'Jade'
      ? scheme.copyWith(
          surface: dark ? const Color(0xff172822) : const Color(0xfffffefc),
          onSurface: dark ? const Color(0xffedf7f0) : const Color(0xff172d25),
          surfaceContainerLow: dark
              ? const Color(0xff20342b)
              : const Color(0xffedf2e8),
          surfaceContainer: dark
              ? const Color(0xff273b31)
              : const Color(0xfff0f3ef),
          primary: dark ? const Color(0xff93dbb8) : const Color(0xff176954),
          onPrimary: dark ? const Color(0xff103525) : Colors.white,
          primaryContainer: dark
              ? const Color(0xff294e3e)
              : const Color(0xffd9f3dd),
          onPrimaryContainer: dark
              ? const Color(0xffe6f4ea)
              : const Color(0xff153728),
        )
      : accent == 'Ocean'
      ? scheme.copyWith(
          surface: dark ? const Color(0xff172431) : const Color(0xffffffff),
          onSurface: dark ? const Color(0xffedf4fa) : const Color(0xff172c3c),
          surfaceContainerLow: dark
              ? const Color(0xff101d29)
              : const Color(0xffe6f0f3),
          surfaceContainer: dark
              ? const Color(0xff213344)
              : const Color(0xffedf3f7),
          surfaceContainerHigh: dark
              ? const Color(0xff263a4b)
              : const Color(0xffe7eff4),
          primary: dark ? const Color(0xff76c9fa) : const Color(0xff086a9d),
          onPrimary: dark ? const Color(0xff07334c) : Colors.white,
          primaryContainer: dark
              ? const Color(0xff245273)
              : const Color(0xffd5ecfa),
          onPrimaryContainer: dark
              ? const Color(0xffe9f6ff)
              : const Color(0xff12364b),
        )
      : scheme;
  return ThemeData(
    useMaterial3: true,
    colorScheme: palette,
    scaffoldBackgroundColor: palette.surface,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.surface,
      foregroundColor: palette.onSurface,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dividerColor: palette.outlineVariant.withValues(alpha: .5),
  );
}

class AegisMark extends StatelessWidget {
  final double size;
  const AegisMark({super.key, this.size = 34});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: FittedBox(
        child: SizedBox(
          width: 44,
          height: 38,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                child: Icon(
                  Icons.chat_bubble_rounded,
                  size: 32,
                  color: colors.primary,
                ),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Icon(
                  Icons.chat_bubble_rounded,
                  size: 24,
                  color: Color.lerp(colors.primary, colors.surface, .45),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
      child: Container(
        width: radius * 2,
        height: radius * 2,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.lerp(shade, Colors.white, .13)!, shade],
          ),
        ),
        child: Text(
          words.map((w) => w.characters.first.toUpperCase()).join(),
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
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
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (AndroidDesign.active(context)) {
      return ColoredBox(color: AndroidDesign.background, child: child);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.surfaceContainerLow,
            Color.lerp(colors.surfaceContainerLow, colors.primary, .09)!,
          ],
        ),
      ),
      child: CustomPaint(
        painter: _ChatPattern(colors.primary.withValues(alpha: .085)),
        child: child,
      ),
    );
  }
}

class _ChatPattern extends CustomPainter {
  final Color ink;
  const _ChatPattern(this.ink);
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    final leaf = Path()
      ..moveTo(0, 14)
      ..quadraticBezierTo(-6, 1, 13, -8)
      ..quadraticBezierTo(16, 7, 0, 14)
      ..lineTo(9, -1);
    final cup = Path()
      ..moveTo(-8, -4)
      ..lineTo(8, -4)
      ..quadraticBezierTo(8, 10, 0, 10)
      ..quadraticBezierTo(-8, 10, -8, -4)
      ..moveTo(8, -2)
      ..cubicTo(18, -4, 17, 7, 7, 6)
      ..moveTo(-10, 14)
      ..lineTo(10, 14);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var y = 0; y * 88 < size.height + 88; y++) {
      for (var x = 0; x * 106 < size.width + 106; x++) {
        canvas.save();
        canvas.translate(24 + x * 106.0 + (y.isOdd ? 42 : 0), 26 + y * 88.0);
        canvas.rotate((x + y).isOdd ? .19 : -.25);
        canvas.drawPath((x + y).isOdd ? cup : leaf, pen);
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ChatPattern old) => old.ink != ink;
}
