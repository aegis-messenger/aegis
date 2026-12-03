import 'l10n.dart';

import 'package:material_ui/material_ui.dart';

import 'inbox.dart';
import 'live_emoji.dart';
import 'stickers.dart';
import 'protocol.dart';

class MessageBubble extends StatelessWidget {
  final Json event;
  final bool own, motion, compact;
  final double messageSize;
  final String? senderName;
  final List<String> reactions;
  final VoidCallback? play, react;
  const MessageBubble({
    super.key,
    required this.event,
    required this.own,
    this.motion = true,
    this.compact = false,
    this.messageSize = 16,
    required this.reactions,
    this.senderName,
    this.play,
    this.react,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final confirmed = event['height'] != null;
    final sender = event['from'] as String;
    final bg = own ? scheme.primaryContainer : scheme.surfaceContainerHigh;
    final fg = own && event['type'] != 'sticker'
        ? scheme.onPrimaryContainer
        : scheme.onSurface;
    final captionStyle = theme.textTheme.labelSmall?.copyWith(
      color: fg.withValues(alpha: .85),
    );
    final time = messageTime(event);
    return Align(
      alignment: own ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 1 : 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: event['type'] == 'sticker' ? Colors.transparent : bg,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(20),
                topRight: const Radius.circular(20),
                bottomLeft: Radius.circular(own ? 20 : 5),
                bottomRight: Radius.circular(own ? 5 : 20),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 8, 3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!own)
                    Text(
                      senderName ?? sender.substring(0, 12),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.tertiary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  if (event['type'] == 'sticker')
                    StickerImage((
                      key: event['body'] as String,
                      art: event['art'] as String?,
                    ))
                  else if (event['type'] == 'text' &&
                      liveEmoji.contains(event['body']))
                    LiveEmoji(
                      event['body'],
                      motion: motion,
                      size: messageSize * 2.5,
                    )
                  else if (event['type'] == 'text')
                    SelectableText(
                      event['body'],
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: fg,
                        fontSize: messageSize,
                      ),
                    )
                  else
                    _Media(event, play: play, foreground: fg),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 5,
                    children: [
                      if (time.isNotEmpty) Text(time, style: captionStyle),
                      Icon(
                        confirmed ? Icons.check_circle_outline : Icons.schedule,
                        size: 14,
                        color: fg,
                      ),
                      Text(
                        confirmed
                            ? context.tr('Block {n}', {'n': event['height']})
                            : context.tr('Waiting for a block'),
                        style: captionStyle,
                      ),
                      for (final reaction in reactions)
                        if (liveEmoji.contains(reaction))
                          LiveEmoji(reaction, motion: motion, size: 16)
                        else
                          Text(reaction, style: TextStyle(color: fg)),
                      IconButton(
                        tooltip: context.tr('Reaction'),
                        onPressed: react,
                        color: fg,
                        icon: const Icon(Icons.add_reaction_outlined, size: 16),
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Media extends StatelessWidget {
  final Json event;
  final VoidCallback? play;
  final Color foreground;
  const _Media(this.event, {required this.play, required this.foreground});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final circle = event['type'] == 'circle';
    final voice = event['type'] == 'voice';
    final levels = event['levels'];
    final duration = event['durationMs'];
    final seconds = duration is int && duration >= 0 ? duration ~/ 1000 : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (circle)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SizedBox.square(
              dimension: 120,
              child: Material(
                color: scheme.primaryContainer,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: context.tr('Open video note'),
                  onPressed: play,
                  iconSize: 44,
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              ),
            ),
          )
        else
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton.filledTonal(
                tooltip: voice
                    ? context.tr('Play voice message')
                    : context.tr('Open GIF'),
                onPressed: play,
                icon: Icon(
                  voice ? Icons.play_arrow_rounded : Icons.gif_box_outlined,
                ),
              ),
              if (voice && levels is List && levels.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final level in levels.take(32).whereType<int>())
                      Container(
                        width: 2,
                        margin: const EdgeInsets.only(right: 2),
                        height: 3 + level.clamp(0, 100) * .23,
                        color: foreground,
                      ),
                  ],
                )
              else
                Text(
                  messagePreview(context, event),
                  style: TextStyle(color: foreground),
                ),
              if (seconds != null)
                Text(
                  '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                  style: TextStyle(color: foreground),
                ),
            ],
          ),
        Text(
          context.tr('{size} KB · {fee} coins', {
            'size': (event['size'] / 1024).ceil(),
            'fee': event['chunks'].length,
          }),
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: foreground),
        ),
      ],
    );
  }
}
