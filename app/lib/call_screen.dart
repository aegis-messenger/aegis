import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import 'calls.dart';
import 'l10n.dart';

class CallScreen extends StatefulWidget {
  final Calls calls;
  final PeerCall call;
  const CallScreen(this.calls, this.call, {super.key});
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final remote = RTCVideoRenderer(), local = RTCVideoRenderer();
  bool ready = false;
  late final init = Future.wait([remote.initialize(), local.initialize()]);
  @override
  void initState() {
    super.initState();
    init.then((_) {
      if (mounted) setState(() => ready = true);
    });
  }

  @override
  void dispose() {
    init.then((_) async {
      await remote.dispose();
      await local.dispose();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.call, m = widget.calls.m;
    if (ready) {
      if (remote.srcObject != c.remote) remote.srcObject = c.remote;
      if (local.srcObject != c.local) local.srcObject = c.local;
    }
    final group = m.groups[c.chat];
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          if (c.video && ready && c.remote != null)
            Positioned.fill(
              child: RTCVideoView(
                remote,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              ),
            ),
          if (c.video && ready && c.local != null)
            Positioned(
              right: 16,
              top: 16,
              width: 96,
              height: 132,
              child: RTCVideoView(local, mirror: true),
            ),
          Align(
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (c.remote == null || !c.video)
                  const Icon(
                    Icons.account_circle,
                    size: 84,
                    color: Colors.blueGrey,
                  ),
                Text(
                  group == null
                      ? 'Aegis'
                      : m.chatTitle(group, contactLabel: context.tr('Contact')),
                  style: const TextStyle(color: Colors.white, fontSize: 24),
                ),
                Text(
                  context.tr(c.phase),
                  style: const TextStyle(color: Colors.white),
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 36),
              child: Wrap(
                spacing: 16,
                children: [
                  if (c.phase == 'Incoming call')
                    IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.green,
                      ),
                      tooltip: context.tr('Answer'),
                      onPressed: () => widget.calls.accept(c),
                      icon: Icon(c.video ? Icons.videocam : Icons.call),
                    ),
                  if (c.local != null) ...[
                    IconButton.filled(
                      tooltip: context.tr('Microphone'),
                      onPressed: () => setState(() {
                        c.muted = !c.muted;
                        for (final t in c.local!.getAudioTracks()) {
                          t.enabled = !c.muted;
                        }
                      }),
                      icon: Icon(c.muted ? Icons.mic_off : Icons.mic),
                    ),
                    IconButton.filled(
                      tooltip: context.tr('Speaker'),
                      onPressed: () async {
                        await Helper.setSpeakerphoneOn(!c.speaker);
                        if (mounted) setState(() => c.speaker = !c.speaker);
                      },
                      icon: Icon(c.speaker ? Icons.volume_up : Icons.hearing),
                    ),
                    if (c.video)
                      IconButton.filled(
                        tooltip: context.tr('Switch camera'),
                        onPressed: () => Helper.switchCamera(
                          c.local!.getVideoTracks().first,
                        ),
                        icon: const Icon(Icons.cameraswitch),
                      ),
                  ],
                  IconButton.filled(
                    style: IconButton.styleFrom(backgroundColor: Colors.red),
                    tooltip: context.tr('End call'),
                    onPressed: () => widget.calls.finish(c),
                    icon: const Icon(Icons.call_end),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
