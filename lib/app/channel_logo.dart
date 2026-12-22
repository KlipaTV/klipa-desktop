import 'package:flutter/material.dart';

import '../domain/channel.dart';
import 'app_theme.dart';
import 'remote_artwork.dart';

/// The channel's logo on a quiet tile, or its initials while there is none.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({required this.channel, required this.size, super.key});

  final Channel channel;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.2),
        child: RemoteArtwork(
          uri: channel.logoUri,
          allowPrivateNetwork: channel.allowsPrivateNetwork,
          width: size,
          fallback: _Initials(name: channel.name, size: size),
          frame: (logo, darkMark) => ColoredBox(
            color: darkMark ? KlipaColors.logoPlate : KlipaColors.inkSurface,
            child: Padding(padding: EdgeInsets.all(size * 0.1), child: logo),
          ),
        ),
      ),
    ),
  );
}

class _Initials extends StatelessWidget {
  const _Initials({required this.name, required this.size});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: KlipaColors.inkSurface,
    child: Center(
      child: Text(
        channelInitials(name),
        maxLines: 1,
        style: TextStyle(
          color: KlipaColors.foregroundMuted,
          fontSize: size * 0.34,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

/// One or two letters that stand for a channel: `World Report` gives `WR`.
String channelInitials(String name) {
  final words = RegExp(
    r'[\p{L}\p{N}]+',
    unicode: true,
  ).allMatches(name).map((match) => match[0]!).toList();
  if (words.isEmpty) return 'TV';
  final letters = words.length == 1
      ? words.first.characters.take(2).toString()
      : words.first.characters.first + words[1].characters.first;
  return letters.toUpperCase();
}
