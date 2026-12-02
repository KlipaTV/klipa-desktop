import '../core/security/network_policy.dart';
import '../domain/channel.dart';
import '../domain/playlist_source.dart';
import 'encrypted_library_database.dart';
import 'library_store.dart';
import 'playlist_import_service.dart';

class ConnectExtractedLibrary {
  const ConnectExtractedLibrary({
    required this.sources,
    this.omittedSourceIds = const {},
    this.omittedChannelCount = 0,
  });

  final List<ConnectStoredSource> sources;
  final Set<String> omittedSourceIds;
  final int omittedChannelCount;
}

class ConnectSnapshotVersionException implements Exception {
  const ConnectSnapshotVersionException(this.version);

  final int version;

  @override
  String toString() => 'ConnectSnapshotVersionException(version=$version)';
}

class ConnectSnapshotFormatException implements Exception {
  const ConnectSnapshotFormatException(this.message);

  final String message;

  @override
  String toString() => 'ConnectSnapshotFormatException($message)';
}

/// Lossless bidirectional bridge between Klipa Desktop's encrypted SQLite
/// library and the `contentVersion: 1` household snapshot JSON schema.
///
/// Desktop only displays and edits live TV sources (`remoteUrl`, `xtream`,
/// `localFile`). Mobile-only sources (`jellyfin`, `hdHomeRun`, `ipCamera`,
/// `bundledDemo`), non-live VOD/series entries, extra source/channel fields,
/// and mobile-only top-level sections (`settings`, `watchProgress`, etc.) are
/// preserved untouched across sync cycles unless their parent source is deleted.
abstract final class ConnectSnapshotCodec {
  static const int supportedContentVersion = 1;
  static const String defaultGroupTitle = 'All Channels';
  static const int _maxIdLength = 512;
  static const int _maxNameLength = 120;
  static const int _maxChannelNameLength = 8192;
  static const int _maxLocationLength = 4096;
  static const int _maxCredentialLength = 1024;
  static const int _maxHeaderValueLength = 8192;
  static const _allowedHeaders = {'User-Agent', 'Referer', 'Origin'};

  static void validateWirePayload(Map<String, Object?> payload) {
    final version = payload['contentVersion'];
    if (version is! int) {
      throw const ConnectSnapshotFormatException(
        'Missing or invalid snapshot contentVersion.',
      );
    }
    if (version > supportedContentVersion) {
      throw ConnectSnapshotVersionException(version);
    }
    if (version < 1) {
      throw const ConnectSnapshotFormatException(
        'Unsupported snapshot contentVersion.',
      );
    }
    final library = payload['library'];
    if (library != null && library is! Map<Object?, Object?>) {
      throw const ConnectSnapshotFormatException(
        'Snapshot library section is not an object.',
      );
    }
    if (library is Map<Object?, Object?>) {
      for (final requiredListKey in const ['sources', 'channels']) {
        final raw = library[requiredListKey];
        if (raw is! List<Object?>) {
          throw ConnectSnapshotFormatException(
            'Snapshot library.$requiredListKey is missing or not a list.',
          );
        }
        for (final item in raw) {
          if (item is! Map<Object?, Object?>) {
            throw ConnectSnapshotFormatException(
              'Snapshot library.$requiredListKey contains a non-object entry.',
            );
          }
        }
      }
      for (final optionalListKey in const ['series', 'watchProgress']) {
        final raw = library[optionalListKey];
        if (raw == null) continue;
        if (raw is! List<Object?>) {
          throw ConnectSnapshotFormatException(
            'Snapshot library.$optionalListKey is not a list.',
          );
        }
        for (final item in raw) {
          if (item is! Map<Object?, Object?>) {
            throw ConnectSnapshotFormatException(
              'Snapshot library.$optionalListKey contains a non-object entry.',
            );
          }
        }
      }
    }
  }

