import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';

import '../core/network/bounded_http_client.dart';
import '../domain/channel.dart';
import '../domain/playlist_source.dart';
import 'm3u_parser.dart';
import 'xtream_client.dart';

class PlaylistImportResult {
  const PlaylistImportResult({
    required this.source,
    required this.channels,
    required this.warnings,
  });

  final PlaylistSource source;
  final List<Channel> channels;
  final List<String> warnings;
}

class PlaylistImportService {
  PlaylistImportService({
    BoundedHttpClient? httpClient,
    M3uParser parser = const M3uParser(),
  }) : _httpClient = httpClient ?? BoundedHttpClient(),
       _xtreamClient = XtreamClient(httpClient: httpClient),
       _parser = parser;

  final BoundedHttpClient _httpClient;
  final XtreamClient _xtreamClient;
  final M3uParser _parser;

  Future<PlaylistImportResult> fromUrl(
    Uri uri, {
    required bool allowPrivateNetwork,
  }) async {
    final bytes = await _httpClient.getPlaylist(
      uri,
      allowPrivateNetwork: allowPrivateNetwork,
    );
    return _finish(
      bytes,
      name: uri.host,
      kind: PlaylistSourceKind.remoteUrl,
      location: uri.toString(),
      allowPrivateNetwork: allowPrivateNetwork,
    );
  }

  Future<PlaylistImportResult?> fromFilePicker() async {
    if (!Platform.isWindows && !Platform.isLinux) {
      throw const PlaylistFormatException(
        'Local file selection requires Windows or Linux.',
      );
    }
    const playlistType = XTypeGroup(
      label: 'M3U playlists',
      extensions: ['m3u', 'm3u8'],
    );
    final selection = await openFile(acceptedTypeGroups: const [playlistType]);
    if (selection == null) return null;

    return _fromFile(File(selection.path));
  }

  /// Sentinel location for local-file sources synced from another device so
  /// desktop never opens an untrusted remote filesystem or UNC path on refresh.
  static const String syncedLocalFileSentinel = 'synced:local-file';

  Future<PlaylistImportResult> refresh(
    PlaylistSource source, {
    String? username,
    String? password,
    Iterable<Channel> existingChannels = const [],
  }) async {
    switch (source.kind) {
      case PlaylistSourceKind.remoteUrl:
        final uri = Uri.tryParse(source.location);
        if (uri == null) {
          throw const PlaylistFormatException(
            'The saved playlist address is invalid. Re-add this source.',
          );
        }
        final bytes = await _httpClient.getPlaylist(
          uri,
          allowPrivateNetwork: source.allowsPrivateNetwork,
        );
        final refreshed = await _finish(
          bytes,
          name: source.name,
          kind: source.kind,
          location: source.location,
          allowPrivateNetwork: source.allowsPrivateNetwork,
          sourceId: source.id,
          importedAt: source.importedAt,
        );
        return _preserveExistingChannelIds(
          refreshed,
          existingChannels: existingChannels,
        );
      case PlaylistSourceKind.localFile:
        if (source.location == syncedLocalFileSentinel) {
          throw const PlaylistFormatException(
            'This local playlist was synced from another device. Open the '
            'file on this desktop to refresh it.',
          );
        }
        if (source.location.startsWith(r'\\') ||
            source.location.startsWith('//')) {
          throw const PlaylistFormatException(
            'Network share paths are not supported for local playlists.',
          );
        }
        final refreshed = await _fromFile(
          File(source.location),
          existingSource: source,
        );
        return _preserveExistingChannelIds(
          refreshed,
          existingChannels: existingChannels,
        );
      case PlaylistSourceKind.xtream:
        if (username == null || password == null) {
          throw const XtreamException(
            'The saved Xtream login is incomplete. Re-add this source.',
          );
        }
        final server = Uri.tryParse(source.location);
        if (server == null) {
          throw const XtreamException(
            'The saved Xtream server address is invalid. Re-add this source.',
          );
        }
        final imported = await fromXtream(
          server: server,
          username: username,
          password: password,
          allowPrivateNetwork: source.allowsPrivateNetwork,
        );
        return _rebindToExistingSource(
          imported,
          source,
          existingChannels: existingChannels,
        );
    }
  }

  Future<PlaylistImportResult> _fromFile(
    File file, {
    PlaylistSource? existingSource,
  }) async {
    final length = await file.length();
    if (length > M3uParser.maxBytes) {
      throw const PlaylistFormatException(
        'The playlist exceeds the 25 MiB limit.',
      );
    }
    final bytes = await file.readAsBytes();
    final name = file.uri.pathSegments.isEmpty
        ? 'Local playlist'
        : file.uri.pathSegments.last;
    return _finish(
      bytes,
      name: existingSource?.name ?? name,
      kind: PlaylistSourceKind.localFile,
      location: file.path,
      allowPrivateNetwork: false,
      sourceId: existingSource?.id,
      importedAt: existingSource?.importedAt,
    );
  }

