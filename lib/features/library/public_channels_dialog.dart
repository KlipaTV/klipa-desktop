import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../app/desktop_l10n.dart';
import '../../data/klipa_api.dart';

class PublicChannelSet {
  const PublicChannelSet({
    required this.code,
    required this.name,
    required this.regions,
    required this.channels,
  });

  final String code;
  final String name;
  final List<String> regions;
  final int channels;

  Uri get playlistUri => Uri.https(
    klipaApiHost,
    '/tools/api/public-channels.m3u',
    {'country': code},
  );
}

List<PublicChannelSet> parsePublicChannelIndex(Object? decoded) {
  if (decoded is! Map) return const [];
  final raw = decoded['sets'];
  if (raw is! List) return const [];
  final codeRe = RegExp(r'^(?:[a-z]{2}|int)$');
  final regionRe = RegExp(r'^[A-Z]{2}$');
  final seen = <String>{};
  final out = <PublicChannelSet>[];
  for (final item in raw.take(64)) {
    if (item is! Map) continue;
    final code = item['code'];
    final name = item['name'];
    final regions = item['regions'];
    final channels = item['channels'];
    if (code is! String || !codeRe.hasMatch(code) || !seen.add(code)) continue;
    if (name is! String) continue;
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 40) continue;
    if (channels is! int || channels < 1) continue;
    out.add(
      PublicChannelSet(
        code: code,
        name: trimmed,
        regions: [
          if (regions is List)
            for (final r in regions)
              if (r is String && regionRe.hasMatch(r)) r,
        ],
        channels: channels,
      ),
    );
  }
  return out;
}

Future<List<PublicChannelSet>> fetchPublicChannelSets() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final req = await client.getUrl(
      Uri.https(klipaApiHost, '/tools/api/public-channels'),
    );
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode != HttpStatus.ok) {
      throw const HttpException('Public channels index unavailable');
    }
    final bytes = await resp.fold<List<int>>(<int>[], (acc, chunk) {
      if (acc.length + chunk.length > 512 * 1024) {
        throw const FormatException('Index too large');
      }
      return acc..addAll(chunk);
    });
    final sets = parsePublicChannelIndex(jsonDecode(utf8.decode(bytes)));
    if (sets.isEmpty) throw const FormatException('Empty index');
    return sets;
  } finally {
    client.close(force: true);
  }
}

/// Opt-in public broadcaster picker for desktop users without a list yet.
/// Performs zero network I/O until opened explicitly by the user.
Future<String?> showPublicChannelsDialog(
  BuildContext context, {
  Future<List<PublicChannelSet>> Function()? loader,
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _PublicChannelsDialog(loader: loader ?? fetchPublicChannelSets),
);

class _PublicChannelsDialog extends ConsumerStatefulWidget {
  const _PublicChannelsDialog({required this.loader});

  final Future<List<PublicChannelSet>> Function() loader;

  @override
  ConsumerState<_PublicChannelsDialog> createState() =>
      _PublicChannelsDialogState();
}

class _PublicChannelsDialogState extends ConsumerState<_PublicChannelsDialog> {
  late Future<List<PublicChannelSet>> _future;
  String? _selectedCode;

  @override
  void initState() {
    super.initState();
    _future = widget.loader();
  }

  void _retry() {
    setState(() {
      _future = widget.loader();
    });
  }

  String _initialCode(List<PublicChannelSet> sets) {
    final region = PlatformDispatcher.instance.locale.countryCode
        ?.toUpperCase();
    if (region != null) {
      for (final s in sets) {
        if (s.regions.contains(region)) return s.code;
      }
    }
    for (final s in sets) {
      if (s.code == 'int') return s.code;
    }
    return sets.first.code;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = DesktopStrings.of(ref);
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.public_rounded, size: 22),
          const SizedBox(width: 10),
          Text(l10n.publicChannels),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: FutureBuilder<List<PublicChannelSet>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: DesktopTallyLoader(size: 24)),
              );
            }
            if (snapshot.hasError || !snapshot.hasData) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.publicChannelsUnavailable,
                    style: const TextStyle(color: KlipaColors.foregroundMuted),
                  ),
                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _retry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(l10n.tryAgain),
                    ),
                  ),
                ],
              );
            }
            final sets = snapshot.data!;
            final selected = _selectedCode ?? _initialCode(sets);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.publicChannelsBody,
                  style: const TextStyle(
                    color: KlipaColors.foregroundMuted,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: sets.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final set = sets[index];
                      final isSelected = set.code == selected;
                      return Material(
                        color: isSelected
                            ? KlipaColors.tallySoft
                            : KlipaColors.inkSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            KlipaRadius.control,
                          ),
                          side: BorderSide(
                            color: isSelected
                                ? KlipaColors.tally
                                : KlipaColors.borderStrong,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey('public-set-${set.code}'),
                          onTap: () => setState(() => _selectedCode = set.code),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  isSelected
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_off_rounded,
                                  size: 18,
                                  color: isSelected
                                      ? KlipaColors.tally
                                      : KlipaColors.foregroundDim,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    set.name,
                                    style: const TextStyle(
                                      color: KlipaColors.foreground,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${set.channels}',
                                  style: const TextStyle(
                                    color: KlipaColors.foregroundDim,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FutureBuilder<List<PublicChannelSet>>(
          future: _future,
          builder: (context, snapshot) {
            final sets = snapshot.data;
            final enabled = sets != null && sets.isNotEmpty;
            return FilledButton(
              key: const Key('confirm-public-channels'),
              onPressed: enabled
                  ? () {
                      final code = _selectedCode ?? _initialCode(sets);
                      final chosen = sets.firstWhere((s) => s.code == code);
                      Navigator.pop(context, chosen.playlistUri.toString());
                    }
                  : null,
              child: Text(l10n.importAction),
            );
          },
        ),
      ],
    );
  }
}