  /// Extracts desktop-compatible live TV sources and channels from a validated
  /// wire snapshot while enforcing desktop's network-shape, header, and size
  /// limits.
  ///
  /// Returns `null` when `payload['library']` is explicitly null, preserving
  /// Android's non-destructive restore semantics.
  static ConnectExtractedLibrary? extractDesktopLibrary(
    Map<String, Object?> payload, {
    Map<String, bool> existingPrivateAccess = const {},
    Map<String, String> existingLocalFileLocations = const {},
  }) {
    validateWirePayload(payload);
    final library = _asMap(payload['library']);
    if (library == null) return null;

    final rawSources = _asMapList(library['sources']);
    final rawChannels = _asMapList(library['channels']);

    final acceptedMeta = <String, _ParsedDesktopSource>{};
    final omittedSourceIds = <String>{};
    final orderedIds = <String>[];
    for (final raw in rawSources) {
      final parsed = _parseDesktopSourceMeta(
        raw,
        existingLocalFileLocations: existingLocalFileLocations,
      );
      if (parsed == null) continue;
      if (!acceptedMeta.containsKey(parsed.id)) {
        if (acceptedMeta.length >= EncryptedLibraryDatabase.maxSources) {
          omittedSourceIds.add(parsed.id);
          continue;
        }
        orderedIds.add(parsed.id);
      }
      acceptedMeta[parsed.id] = parsed;
    }

    final channelsBySource = <String, Map<String, Channel>>{
      for (final id in orderedIds) id: <String, Channel>{},
    };
    final favoritesBySource = <String, Set<String>>{
      for (final id in orderedIds) id: <String>{},
    };
    var omittedChannelCount = 0;

    for (final raw in rawChannels) {
      final sourceId = _validId(raw['sourceId']);
      if (sourceId == null) continue;
      final meta = acceptedMeta[sourceId];
      if (meta == null) continue;
      final channel = _parseDesktopChannel(
        raw,
        sourceId: sourceId,
        allowsPrivateNetwork: existingPrivateAccess[sourceId] ?? false,
      );
      if (channel == null) continue;
      final bucket = channelsBySource[sourceId]!;
      if (!bucket.containsKey(channel.id) &&
          bucket.length >= EncryptedLibraryDatabase.maxChannelsPerSource) {
        omittedChannelCount++;
        continue;
      }
      bucket[channel.id] = channel;
      if (raw['isFavorite'] == true) {
        favoritesBySource[sourceId]!.add(channel.id);
      } else {
        favoritesBySource[sourceId]!.remove(channel.id);
      }
    }

    return ConnectExtractedLibrary(
      sources: List<ConnectStoredSource>.unmodifiable([
        for (final id in orderedIds)
          _toStoredSource(
            acceptedMeta[id]!,
            allowsPrivateNetwork: existingPrivateAccess[id] ?? false,
            channels: channelsBySource[id]!.values.toList(growable: false),
            favorites: favoritesBySource[id]!,
          ),
      ]),
      omittedSourceIds: Set<String>.unmodifiable(omittedSourceIds),
      omittedChannelCount: omittedChannelCount,
    );
  }

  static List<ConnectStoredSource> extractDesktopSources(
    Map<String, Object?> payload, {
    Map<String, bool> existingPrivateAccess = const {},
    Map<String, String> existingLocalFileLocations = const {},
  }) =>
      extractDesktopLibrary(
        payload,
        existingPrivateAccess: existingPrivateAccess,
        existingLocalFileLocations: existingLocalFileLocations,
      )?.sources ??
      const [];

  /// Returns whether a wire channel map is a desktop-managed live channel
  /// (live kind with valid HTTP/HTTPS stream URL).
  static bool isDesktopManagedChannel(Map<String, Object?> raw) =>
      _isDesktopManagedChannel(raw);

  /// Returns whether [payload] carries more desktop-compatible sources than
  /// Desktop's SQLite source cap.
  static bool hasSourceOverflow(Map<String, Object?>? payload) {
    if (payload == null) return false;
    final library = _asMap(payload['library']);
    if (library == null) return false;
    final rawSources = _asMapList(library['sources']);
    if (rawSources.length <= EncryptedLibraryDatabase.maxSources) {
      return false;
    }
    final seenIds = <String>{};
    for (final raw in rawSources) {
      final id = _validId(raw['id']);
      if (id == null || _parseDesktopSourceMeta(raw) == null) continue;
      seenIds.add(id);
      if (seenIds.length > EncryptedLibraryDatabase.maxSources) {
        return true;
      }
    }
    return false;
  }

  /// Returns whether any desktop-importable source in [payload] carries more
  /// desktop-managed live channels than Desktop's per-source SQLite cap.
  static bool hasChannelOverflow(Map<String, Object?>? payload) {
    if (payload == null) return false;
    final library = _asMap(payload['library']);
    if (library == null) return false;
    final rawChannels = _asMapList(library['channels']);
    if (rawChannels.length <= EncryptedLibraryDatabase.maxChannelsPerSource) {
      return false;
    }
    final desktopSourceIds = <String>{};
    for (final raw in _asMapList(library['sources'])) {
      final id = _validId(raw['id']);
      if (id == null || _parseDesktopSourceMeta(raw) == null) continue;
      if (!desktopSourceIds.contains(id) &&
          desktopSourceIds.length >= EncryptedLibraryDatabase.maxSources) {
        continue;
      }
      desktopSourceIds.add(id);
    }
    if (desktopSourceIds.isEmpty) return false;
    final managedIdsBySource = <String, Set<String>>{};
    for (final raw in rawChannels) {
      final sourceId = _validId(raw['sourceId']);
      if (sourceId == null || !desktopSourceIds.contains(sourceId)) continue;
      if (!_isDesktopManagedChannel(raw)) continue;
      final id = _validId(raw['id']);
      if (id == null) continue;
      final seen = managedIdsBySource.putIfAbsent(sourceId, () => <String>{});
      seen.add(id);
      if (seen.length > EncryptedLibraryDatabase.maxChannelsPerSource) {
        return true;
      }
    }
    return false;
  }

