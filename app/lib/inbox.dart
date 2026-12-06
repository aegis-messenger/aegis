import 'dart:io';

import 'android_design.dart';
import 'l10n.dart';

import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'sticker_data.dart';
import 'protocol.dart';

String messagePreview(BuildContext context, Json? event) =>
    switch (event?['type']) {
      'video' => context.tr('Video'),
      'circle' => context.tr('Video note'),
      'voice' => context.tr('Voice message'),
      'gif' =>
        event?['photo'] != null
            ? ((event?['caption'] ?? '').isNotEmpty
                  ? event!['caption'] as String
                  : context.tr('Photo'))
            : 'GIF',
      'sticker' => context.tr(stickerPack[event?['body']] ?? 'Sticker'),
      'text' => event!['body'] as String,
      'botText' => event!['body'] as String,
      _ => context.tr('No messages yet'),
    };

String messageTime(Json? event) {
  final value = event?['sentAt'];
  if (value is! int || value < 0 || value > 8640000000000000) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(value);
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return now.year == time.year && now.month == time.month && now.day == time.day
      ? '${two(time.hour)}:${two(time.minute)}'
      : '${two(time.day)}.${two(time.month)}';
}

DateTime? messageDay(Json event) {
  final stamp = event['sentAt'];
  if (stamp is! int || stamp < 0 || stamp > 8640000000000000) return null;
  final date = DateTime.fromMillisecondsSinceEpoch(stamp);
  return DateTime(date.year, date.month, date.day);
}

class ChatDay extends StatelessWidget {
  final DateTime day;
  const ChatDay(this.day, {super.key});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final text = day == today
        ? context.tr('Today')
        : day == DateTime(now.year, now.month, now.day - 1)
        ? context.tr('Yesterday')
        : MaterialLocalizations.of(context).formatMediumDate(day);
    final theme = Theme.of(context);
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text, style: theme.textTheme.labelMedium),
      ),
    );
  }
}

typedef InboxRow = ({String id, String name, String folder, Json? last});

class Inbox extends StatefulWidget {
  final Set<String> pins;
  final Map<String, int> counts;
  final Map<String, String> drafts;
  final List<InboxRow> rows;
  final ValueChanged<Set<String>>? markRead;
  final bool compact;
  final String? selected;
  final VoidCallback? compose;
  final ValueChanged<String>? open;
  const Inbox({
    super.key,
    required this.rows,
    this.markRead,
    this.pins = const {},
    this.counts = const {},
    this.drafts = const {},
    this.compact = false,
    required this.selected,
    required this.compose,
    required this.open,
  });
  @override
  State<Inbox> createState() => _Inbox();
}

