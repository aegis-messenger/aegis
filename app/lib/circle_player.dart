import 'l10n.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

class CirclePlayer extends StatefulWidget {
  final File file;
  const CirclePlayer(this.file, {super.key});
  @override
  State<CirclePlayer> createState() => _CirclePlayerState();
}

class _CirclePlayerState extends State<CirclePlayer> {
  late final player = VideoPlayerController.file(widget.file);
  late final ready = player.initialize().then((_) async {
    await player.setLooping(true);
    await player.play();
  });
  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    content: FutureBuilder<void>(
      future: ready,
      builder: (ctx, s) {
        if (s.hasError) {
          return Text(
            context.tr('Could not play video: {error}', {'error': s.error}),
          );
        }
        if (s.connectionState != ConnectionState.done) {
          return const SizedBox(
            height: 180,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return AspectRatio(
          aspectRatio: 1,
          child: ClipOval(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: player.value.size.width,
                height: player.value.size.height,
                child: VideoPlayer(player),
              ),
            ),
          ),
        );
      },
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Close')),
      ),
    ],
  );
}