  /// Returns whether [payload] exceeds either Desktop's source cap or any
  /// source's per-source channel cap.
  static bool hasCapacityOverflow(Map<String, Object?>? payload) =>
      hasSourceOverflow(payload) || hasChannelOverflow(payload);

  /// Projects Desktop's local SQLite sources onto [basePayload] (when present)
  /// so mobile-only sources, non-live channels, extra fields, and mobile-only
  /// top-level sections remain intact while desktop edits and deletions are
  /// reflected accurately.
  static Map<String, Object?> buildLocalWirePayload({
    required List<ConnectStoredSource> localSources,
    Map<String, Object?>? basePayload,
    required String appVersion,
    DateTime? nowUtc,
  }) {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final nowIso = now.toIso8601String();

    final out = basePayload == null
        ? <String, Object?>{
            'contentVersion': supportedContentVersion,
            'createdAt': nowIso,
            'appVersion': appVersion,
            'library': <String, Object?>{
              'channels': <Object?>[],
              'sources': <Object?>[],
              'series': <Object?>[],
              'watchProgress': <Object?>[],
              'updatedAt': nowIso,
            },
            'settings': null,
            'hiddenCategories': <String, Object?>{},
            'recentlyWatched': <Object?>[],
            'playCounts': <String, Object?>{},
          }
        : deepCopyMap(basePayload);

    out['contentVersion'] = supportedContentVersion;
    out['createdAt'] = nowIso;
    out['appVersion'] = appVersion;

    final baseLibrary = _asMap(basePayload?['library']);
    final baseSources = _asMapList(baseLibrary?['sources']);
    final baseChannels = _asMapList(baseLibrary?['channels']);

    final baseSourcesById = <String, Map<String, Object?>>{};
    final baseManagedSourceIds = <String>{};
    for (final raw in baseSources) {
      final id = _validId(raw['id']);
      if (id == null) continue;
      baseSourcesById[id] = raw;
      if (_parseDesktopSourceMeta(raw) != null &&
          (baseManagedSourceIds.contains(id) ||
              baseManagedSourceIds.length <
                  EncryptedLibraryDatabase.maxSources)) {
        baseManagedSourceIds.add(id);
      }
    }

    final localSourcesById = <String, ConnectStoredSource>{
      for (final source in localSources) source.source.id: source,
    };

    final deletedManagedSourceIds = baseManagedSourceIds.difference(
      localSourcesById.keys.toSet(),
    );

    final baseChannelsBySource = <String, List<Map<String, Object?>>>{};
    var maxChannelNumber = 0;
    for (final raw in baseChannels) {
      final sourceId = _validId(raw['sourceId']);
      final id = _validId(raw['id']);
      if (sourceId == null || id == null) continue;
      final number = raw['channelNumber'];
      if (number is int && number > maxChannelNumber) {
        maxChannelNumber = number;
      }
      baseChannelsBySource
          .putIfAbsent(sourceId, () => <Map<String, Object?>>[])
          .add(raw);
    }

    final projectedSources = <Map<String, Object?>>[];
    final deferredOverflowSources = <Map<String, Object?>>[];
    final emittedSourceIds = <String>{};

    for (final baseSource in baseSources) {
      final id = _validId(baseSource['id']);
      if (id == null || emittedSourceIds.contains(id)) continue;
      if (deletedManagedSourceIds.contains(id)) continue;
      emittedSourceIds.add(id);
      final local = localSourcesById[id];
      if (local == null) {
        if (_parseDesktopSourceMeta(baseSource) != null) {
          // Desktop-compatible overflow source: defer until after all local
          // sources so newly added desktop sources stay within the 20-source cap.
          deferredOverflowSources.add(deepCopyMap(baseSource));
        } else {
          // Mobile-only source not imported onto desktop: preserve verbatim.
          projectedSources.add(deepCopyMap(baseSource));
        }
      } else {
        projectedSources.add(_projectSourceOntoBase(local, baseSource));
      }
    }

    final newLocalSources = [
      for (final local in localSources)
        if (!emittedSourceIds.contains(local.source.id)) local,
    ]..sort((a, b) => a.source.id.compareTo(b.source.id));

    for (final local in newLocalSources) {
      emittedSourceIds.add(local.source.id);
      projectedSources.add(_serializeNewSource(local));
    }
    projectedSources.addAll(deferredOverflowSources);

    final projectedChannels = <Map<String, Object?>>[];
    final channelCountBySource = <String, int>{};
    final survivingChannelIds = <String>{};
    final unfavoritedChannelIds = <String>{};
    var nextNumber = maxChannelNumber + 1;

    for (final sourceMap in projectedSources) {
      final sourceId = sourceMap['id'] as String;
      final local = localSourcesById[sourceId];
      if (local == null) {
        // Non-managed mobile source: keep all base channels verbatim.
        for (final ch in baseChannelsBySource[sourceId] ?? const []) {
          final copy = deepCopyMap(ch);
          projectedChannels.add(copy);
          channelCountBySource[sourceId] =
              (channelCountBySource[sourceId] ?? 0) + 1;
          final id = _validId(copy['id']);
          if (id != null) survivingChannelIds.add(id);
        }
        continue;
      }

      final localChannelsById = <String, Channel>{
        for (final channel in local.channels) channel.id: channel,
      };
      final emittedLiveKeys = <String>{};
      final seenManagedChannelIds = <String>{};
      final deferredOverflowChannels = <Map<String, Object?>>[];

      // Emit surviving base channels in their original order first so desktop
      // preserves mobile channel ordering and avoids spurious diffs. Channels
      // past desktop's per-source cap are deferred until after all local
      // channels so newly refreshed desktop channels stay inside the cap.
      for (final baseCh
          in baseChannelsBySource[sourceId] ?? const <Map<String, Object?>>[]) {
        final isManaged = _isDesktopManagedChannel(baseCh);
        final id = _validId(baseCh['id']);
        final localChannel = id == null ? null : localChannelsById[id];
        final exceedsDesktopCap =
            isManaged &&
            id != null &&
            localChannel == null &&
            !seenManagedChannelIds.contains(id) &&
            seenManagedChannelIds.length >=
                EncryptedLibraryDatabase.maxChannelsPerSource;
        if (!isManaged) {
          final copy = deepCopyMap(baseCh);
          projectedChannels.add(copy);
          channelCountBySource[sourceId] =
              (channelCountBySource[sourceId] ?? 0) + 1;
          if (id != null) survivingChannelIds.add(id);
          continue;
        }
        if (exceedsDesktopCap) {
          deferredOverflowChannels.add(deepCopyMap(baseCh));
          continue;
        }
        if (id == null) continue;
        seenManagedChannelIds.add(id);
        if (localChannel == null) continue;
        final key = '$sourceId\u0000$id';
        if (!emittedLiveKeys.add(key)) continue;
        final isFav = local.favoriteChannelIds.contains(id);
        if (baseCh['isFavorite'] == true && !isFav) {
          unfavoritedChannelIds.add(id);
        }
        projectedChannels.add(
          _projectChannelOntoBase(localChannel, baseCh, isFavorite: isFav),
        );
        channelCountBySource[sourceId] =
            (channelCountBySource[sourceId] ?? 0) + 1;
        survivingChannelIds.add(id);
      }

      // Append channels newly added on desktop before overflow base channels so
      // local channels never get pushed past the per-source desktop cap.
      for (final channel in local.channels) {
        final key = '$sourceId\u0000${channel.id}';
        if (!emittedLiveKeys.add(key)) continue;
        final isFav = local.favoriteChannelIds.contains(channel.id);
        projectedChannels.add(
          _serializeNewChannel(
            channel,
            channelNumber: nextNumber++,
            isFavorite: isFav,
          ),
        );
        channelCountBySource[sourceId] =
            (channelCountBySource[sourceId] ?? 0) + 1;
        survivingChannelIds.add(channel.id);
      }

      // Preserve deferred overflow base channels verbatim at the tail.
      for (final overflowCh in deferredOverflowChannels) {
        final id = _validId(overflowCh['id']);
        if (id != null && !emittedLiveKeys.add('$sourceId\u0000$id')) {
          continue;
        }
        projectedChannels.add(overflowCh);
        channelCountBySource[sourceId] =
            (channelCountBySource[sourceId] ?? 0) + 1;
        if (id != null) survivingChannelIds.add(id);
      }
    }

    for (final sourceMap in projectedSources) {
      final sourceId = sourceMap['id'] as String;
      sourceMap['channelCount'] = channelCountBySource[sourceId] ?? 0;
    }

    final outLibrary = _asMap(out['library']) ?? <String, Object?>{};
    outLibrary['sources'] = projectedSources;
    outLibrary['channels'] = projectedChannels;
    outLibrary['updatedAt'] = nowIso;

    if (deletedManagedSourceIds.isNotEmpty) {
      final deletedContentIds = <String>{};
      for (final deletedId in deletedManagedSourceIds) {
        for (final ch
            in baseChannelsBySource[deletedId] ??
                const <Map<String, Object?>>[]) {
          final id = _validId(ch['id']);
          if (id != null) deletedContentIds.add(id);
        }
      }
      _pruneDeletedSources(
        out,
        outLibrary,
        deletedSourceIds: deletedManagedSourceIds,
        deletedContentIds: deletedContentIds,
        survivingChannelIds: survivingChannelIds,
      );
    } else if (basePayload != null) {
      // Prune references to live channels dropped during a desktop refresh.
      _pruneStaleChannelReferences(
        out,
        survivingChannelIds: survivingChannelIds,
        unfavoritedChannelIds: unfavoritedChannelIds,
      );
    }

    out['library'] = outLibrary;
    return out;
  }

