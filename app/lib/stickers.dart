import 'l10n.dart';

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'sticker_data.dart';

typedef StickerChoice = ({String key, String? art});

class StickerImage extends StatelessWidget {
  final StickerChoice sticker;
  final double size;
  const StickerImage(this.sticker, {super.key, this.size = 136});
  @override
  Widget build(BuildContext context) {
    final art = sticker.art;
    final label = context.tr(stickerPack[sticker.key] ?? 'Custom sticker');
    if (art != null) {
      return Image.memory(
        base64Decode(art),
        semanticLabel: label,
        width: size,
        height: size,
        errorBuilder: (_, _, _) => SizedBox(
          width: size,
          height: size,
          child: Center(child: Text(context.tr('Sticker unavailable'))),
        ),
      );
    }
    return Image.asset(
      'assets/stickers/${sticker.key.split('/').last}.png',
      semanticLabel: label,
      width: size,
      height: size,
    );
  }
}

class StickerPicker extends StatelessWidget {
  final List<StickerChoice> saved;
  final StickerChoice? preview;
  final ValueChanged<StickerChoice>? select;
  final VoidCallback? onImport, close;
  const StickerPicker(
    this.saved, {
    super.key,
    this.preview,
    required this.select,
    required this.onImport,
    required this.close,
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget grid(Iterable<StickerChoice> choices) => Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final item in choices)
          Tooltip(
            message: context.tr(stickerPack[item.key] ?? 'Send sticker'),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: select == null ? null : () => select!(item),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: StickerImage(item, size: 74),
              ),
            ),
          ),
      ],
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 1),
          Row(
            children: [
              Expanded(
                child: Text(
                  preview == null
                      ? context.tr('Miso the cat')
                      : context.tr('Custom sticker'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (preview == null)
                TextButton.icon(
                  onPressed: onImport,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(context.tr('From file')),
                )
              else
                TextButton(
                  onPressed: select == null ? null : () => select!(preview!),
                  child: Text(context.tr('Send')),
                ),
              IconButton(
                onPressed: close,
                tooltip: context.tr('Close stickers'),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          if (preview case final item?)
            StickerImage(item, size: 90)
          else ...[
            grid(stickerPack.keys.map((id) => (key: id, art: null))),
            if (saved.isNotEmpty) ...[
              Text(
                context.tr('My stickers'),
                style: theme.textTheme.titleSmall,
              ),
              grid(saved),
            ],
          ],
        ],
      ),
    );
  }
}
