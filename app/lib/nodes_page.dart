import 'package:material_ui/material_ui.dart';

import 'account_data.dart';
import 'archive_net.dart';
import 'input_page.dart';
import 'l10n.dart';

class NodesPage extends StatefulWidget {
  final ArchiveNet net;
  final bool desktop, bootstrap;
  final String bridge;
  final Future<void> Function() refresh;
  const NodesPage(
    this.net, {
    super.key,
    required this.desktop,
    required this.bootstrap,
    required this.bridge,
    required this.refresh,
  });
  @override
  State<NodesPage> createState() => _NodesPageState();
}

class _NodesPageState extends State<NodesPage> {
  late final peers = [
    for (final p in widget.net.peers) TextEditingController(text: p),
  ];
  late final port = TextEditingController(text: widget.net.torPort.toString());
  late final bridge = TextEditingController(text: widget.bridge);
  late bool enabled = widget.net.directoryEnabled;
  bool checking = false;
  final probes = <String, int?>{};
  final probing = <String>{};
  String? error;

  Future<void> checkNode(String address) async {
    final n = int.tryParse(port.text.trim());
    if (!validRoute({
      'peers': [address],
      'tor': n,
      'bridge': '',
    })) {
      setState(() => error = 'Check the node address and SOCKS port');
      return;
    }
    if (bridge.text.trim() != widget.bridge ||
        (widget.bridge.isNotEmpty && n != widget.net.torPort)) {
      setState(() => error = 'Save bridge changes before testing');
      return;
    }
    setState(() {
      error = null;
      probing.add(address);
    });
    final probe = ArchiveNet([address], torPort: n!)
      ..headers = widget.net.headers;
    try {
      await probe.refresh();
      probes[address] = probe.headers.length;
    } catch (_) {
      probes[address] = null;
    } finally {
      if (mounted) setState(() => probing.remove(address));
    }
  }

  @override
  void dispose() {
    for (final c in peers) {
      c.dispose();
    }
    port.dispose();
    bridge.dispose();
    super.dispose();
  }

  void save() {
    final nodes = peers
        .map((c) => c.text.trim())
        .where((v) => v.isNotEmpty)
        .toSet()
        .toList();
    final n = int.tryParse(port.text.trim());
    final route = <String, dynamic>{
      'peers': nodes,
      'tor': n,
      'bridge': widget.desktop && n != 0 ? bridge.text.trim() : '',
    };
    if (!validRoute(route)) {
      setState(
        () => error = n == null || n < 0 || n > 65535
            ? 'Invalid port'
            : nodes.isEmpty || !validRoute({...route, 'tor': 0, 'bridge': ''})
            ? 'Enter 1 to 12 HTTP(S) or WebSocket addresses'
            : 'Invalid bridge settings',
      );
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      'route': route,
      'directoryEnabled': enabled,
    });
  }

  Future<void> refresh() async {
    setState(() => checking = true);
    try {
      await widget.refresh();
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final net = widget.net;
    final updated = net.lastUpdate?.toLocal();
    final titleStyle = Theme.of(context).textTheme.titleMedium;
    final l = MaterialLocalizations.of(context);
    return DetailPage(
      title: Text(
        context.tr(widget.bootstrap ? 'Recovery node' : 'Nodes and Tor'),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('Manual nodes'), style: titleStyle),
          for (final c in peers)
            Row(
              key: ObjectKey(c),
              children: [
                Expanded(
                  child: TextField(
                    controller: c,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: context.tr('Node address'),
                      helperText: probing.contains(c.text.trim())
                          ? context.tr('Checking…')
                          : probes.containsKey(c.text.trim())
                          ? (probes[c.text.trim()] == null
                                ? context.tr('Node unavailable')
                                : context.tr('Verified at block {n}', {
                                    'n': probes[c.text.trim()],
                                  }))
                          : c.text == net.primary
                          ? context.tr('Selected node')
                          : net.verified.contains(c.text)
                          ? context.tr('Verified')
                          : null,
                    ),
                    keyboardType: TextInputType.url,
                  ),
                ),
                IconButton(
                  tooltip: context.tr('Check node'),
                  icon: const Icon(Icons.network_check),
                  onPressed:
                      c.text.trim().isEmpty || probing.contains(c.text.trim())
                      ? null
                      : () => checkNode(c.text.trim()),
                ),
                IconButton(
                  tooltip: context.tr('Remove node'),
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: peers.length == 1
                      ? null
                      : () => setState(() {
                          peers.remove(c);
                          c.dispose();
                        }),
                ),
              ],
            ),
          TextButton.icon(
            icon: const Icon(Icons.add),
            label: Text(context.tr('Add node')),
            onPressed: peers.length >= 12
                ? null
                : () => setState(() => peers.add(TextEditingController())),
          ),
          const SizedBox(height: 16),
          if (enabled)
            for (final address in net.suggestedManual)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(address),
                subtitle: Text(
                  context.tr(
                    'Manual HTTP node. The connection to this node uses no TLS.',
                  ),
                ),
                trailing: TextButton(
                  onPressed:
                      peers.length >= 12 ||
                          peers.any((c) => c.text.trim() == address)
                      ? null
                      : () => setState(() {
                          final empty = peers
                              .where((c) => c.text.trim().isEmpty)
                              .firstOrNull;
                          if (empty == null) {
                            peers.add(TextEditingController(text: address));
                          } else {
                            empty.text = address;
                          }
                        }),
                  child: Text(context.tr('Add node')),
                ),
              ),
          if (!widget.bootstrap) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('GitHub node directory')),
              subtitle: Text(
                context.tr('Refresh every 15 minutes while Aegis is running.'),
              ),
              value: enabled,
              onChanged: (v) => setState(() => enabled = v),
            ),
            if (enabled) ...[
              if (updated != null)
                Text(
                  context.tr('Updated {date}', {
                    'date':
                        '${l.formatCompactDate(updated)} ${l.formatTimeOfDay(TimeOfDay.fromDateTime(updated))}',
                  }),
                ),
              if (net.directoryFailed)
                Text(
                  context.tr(
                    'Directory unavailable. Using the last saved list.',
                  ),
                ),
              if (net.discovered.isEmpty && net.suggestedManual.isEmpty)
                Text(
                  context.tr(
                    'No public nodes listed yet. Add a manual node to connect.',
                  ),
                ),
              for (final p in net.discovered)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    p == net.primary ? Icons.check_circle : Icons.hub_outlined,
                  ),
                  title: Text(p),
                  subtitle: Text(
                    context.tr(
                      p == net.primary
                          ? 'Selected node'
                          : net.verified.contains(p)
                          ? 'Verified'
                          : 'Discovered',
                    ),
                  ),
                ),
              TextButton.icon(
                onPressed: checking || !net.directoryEnabled ? null : refresh,
                icon: const Icon(Icons.sync),
                label: Text(
                  context.tr(checking ? 'Updating…' : 'Refresh directory'),
                ),
              ),
            ],
            const Divider(height: 32),
          ],
          TextField(
            controller: port,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: context.tr('Local Tor SOCKS5 port'),
              helperText: context.tr('Use 0 for a direct connection'),
            ),
          ),
          if (widget.desktop)
            TextField(
              controller: bridge,
              decoration: InputDecoration(
                labelText: context.tr('Tor bridge (optional)'),
              ),
              maxLines: 2,
            ),
          if (error != null)
            Text(
              context.tr(error!),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: checking ? null : save,
          child: Text(context.tr('Save')),
        ),
      ],
    );
  }
}