  static Map<String, Object?> _projectSourceOntoBase(
    ConnectStoredSource local,
    Map<String, Object?> baseSource,
  ) {
    final copy = deepCopyMap(baseSource);
    final baseMeta = _parseDesktopSourceMeta(baseSource);

    if (baseMeta == null || local.source.name != baseMeta.name) {
      copy['name'] = local.source.name;
    }

    final isSyncedLocalFile =
        local.source.kind == PlaylistSourceKind.localFile &&
        local.source.location == PlaylistImportService.syncedLocalFileSentinel;
    final locationChanged =
        !isSyncedLocalFile &&
        (baseMeta == null ||
            baseMeta.kind != local.source.kind ||
            (local.source.kind != PlaylistSourceKind.localFile &&
                baseMeta.location != local.source.location) ||
            (local.source.kind == PlaylistSourceKind.localFile &&
                local.source.location != (baseSource['location'] as String?)) ||
            baseMeta.username != local.username ||
            baseMeta.password != local.password);

    if (locationChanged) {
      copy['type'] = _wireSourceType(local.source.kind);
      copy['location'] = _wireSourceLocation(local);
      if (local.source.kind == PlaylistSourceKind.xtream) {
        final derivedEpg = _deriveXtreamEpgUrl(
          local.source.location,
          local.username,
          local.password,
        );
        if (derivedEpg != null) copy['epgUrl'] = derivedEpg;
      }
    }

    if (baseMeta == null || baseMeta.guideLocation != local.guideLocation) {
      if (local.source.kind == PlaylistSourceKind.xtream) {
        if (local.guideLocation != null) {
          copy['epgUrlOverride'] = local.guideLocation;
        } else {
          copy.remove('epgUrlOverride');
        }
      } else {
        if (local.guideLocation != null) {
          copy['epgUrl'] = local.guideLocation;
          copy.remove('epgUrlOverride');
        } else {
          copy.remove('epgUrl');
          copy.remove('epgUrlOverride');
        }
      }
    }

    return copy;
  }

