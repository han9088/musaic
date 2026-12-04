import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'audius_controller.dart';

String clockTime(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, "0")}';

class PlayerBar extends StatelessWidget {
  const PlayerBar(this.controller, {super.key});
  final AudiusController controller;
  @override
  Widget build(BuildContext context) {
    final track = controller.current;
    if (track == null) return const SizedBox.shrink();
    final player = controller.player;
    return Material(
      color: const Color(0xff242126),
      textStyle: const TextStyle(color: Colors.white),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 10, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        controller.preparingAudio
                            ? '正在载入音频…'
                            : (track.extra['artist'] as String? ?? '未知艺人'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xffdbd7db),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                StreamBuilder<PlayerState>(
                  stream: player.playerStateStream,
                  builder: (context, state) {
                    final playing =
                        state.data?.playing == true &&
                        state.data?.processingState !=
                            ProcessingState.completed;
                    return IconButton(
                      key: const Key('toggle-play'),
                      tooltip: playing ? '暂停' : '播放',
                      color: Colors.white,
                      onPressed: controller.preparingAudio
                          ? null
                          : () => controller.playTrack(track),
                      icon: Icon(
                        playing
                            ? PhosphorIconsRegular.pause
                            : PhosphorIconsRegular.play,
                      ),
                    );
                  },
                ),
                IconButton(
                  key: const Key('stop'),
                  tooltip: '停止播放',
                  color: Colors.white,
                  onPressed: controller.stop,
                  icon: const Icon(PhosphorIconsRegular.x),
                ),
              ],
            ),
            if (!controller.preparingAudio)
              StreamBuilder<Duration>(
                stream: player.positionStream,
                builder: (context, state) {
                  final end = player.duration?.inMilliseconds ?? 0;
                  final pos = (state.data ?? player.position).inMilliseconds
                      .clamp(0, end);
                  return Row(
                    children: [
                      Text(
                        clockTime(pos ~/ 1000),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: pos.toDouble(),
                          max: end > 0 ? end.toDouble() : 1,
                          activeColor: const Color(0xffff90b2),
                          onChanged: end > 0
                              ? (v) => player.seek(
                                  Duration(milliseconds: v.round()),
                                )
                              : null,
                        ),
                      ),
                      Text(
                        clockTime(end ~/ 1000),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
