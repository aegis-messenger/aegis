import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

const liveEmoji = [
  '👍',
  '❤️',
  '😊',
  '🔥',
  '🎉',
  '🏔️',
  '👋',
  '🚀',
  '✨',
  '😂',
  '🎈',
  '💜',
];

class LiveEmoji extends StatefulWidget {
  final String glyph;
  final bool motion;
  final double size;
  const LiveEmoji(
    this.glyph, {
    super.key,
    required this.motion,
    this.size = 40,
  });
  @override
  State<LiveEmoji> createState() => _LiveEmojiState();
}

class _LiveEmojiState extends State<LiveEmoji>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 820),
  );
  bool playingAllowed = false;
  void configure() {
    final allowed = widget.motion && !MediaQuery.disableAnimationsOf(context);
    if (allowed == playingAllowed) return;
    playingAllowed = allowed;
    if (allowed) {
      animation.forward(from: 0);
    } else {
      animation.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    configure();
  }

  @override
  void didUpdateWidget(LiveEmoji old) {
    super.didUpdateWidget(old);
    configure();
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: playingAllowed ? () => animation.forward(from: 0) : null,
    child: AnimatedBuilder(
      animation: animation,
      child: Text(widget.glyph, style: TextStyle(fontSize: widget.size)),
      builder: (_, child) {
        final wave = math.sin(animation.value * math.pi);
        final sway = math.sin(animation.value * 4 * math.pi) * wave;
        final pulse = ['❤️', '🔥', '💜', '✨'].contains(widget.glyph);
        return Transform.translate(
          offset: Offset(0, pulse ? 0 : -5 * wave),
          child: Transform.rotate(
            angle: pulse ? 0 : .24 * sway,
            child: Transform.scale(
              scale: 1 + (pulse ? .24 : .10) * wave,
              child: child,
            ),
          ),
        );
      },
    ),
  );
}