  static Map<String, Object?> _serializeNewSource(ConnectStoredSource local) {
    final epgUrl = switch (local.source.kind) {
      PlaylistSourceKind.xtream => _deriveXtreamEpgUrl(
        local.source.location,
        local.username,
        local.password,
      ),
      PlaylistSourceKind.remoteUrl => local.guideLocation,
      PlaylistSourceKind.localFile => local.guideLocation,
    };
    return <String, Object?>{
      'id': local.source.id,
      'name': local.source.name,
      'type': _wireSourceType(local.source.kind),
      'location': _wireSourceLocation(local),
      'importedAt': local.source.importedAt.toUtc().toIso8601String(),
      'channelCount': local.channels.length,
      'requestHeaders': <String, Object?>{},
      'epgUrl': ?epgUrl,
      if (local.source.kind == PlaylistSourceKind.xtream &&
          local.guideLocation != null)
        'epgUrlOverride': local.guideLocation,
    };
  }

  static Map<String, Object?> _projectChannelOntoBase(
    Channel channel,
    Map<String, Object?> baseChannel, {
    required bool isFavorite,
  }) {
    final copy = deepCopyMap(baseChannel);

    final baseName = _sanitizeChannelName(baseChannel['name']);
    if (channel.name != baseName) {
      copy['name'] = channel.name;
    }

    final streamText = channel.streamUri.toString();
    if (streamText != baseChannel['streamUrl']) {
      copy['streamUrl'] = streamText;
    }

    final baseGroup = _normalizeDesktopGroup(baseChannel['groupTitle']);
    if (channel.group != baseGroup) {
      copy['groupTitle'] = channel.group ?? defaultGroupTitle;
    }

    final baseGuide = _normalizeGuideId(baseChannel['tvgId']);
    if (channel.guideId != baseGuide) {
      copy['tvgId'] = channel.guideId;
    }

    final baseLogo = _normalizeOptionalHttpUri(baseChannel['logoUrl']);
    if (channel.logoUri?.toString() != baseLogo?.toString()) {
      copy['logoUrl'] = channel.logoUri?.toString();
    }

    final baseAllowedHeaders = _sanitizeHeaders(baseChannel['httpHeaders']);
    if (!_stringMapsEqual(channel.httpHeaders, baseAllowedHeaders)) {
      copy['httpHeaders'] = Map<String, Object?>.of(channel.httpHeaders);
    }

    copy['isFavorite'] = isFavorite;
    return copy;
  }

  static Map<String, Object?> _serializeNewChannel(
    Channel channel, {
    required int channelNumber,
    required bool isFavorite,
  }) => <String, Object?>{
    'id': channel.id,
    'sourceId': channel.sourceId,
    'name': channel.name,
    'streamUrl': channel.streamUri.toString(),
    'channelNumber': channelNumber,
    'groupTitle': channel.group ?? defaultGroupTitle,
    'logoUrl': channel.logoUri?.toString(),
    'tvgId': channel.guideId,
    'httpHeaders': Map<String, Object?>.of(channel.httpHeaders),
    'isFavorite': isFavorite,
    'kind': 'live',
  };

