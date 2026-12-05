import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'l10n.dart';

class InlineVideo extends StatefulWidget {
  final bool circle;
  final Future<Uint8List> Function() read;
  const InlineVideo({super.key, required this.circle, required this.read});
  @override
  State<InlineVideo> createState() => _InlineVideoState();
}

class _InlineVideoState extends State<InlineVideo> {
  static _InlineVideoState? active;
  VideoPlayerController? player;
  Directory? scratch;
  bool loading = false, failed = false;
  int generation = 0;

  Future<void> stop() async {
    generation++;
    final old = player, dir = scratch;
    player = null;
    scratch = null;
    loading = false;
    if (active == this) active = null;
    if (mounted) setState(() {});
    await old?.dispose();
    if (dir != null && await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> toggle() async {
    if (loading) return;
    final p = player;
    if (p != null) {
      if (p.value.isPlaying) {
        await p.pause();
      } else {
        if (p.value.isCompleted) await p.seekTo(Duration.zero);
        await p.play();
      }
      return;
    }
    final previous = active;
    final attempt = ++generation;
    active = this;
    setState(() {
      loading = true;
      failed = false;
    });
    Directory? dir;
    VideoPlayerController? newPlayer;
    try {
      if (previous != null && previous != this) await previous.stop();
      final bytes = await widget.read();
      if (!mounted || attempt != generation) return;
      dir = await (await getTemporaryDirectory()).createTemp('aegis-play-');
      final file = await File('${dir.path}/clip.mp4').writeAsBytes(bytes);
      newPlayer = VideoPlayerController.file(file);
      await newPlayer.initialize();
      if (!mounted || attempt != generation) return;
      await newPlayer.setLooping(widget.circle);
      await newPlayer.play();
      if (!mounted || attempt != generation) return;
      player = newPlayer;
      scratch = dir;
      newPlayer = null;
      dir = null;
    } catch (_) {
      if (mounted && attempt == generation) failed = true;
    } finally {
      await newPlayer?.dispose();
      if (dir != null && await dir.exists()) await dir.delete(recursive: true);
      if (mounted && attempt == generation) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    generation++;
    if (active == this) active = null;
    final p = player, dir = scratch;
    unawaited(
      Future<void>(() async {
        await p?.dispose();
        if (dir != null && await dir.exists()) {
          await dir.delete(recursive: true);
        }
      }),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = player;
    final scheme = Theme.of(context).colorScheme;
    Widget surface(bool playing) => Semantics(
      button: true,
      label: context.tr(
        failed
            ? 'Try again'
            : widget.circle
            ? 'Video note'
            : 'Video',
      ),
      child: GestureDetector(
        onTap: toggle,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.circle ? 150 : 12),
          child: ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: Stack(
              alignment: Alignment.center,
              fit: StackFit.expand,
              children: [
                if (p != null)
                  FittedBox(
                    fit: widget.circle ? BoxFit.cover : BoxFit.contain,
                    child: SizedBox(
                      width: p.value.size.width,
                      height: p.value.size.height,
                      child: VideoPlayer(p),
                    ),
                  ),
                if (!playing)
                  Center(
                    child: loading
                        ? const CircularProgressIndicator()
                        : Icon(
                            failed ? Icons.refresh : Icons.play_circle_fill,
                            size: 44,
                            color: scheme.primary,
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      width: widget.circle ? 176 : 260,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: widget.circle ? 1 : p?.value.aspectRatio ?? 16 / 9,
            child: p == null
                ? surface(false)
                : ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: p,
                    builder: (_, v, _) => surface(v.isPlaying),
                  ),
          ),
          if (p != null && !widget.circle)
            VideoProgressIndicator(p, allowScrubbing: true),
        ],
      ),
    );
  }
}
