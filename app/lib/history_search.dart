import 'package:material_ui/material_ui.dart';

import 'inbox.dart';
import 'l10n.dart';
import 'protocol.dart';

typedef HistoryHit = ({String chat, String title, Json message});
String fold(String s) => s.toLowerCase().replaceAll('ё', 'е');

class HistorySearch extends StatefulWidget {
  final List<HistoryHit> entries;
  const HistorySearch(this.entries, {super.key});
  @override
  State<HistorySearch> createState() => _HistorySearchState();
}

class _HistorySearchState extends State<HistorySearch> {
  late final items = [
    for (final e in widget.entries)
      if (e.message['type'] == 'text' || e.message['type'] == 'botText')
        (e, fold(e.message['body'])),
  ];
  String query = '';
  @override
  Widget build(BuildContext context) {
    final results = query.isEmpty
        ? <HistoryHit>[]
        : items.where((i) => i.$2.contains(query)).map((i) => i.$1).toList();
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          decoration: InputDecoration(hintText: context.tr('Search messages')),
          onChanged: (s) => setState(() => query = fold(s.trim())),
        ),
      ),
      body: SafeArea(
        child: results.isEmpty
            ? Center(
                child: Text(
                  context.tr(
                    query.isEmpty
                        ? 'Search text on this device'
                        : 'No messages found',
                  ),
                ),
              )
            : ListView.builder(
                itemCount: results.length,
                itemBuilder: (ctx, i) {
                  final e = results[i];
                  return ListTile(
                    title: Text(
                      e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      e.message['body'],
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(messageTime(e.message)),
                    onTap: () => Navigator.pop(ctx, e),
                  );
                },
              ),
      ),
    );
  }
}

class QuotePanel extends StatelessWidget {
  final String text;
  final VoidCallback? jump;
  const QuotePanel(this.text, {super.key, this.jump});
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: jump,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(width: 3, color: color)),
          color: color.withValues(alpha: .07),
        ),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.tr('Reply'),
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