  static void _pruneDeletedSources(
    Map<String, Object?> out,
    Map<String, Object?> outLibrary, {
    required Set<String> deletedSourceIds,
    required Set<String> deletedContentIds,
    required Set<String> survivingChannelIds,
  }) {
    final allDeletedContentIds = <String>{...deletedContentIds};
    final rawSeries = outLibrary['series'];
    if (rawSeries is List<Object?>) {
      final keptSeries = <Object?>[];
      for (final item in rawSeries) {
        if (item is! Map<Object?, Object?>) continue;
        if (deletedSourceIds.contains(item['sourceId'])) {
          final seasons = item['seasons'];
          if (seasons is List<Object?>) {
            for (final season in seasons) {
              if (season is! Map<Object?, Object?>) continue;
              final episodes = season['episodes'];
              if (episodes is! List<Object?>) continue;
              for (final ep in episodes) {
                if (ep is Map<Object?, Object?> && ep['id'] is String) {
                  allDeletedContentIds.add(ep['id'] as String);
                }
              }
            }
          }
          continue;
        }
        keptSeries.add(item);
      }
      outLibrary['series'] = keptSeries;
    }

    final rawProgress = outLibrary['watchProgress'];
    if (rawProgress is List<Object?>) {
      outLibrary['watchProgress'] = [
        for (final item in rawProgress)
          if (item is Map<Object?, Object?> &&
              !_progressBelongsToDeletedSource(
                item,
                deletedSourceIds: deletedSourceIds,
                deletedContentIds: allDeletedContentIds,
              ))
            item,
      ];
    }

    final hiddenCategories = _asMap(out['hiddenCategories']);
    if (hiddenCategories != null) {
      for (final id in deletedSourceIds) {
        hiddenCategories.remove(id);
      }
      out['hiddenCategories'] = hiddenCategories;
    }

    _pruneStaleChannelReferences(
      out,
      survivingChannelIds: survivingChannelIds,
      unfavoritedChannelIds: const {},
    );
  }

  static bool _progressBelongsToDeletedSource(
    Map<Object?, Object?> item, {
    required Set<String> deletedSourceIds,
    required Set<String> deletedContentIds,
  }) {
    if (deletedSourceIds.contains(item['sourceId'])) return true;
    final contentId =
        item['episodeId'] ??
        item['contentId'] ??
        item['channelId'] ??
        item['id'];
    if (contentId is! String) return false;
    if (deletedContentIds.contains(contentId)) return true;
    for (final deletedId in deletedSourceIds) {
      if (contentId.startsWith('$deletedId:')) return true;
    }
    return false;
  }

  static void _pruneStaleChannelReferences(
    Map<String, Object?> out, {
    required Set<String> survivingChannelIds,
    required Set<String> unfavoritedChannelIds,
  }) {
    for (final listKey in const ['recentlyWatched', 'hiddenChannels']) {
      final raw = out[listKey];
      if (raw is! List<Object?>) continue;
      out[listKey] = [
        for (final id in raw)
          if (id is String && survivingChannelIds.contains(id)) id,
      ];
    }

    final favOrder = out['favoriteOrder'];
    if (favOrder is List<Object?>) {
      out['favoriteOrder'] = [
        for (final id in favOrder)
          if (id is String &&
              survivingChannelIds.contains(id) &&
              !unfavoritedChannelIds.contains(id))
            id,
      ];
    }

    for (final mapKey in const ['playCounts', 'channelNames']) {
      final map = _asMap(out[mapKey]);
      if (map == null) continue;
      map.removeWhere((id, _) => !survivingChannelIds.contains(id));
      out[mapKey] = map;
    }
  }

