import 'package:material_ui/material_ui.dart';

abstract final class AndroidDesign {
  static const background = Color(0xff000000),
      incoming = Color(0xff202020),
      outgoing = Color(0xff383838),
      divider = Color(0xff494949),
      secondary = Color(0xffb8b8b8),
      text = Color(0xfff5f5f5);
  static const inset = 16.0,
      listAvatar = 24.0,
      headerAvatar = 18.0,
      rowHeight = 72.0,
      dockHeight = 64.0,
      touch = 48.0,
      bubbleRadius = 18.0,
      bubbleFraction = .82;
  static const heading = TextStyle(fontSize: 32, fontWeight: FontWeight.w700);
  static bool active(BuildContext context) =>
      Theme.of(context).colorScheme.surface == background;
  static ColorScheme apply(ColorScheme c) => c.copyWith(
    surface: background,
    onSurface: text,
    primary: text,
    onPrimary: background,
    primaryContainer: outgoing,
    onPrimaryContainer: text,
    secondary: text,
    onSecondary: background,
    secondaryContainer: incoming,
    onSecondaryContainer: text,
    surfaceContainerLowest: background,
    surfaceContainerLow: incoming,
    surfaceContainer: incoming,
    surfaceContainerHigh: outgoing,
    surfaceContainerHighest: outgoing,
    onSurfaceVariant: secondary,
    outline: divider,
    outlineVariant: divider,
    tertiary: text,
  );
}
