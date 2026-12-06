# Aegis 0.4.1 for Android

[Download Android 0.4.1](https://github.com/aegis-messenger/aegis/releases/tag/v0.4.1)

Export local chats with **Settings → Export chats** before switching preview builds, then restore them with **Import chats** on the welcome screen. Android may reject an in-place update when the CI signing certificate changes; in that case keep your 24 words, remove the old preview build, and restore the account. Keep the old app while the chat owner admits the new device. Tap the handset in a two-person chat to place an audio or video call. Direct calls disclose network addresses to the peer. Settings supports an optional TURN server for restrictive networks. The attachment menu supports gallery videos and round video notes, with inline playback and optional preloading.

Start a direct chat by `@username` without an invitation code: the recipient accepts it automatically in the background. Create a bot under **Profile → Bots**, copy its token, and run the separate [Aegis Bots](https://github.com/aegis-messenger/aegis-bots) library on your own server. **Settings → Export chats** writes a phrase-encrypted `.aegis` file; **Import chats** on the welcome screen restores it on a new build.

Enable **Settings → Background delivery** and grant Android notification permission. The foreground service receives archive WebSocket events and syncs verified messages after the task is dismissed. Reopening the app is required after a force stop. Doze and loss of connectivity can delay delivery. The monochrome Android interface is available in the dark Jade theme.

Android client for 0.4.1 nodes. Outgoing text stays visible while offline and survives restarts. Drafts, pinned chats and read positions are saved on the device. Use the reply arrow to quote a message. Search within the open chat or across conversations from the inbox. Tap a result or a quote to open the original message. Account creation works offline. Existing accounts can restore with their recovery phrase.


English · [Русский](README.ru.md)

Aegis is a prototype messenger for verifiable history recovery. With your 24 words and a second synchronized archive, you can recover confirmed chats and media after the original archive goes offline. Independent nodes store encrypted messages and media chunks directly in blocks. The client downloads headers, checks inclusion and signatures, and retrieves media on demand. Profiles, messages and media are free to publish and retrieve at zero balance. Upgrade the node and client together. Version 2 blocks preserve historical balances and use the existing archive and recovery words.

**0.4.1.** The Android APK is signed with Aegis's permanent release certificate. On the welcome and recovery screens you can enter an archive node before creating or restoring an account. Bot creation survives a node outage: the token is saved before publication and the signed profile is retried from the outbox. The My QR code screen paints the invitation directly, avoiding corrupted GPU captures on some Android devices.

**0.4.0.** Start a personal chat by `@username` without an invitation code; the recipient accepts it automatically in the background. Create a bot under **Profile → Bots**, copy its token, and run the separate [Aegis Bots](https://github.com/aegis-messenger/aegis-bots) library on your own server. **Settings → Export chats** writes a phrase-encrypted `.aegis` file, and **Import chats** restores it on a new build. Update archive nodes first.

**0.2.1.** Update archive nodes first. Clients use the WebSocket endpoint `/ws` for all archive reads and writes, including Tor routes. Reverse proxies must forward WebSocket upgrades. Existing REST endpoints remain available. In Contacts, find a confirmed @username and send a request. The recipient accepts it in Contacts. Opening this version registers the contact encryption key for existing usernames. Settings → App lock enables a local PIN and optional biometric unlock on supported devices.

## Download 0.4.1

Download the Android APK, desktop client for your platform, or standalone archive node from [GitHub Releases](https://github.com/aegis-messenger/aegis/releases/tag/v0.4.1). The APK supports ARM64 and x86-64. Keep your recovery words when updating. Preview APKs signed by another machine have a different certificate. The iOS device bundle requires signing in Xcode. The macOS app has no Developer ID notarization. Verify a download against `SHA256SUMS`.

**Updates.** In Settings → Updates you can enable daily downloads from GitHub using the configured connection. The client verifies the package SHA-256. Restart on Linux or Windows to activate. Android opens the system installer. On macOS extract and replace the app. iOS requires manual signing. Android 0.1.0 used a temporary CI key. Save your words and sync pending messages before switching keys.

## Install the Linux node

Run this command on a Linux host with Bash, curl, flock, Python 3.10+ with venv and systemd. The installer uses sudo for system installation.

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/aegis-messenger/aegis/v0.4.1/install.sh) --ref v0.4.1
```

The service starts on `127.0.0.1:8787`. Check it with `curl -fsS http://127.0.0.1:8787/info` or `systemctl status aegis-node`. Edit `/etc/default/aegis-node` to configure the listen address, port and peers, then run `sudo systemctl restart aegis-node`. Rerunning the installer retains the ledger and miner key in `/var/lib/aegis-node` and preserves your configuration. To install without a service, append `--standalone "$HOME/aegis-node"`. Use `--ref COMMIT` to install a specific source revision.

To enable daily stable updates for the system service, run `sudo systemctl enable --now aegis-node-update.timer`. Check the result with `journalctl -u aegis-node-update.service`. Disable with `sudo systemctl disable --now aegis-node-update.timer`.

GitHub Actions builds Android APKs, Linux and Windows bundles, a macOS app and an unsigned iOS device app. Apple device distribution requires your own signing credentials. Separate jobs start and check standalone node executables for Linux, Windows and macOS. The Linux job also builds a Python wheel. Open a successful run and download the corresponding artifact. [GitHub Actions](https://github.com/aegis-messenger/aegis/actions/workflows/clients.yml)

## Create or restore an account

Aegis uses Russian on Russian-language devices and English by default on other devices. Use the globe on the welcome screen or **Settings → Language** to switch between English and Russian. Language is also saved in the account’s encrypted settings backup.

1. Choose **Create account**, then save your recovery phrase. Aegis generates 24 random recovery words on your device. Read words 1–12 down the left column and 13–24 down the right. The words are always in English.
2. Write them down or select **Save phrase file** and choose where to save `aegis-recovery.txt`. The text file contains the words in plaintext. Anyone with a copy can read your archived chats and spend your test coins.
3. Select **I saved my words**. Enter the two words requested by number and select **Create account** to finish. You can export your phrase again under **Profile → Recovery phrase**.
4. On another device, select **Restore with words**. Enter the words in order or select **Open phrase file**. The client uses the numbers to reconstruct the phrase and checks its checksum. Recovery uses your saved words. History synchronisation requires a reachable archive node.
5. To move the local database to a newer Aegis build, open **Settings → Export chats** and save the `.aegis` file. On the welcome screen choose **Import chats**, enter the same 24 words, and select the file. The export contains the encrypted client state, MLS database, composer state, device secret and local bot tokens; it does not contain the recovery phrase itself. Keep both the file and the words private.

## Chat and profile

Use the compose button beside search to create a chat. Enter a name or start with `@username` for a direct chat; a direct chat needs no invitation or code. To create a group, paste one signed device invitation for each participant. A blank invitation field creates personal notes. On desktop, the inbox and conversation appear side by side. Folders, reactions, GIFs, voice messages and video notes are available. Publication status shows the block number once confirmed. Account requests from a known @username are accepted in the background, so the first message can be sent without a separate confirmation screen.

To add a friend, open **Contacts → My QR code**. Show it to one person, save the PNG or copy the code. Your friend opens **Add friend by QR**, then takes a photo, opens the image or pastes the code. Aegis shows the address for confirmation. Generate a fresh invitation for each friend. Restoring an account recovers its contacts and history. Add the new device to the MLS chat to send new messages from it.

The **Stickers** button opens a panel beside the composer. Choose one of six Miso stickers or use **From file** to preview and send a PNG or WebP. Custom stickers become static PNGs of up to 160 pixels and 14 KiB. Their encrypted image data is included in the chat archive. Your sent custom stickers become available under **My stickers**.

Open **Profile → Bots** to create a bot. Aegis generates a separate account, publishes a bot profile with its archive key, and shows a token once. Keep the token secret: it can sign as the bot. The bot runs on your server with the [Aegis Bots](https://github.com/aegis-messenger/aegis-bots) Python library and handles text messages. Bot chats need no invitation and have no MLS state. See the bot repository for API documentation and a Docker template.

Open **Profile → Name and @username** to publish a name. Display names can repeat. Optional usernames contain 3–32 letters, digits or underscores and start with a letter. Search ignores case. Publishing and renaming are free. Old names and their wallet addresses stay public in block history. Changing or releasing a username frees it for another account.

Theme, language, blocked accounts, node addresses, SOCKS port, Tor bridge and folders are encrypted for recovery. Offline changes are queued. Check **Settings → Settings backup** for confirmation. Use **Recovery node** to temporarily reach the archive when the normal route is unavailable.

## Personalize Aegis

Open **Settings → Appearance** to change the theme, accent, message text size, compact spacing or emoji motion. Send an emoji from the picker on its own and tap it to replay. System reduced-motion settings take priority. Your choices are included in the encrypted settings backup.

**Settings → Nodes and Tor** shows your manual addresses, discovered nodes and the selected node. The active client downloads the public directory at startup and every 15 minutes using the configured connection. It keeps the last successful list on connection errors. You can refresh manually or turn discovery off. Until an operator submits a public endpoint, enter a reachable node yourself. [Aegis node directory](https://github.com/aegis-messenger/aegis-nodes)

**Settings → Sessions** shows the local device and devices that signed confirmed records for your account, with the most recent block per device. A fresh device appears on other clients after a confirmed archive write and sync. The list records past activity and does not report online presence.

**Profile → Wallet** shows your test balance, address, transfer action and earning rules. Mining an accepted block earns 10,000 coins. Registering a replica costs one coin. A valid storage proof earns one coin per started KiB of the original record. Downloading and verifying media is free.

Open **Profile → Wallet → Link a miner** and copy the setting into `/etc/default/aegis-node`. Run `sudo systemctl restart aegis-node`. For a standalone node, add `--reward-address WALLET_ADDRESS` to its usual launch command. Check `rewardAddress` in `/info`. New block rewards go directly to the account. The local miner key still signs storage proofs and spends its existing balance. Remove the setting and restart to resume local payouts.

## Start a local network

The distribution contains an Android ARM64 APK, a Linux x64 client and a Python node archive. Extract the Linux bundle and run `./aegis`. If the window turns black, try `FLUTTER_LINUX_RENDERER=software ./aegis`. On Linux the client needs a desktop secret store. Voice recording requires pactl, parec and FFmpeg.

Install Python 3.10+ and the node’s requirements. From the project root or extracted node directory, start the first node with a private data directory:

```sh
python3 -m venv .aegis-venv
. .aegis-venv/bin/activate
pip install -r requirements.txt
python -m node --data .aegis-a --port 8787 --mine 2 --peer http://127.0.0.1:8788
```

Start a second archive in another terminal:

```sh
.aegis-venv/bin/python -m node --data .aegis-b --port 8788 --peer http://127.0.0.1:8787 --disk-mb 1024 --upload-mib-hour 256
```

For a physical phone on the same LAN, bind the node with `--listen` using the PC’s LAN address. Enter that address and port in **Settings → Nodes and Tor**. The Android emulator reaches the host through `10.0.2.2`. Set the SOCKS port to 0 for direct connections. A new desktop account can also use `AEGIS_NODE_URL`. Node status is available at `/info`.

To test a wallet transfer, copy the receiving address under **Profile → Wallet** and run:

```sh
.aegis-venv/bin/python -m node.fund --data .aegis-a --amount 5000 RECIPIENT_ADDRESS
```

## Transport, media and test coins

A nonzero SOCKS5 port routes requests through the configured proxy. On mobile, configure a bridge in a separate Tor application. Desktop clients can use an existing SOCKS5 service or launch installed tor and lyrebird with an obfs4 or webtunnel bridge. On Android, enable Background delivery to receive messages after closing the window. Undelivered signed messages remain in the local queue.

Mobile clients can record video notes. Desktop clients attach existing files. The file limit is 16 MiB. Opening media downloads and verifies its encrypted chunks, then makes a decrypted copy available to a player on the device. Confirmed history is recoverable while independent archives still serve it.

Each block holds one transaction, requires eight leading zero bits in its SHA-256 hash and rewards its miner with 10,000 test units. Nodes adopt a validated branch with more accumulated work. Blocks with the version 2 header include profile and archive records at zero cost. Seven-field historical headers retain their original fees when replayed. Start an archive with `--store` and an initial balance to register a replica. Use `--mine-seconds 10` to mine between messages. Each node needs its own data directory and one process per directory. The prototype tests rewards for archival commitments and periodic challenges. Opening media does not create wallet transfers. Coin issuance and benchmark figures do not establish the value or durability of the test network.

## Build and verify

The clients use Flutter 3.50.1. Linux builds require clang, CMake, Ninja, pkg-config, GTK 3 and libsecret development files. Android builds use the Android SDK and a JDK. Use Xcode for iOS/macOS or Visual Studio C++ for Windows. The public Android APK is signed with the Aegis release key. Android artifacts produced by ordinary CI runs use a development signature. iOS distribution requires signing.

```sh
python -m unittest discover -s tests -v
cd app
flutter pub get --enforce-lockfile
flutter test
dart run tool/check_network.dart
flutter build linux
flutter build apk --target-platform android-arm64
```

The network test runs two archive processes and exercises MLS messaging, phrase recovery, media verification, zero-balance profile updates and media delivery, membership changes and chain rollback. Public metadata includes transaction timing, size and wallet addresses. The recovery phrase controls separate archive and wallet keys. Copies of published ciphertext remain in other archives. The consensus, rewards and recovery protocol have not undergone an independent security audit.