  static _ParsedDesktopSource? _parseDesktopSourceMeta(
    Map<String, Object?> raw, {
    Map<String, String> existingLocalFileLocations = const {},
  }) {
    final id = _validId(raw['id']);
    final rawType = raw['type'];
    final rawLocation = raw['location'];
    if (id == null || rawType is! String || rawLocation is! String) {
      return null;
    }
    final name = _sanitizeSourceName(raw['name']);
    final importedAt =
        DateTime.tryParse('${raw['importedAt'] ?? ''}')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    switch (rawType) {
      case 'remoteUrl':
        final uri = _normalizeOptionalHttpUri(rawLocation);
        if (uri == null) return null;
        final guide =
            _normalizeOptionalHttpUri(raw['epgUrlOverride']) ??
            _normalizeOptionalHttpUri(raw['epgUrl']);
        return _ParsedDesktopSource(
          id: id,
          name: name,
          kind: PlaylistSourceKind.remoteUrl,
          location: rawLocation.trim(),
          importedAt: importedAt,
          guideLocation: guide?.toString(),
        );
      case 'xtreamCredentials':
        final creds = _extractXtreamCredentials(rawLocation);
        if (creds == null) return null;
        final guideOverride = _normalizeOptionalHttpUri(raw['epgUrlOverride']);
        return _ParsedDesktopSource(
          id: id,
          name: name,
          kind: PlaylistSourceKind.xtream,
          location: creds.serverOrigin,
          importedAt: importedAt,
          username: creds.username,
          password: creds.password,
          guideLocation: guideOverride?.toString(),
        );
      case 'localFile':
        final trimmed = rawLocation.trim();
        if (trimmed.isEmpty ||
            trimmed.length > _maxLocationLength ||
            trimmed.contains('\u0000') ||
            trimmed.contains('\r') ||
            trimmed.contains('\n')) {
          return null;
        }
        final guide =
            _normalizeOptionalHttpUri(raw['epgUrlOverride']) ??
            _normalizeOptionalHttpUri(raw['epgUrl']);
        // Never adopt an untrusted synced filesystem or UNC path onto desktop;
        // preserve a locally picked path if this desktop already owns it, else
        // store a non-path sentinel so refresh cannot touch the filesystem.
        final approvedLocalPath = existingLocalFileLocations[id];
        final safeLocation =
            approvedLocalPath != null &&
                approvedLocalPath.isNotEmpty &&
                approvedLocalPath !=
                    PlaylistImportService.syncedLocalFileSentinel &&
                !approvedLocalPath.startsWith(r'\\') &&
                !approvedLocalPath.startsWith('//')
            ? approvedLocalPath
            : PlaylistImportService.syncedLocalFileSentinel;
        return _ParsedDesktopSource(
          id: id,
          name: name,
          kind: PlaylistSourceKind.localFile,
          location: safeLocation,
          importedAt: importedAt,
          guideLocation: guide?.toString(),
        );
      default:
        return null;
    }
  }

  static bool _isDesktopManagedChannel(Map<String, Object?> raw) {
    final kind = raw['kind'];
    if (kind != null && kind != 'live') return false;
    final id = _validId(raw['id']);
    if (id == null) return false;
    final name = _sanitizeChannelName(raw['name']);
    if (name.isEmpty) return false;
    return _normalizeOptionalHttpUri(raw['streamUrl']) != null;
  }

  static Channel? _parseDesktopChannel(
    Map<String, Object?> raw, {
    required String sourceId,
    required bool allowsPrivateNetwork,
  }) {
    final kind = raw['kind'];
    if (kind != null && kind != 'live') return null;
    final id = _validId(raw['id']);
    if (id == null) return null;
    final name = _sanitizeChannelName(raw['name']);
    if (name.isEmpty) return null;
    final streamUri = _normalizeOptionalHttpUri(raw['streamUrl']);
    if (streamUri == null) return null;
    final logoUri = _normalizeOptionalHttpUri(raw['logoUrl']);
    final group = _normalizeDesktopGroup(raw['groupTitle']);
    final guideId = _normalizeGuideId(raw['tvgId']);
    final headers = _sanitizeHeaders(raw['httpHeaders']);

    return Channel(
      id: id,
      name: name,
      streamUri: streamUri,
      sourceId: sourceId,
      allowsPrivateNetwork: allowsPrivateNetwork,
      guideId: guideId,
      group: group,
      logoUri: logoUri,
      httpHeaders: headers,
    );
  }

  static ConnectStoredSource _toStoredSource(
    _ParsedDesktopSource meta, {
    required bool allowsPrivateNetwork,
    required List<Channel> channels,
    required Set<String> favorites,
  }) => ConnectStoredSource(
    source: PlaylistSource(
      id: meta.id,
      name: meta.name,
      kind: meta.kind,
      location: meta.location,
      allowsPrivateNetwork: allowsPrivateNetwork,
      importedAt: meta.importedAt,
    ),
    channels: List<Channel>.unmodifiable(channels),
    favoriteChannelIds: Set<String>.unmodifiable(favorites),
    username: meta.username,
    password: meta.password,
    guideLocation: meta.guideLocation,
  );

  static String _wireSourceType(PlaylistSourceKind kind) => switch (kind) {
    PlaylistSourceKind.remoteUrl => 'remoteUrl',
    PlaylistSourceKind.xtream => 'xtreamCredentials',
    PlaylistSourceKind.localFile => 'localFile',
  };

  static String _wireSourceLocation(ConnectStoredSource local) {
    if (local.source.kind != PlaylistSourceKind.xtream) {
      return local.source.location;
    }
    final server = Uri.tryParse(local.source.location);
    final username = local.username;
    final password = local.password;
    if (server == null ||
        username == null ||
        username.isEmpty ||
        password == null ||
        password.isEmpty) {
      return local.source.location;
    }
    final path = switch (server.path) {
      '' || '/' => '/get.php',
      final value when value.endsWith('/get.php') => value,
      final value when value.endsWith('/') => '${value}get.php',
      final value => '$value/get.php',
    };
    return server
        .replace(
          path: path,
          queryParameters: {
            'username': username,
            'password': password,
            'type': 'm3u_plus',
            'output': 'ts',
          },
        )
        .toString();
  }

