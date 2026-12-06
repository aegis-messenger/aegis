import 'dart:convert';

import 'android_design.dart';

import 'dart:io';

import 'android_delivery.dart';
import 'l10n.dart';
import 'release_update.dart';

import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'input_page.dart';
import 'account_data.dart';
import 'messenger.dart';

enum Section {
  chats('Chats', Icons.forum_outlined),
  contacts('Contacts', Icons.contacts_outlined),
  settings('Settings', Icons.settings_outlined),
  profile('Profile', Icons.account_circle_outlined);

  final String label;
  final IconData icon;
  const Section(this.label, this.icon);
}

class SectionDock extends StatelessWidget {
  final Section active;
  final ValueChanged<Section>? change;
  const SectionDock({super.key, required this.active, required this.change});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (Platform.isAndroid) {
      const icons = [
        Icons.forum,
        Icons.contacts,
        Icons.settings,
        Icons.account_circle,
      ];
      return SafeArea(
        top: false,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: AndroidDesign.dockHeight,
          ),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.outlineVariant)),
            color: colors.surface,
          ),
          child: Row(
            children: [
              for (final s in Section.values)
                Expanded(
                  child: Semantics(
                    selected: active == s,
                    button: true,
                    child: InkWell(
                      onTap: change == null ? null : () => change!(s),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              active == s ? icons[s.index] : s.icon,
                              size: 22,
                              color: active == s
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              context.tr(s.label),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: active == s
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                                color: active == s
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return BottomNavigationBar(
      currentIndex: active.index,
      onTap: change == null ? null : (index) => change!(Section.values[index]),
      type: BottomNavigationBarType.fixed,
      backgroundColor: colors.surface,
      elevation: 0,
      selectedItemColor: colors.primary,
      unselectedItemColor: colors.onSurfaceVariant,
      items: [
        for (final section in Section.values)
          BottomNavigationBarItem(
            icon: Icon(section.icon),
            label: context.tr(section.label),
          ),
      ],
    );
  }
}

class EditProfilePage extends StatefulWidget {
  final String name, username;
  const EditProfilePage({
    super.key,
    required this.name,
    required this.username,
  });
  @override
  State<EditProfilePage> createState() => _EditProfilePage();
}

class _EditProfilePage extends State<EditProfilePage> {
  late final name = TextEditingController(text: widget.name);
  late final username = TextEditingController(text: widget.username);
  String? error;
  @override
  void dispose() {
    name.dispose();
    username.dispose();
    super.dispose();
  }

  void submit() {
    try {
      Navigator.pop(context, PublicProfile.create(username.text, name.text));
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => DetailPage(
    title: Text(context.tr('Public profile')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name,
            autofocus: true,
            maxLength: 80,
            decoration: InputDecoration(labelText: context.tr('Name')),
          ),
          TextField(
            controller: username,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: context.tr('Username'),
              prefixText: '@',
              helperText: context.tr('Optional'),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            context.tr(
              'Everyone can see your name and username, including names you used before.',
            ),
          ),
          if (error != null)
            Text(
              context.tr(error!),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Cancel')),
      ),
      FilledButton(onPressed: submit, child: Text(context.tr('Publish'))),
    ],
  );
}

class AccountSection extends StatelessWidget {
  final Section section;
  final Messenger messenger;
  final ValueChanged<String>? action, openChat;
  const AccountSection({
    super.key,
    required this.section,
    required this.messenger,
    required this.action,
    required this.openChat,
  });

  @override
  Widget build(BuildContext context) {
    final m = messenger;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final profile = m.profiles[m.account.address];
    final name =
        profile?.name ??
        (m.state['displayName'] as String?) ??
        context.tr('My profile');
    Widget tile(IconData icon, String title, String key, {String? subtitle}) =>
        ListTile(
          leading: Icon(icon, color: colors.onSurfaceVariant),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: const Icon(Icons.chevron_right, size: 19),
          onTap: action == null ? null : () => action!(key),
        );
    final content = <Widget>[
      if (Platform.isAndroid)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(context.tr(section.label), style: AndroidDesign.heading),
        ),
    ];
    if (section == Section.profile) {
      content.addAll([
        const SizedBox(height: 12),
        Center(
          child: Tooltip(
            message: context.tr('Change profile photo on this device'),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: action == null ? null : () => action!('localPortrait'),
              child: m.state['localPortrait'] is String
                  ? CircleAvatar(
                      radius: 45,
                      backgroundImage: MemoryImage(
                        base64Decode(m.state['localPortrait']),
                      ),
                    )
                  : ChatAvatar(name, m.account.address, radius: 45),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            name,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        if (profile != null && profile.username.isNotEmpty)
          Center(child: SelectableText('@${profile.username}')),
        const SizedBox(height: 4),
        Center(
          child: Text(
            m.net.primary == null
                ? context.tr('Node disconnected')
                : context.tr('Node connected'),
            style: TextStyle(color: colors.primary),
          ),
        ),
        const SizedBox(height: 24),
      ]);
    }

    switch (section) {
      case Section.settings:
        final last = m.events
            .where((e) => e['type'] == 'preferences')
            .lastOrNull;
        final edits = m.state['preferenceEdits'] as Map?;
        final waiting =
            edits?.keys.any((id) => !m.net.heights.containsKey(id)) ?? false;
        content.addAll([
          if (Platform.isAndroid)
            tile(Icons.hub_outlined, context.tr('Nodes and Tor'), 'nodes'),
          tile(
            Icons.devices,
            context.tr('Sessions'),
            'sessions',
            subtitle: context.tr('Devices on this account'),
          ),
          tile(Icons.lock_outline, context.tr('App lock'), 'appLock'),
          if (Platform.isAndroid)
            tile(Icons.key_outlined, context.tr('Recovery phrase'), 'recovery'),
          if (Platform.isAndroid)
            SwitchListTile(
              secondary: const Icon(Icons.notifications_outlined),
              title: Text(context.tr('Background delivery')),
              subtitle: Text(
                context.tr('Receive messages with the app closed'),
              ),
              value: delivery.enabled && delivery.permitted,
              onChanged: action == null ? null : (_) => action!('delivery'),
            ),

          tile(
            Icons.language,
            context.tr('Language'),
            'language',
            subtitle: Localizations.localeOf(context).languageCode == 'ru'
                ? 'Русский'
                : 'English',
          ),
          SwitchListTile(
            secondary: const Icon(Icons.video_library_outlined),
            title: Text(context.tr('Preload videos and video notes')),
            value: m.state['preloadVideos'] != false,
            onChanged: action == null ? null : (_) => action!('preloadVideos'),
          ),
          if (Platform.isAndroid)
            tile(Icons.call_outlined, context.tr('Call relay (TURN)'), 'turn'),
          tile(Icons.palette_outlined, context.tr('Appearance'), 'theme'),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: Text(context.tr('Settings backup')),
            subtitle: Text(
              waiting
                  ? context.tr('Awaiting confirmation')
                  : last != null
                  ? context.tr('Confirmed in block {n}', {'n': last['height']})
                  : context.tr('The first backup requires a connection'),
            ),
          ),
          if (assetName(clientVersion) != null)
            tile(Icons.system_update, context.tr('Updates'), 'updates'),
          tile(Icons.swap_horiz, context.tr('Export chats'), 'exportChats'),
          tile(Icons.block, context.tr('Block contact'), 'block'),
          if (Platform.isAndroid)
            tile(Icons.restore, context.tr('Recovery connection'), 'bootstrap')
          else
            ExpansionTile(
              leading: const Icon(Icons.tune),
              title: Text(context.tr('Advanced settings')),
              children: [
                tile(
                  Icons.hub_outlined,
                  context.tr('Connection settings'),
                  'nodes',
                ),
                tile(
                  Icons.restore,
                  context.tr('Recovery connection'),
                  'bootstrap',
                ),
              ],
            ),
          tile(Icons.description_outlined, context.tr('Licenses'), 'licenses'),
        ]);
      case Section.profile:
        content.addAll([
          tile(Icons.qr_code, context.tr('My QR code'), 'myQr'),
          tile(Icons.edit_outlined, context.tr('Name and @username'), 'rename'),
          tile(Icons.smart_toy_outlined, context.tr('Bots'), 'bots'),
          tile(Icons.person_add_alt, context.tr('Device invitation'), 'invite'),
          tile(Icons.key_outlined, context.tr('Recovery phrase'), 'recovery'),
        ]);
        content.addAll([
          const Divider(height: 16),
          tile(
            Icons.account_balance_wallet_outlined,
            context.tr('Wallet'),
            'wallet',
            subtitle: context.tr('Balance, transfers and earning test coins'),
          ),
        ]);
      case Section.contacts:
        final contacts = <String, Set<String>>{};
        for (final g in m.groups.values) {
          for (final member in g['members']) {
            final addr = member['account'] as String;
            if (addr != m.account.address) {
              (contacts[addr] ??= <String>{}).add(g['chat']);
            }
          }
        }
        content.addAll([
          tile(
            Icons.qr_code_scanner,
            context.tr('Add friend by QR'),
            'scanFriend',
          ),
          tile(Icons.qr_code, context.tr('My QR code'), 'myQr'),
          tile(Icons.search, context.tr('Find by @username'), 'lookup'),
        ]);
        for (final request in m.contactRequests) {
          content.add(
            ListTile(
              title: Text(
                m.profiles[request['from']]?.label ?? request['from'],
              ),
              subtitle: Text(context.tr('Contact request')),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: context.tr('Decline'),
                    icon: const Icon(Icons.close),
                    onPressed: action == null
                        ? null
                        : () => action!("decline:${request['tx']}"),
                  ),
                  IconButton(
                    tooltip: context.tr('Accept'),
                    icon: const Icon(Icons.check),
                    onPressed: action == null
                        ? null
                        : () => action!("accept:${request['tx']}"),
                  ),
                ],
              ),
            ),
          );
        }
        for (final request in m.sentRequests) {
          content.add(
            ListTile(
              leading: const Icon(Icons.schedule),
              title: Text(
                m.profiles[request['chat']]?.label ?? request['chat'],
              ),
              subtitle: Text(context.tr('Contact request sent')),
            ),
          );
        }
        if (contacts.isEmpty &&
            m.contactRequests.isEmpty &&
            m.sentRequests.isEmpty) {
          content.add(
            Center(
              child: Text(context.tr('Members of your chats will appear here')),
            ),
          );
        }
        for (final item in contacts.entries) {
          content.addAll([
            const Divider(height: 1),
            ListTile(
              leading: Icon(
                item.value.any((id) => m.directPeer(m.groups[id]!) == item.key)
                    ? Icons.how_to_reg
                    : Icons.person_outline,
              ),
              title: SelectableText(m.profiles[item.key]?.label ?? item.key),
              subtitle: m.profiles.containsKey(item.key)
                  ? SelectableText(item.key)
                  : null,
            ),
            for (final id in item.value)
              ListTile(
                title: Text(
                  m.chatTitle(
                    m.groups[id]!,
                    contactLabel: context.tr('Contact'),
                  ),
                ),
                trailing: const Icon(Icons.chat_outlined),
                onTap: openChat == null ? null : () => openChat!(id),
              ),
          ]);
        }
      case Section.chats:
        break;
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          children: content,
        ),
      ),
    );
  }
}
