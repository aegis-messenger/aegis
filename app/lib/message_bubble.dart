import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';

import 'dart:convert';

import 'android_design.dart';
import 'history_search.dart';
import 'l10n.dart';

import 'package:material_ui/material_ui.dart';

import 'inbox.dart';
import 'live_emoji.dart';
import 'stickers.dart';
import 'protocol.dart';

class MessageBubble extends StatelessWidget {
  final Json event;
  final Widget? video;
  final bool own, motion, compact;
  final double messageSize;
  final String? senderName;
  final List<String> reactions;
  final String? quoted;
  final bool failed, playing, offline;
  final VoidCallback? play, react, reply, jump, retry, discard;
  const MessageBubble({
    super.key,
    required this.event,
    this.video,
    required this.own,
    this.motion = true,
    this.compact = false,
    this.messageSize = 16,
    required this.reactions,
    this.senderName,
    this.play,
    this.react,
    this.reply,
    this.jump,
    this.quoted,
    this.offline = false,
    this.failed = false,
    this.playing = false,
    this.retry,
    this.discard,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final confirmed = event['height'] != null;
    final bg = own
        ? scheme.primaryContainer
        : AndroidDesign.active(context)
        ? AndroidDesign.incoming
        : scheme.surface;
    final fg = own && event['type'] != 'sticker'
        ? scheme.onPrimaryContainer
        : scheme.onSurface;
    final captionStyle = theme.textTheme.labelSmall?.copyWith(
      color: fg.withValues(alpha: .85),
    );
    final time = messageTime(event);
    final minimal = AndroidDesign.active(context);
    final bubble = Align(
      alignment: own ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 1 : 4),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth:
                (MediaQuery.sizeOf(context).width *
                        AndroidDesign.bubbleFraction)
                    .clamp(0, 430),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: event['type'] == 'sticker' ? Colors.transparent : bg,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(AndroidDesign.bubbleRadius),
                topRight: const Radius.circular(AndroidDesign.bubbleRadius),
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
                  if (quoted != null) QuotePanel(quoted!, jump: jump),
                  if (!own && senderName != null)
                    Text(
                      senderName!,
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
                  else if ((event['type'] == 'text' ||
                          event['type'] == 'botText') &&
                      liveEmoji.contains(event['body']))
                    LiveEmoji(
                      event['body'],
                      motion: motion,
                      size: messageSize * 2.5,
                    )
                  else if ((event['type'] == 'text' ||
                          event['type'] == 'botText') &&
                      minimal)
                    Text(
                      event['body'],
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: fg,
                        fontSize: messageSize,
                      ),
                    )
                  else if (event['type'] == 'text' ||
                      event['type'] == 'botText')
                    SelectableText(
                      event['body'],
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: fg,
                        fontSize: messageSize,
                      ),
                    )
                  else if (video != null)
                    video!
                  else
                    _Media(event, play: play, foreground: fg, playing: playing),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 5,
                    children: [
                      if (time.isNotEmpty) Text(time, style: captionStyle),
                      if (own)
                        Text(
                          context.tr(
                            failed
                                ? 'Send failed'
                                : confirmed
                                ? 'Saved in archive'
                                : offline
                                ? 'No network'
                                : 'Awaiting confirmation',
                          ),
                          style: captionStyle,
                        ),
                      if (failed) ...[
                        IconButton(
                          onPressed: retry,
                          tooltip: context.tr('Retry sending'),
                          icon: const Icon(Icons.refresh),
                        ),
                        IconButton(
                          onPressed: discard,
                          tooltip: context.tr('Discard unsent'),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                      if (!minimal && reply != null)
                        IconButton(
                          onPressed: reply,
                          tooltip: context.tr('Reply'),
                          icon: const Icon(Icons.reply, size: 17),
                          color: fg,
                          visualDensity: VisualDensity.standard,
                        ),
                      for (final reaction in reactions)
                        if (liveEmoji.contains(reaction))
                          LiveEmoji(reaction, motion: motion, size: 16)
                        else
                          Text(reaction, style: TextStyle(color: fg)),
                      if (!minimal)
                        IconButton(
                          tooltip: context.tr('Reaction'),
                          onPressed: react,
                          color: fg,
                          icon: const Icon(
                            Icons.add_reaction_outlined,
                            size: 16,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.standard,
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
    if (!minimal) return bubble;
    Future<void> actions() async {
      final choice = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (confirmed)
                ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: Text(ctx.tr('Saved in archive')),
                  subtitle: Text(
                    ctx.tr('Confirmed in block {n}', {'n': event['height']}),
                  ),
                ),
              if (reply != null)
                ListTile(
                  leading: const Icon(Icons.reply),
                  title: Text(ctx.tr('Reply')),
                  onTap: () => Navigator.pop(ctx, 'reply'),
                ),
              if (react != null)
                ListTile(
                  leading: const Icon(Icons.add_reaction_outlined),
                  title: Text(ctx.tr('Reaction')),
                  onTap: () => Navigator.pop(ctx, 'react'),
                ),
              if (event['type'] == 'text' || event['type'] == 'botText')
                ListTile(
                  leading: const Icon(Icons.copy),
                  title: Text(ctx.tr('Copy')),
                  onTap: () => Navigator.pop(ctx, 'copy'),
                ),
            ],
          ),
        ),
      );
      if (!context.mounted) return;
      if (choice == 'reply') reply?.call();
      if (choice == 'react') react?.call();
      if (choice == 'copy') {
        await Clipboard.setData(ClipboardData(text: event['body']));
      }
    }

    return Semantics(
      customSemanticsActions: {
        CustomSemanticsAction(label: context.tr('Message actions')): actions,
      },
      child: GestureDetector(onLongPress: actions, child: bubble),
    );
  }
}

class _Media extends StatelessWidget {
  final Json event;
  final VoidCallback? play;
  final Color foreground;
  final bool playing;
  const _Media(
    this.event, {
    required this.play,
    required this.foreground,
    required this.playing,
  });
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
        if (event['photo'] != null && event['art'] is String) ...[
          Semantics(
            label: context.tr('Photo'),
            button: true,
            child: InkWell(
              onTap: play,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  base64Decode(event['art']),
                  width: 224,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(Icons.image_outlined),
                ),
              ),
            ),
          ),
          if ((event['caption'] ?? '').isNotEmpty)
            SelectableText(event['caption']),
        ] else if (circle)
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
                    ? context.tr(playing ? 'Pause' : 'Play voice message')
                    : context.tr(
                        event['type'] == 'video' ? 'Video' : 'Open GIF',
                      ),
                onPressed: play,
                icon: Icon(
                  voice
                      ? (playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded)
                      : event['type'] == 'video'
                      ? Icons.play_circle_outline
                      : Icons.gif_box_outlined,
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
          context.tr('{size} KB · Free download', {
            'size': (event['size'] / 1024).ceil(),
          }),
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: foreground),
        ),
      ],
    );
  }
}