  static String? _deriveXtreamEpgUrl(
    String serverLocation,
    String? username,
    String? password,
  ) {
    final server = Uri.tryParse(serverLocation);
    if (server == null ||
        username == null ||
        username.isEmpty ||
        password == null ||
        password.isEmpty) {
      return null;
    }
    final path = switch (server.path) {
      '' || '/' => '/xmltv.php',
      final value when value.endsWith('/xmltv.php') => value,
      final value when value.endsWith('/') => '${value}xmltv.php',
      final value => '$value/xmltv.php',
    };
    return server
        .replace(
          path: path,
          queryParameters: {'username': username, 'password': password},
        )
        .toString();
  }

  static ({String serverOrigin, String username, String password})?
  _extractXtreamCredentials(String rawLocation) {
    final uri = Uri.tryParse(rawLocation.trim());
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
    final normalizedOrigin = Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.port,
    );
    try {
      const NetworkPolicy().validateHttpUriShape(normalizedOrigin);
    } on NetworkPolicyException {
      return null;
    }
    String? queryOf(List<String> keys) {
      for (final key in keys) {
        final value = uri.queryParameters[key]?.trim();
        if (value != null && value.isNotEmpty) return value;
      }
      return null;
    }

    final username = queryOf(const ['username', 'user']);
    final password = queryOf(const ['password', 'pass', 'pwd']);
    if (username == null ||
        password == null ||
        username.length > _maxCredentialLength ||
        password.length > _maxCredentialLength ||
        username.contains('\r') ||
        username.contains('\n') ||
        password.contains('\r') ||
        password.contains('\n')) {
      return null;
    }
    return (
      serverOrigin: normalizedOrigin.origin,
      username: username,
      password: password,
    );
  }

  static String? _validId(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.length > _maxIdLength ||
        trimmed.contains('\r') ||
        trimmed.contains('\n')) {
      return null;
    }
    return trimmed;
  }

  static String _sanitizeSourceName(Object? raw) {
    final cleaned = (raw is String ? raw : '')
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
    if (cleaned.isEmpty) return 'Playlist';
    if (cleaned.length <= _maxNameLength) return cleaned;
    return cleaned.substring(0, _maxNameLength).trim();
  }

  static String _sanitizeChannelName(Object? raw) {
    final cleaned = (raw is String ? raw : '')
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
    if (cleaned.length <= _maxChannelNameLength) return cleaned;
    return cleaned.substring(0, _maxChannelNameLength).trim();
  }

  static String? _normalizeDesktopGroup(Object? raw) {
    if (raw is! String) return null;
    final cleaned = raw.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (cleaned.isEmpty ||
        cleaned == defaultGroupTitle ||
        cleaned.length > _maxIdLength) {
      return null;
    }
    return cleaned;
  }

  static String? _normalizeGuideId(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.length > _maxIdLength ||
        trimmed.contains('\r') ||
        trimmed.contains('\n')) {
      return null;
    }
    return trimmed;
  }

  static Uri? _normalizeOptionalHttpUri(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    try {
      const NetworkPolicy().validateHttpUriShape(uri);
      return uri;
    } on NetworkPolicyException {
      return null;
    }
  }

  static Map<String, String> _sanitizeHeaders(Object? raw) {
    if (raw is! Map<Object?, Object?>) return const {};
    final out = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! String) continue;
      if (!_allowedHeaders.contains(key)) continue;
      if (value.length > _maxHeaderValueLength ||
          value.contains('\r') ||
          value.contains('\n')) {
        continue;
      }
      out[key] = value;
    }
    return out;
  }

  static bool _stringMapsEqual(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  static Map<String, Object?>? _asMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    return {
      for (final entry in raw.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }

  static List<Map<String, Object?>> _asMapList(Object? raw) {
    if (raw is! List<Object?>) return const [];
    return [
      for (final item in raw)
        if (item is Map<Object?, Object?>)
          {
            for (final entry in item.entries)
              if (entry.key is String) entry.key as String: entry.value,
          },
    ];
  }

  static Map<String, Object?> deepCopyMap(Map<String, Object?> map) => {
    for (final entry in map.entries) entry.key: _deepCopyValue(entry.value),
  };

  static Object? _deepCopyValue(Object? value) {
    if (value is Map<Object?, Object?>) {
      return {
        for (final entry in value.entries)
          if (entry.key is String)
            entry.key as String: _deepCopyValue(entry.value),
      };
    }
    if (value is List<Object?>) {
      return [for (final item in value) _deepCopyValue(item)];
    }
    return value;
  }
}

class _ParsedDesktopSource {
  const _ParsedDesktopSource({
    required this.id,
    required this.name,
    required this.kind,
    required this.location,
    required this.importedAt,
    this.username,
    this.password,
    this.guideLocation,
  });

  final String id;
  final String name;
  final PlaylistSourceKind kind;
  final String location;
  final DateTime importedAt;
  final String? username;
  final String? password;
  final String? guideLocation;
}