  Future<PlaylistImportResult> fromXtream({
    required Uri server,
    required String username,
    required String password,
    required bool allowPrivateNetwork,
  }) async {
    final result = await _xtreamClient.loadLiveChannels(
      server: server,
      username: username,
      password: password,
      allowPrivateNetwork: allowPrivateNetwork,
    );
    final compatible = await _applyXtreamPlaylistCompatibility(
      result,
      username: username,
      password: password,
      allowPrivateNetwork: allowPrivateNetwork,
    );
    return PlaylistImportResult(
      source: PlaylistSource(
        id: result.sourceId,
        name: result.server.host,
        kind: PlaylistSourceKind.xtream,
        location: result.server.origin,
        allowsPrivateNetwork: allowPrivateNetwork,
        importedAt: DateTime.now().toUtc(),
      ),
      channels: compatible.channels,
      warnings: compatible.warnings,
    );
  }

  Future<_CompatibleXtreamChannels> _applyXtreamPlaylistCompatibility(
    XtreamImportData result, {
    required String username,
    required String password,
    required bool allowPrivateNetwork,
  }) async {
    try {
      final playlistUri = result.server.replace(
        path: '/get.php',
        queryParameters: {
          'username': username,
          'password': password,
          'type': 'm3u_plus',
          'output': 'mpegts',
        },
      );
      final bytes = await _httpClient.getPlaylist(
        playlistUri,
        allowPrivateNetwork: allowPrivateNetwork,
      );
      final parsed = await _parse(
        bytes,
        sourceId: result.sourceId,
        allowPrivateNetwork: allowPrivateNetwork,
      );
      final compatibleByStreamId = <String, Channel>{};
      for (final channel in parsed.channels) {
        final streamId = _streamId(channel.streamUri);
        if (streamId != null) compatibleByStreamId[streamId] = channel;
      }

      var replacements = 0;
      final channels = result.channels
          .map((channel) {
            final streamId = _streamId(channel.streamUri);
            final compatible = streamId == null
                ? null
                : compatibleByStreamId[streamId];
            if (compatible == null) return channel;
            replacements++;
            return Channel(
              id: channel.id,
              name: channel.name,
              streamUri: compatible.streamUri,
              sourceId: channel.sourceId,
              allowsPrivateNetwork: channel.allowsPrivateNetwork,
              guideId: channel.guideId ?? compatible.guideId,
              group: channel.group,
              logoUri: channel.logoUri ?? compatible.logoUri,
              httpHeaders: compatible.httpHeaders,
            );
          })
          .toList(growable: false);
      if (replacements == 0) {
        return _CompatibleXtreamChannels(
          channels: result.channels,
          warnings: [
            ...result.warnings,
            'Provider playlist compatibility data did not match the live catalog.',
          ],
        );
      }
      return _CompatibleXtreamChannels(
        channels: List.unmodifiable(channels),
        warnings: result.warnings,
      );
    } on PlaylistDownloadException {
      return _compatibilityUnavailable(result);
    } on PlaylistFormatException {
      return _compatibilityUnavailable(result);
    }
  }

  _CompatibleXtreamChannels _compatibilityUnavailable(
    XtreamImportData result,
  ) => _CompatibleXtreamChannels(
    channels: result.channels,
    warnings: [
      ...result.warnings,
      'Provider playlist compatibility data was unavailable.',
    ],
  );

  String? _streamId(Uri uri) {
    if (uri.pathSegments.isEmpty) return null;
    final last = uri.pathSegments.last;
    final match = RegExp(r'^(\d+)(?:\.[A-Za-z0-9]{1,8})?$').firstMatch(last);
    return match?.group(1);
  }

  Future<PlaylistImportResult> _finish(
    Uint8List bytes, {
    required String name,
    required PlaylistSourceKind kind,
    required String location,
    required bool allowPrivateNetwork,
    String? sourceId,
    DateTime? importedAt,
  }) async {
    final resolvedSourceId =
        sourceId ??
        sha256
            .convert(utf8.encode('source\u0000${kind.name}\u0000$location'))
            .toString();
    final parsed = await _parse(
      bytes,
      sourceId: resolvedSourceId,
      allowPrivateNetwork: allowPrivateNetwork,
    );
    return PlaylistImportResult(
      source: PlaylistSource(
        id: resolvedSourceId,
        name: name,
        kind: kind,
        location: location,
        allowsPrivateNetwork: allowPrivateNetwork,
        importedAt: importedAt ?? DateTime.now().toUtc(),
      ),
      channels: parsed.channels,
      warnings: parsed.warnings,
    );
  }

