import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../app/channel_logo.dart';
import '../../app/desktop_l10n.dart';
import '../../app/remote_artwork.dart';
import '../../domain/channel.dart';
import '../../domain/channel_schedule.dart';
import '../../domain/programme.dart';

typedef ChannelOnNow = ({Channel channel, ChannelSchedule? schedule});

/// What the player shows before a channel is chosen: the last channel, the
/// favorites and what is on them, or one line when there is neither.
class IdleStage extends StatelessWidget {
  const IdleStage({
    this.resume,
    this.onResume,
    this.favorites = const [],
    this.onSelectChannel,
    super.key,
  });

  final ChannelOnNow? resume;
  final VoidCallback? onResume;
  final List<ChannelOnNow> favorites;
  final ValueChanged<Channel>? onSelectChannel;

  @override
  Widget build(BuildContext context) {
    final resume = this.resume;
    final onSelectChannel = this.onSelectChannel;
    final showFavorites = favorites.isNotEmpty && onSelectChannel != null;
    return ColoredBox(
      color: KlipaColors.ink,
      child: Column(
        children: [
          Expanded(
            child: resume == null && !showFavorites
                ? Center(
                    child: Text(
                      context.strings.chooseChannel,
                      style: const TextStyle(
                        color: KlipaColors.foregroundMuted,
                        fontSize: 15,
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 920),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (resume != null)
                              _ResumeCard(item: resume, onResume: onResume),
                            if (resume != null && showFavorites)
                              const SizedBox(height: 28),
                            if (showFavorites)
                              _Favorites(
                                items: favorites,
                                onSelectChannel: onSelectChannel,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
          const _Shortcuts(),
        ],
      ),
    );
  }
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard({required this.item, required this.onResume});

  final ChannelOnNow item;
  final VoidCallback? onResume;

  @override
  Widget build(BuildContext context) {
    final (:channel, :schedule) = item;
    final programme = schedule?.current;
    final artwork = Uri.tryParse(programme?.artworkUrl ?? '');
    return LayoutBuilder(
      builder: (context, constraints) {
        final logo = ChannelLogo(channel: channel, size: 72);
        final button = FilledButton.icon(
          key: const Key('resume-last-channel'),
          onPressed: onResume,
          icon: const Icon(Icons.play_arrow_rounded, size: 20),
          label: Text(context.strings.watchNow),
        );
        final wide = constraints.maxWidth >= 560;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: KlipaColors.inkRaised,
            borderRadius: BorderRadius.circular(KlipaRadius.card),
            border: Border.all(color: KlipaColors.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                if (artwork != null && artwork.hasAuthority && wide)
                  RemoteArtwork(
                    uri: artwork,
                    allowPrivateNetwork: channel.allowsPrivateNetwork,
                    width: 192,
                    fit: BoxFit.cover,
                    fallback: logo,
                    frame: (picture, _) => ClipRRect(
                      borderRadius: BorderRadius.circular(KlipaRadius.control),
                      child: SizedBox(width: 192, height: 108, child: picture),
                    ),
                  )
                else
                  logo,
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.strings.continueWatching,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      if (programme != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          programme.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 8),
                        _Airing(programme: programme),
                      ],
                      if (!wide) ...[const SizedBox(height: 14), button],
                    ],
                  ),
                ),
                if (wide) ...[const SizedBox(width: 20), button],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// `21:00 – 22:30 · 35 min left` over how far the programme has got.
class _Airing extends StatelessWidget {
  const _Airing({required this.programme});

  final Programme programme;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final left = programme.minutesLeftAt(now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            programme.localHours,
            if (left != null) context.strings.minutesLeft(left),
          ].join(' · '),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (programme.progressAt(now) case final progress?) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: progress, minHeight: 3),
        ],
      ],
    );
  }
}

class _Favorites extends StatelessWidget {
  const _Favorites({required this.items, required this.onSelectChannel});

  static const _gap = 12.0;

  final List<ChannelOnNow> items;
  final ValueChanged<Channel> onSelectChannel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        header: true,
        child: Text(
          context.tr('Favorites'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (context, constraints) {
          final columns = (constraints.maxWidth / 260).floor().clamp(1, 3);
          final width = (constraints.maxWidth - _gap * (columns - 1)) / columns;
          return Wrap(
            spacing: _gap,
            runSpacing: _gap,
            children: [
              for (final item in items)
                SizedBox(
                  width: width,
                  child: _FavoriteCard(
                    item: item,
                    onPressed: () => onSelectChannel(item.channel),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

class _FavoriteCard extends StatelessWidget {
  const _FavoriteCard({required this.item, required this.onPressed});

  final ChannelOnNow item;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final (:channel, :schedule) = item;
    final programme = schedule?.current;
    return Material(
      color: KlipaColors.inkRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: KlipaColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('favorite-card-${channel.sourceId}-${channel.id}'),
        onTap: onPressed,
        hoverColor: KlipaColors.inkSurface,
        child: SizedBox(
          height: 72,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                ChannelLogo(channel: channel, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: KlipaColors.foreground,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (programme?.title ?? channel.group
                          case final subtitle?) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      if (programme?.progressAt(DateTime.now())
                          case final progress?) ...[
                        const SizedBox(height: 5),
                        LinearProgressIndicator(value: progress, minHeight: 2),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Shortcuts extends StatelessWidget {
  const _Shortcuts();

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 18,
        runSpacing: 8,
        children: [
          for (final (keys, label) in [
            ('Space', strings.shortcutPlayPause),
            ('F', strings.shortcutFullscreen),
            ('B', strings.shortcutSidebar),
            ('↑ ↓', strings.shortcutZap),
            ('Ctrl F', strings.shortcutSearch),
          ])
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: KlipaColors.borderStrong),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      keys,
                      style: const TextStyle(
                        color: KlipaColors.foregroundMuted,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: KlipaColors.foregroundDim,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
