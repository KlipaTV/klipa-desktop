import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../app/desktop_l10n.dart';
import '../../domain/programme.dart';

bool shouldShowPlaybackControls({
  required bool requestedVisible,
  required bool playing,
  required bool buffering,
  required bool opening,
  required bool hasError,
}) => requestedVisible || !playing || buffering || opening || hasError;

class PlaybackControlBar extends StatelessWidget {
  const PlaybackControlBar({
    required this.channelName,
    required this.playing,
    required this.buffering,
    required this.muted,
    required this.volume,
    required this.fit,
    required this.fullscreen,
    required this.onPlayPause,
    required this.onMute,
    required this.onVolumeChanged,
    required this.onFitChanged,
    required this.onFullscreenChanged,
    this.onPreviousChannel,
    this.onNextChannel,
    this.sidebarHidden = false,
    this.onToggleSidebar,
    this.reconnecting = false,
    this.showStatus = true,
    this.programme,
    super.key,
  });

  final String channelName;

  /// What is on the channel now, when the guide knows.
  final Programme? programme;
  final bool playing;
  final bool buffering;
  final bool muted;
  final double volume;
  final BoxFit fit;
  final bool fullscreen;
  final VoidCallback? onPlayPause;
  final VoidCallback? onMute;
  final ValueChanged<double>? onVolumeChanged;
  final VoidCallback onFitChanged;
  final VoidCallback onFullscreenChanged;
  final VoidCallback? onPreviousChannel;
  final VoidCallback? onNextChannel;
  final bool sidebarHidden;
  final VoidCallback? onToggleSidebar;

  /// The channel stopped after it played and is being reopened.
  final bool reconnecting;

  /// False while the channel opens or an error covers the picture: both say so
  /// themselves, and the bar must not claim that the channel is live.
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    final waiting = buffering || reconnecting;
    final status = reconnecting
        ? strings.reconnecting
        : buffering
        ? strings.tr('Buffering…')
        : strings.liveBadge;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.86)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 48, 16, 12),
        child: Row(
          children: [
            if (onPreviousChannel case final onPrevious?)
              _ControlButton(
                key: const Key('control-prev-channel'),
                icon: Icons.skip_previous_rounded,
                tooltip: strings.previousChannel,
                onPressed: onPrevious,
              ),
            _ControlButton(
              icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              tooltip: strings.tr(playing ? 'Pause' : 'Play'),
              size: 26,
              onPressed: onPlayPause,
            ),
            if (onNextChannel case final onNext?)
              _ControlButton(
                key: const Key('control-next-channel'),
                icon: Icons.skip_next_rounded,
                tooltip: strings.nextChannel,
                onPressed: onNext,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    channelName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: KlipaColors.foreground,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (showStatus) ...[
                        LiveDot(
                          color: waiting
                              ? KlipaColors.warning
                              : KlipaColors.live,
                        ),
                        const SizedBox(width: 6),
                        Text(status, style: _detail),
                      ],
                      if (programme case final programme?) ...[
                        if (showStatus) const SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            '${programme.title} · ${programme.localHours}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _detail,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (!fullscreen && onToggleSidebar != null)
              _ControlButton(
                key: const Key('control-toggle-sidebar'),
                icon: sidebarHidden
                    ? Icons.view_sidebar_outlined
                    : Icons.view_sidebar_rounded,
                tooltip: sidebarHidden
                    ? strings.showSidebar
                    : strings.hideSidebar,
                onPressed: onToggleSidebar,
              ),
            _ControlButton(
              icon: Icons.aspect_ratio_rounded,
              tooltip: strings.tr(
                fit == BoxFit.contain ? 'Fill video' : 'Fit video',
              ),
              onPressed: onFitChanged,
            ),
            _ControlButton(
              icon: muted || volume == 0
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              tooltip: strings.tr(muted ? 'Unmute' : 'Mute'),
              onPressed: onMute,
            ),
            // A slider grows to any height it is given.
            SizedBox(
              width: 104,
              height: 40,
              child: Slider(
                value: volume.clamp(0, 100),
                max: 100,
                divisions: 20,
                label: '${volume.round()}%',
                onChanged: onVolumeChanged,
                semanticFormatterCallback: (value) =>
                    strings.tr('Volume {n}%', {'n': value.round()}),
              ),
            ),
            _ControlButton(
              icon: fullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              tooltip: strings.tr(
                fullscreen ? 'Exit full screen' : 'Enter full screen',
              ),
              onPressed: onFullscreenChanged,
            ),
          ],
        ),
      ),
    );
  }

  static const _detail = TextStyle(color: Color(0xFFD0CFCB), fontSize: 12.5);
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 21,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    color: KlipaColors.foreground,
    icon: Icon(icon, size: size),
  );
}