  Future<PlaylistImportResult> _preserveExistingChannelIds(
    PlaylistImportResult result, {
    required Iterable<Channel> existingChannels,
  }) {
    final existingList = existingChannels.toList(growable: false);
    if (existingList.isEmpty) return Future<PlaylistImportResult>.value(result);
    return Isolate.run(() => _reconcileM3uChannelIds(result, existingList));
  }

  static PlaylistImportResult _reconcileM3uChannelIds(
    PlaylistImportResult result,
    List<Channel> existingChannels,
  ) {
    final existingForSource = [
      for (final existing in existingChannels)
        if (existing.sourceId == result.source.id) existing,
    ];
    if (existingForSource.isEmpty) return result;

    // Pass 1: Match exact (streamUri, name) pairs first, matching M3uParser's
    // identity key so shared-URL aliases cannot steal an existing channel's ID.
    final existingByUriAndName = <String, List<String>>{};
    final existingByUri = <String, List<String>>{};
    for (final existing in existingForSource) {
      final uriKey = existing.streamUri.toString();
      final exactKey = '$uriKey\u0000${existing.name}';
      existingByUriAndName
          .putIfAbsent(exactKey, () => <String>[])
          .add(existing.id);
      existingByUri.putIfAbsent(uriKey, () => <String>[]).add(existing.id);
    }

    final resultUriCounts = <String, int>{};
    for (final channel in result.channels) {
      final uriKey = channel.streamUri.toString();
      resultUriCounts[uriKey] = (resultUriCounts[uriKey] ?? 0) + 1;
    }

    final usedIds = <String>{};
    final assignedIds = List<String?>.filled(result.channels.length, null);
    final exactCursorByKey = <String, int>{};

    for (var i = 0; i < result.channels.length; i++) {
      final channel = result.channels[i];
      final exactKey = '${channel.streamUri}\u0000${channel.name}';
      final candidates = existingByUriAndName[exactKey];
      if (candidates == null) continue;
      var cursor = exactCursorByKey[exactKey] ?? 0;
      while (cursor < candidates.length) {
        final candidate = candidates[cursor++];
        if (usedIds.add(candidate)) {
          assignedIds[i] = candidate;
          break;
        }
      }
      exactCursorByKey[exactKey] = cursor;
    }

    // Pass 2: For unmatched channels whose streamUri is unambiguous on both
    // sides (unique in existingChannels and unique in refreshed channels),
    // preserve the existing ID across a channel rename.
    for (var i = 0; i < result.channels.length; i++) {
      if (assignedIds[i] != null) continue;
      final channel = result.channels[i];
      final uriKey = channel.streamUri.toString();
      if (resultUriCounts[uriKey] != 1) continue;
      final candidates = existingByUri[uriKey];
      if (candidates == null || candidates.length != 1) continue;
      final candidate = candidates.single;
      if (usedIds.add(candidate)) {
        assignedIds[i] = candidate;
      }
    }

    // Pass 3: Assign remaining channels their parsed ID unless it collides with
    // an already-used ID (in which case disambiguate in O(1) amortized time so
    // repeated identical entries never stall or collapse onto one primary key).
    final nextSuffixByKey = <String, int>{};
    final channels = <Channel>[];
    for (var i = 0; i < result.channels.length; i++) {
      final channel = result.channels[i];
      var resolvedId = assignedIds[i];
      if (resolvedId == null) {
        if (usedIds.add(channel.id)) {
          resolvedId = channel.id;
        } else {
          resolvedId = _disambiguateChannelId(
            result.source.id,
            channel,
            usedIds,
            nextSuffixByKey,
          );
        }
      }
      if (resolvedId == channel.id) {
        channels.add(channel);
      } else {
        channels.add(
          Channel(
            id: resolvedId,
            name: channel.name,
            streamUri: channel.streamUri,
            sourceId: channel.sourceId,
            allowsPrivateNetwork: channel.allowsPrivateNetwork,
            guideId: channel.guideId,
            group: channel.group,
            logoUri: channel.logoUri,
            httpHeaders: channel.httpHeaders,
          ),
        );
      }
    }

    return PlaylistImportResult(
      source: result.source,
      channels: List.unmodifiable(channels),
      warnings: result.warnings,
    );
  }

  static String _disambiguateChannelId(
    String sourceId,
    Channel channel,
    Set<String> usedIds,
    Map<String, int> nextSuffixByKey,
  ) {
    final baseKey = '$sourceId\u0000${channel.streamUri}\u0000${channel.name}';
    var suffix = nextSuffixByKey[baseKey] ?? 1;
    while (true) {
      final candidate = sha256
          .convert(utf8.encode('$baseKey\u0000$suffix'))
          .toString();
      suffix++;
      if (usedIds.add(candidate)) {
        nextSuffixByKey[baseKey] = suffix;
        return candidate;
      }
    }
  }