class _Inbox extends State<Inbox> {
  final search = TextEditingController();
  String query = '';
  final chosen = <String>{};
  bool selecting = false;
  void choose(String chat) => setState(() {
    selecting = true;
    if (!chosen.add(chat)) chosen.remove(chat);
  });
  void finishSelection() => setState(() {
    selecting = false;
    chosen.clear();
  });

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String? folder;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final folders = widget.rows
        .map((r) => r.folder)
        .where((v) => v.isNotEmpty)
        .toSet();
    final selectedFolder = folders.contains(folder) ? folder : null;
    final visible = widget.rows
        .where(
          (r) =>
              (selectedFolder == null || r.folder == selectedFolder) &&
              (r.name.toLowerCase().contains(query) ||
                  (r.last != null &&
                      messagePreview(
                        context,
                        r.last,
                      ).toLowerCase().contains(query))),
        )
        .toList();
    return Stack(
      fit: StackFit.expand,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      selecting
                          ? context.tr('Selected: {n}', {'n': chosen.length})
                          : context.tr('Chats'),
                      style: AndroidDesign.heading,
                    ),
                  ),
                  if (Platform.isAndroid && widget.rows.isNotEmpty) ...[
                    if (selecting)
                      IconButton(
                        tooltip: context.tr('Mark as read'),
                        onPressed: chosen.isEmpty || widget.markRead == null
                            ? null
                            : () {
                                widget.markRead!(Set.of(chosen));
                                finishSelection();
                              },
                        icon: const Icon(Icons.done_all),
                      ),
                    IconButton(
                      tooltip: context.tr(
                        selecting ? 'Cancel' : 'Select chats',
                      ),
                      onPressed: () => selecting
                          ? finishSelection()
                          : setState(() => selecting = true),
                      icon: Icon(selecting ? Icons.close : Icons.checklist),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: search,
                      onChanged: (v) =>
                          setState(() => query = v.trim().toLowerCase()),
                      decoration: InputDecoration(
                        hintText: context.tr('Search chats'),
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                tooltip: context.tr('Clear search'),
                                onPressed: () {
                                  search.clear();
                                  setState(() => query = '');
                                },
                                icon: const Icon(Icons.close, size: 18),
                              ),
                        filled: true,
                        fillColor: colors.surfaceContainer,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(28),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (folders.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    for (final f in <String?>[null, ...folders])
                      Semantics(
                        selected: f == selectedFolder,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            backgroundColor: f == selectedFolder
                                ? colors.primaryContainer
                                : null,
                          ),
                          onPressed: () => setState(() => folder = f),
                          child: Text(
                            f ?? context.tr('All chats'),
                            style: TextStyle(
                              color: f == selectedFolder
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                              fontWeight: f == selectedFolder
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: visible.isEmpty
                  ? Center(
                      child: widget.rows.isEmpty
                          ? TextButton.icon(
                              onPressed: widget.compose,
                              icon: const Icon(Icons.add_comment_outlined),
                              label: Text(context.tr('Start a conversation')),
                            )
                          : Text(context.tr('No chats found')),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 76),
                      itemCount: visible.length,
                      itemBuilder: (_, i) {
                        final row = visible[i];
                        final time = messageTime(row.last);
                        return ListTile(
                          minTileHeight: widget.compact
                              ? null
                              : AndroidDesign.rowHeight,
                          dense: widget.compact,
                          selected: selecting
                              ? chosen.contains(row.id)
                              : row.id == widget.selected,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          selectedTileColor: colors.primaryContainer,
                          selectedColor: colors.onPrimaryContainer,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: widget.compact ? 0 : 4,
                          ),
                          leading: selecting && chosen.contains(row.id)
                              ? const CircleAvatar(child: Icon(Icons.check))
                              : ChatAvatar(
                                  row.name,
                                  row.id,
                                  radius: widget.compact ? 18 : 24,
                                ),
                          title: Text(
                            row.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            (widget.drafts[row.id] ?? '').isNotEmpty
                                ? '${context.tr("Draft")} · ${widget.drafts[row.id]}'
                                : messagePreview(context, row.last),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (time.isNotEmpty)
                                Text(time, style: theme.textTheme.labelSmall),
                              if ((widget.counts[row.id] ?? 0) > 0)
                                Badge(label: Text('${widget.counts[row.id]}'))
                              else if (widget.pins.contains(row.id))
                                const Icon(Icons.push_pin, size: 14),
                            ],
                          ),
                          onLongPress: Platform.isAndroid
                              ? () => choose(row.id)
                              : null,
                          onTap: selecting
                              ? () => choose(row.id)
                              : widget.open == null
                              ? null
                              : () => widget.open!(row.id),
                        );
                      },
                    ),
            ),
          ],
        ),
        if (!Platform.isAndroid)
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.small(
              elevation: 0,
              shape: const CircleBorder(),
              tooltip: context.tr('New chat'),
              onPressed: widget.compose,
              backgroundColor: colors.primary,
              foregroundColor: colors.onPrimary,
              child: const Icon(Icons.edit_outlined),
            ),
          ),
      ],
    );
  }
}
