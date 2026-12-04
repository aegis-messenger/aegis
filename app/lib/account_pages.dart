import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'appearance.dart';
import 'input_page.dart';
import 'live_emoji.dart';
import 'l10n.dart';
import 'protocol.dart';

class StylePage extends StatefulWidget {
  final Json initial;
  const StylePage(this.initial, {super.key});
  @override
  State<StylePage> createState() => _StylePageState();
}

class _StylePageState extends State<StylePage> {
  late final values = Map<String, dynamic>.from(widget.initial);
  Widget choices(String title, String key, Map<dynamic, String> options) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(title),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final option in options.entries)
                ChoiceChip(
                  label: Text(context.tr(option.value)),
                  selected: values[key] == option.key,
                  onSelected: (_) => setState(() => values[key] = option.key),
                ),
            ],
          ),
          const SizedBox(height: 18),
        ],
      );
  @override
  Widget build(BuildContext context) {
    final brightness = switch (values['theme']) {
      'dark' => Brightness.dark,
      'light' => Brightness.light,
      _ => MediaQuery.platformBrightnessOf(context),
    };
    final preview = aegisTheme(brightness, values['accent']);
    return DetailPage(
      title: Text(context.tr('Appearance')),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            margin: const EdgeInsets.only(bottom: 24),
            decoration: BoxDecoration(
              color: preview.colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr('Message preview'),
                    style: TextStyle(
                      fontSize: (values['messageSize'] as int).toDouble(),
                      color: preview.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                LiveEmoji('👋', motion: values['motion'], size: 30),
              ],
            ),
          ),
          choices('Theme', 'theme', {
            'system': 'System default',
            'light': 'Light',
            'dark': 'Dark',
          }),
          choices('Accent color', 'accent', {
            for (final name in accents.keys) name: name,
          }),
          choices('Message text size', 'messageSize', {
            for (final n in [14, 16, 18, 20]) n: '$n',
          }),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Compact chats')),
            value: values['compact'],
            onChanged: (v) => setState(() => values['compact'] = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Live emoji')),
            subtitle: Text(
              context.tr('Tap a single emoji to replay its animation.'),
            ),
            value: values['motion'],
            onChanged: (v) => setState(() => values['motion'] = v),
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context, {
            for (final e in values.entries)
              if (widget.initial[e.key] != e.value) e.key: e.value,
          }),
          child: Text(context.tr('Save')),
        ),
      ],
    );
  }
}

class SessionsPage extends StatelessWidget {
  final List<Json> sessions;
  const SessionsPage(this.sessions, {super.key});
  @override
  Widget build(BuildContext context) => DetailPage(
    title: Text(context.tr('Sessions')),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr(
            'Devices that signed activity for this account. The block number shows their last confirmed activity.',
          ),
        ),
        const SizedBox(height: 12),
        for (final (i, s) in sessions.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              ['ios', 'android'].contains(s['platform'])
                  ? Icons.smartphone
                  : Icons.devices,
            ),
            title: Text(
              [
                if (i == 0) context.tr('This device'),
                switch (s['platform']) {
                  'ios' => 'iOS',
                  'android' => 'Android',
                  'macos' => 'macOS',
                  'windows' => 'Windows',
                  'linux' => 'Linux',
                  _ => context.tr('Device'),
                },
              ].join(' · '),
            ),
            subtitle: SelectableText(
              '${(s['issuer'] as String).substring(0, 16)}\n${s['height'] == null ? context.tr('Local session') : context.tr('Block {n}', {'n': s['height']})}',
            ),
          ),
      ],
    ),
  );
}

class WalletPage extends StatefulWidget {
  final String address;
  final Future<int> Function() balance;
  const WalletPage(this.address, this.balance, {super.key});
  @override
  State<WalletPage> createState() => _WalletState();
}

class _WalletState extends State<WalletPage> {
  late Future<int> balance = widget.balance();
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final address = widget.address;
    return DetailPage(
      title: Text(context.tr('Wallet')),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: const LinearGradient(
                colors: [
                  Color(0xff27334d),
                  Color(0xff3a4b70),
                  Color(0xff50426a),
                ],
                end: Alignment.bottomRight,
              ),
            ),
            child: DefaultTextStyle(
              style: const TextStyle(color: Colors.white),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const AegisMark(size: 26),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Aegis')),
                      Text(context.tr('Test network')),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(context.tr('Balance')),
                  FutureBuilder<int>(
                    future: balance,
                    builder: (_, snapshot) => Text(
                      snapshot.hasData
                          ? context.tr('{n} coins', {'n': snapshot.data})
                          : snapshot.hasError
                          ? context.tr('Balance unavailable')
                          : '…',
                      style: t.headlineSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    '${address.substring(0, 4)}   ••••   ••••   ${address.substring(address.length - 4)}',
                    style: const TextStyle(letterSpacing: 2),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.copy),
                label: Text(context.tr('Copy address')),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: address));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(context.tr('Copied'))),
                    );
                  }
                },
              ),
              TextButton.icon(
                icon: const Icon(Icons.refresh),
                label: Text(context.tr('Refresh')),
                onPressed: () {
                  final next = widget.balance();
                  setState(() {
                    balance = next;
                  });
                },
              ),
              FilledButton.icon(
                icon: const Icon(Icons.swap_horiz),
                label: Text(context.tr('Transfer coins')),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
          const SizedBox(height: 24),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            leading: const Icon(Icons.memory),
            title: Text(context.tr('Link a miner')),
            children: [
              Text(
                context.tr(
                  'On the miner, set this line in /etc/default/aegis-node and restart the service. New block rewards will go to this wallet.',
                ),
              ),
              SelectableText('AEGIS_REWARD_ADDRESS=$address'),
              TextButton.icon(
                icon: const Icon(Icons.copy),
                label: Text(context.tr('Copy miner setting')),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: 'AEGIS_REWARD_ADDRESS=$address'),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(context.tr('Copied'))),
                    );
                  }
                },
              ),
              Text(
                context.tr(
                  'For a standalone miner, add --reward-address followed by your wallet address at startup.',
                ),
              ),
            ],
          ),
          Text(context.tr('How to earn test coins'), style: t.titleLarge),
          for (final entry in const [
            (
              Icons.memory,
              'Mining',
              'The miner earns 10,000 test coins per accepted proof-of-work block.',
            ),
            (
              Icons.storage,
              'Archive storage',
              'Register a replica for 1 coin. Each accepted storage proof earns 1 coin per started KiB of the original record.',
            ),
            (
              Icons.download,
              'Serving media',
              'Sending and downloading messages and media is free for all accounts.',
            ),
          ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(entry.$1),
              title: Text(context.tr(entry.$2)),
              subtitle: Text(context.tr(entry.$3)),
            ),
        ],
      ),
    );
  }
}