  Future<PlaylistImportResult> _rebindToExistingSource(
    PlaylistImportResult result,
    PlaylistSource existing, {
    Iterable<Channel> existingChannels = const [],
  }) {
    final existingList = existingChannels.toList(growable: false);
    return Isolate.run(
      () => _reconcileXtreamChannelIds(result, existing, existingList),
    );
  }

  static PlaylistImportResult _reconcileXtreamChannelIds(
    PlaylistImportResult result,
    PlaylistSource existing,
    List<Channel> existingChannels,
  ) {
    final livePrefix = '${existing.id}:live:';
    final existingIdByStreamId = <String, String>{};
    final existingIdByUri = <String, String>{};
    var usesLivePrefixConvention = false;

    for (final channel in existingChannels) {
      if (channel.sourceId != existing.id) continue;
      if (channel.id.startsWith(livePrefix)) {
        usesLivePrefixConvention = true;
        final suffix = channel.id.substring(livePrefix.length);
        if (RegExp(r'^\d+$').hasMatch(suffix)) {
          existingIdByStreamId.putIfAbsent(suffix, () => channel.id);
        }
      }
      final streamId = _streamIdStatic(channel.streamUri);
      if (streamId != null) {
        existingIdByStreamId.putIfAbsent(streamId, () => channel.id);
      }
      existingIdByUri.putIfAbsent(
        channel.streamUri.toString(),
        () => channel.id,
      );
    }

    final usedIds = <String>{};
    final nextSuffixByKey = <String, int>{};
    final sameSourceId = result.source.id == existing.id;
    final channels = result.channels
        .map((channel) {
          final streamId = _streamIdStatic(channel.streamUri);
          String? resolvedId;
          final byStream = streamId == null
              ? null
              : existingIdByStreamId[streamId];
          if (byStream != null && usedIds.add(byStream)) {
            resolvedId = byStream;
          } else {
            final byUri = existingIdByUri[channel.streamUri.toString()];
            if (byUri != null && usedIds.add(byUri)) {
              resolvedId = byUri;
            } else if (usesLivePrefixConvention && streamId != null) {
              final prefixed = '$livePrefix$streamId';
              if (usedIds.add(prefixed)) resolvedId = prefixed;
            }
          }
          if (resolvedId == null) {
            final fallback = sameSourceId
                ? channel.id
                : _reboundChannelIdStatic(existing.id, channel);
            resolvedId = usedIds.add(fallback)
                ? fallback
                : _disambiguateChannelId(
                    existing.id,
                    channel,
                    usedIds,
                    nextSuffixByKey,
                  );
          }
          return Channel(
            id: resolvedId,
            name: channel.name,
            streamUri: channel.streamUri,
            sourceId: existing.id,
            allowsPrivateNetwork: existing.allowsPrivateNetwork,
            guideId: channel.guideId,
            group: channel.group,
            logoUri: channel.logoUri,
            httpHeaders: channel.httpHeaders,
          );
        })
        .toList(growable: false);

    return PlaylistImportResult(
      source: PlaylistSource(
        id: existing.id,
        name: existing.name,
        kind: existing.kind,
        location: existing.location,
        allowsPrivateNetwork: existing.allowsPrivateNetwork,
        importedAt: existing.importedAt,
      ),
      channels: List.unmodifiable(channels),
      warnings: result.warnings,
    );
  }

  static String? _streamIdStatic(Uri uri) {
    if (uri.pathSegments.isEmpty) return null;
    final last = uri.pathSegments.last;
    final match = RegExp(r'^(\d+)(?:\.[A-Za-z0-9]{1,8})?$').firstMatch(last);
    return match?.group(1);
  }

  static String _reboundChannelIdStatic(String sourceId, Channel channel) {
    final streamId = _streamIdStatic(channel.streamUri);
    final identity = streamId ?? '${channel.streamUri}\u0000${channel.name}';
    return sha256.convert(utf8.encode('$sourceId\u0000$identity')).toString();
  }

  Future<M3uParseResult> _parse(
    Uint8List bytes, {
    required String sourceId,
    required bool allowPrivateNetwork,
  }) {
    final parser = _parser;
    return Isolate.run(
      () => parser.parse(
        bytes,
        sourceId: sourceId,
        allowPrivateNetwork: allowPrivateNetwork,
      ),
    );
  }
}

class _CompatibleXtreamChannels {
  const _CompatibleXtreamChannels({
    required this.channels,
    required this.warnings,
  });

  final List<Channel> channels;
  final List<String> warnings;
}
