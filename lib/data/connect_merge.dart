import 'connect_crypto.dart';
import 'connect_snapshot_codec.dart';
import 'encrypted_library_database.dart';

/// Deterministic 3-way merge for `contentVersion: 1` household snapshots.
abstract final class ConnectMerge {
  static const _volatileTopKeys = {'createdAt', 'appVersion'};
  static const _volatileSourceKeys = {'importedAt', 'channelCount'};

  static Future<bool> semanticallyEqualAsync(
    Map<String, Object?> a,
    Map<String, Object?> b,
  ) => ConnectCrypto.runHeavy(() => semanticallyEqual(a, b));

  static Future<Map<String, Object?>> mergeAsync({
    Map<String, Object?>? base,
    required Map<String, Object?> local,
    required Map<String, Object?> remote,
    required String appVersion,
    DateTime? nowUtc,
  }) => ConnectCrypto.runHeavy(
    () => merge(
      base: base,
      local: local,
      remote: remote,
      appVersion: appVersion,
      nowUtc: nowUtc,
    ),
  );

  /// Compares two snapshots ignoring volatile envelope timestamps, app version,
  /// source `importedAt` / `channelCount`, and source/channel list order.
  static bool semanticallyEqual(
    Map<String, Object?> a,
    Map<String, Object?> b,
  ) {
    final keys = <String>{...a.keys, ...b.keys}..removeAll(_volatileTopKeys);
    for (final key in keys) {
      if (key == 'library') {
        if (!_librariesEqual(_asMap(a['library']), _asMap(b['library']))) {
          return false;
        }
        continue;
      }
      if (!_deepEqual(a[key], b[key])) return false;
    }
    return true;
  }

  /// Merges [local] and [remote] snapshots relative to an optional common
  /// ancestor [base].
  ///
  /// When [base] is null (e.g. joining a household with `mergeWithLocal: true`),
  /// remote's household state is kept intact while local sources and channels
  /// are merged in without discarding either side.
  static Map<String, Object?> merge({
    Map<String, Object?>? base,
    required Map<String, Object?> local,
    required Map<String, Object?> remote,
    required String appVersion,
    DateTime? nowUtc,
  }) {
    final nowIso = (nowUtc ?? DateTime.now()).toUtc().toIso8601String();
    if (base == null) {
      return _mergeWithoutBase(
        local: local,
        remote: remote,
        appVersion: appVersion,
        nowIso: nowIso,
      );
    }
    return _mergeThreeWay(
      base: base,
      local: local,
      remote: remote,
      appVersion: appVersion,
      nowIso: nowIso,
    );
  }

  static Map<String, Object?> _mergeWithoutBase({
    required Map<String, Object?> local,
    required Map<String, Object?> remote,
    required String appVersion,
    required String nowIso,
  }) {
    final out = ConnectSnapshotCodec.deepCopyMap(remote);
    out['contentVersion'] = ConnectSnapshotCodec.supportedContentVersion;
    out['createdAt'] = nowIso;
    out['appVersion'] = appVersion;

    final remoteLibRaw = _asMap(remote['library']);
    final localLibRaw = _asMap(local['library']);
    if (remoteLibRaw == null && localLibRaw == null) {
      out['library'] = null;
      return out;
    }
    if (remoteLibRaw == null && localLibRaw != null) {
      final copied = ConnectSnapshotCodec.deepCopyMap(localLibRaw);
      copied['updatedAt'] = nowIso;
      out['library'] = copied;
      return out;
    }
    if (localLibRaw == null && remoteLibRaw != null) {
      final copied = ConnectSnapshotCodec.deepCopyMap(remoteLibRaw);
      copied['updatedAt'] = nowIso;
      out['library'] = copied;
      return out;
    }
    final remoteLib = remoteLibRaw!;
    final localLib = localLibRaw!;
    final outLib = ConnectSnapshotCodec.deepCopyMap(remoteLib);

    final remoteSources = _asMapList(remoteLib['sources']);
    final localSources = _asMapList(localLib['sources']);
    final mergedSources = <Map<String, Object?>>[];
    final seenSourceIds = <String>{};

    for (final src in remoteSources) {
      final id = src['id'];
      if (id is! String || id.isEmpty || !seenSourceIds.add(id)) continue;
      mergedSources.add(ConnectSnapshotCodec.deepCopyMap(src));
    }
    for (final src in localSources) {
      final id = src['id'];
      if (id is! String || id.isEmpty || !seenSourceIds.add(id)) continue;
      mergedSources.add(ConnectSnapshotCodec.deepCopyMap(src));
    }

    final remoteChannels = _asMapList(remoteLib['channels']);
    final localChannels = _asMapList(localLib['channels']);
    final mergedChannels = <Map<String, Object?>>[];
    final channelIndexByKey = <String, int>{};
    final remoteChannelsByKey = <String, Map<String, Object?>>{};
    final localChannelKeys = <String>{};

    for (final ch in remoteChannels) {
      final key = _channelKey(ch);
      if (key == null) continue;
      final sourceId = ch['sourceId'] as String;
      if (!seenSourceIds.contains(sourceId)) continue;
      remoteChannelsByKey.putIfAbsent(key, () => ch);
      if (channelIndexByKey.containsKey(key)) continue;
      channelIndexByKey[key] = mergedChannels.length;
      mergedChannels.add(ConnectSnapshotCodec.deepCopyMap(ch));
    }
    for (final ch in localChannels) {
      final key = _channelKey(ch);
      if (key == null) continue;
      final sourceId = ch['sourceId'] as String;
      if (!seenSourceIds.contains(sourceId)) continue;
      localChannelKeys.add(key);
      final existingIdx = channelIndexByKey[key];
      if (existingIdx != null) {
        if (ch['isFavorite'] == true) {
          mergedChannels[existingIdx]['isFavorite'] = true;
        }
        continue;
      }
      channelIndexByKey[key] = mergedChannels.length;
      mergedChannels.add(ConnectSnapshotCodec.deepCopyMap(ch));
    }

    final orderedMergedChannels = _keepLocalPriorityChannelsWithinCap(
      mergedChannels,
      localChannelKeys: localChannelKeys,
      remoteChannelsByKey: remoteChannelsByKey,
    );
    _recomputeChannelCounts(mergedSources, orderedMergedChannels);
    outLib['sources'] = mergedSources;
    outLib['channels'] = orderedMergedChannels;
    outLib.putIfAbsent('series', () => <Object?>[]);
    outLib.putIfAbsent('watchProgress', () => <Object?>[]);
    outLib['updatedAt'] = nowIso;
    out['library'] = outLib;
    return out;
  }

  static Map<String, Object?> _mergeThreeWay({
    required Map<String, Object?> base,
    required Map<String, Object?> local,
    required Map<String, Object?> remote,
    required String appVersion,
    required String nowIso,
  }) {
    final baseLibRaw = _asMap(base['library']);
    final localLibRaw = _asMap(local['library']);
    final remoteLibRaw = _asMap(remote['library']);

    Map<String, Object?>? mergedLibrary;
    Set<String>? survivingSourceIds;
    Set<String>? survivingChannelIds;
    Set<String>? favoriteChannelIds;

    if (localLibRaw == null && remoteLibRaw == null) {
      mergedLibrary = null;
    } else if (remoteLibRaw == null && localLibRaw != null) {
      // A null remote library means "library absent", never "delete all sources".
      final retained = ConnectSnapshotCodec.deepCopyMap(localLibRaw)
        ..['updatedAt'] = nowIso;
      mergedLibrary = retained;
      survivingSourceIds = _indexById(
        _asMapList(retained['sources']),
      ).keys.toSet();
      final retainedChannels = _asMapList(retained['channels']);
      survivingChannelIds = {
        for (final ch in retainedChannels)
          if (ch['id'] is String) ch['id'] as String,
      };
      favoriteChannelIds = {
        for (final ch in retainedChannels)
          if (ch['isFavorite'] == true && ch['id'] is String)
            ch['id'] as String,
      };
    } else if (localLibRaw == null && remoteLibRaw != null) {
      final retained = ConnectSnapshotCodec.deepCopyMap(remoteLibRaw)
        ..['updatedAt'] = nowIso;
      mergedLibrary = retained;
      survivingSourceIds = _indexById(
        _asMapList(retained['sources']),
      ).keys.toSet();
      final retainedChannels = _asMapList(retained['channels']);
      survivingChannelIds = {
        for (final ch in retainedChannels)
          if (ch['id'] is String) ch['id'] as String,
      };
      favoriteChannelIds = {
        for (final ch in retainedChannels)
          if (ch['isFavorite'] == true && ch['id'] is String)
            ch['id'] as String,
      };
    } else {
      final baseLib = baseLibRaw ?? const <String, Object?>{};
      final localLib = localLibRaw!;
      final remoteLib = remoteLibRaw!;

      final sourceResult = _mergeSources(
        base: _indexById(_asMapList(baseLib['sources'])),
        local: _indexById(_asMapList(localLib['sources'])),
        remote: _indexById(_asMapList(remoteLib['sources'])),
        orderedIds: _orderedKeys([
          _asMapList(remoteLib['sources']),
          _asMapList(localLib['sources']),
        ], (m) => m['id'] is String ? m['id'] as String : null),
      );

      final mergedSurvivingSources = sourceResult.survivingIds;
      final localChannelsByKey = _indexByKey(
        _asMapList(localLib['channels']),
        _channelKey,
      );
      final remoteChannelsByKey = _indexByKey(
        _asMapList(remoteLib['channels']),
        _channelKey,
      );
      final mergedChannels = _keepLocalPriorityChannelsWithinCap(
        _mergeChannels(
          base: _indexByKey(_asMapList(baseLib['channels']), _channelKey),
          local: localChannelsByKey,
          remote: remoteChannelsByKey,
          orderedKeys: _orderedKeys([
            _asMapList(remoteLib['channels']),
            _asMapList(localLib['channels']),
          ], _channelKey),
          survivingSourceIds: mergedSurvivingSources,
          resurrectedLocalSources: sourceResult.resurrectedLocalIds,
          resurrectedRemoteSources: sourceResult.resurrectedRemoteIds,
        ),
        localChannelKeys: localChannelsByKey.keys.toSet(),
        remoteChannelsByKey: remoteChannelsByKey,
      );

      _recomputeChannelCounts(sourceResult.sources, mergedChannels);

      final mergedSeries = _mergeKeyedItems(
        base: _indexByKey(_asMapList(baseLib['series']), _seriesKey),
        local: _indexByKey(_asMapList(localLib['series']), _seriesKey),
        remote: _indexByKey(_asMapList(remoteLib['series']), _seriesKey),
        orderedKeys: _orderedKeys([
          _asMapList(remoteLib['series']),
          _asMapList(localLib['series']),
        ], _seriesKey),
        survivingSourceIds: mergedSurvivingSources,
        resurrectedLocalSources: sourceResult.resurrectedLocalIds,
        resurrectedRemoteSources: sourceResult.resurrectedRemoteIds,
      );

      final deletedSourceIds = <String>{
        ..._indexById(_asMapList(baseLib['sources'])).keys,
        ..._indexById(_asMapList(localLib['sources'])).keys,
        ..._indexById(_asMapList(remoteLib['sources'])).keys,
      }.difference(mergedSurvivingSources);
      final deletedContentIds = _collectDeletedContentIds([
        baseLib,
        localLib,
        remoteLib,
      ], deletedSourceIds);

      final mergedProgress = _mergeWatchProgress(
        base: _indexByKey(_asMapList(baseLib['watchProgress']), _progressKey),
        local: _indexByKey(_asMapList(localLib['watchProgress']), _progressKey),
        remote: _indexByKey(
          _asMapList(remoteLib['watchProgress']),
          _progressKey,
        ),
        orderedKeys: _orderedKeys([
          _asMapList(remoteLib['watchProgress']),
          _asMapList(localLib['watchProgress']),
        ], _progressKey),
        survivingSourceIds: mergedSurvivingSources,
        deletedSourceIds: deletedSourceIds,
        deletedContentIds: deletedContentIds,
      );

      survivingSourceIds = mergedSurvivingSources;
      survivingChannelIds = {
        for (final ch in mergedChannels)
          if (ch['id'] is String) ch['id'] as String,
      };
      favoriteChannelIds = {
        for (final ch in mergedChannels)
          if (ch['isFavorite'] == true && ch['id'] is String)
            ch['id'] as String,
      };
      mergedLibrary = <String, Object?>{
        ..._preserveExtraLibraryKeys(baseLib, localLib, remoteLib),
        'sources': sourceResult.sources,
        'channels': mergedChannels,
        'series': mergedSeries,
        'watchProgress': mergedProgress,
        'updatedAt': nowIso,
      };
    }

    final out = <String, Object?>{
      'contentVersion': ConnectSnapshotCodec.supportedContentVersion,
      'createdAt': nowIso,
      'appVersion': appVersion,
      'library': mergedLibrary,
    };

    final topKeys = <String>{...base.keys, ...local.keys, ...remote.keys}
      ..removeAll(const {
        'contentVersion',
        'createdAt',
        'appVersion',
        'library',
      });

    for (final key in topKeys) {
      final hasBase = base.containsKey(key);
      final hasLocal = local.containsKey(key);
      final hasRemote = remote.containsKey(key);
      final baseVal = base[key];
      final localVal = local[key];
      final remoteVal = remote[key];

      Object? mergedVal;
      if (hasLocal && hasRemote) {
        if (_deepEqual(localVal, baseVal) && hasBase == hasLocal) {
          mergedVal = _deepCopy(remoteVal);
        } else if (_deepEqual(remoteVal, baseVal) && hasBase == hasRemote) {
          mergedVal = _deepCopy(localVal);
        } else if (localVal is Map<Object?, Object?> &&
            remoteVal is Map<Object?, Object?>) {
          mergedVal = _mergeMapThreeWay(
            base: _asMap(baseVal) ?? const {},
            local: _asMap(localVal)!,
            remote: _asMap(remoteVal)!,
          );
        } else if (localVal is List<Object?> &&
            remoteVal is List<Object?> &&
            _isStringList(localVal) &&
            _isStringList(remoteVal)) {
          mergedVal = _mergeStringListThreeWay(
            base: baseVal is List<Object?> && _isStringList(baseVal)
                ? baseVal.cast<String>()
                : const <String>[],
            local: localVal.cast<String>(),
            remote: remoteVal.cast<String>(),
          );
        } else {
          mergedVal = _deepCopy(remoteVal);
        }
      } else if (hasLocal) {
        if (!hasBase || !_deepEqual(localVal, baseVal)) {
          mergedVal = _deepCopy(localVal);
        } else {
          continue;
        }
      } else if (hasRemote) {
        if (!hasBase || !_deepEqual(remoteVal, baseVal)) {
          mergedVal = _deepCopy(remoteVal);
        } else {
          continue;
        }
      } else {
        continue;
      }

      out[key] = mergedVal;
    }

    if (survivingSourceIds != null &&
        survivingChannelIds != null &&
        favoriteChannelIds != null) {
      _cascadeCleanupTopLevel(
        out,
        survivingSourceIds: survivingSourceIds,
        survivingChannelIds: survivingChannelIds,
        favoriteChannelIds: favoriteChannelIds,
      );
    }

    return out;
  }

  static _SourceMergeResult _mergeSources({
    required Map<String, Map<String, Object?>> base,
    required Map<String, Map<String, Object?>> local,
    required Map<String, Map<String, Object?>> remote,
    required List<String> orderedIds,
  }) {
    final sources = <Map<String, Object?>>[];
    final surviving = <String>{};
    final resurrectedLocal = <String>{};
    final resurrectedRemote = <String>{};

    for (final id in orderedIds) {
      final b = base[id];
      final l = local[id];
      final r = remote[id];

      if (l != null && r != null) {
        final lSame = b != null && _sourcesEqual(l, b);
        final rSame = b != null && _sourcesEqual(r, b);
        if (lSame) {
          sources.add(ConnectSnapshotCodec.deepCopyMap(r));
        } else if (rSame) {
          sources.add(ConnectSnapshotCodec.deepCopyMap(l));
        } else {
          sources.add(_mergeSourceFields(base: b, local: l, remote: r));
        }
        surviving.add(id);
      } else if (l != null) {
        if (b == null) {
          sources.add(ConnectSnapshotCodec.deepCopyMap(l));
          surviving.add(id);
        } else if (!_sourcesEqual(l, b)) {
          sources.add(ConnectSnapshotCodec.deepCopyMap(l));
          surviving.add(id);
          resurrectedLocal.add(id);
        }
      } else if (r != null) {
        if (b == null) {
          sources.add(ConnectSnapshotCodec.deepCopyMap(r));
          surviving.add(id);
        } else if (!_sourcesEqual(r, b)) {
          sources.add(ConnectSnapshotCodec.deepCopyMap(r));
          surviving.add(id);
          resurrectedRemote.add(id);
        }
      }
    }

    return _SourceMergeResult(
      sources: sources,
      survivingIds: surviving,
      resurrectedLocalIds: resurrectedLocal,
      resurrectedRemoteIds: resurrectedRemote,
    );
  }

  static Map<String, Object?> _mergeSourceFields({
    required Map<String, Object?>? base,
    required Map<String, Object?> local,
    required Map<String, Object?> remote,
  }) {
    final merged = _mergeMapThreeWay(
      base: base ?? const {},
      local: local,
      remote: remote,
      ignoredKeys: _volatileSourceKeys,
    );
    // Keep the most recent valid UTC importedAt timestamp.
    final lTime = DateTime.tryParse('${local['importedAt'] ?? ''}')?.toUtc();
    final rTime = DateTime.tryParse('${remote['importedAt'] ?? ''}')?.toUtc();
    if (lTime != null && rTime != null) {
      merged['importedAt'] = (lTime.isAfter(rTime) ? lTime : rTime)
          .toIso8601String();
    } else if (rTime != null) {
      merged['importedAt'] = rTime.toIso8601String();
    } else if (lTime != null) {
      merged['importedAt'] = lTime.toIso8601String();
    }
    return merged;
  }

  static List<Map<String, Object?>> _mergeChannels({
    required Map<String, Map<String, Object?>> base,
    required Map<String, Map<String, Object?>> local,
    required Map<String, Map<String, Object?>> remote,
    required List<String> orderedKeys,
    required Set<String> survivingSourceIds,
    required Set<String> resurrectedLocalSources,
    required Set<String> resurrectedRemoteSources,
  }) {
    final out = <Map<String, Object?>>[];
    for (final key in orderedKeys) {
      final b = base[key];
      final l = local[key];
      final r = remote[key];
      final sourceId = (l?['sourceId'] ?? r?['sourceId']) as String?;
      if (sourceId == null || !survivingSourceIds.contains(sourceId)) {
        continue;
      }

      if (l != null && r != null) {
        if (b != null && _deepEqual(l, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(r));
        } else if (b != null && _deepEqual(r, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(l));
        } else {
          out.add(_mergeMapThreeWay(base: b ?? const {}, local: l, remote: r));
        }
      } else if (l != null) {
        if (resurrectedLocalSources.contains(sourceId) ||
            b == null ||
            !_deepEqual(l, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(l));
        }
      } else if (r != null) {
        if (resurrectedRemoteSources.contains(sourceId) ||
            b == null ||
            !_deepEqual(r, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(r));
        }
      }
    }
    return out;
  }

  static List<Map<String, Object?>> _mergeKeyedItems({
    required Map<String, Map<String, Object?>> base,
    required Map<String, Map<String, Object?>> local,
    required Map<String, Map<String, Object?>> remote,
    required List<String> orderedKeys,
    required Set<String> survivingSourceIds,
    required Set<String> resurrectedLocalSources,
    required Set<String> resurrectedRemoteSources,
  }) {
    final out = <Map<String, Object?>>[];
    for (final key in orderedKeys) {
      final b = base[key];
      final l = local[key];
      final r = remote[key];
      final sourceId = (l?['sourceId'] ?? r?['sourceId']) as String?;
      if (sourceId != null && !survivingSourceIds.contains(sourceId)) {
        continue;
      }

      if (l != null && r != null) {
        if (b != null && _deepEqual(l, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(r));
        } else if (b != null && _deepEqual(r, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(l));
        } else {
          out.add(_mergeMapThreeWay(base: b ?? const {}, local: l, remote: r));
        }
      } else if (l != null) {
        if ((sourceId != null && resurrectedLocalSources.contains(sourceId)) ||
            b == null ||
            !_deepEqual(l, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(l));
        }
      } else if (r != null) {
        if ((sourceId != null && resurrectedRemoteSources.contains(sourceId)) ||
            b == null ||
            !_deepEqual(r, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(r));
        }
      }
    }
    return out;
  }

  static Map<String, Object?> _preserveExtraLibraryKeys(
    Map<String, Object?> baseLib,
    Map<String, Object?> localLib,
    Map<String, Object?> remoteLib,
  ) {
    const handled = {
      'sources',
      'channels',
      'series',
      'watchProgress',
      'updatedAt',
    };
    final keys = <String>{...baseLib.keys, ...localLib.keys, ...remoteLib.keys}
      ..removeAll(handled);
    final extras = <String, Object?>{};
    for (final key in keys) {
      final b = baseLib[key];
      final l = localLib[key];
      final r = remoteLib[key];
      if (_deepEqual(l, b) && remoteLib.containsKey(key)) {
        extras[key] = _deepCopy(r);
      } else if (localLib.containsKey(key)) {
        extras[key] = _deepCopy(l);
      } else if (remoteLib.containsKey(key)) {
        extras[key] = _deepCopy(r);
      }
    }
    return extras;
  }

  static Map<String, Object?> _mergeMapThreeWay({
    required Map<String, Object?> base,
    required Map<String, Object?> local,
    required Map<String, Object?> remote,
    Set<String> ignoredKeys = const {},
  }) {
    final out = <String, Object?>{};
    final keys = <String>{...base.keys, ...local.keys, ...remote.keys}
      ..removeAll(ignoredKeys);

    for (final key in keys) {
      final hasBase = base.containsKey(key);
      final hasLocal = local.containsKey(key);
      final hasRemote = remote.containsKey(key);
      final b = base[key];
      final l = local[key];
      final r = remote[key];

      if (hasLocal && hasRemote) {
        if (hasBase && _deepEqual(l, b)) {
          out[key] = _deepCopy(r);
        } else if (hasBase && _deepEqual(r, b)) {
          out[key] = _deepCopy(l);
        } else {
          out[key] = _deepCopy(l);
        }
      } else if (hasLocal) {
        if (!hasBase || !_deepEqual(l, b)) {
          out[key] = _deepCopy(l);
        }
      } else if (hasRemote) {
        if (!hasBase || !_deepEqual(r, b)) {
          out[key] = _deepCopy(r);
        }
      }
    }
    return out;
  }

  static bool _isStringList(List<Object?> list) {
    for (final item in list) {
      if (item is! String) return false;
    }
    return true;
  }

  static List<String> _mergeStringListThreeWay({
    required List<String> base,
    required List<String> local,
    required List<String> remote,
  }) {
    final baseSet = base.toSet();
    final localSet = local.toSet();
    final remoteSet = remote.toSet();
    final removedByLocal = baseSet.difference(localSet);
    final removedByRemote = baseSet.difference(remoteSet);

    final surviving = <String>{
      for (final item in baseSet)
        if (!removedByLocal.contains(item) && !removedByRemote.contains(item))
          item,
      for (final item in local)
        if (!baseSet.contains(item)) item,
      for (final item in remote)
        if (!baseSet.contains(item)) item,
    };

    final merged = <String>[];
    final seen = <String>{};
    for (final item in remote) {
      if (surviving.contains(item) && seen.add(item)) {
        merged.add(item);
      }
    }
    for (final item in local) {
      if (surviving.contains(item) && seen.add(item)) {
        merged.add(item);
      }
    }
    return merged;
  }

  static void _cascadeCleanupTopLevel(
    Map<String, Object?> out, {
    required Set<String> survivingSourceIds,
    required Set<String> survivingChannelIds,
    required Set<String> favoriteChannelIds,
  }) {
    final hiddenCategories = _asMap(out['hiddenCategories']);
    if (hiddenCategories != null) {
      hiddenCategories.removeWhere((id, _) => !survivingSourceIds.contains(id));
      out['hiddenCategories'] = hiddenCategories;
    }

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
          if (id is String && favoriteChannelIds.contains(id)) id,
      ];
    }

    for (final mapKey in const ['playCounts', 'channelNames']) {
      final map = _asMap(out[mapKey]);
      if (map == null) continue;
      map.removeWhere((id, _) => !survivingChannelIds.contains(id));
      out[mapKey] = map;
    }
  }

  static void _recomputeChannelCounts(
    List<Map<String, Object?>> sources,
    List<Map<String, Object?>> channels,
  ) {
    final counts = <String, int>{};
    for (final ch in channels) {
      final sourceId = ch['sourceId'];
      if (sourceId is String) {
        counts[sourceId] = (counts[sourceId] ?? 0) + 1;
      }
    }
    for (final src in sources) {
      final id = src['id'];
      if (id is String) {
        src['channelCount'] = counts[id] ?? 0;
      }
    }
  }

  static bool _librariesEqual(
    Map<String, Object?>? a,
    Map<String, Object?>? b,
  ) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;

    final aSources = _indexById(_asMapList(a['sources']));
    final bSources = _indexById(_asMapList(b['sources']));
    if (aSources.length != bSources.length) return false;
    for (final entry in aSources.entries) {
      final other = bSources[entry.key];
      if (other == null || !_sourcesEqual(entry.value, other)) return false;
    }

    final aChannels = _indexByKey(_asMapList(a['channels']), _channelKey);
    final bChannels = _indexByKey(_asMapList(b['channels']), _channelKey);
    if (aChannels.length != bChannels.length) return false;
    for (final entry in aChannels.entries) {
      final other = bChannels[entry.key];
      if (other == null || !_deepEqual(entry.value, other)) return false;
    }

    final keys = <String>{...a.keys, ...b.keys}
      ..removeAll(const {'sources', 'channels', 'updatedAt'});
    for (final key in keys) {
      if (!_deepEqual(a[key], b[key])) return false;
    }
    return true;
  }

  static bool _sourcesEqual(Map<String, Object?> a, Map<String, Object?> b) {
    final keys = <String>{...a.keys, ...b.keys}..removeAll(_volatileSourceKeys);
    for (final key in keys) {
      if (!_deepEqual(a[key], b[key])) return false;
    }
    return true;
  }

  static String? _channelKey(Map<String, Object?> ch) {
    final sourceId = ch['sourceId'];
    final id = ch['id'];
    if (sourceId is! String ||
        id is! String ||
        sourceId.isEmpty ||
        id.isEmpty) {
      return null;
    }
    return '$sourceId\u0000$id';
  }

  static String? _seriesKey(Map<String, Object?> item) {
    final sourceId = item['sourceId'];
    final id = item['id'];
    if (id is! String || id.isEmpty) return null;
    return '${sourceId is String ? sourceId : ''}\u0000$id';
  }

  static String? _progressKey(Map<String, Object?> item) {
    final contentId =
        item['episodeId'] ??
        item['contentId'] ??
        item['channelId'] ??
        item['id'];
    if (contentId is! String || contentId.isEmpty) return null;
    final sourceId = item['sourceId'];
    return sourceId is String && sourceId.isNotEmpty
        ? '$sourceId\u0000$contentId'
        : contentId;
  }

  static Set<String> _collectDeletedContentIds(
    List<Map<String, Object?>> libraries,
    Set<String> deletedSourceIds,
  ) {
    if (deletedSourceIds.isEmpty) return const {};
    final ids = <String>{};
    for (final lib in libraries) {
      for (final ch in _asMapList(lib['channels'])) {
        if (deletedSourceIds.contains(ch['sourceId']) && ch['id'] is String) {
          ids.add(ch['id'] as String);
        }
      }
      for (final series in _asMapList(lib['series'])) {
        if (!deletedSourceIds.contains(series['sourceId'])) continue;
        final seasons = series['seasons'];
        if (seasons is! List<Object?>) continue;
        for (final season in seasons) {
          if (season is! Map<Object?, Object?>) continue;
          final episodes = season['episodes'];
          if (episodes is! List<Object?>) continue;
          for (final ep in episodes) {
            if (ep is Map<Object?, Object?> && ep['id'] is String) {
              ids.add(ep['id'] as String);
            }
          }
        }
      }
    }
    return ids;
  }

  static List<Map<String, Object?>> _mergeWatchProgress({
    required Map<String, Map<String, Object?>> base,
    required Map<String, Map<String, Object?>> local,
    required Map<String, Map<String, Object?>> remote,
    required List<String> orderedKeys,
    required Set<String> survivingSourceIds,
    required Set<String> deletedSourceIds,
    required Set<String> deletedContentIds,
  }) {
    bool isOwnedByDeletedSource(Map<String, Object?> item) {
      final sourceId = item['sourceId'];
      if (sourceId is String && !survivingSourceIds.contains(sourceId)) {
        return true;
      }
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

    final out = <Map<String, Object?>>[];
    for (final key in orderedKeys) {
      final b = base[key];
      final l = local[key];
      final r = remote[key];
      final sample = l ?? r;
      if (sample == null || isOwnedByDeletedSource(sample)) continue;

      if (l != null && r != null) {
        if (b != null && _deepEqual(l, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(r));
        } else if (b != null && _deepEqual(r, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(l));
        } else {
          // Keep the progress entry with the newer updatedAt timestamp.
          final lTime = DateTime.tryParse('${l['updatedAt'] ?? ''}')?.toUtc();
          final rTime = DateTime.tryParse('${r['updatedAt'] ?? ''}')?.toUtc();
          if (rTime != null && (lTime == null || rTime.isAfter(lTime))) {
            out.add(ConnectSnapshotCodec.deepCopyMap(r));
          } else {
            out.add(ConnectSnapshotCodec.deepCopyMap(l));
          }
        }
      } else if (l != null) {
        if (b == null || !_deepEqual(l, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(l));
        }
      } else if (r != null) {
        if (b == null || !_deepEqual(r, b)) {
          out.add(ConnectSnapshotCodec.deepCopyMap(r));
        }
      }
    }
    return out;
  }

  static Map<String, Map<String, Object?>> _indexById(
    List<Map<String, Object?>> items,
  ) => _indexByKey(items, (m) => m['id'] is String ? m['id'] as String : null);

  static Map<String, Map<String, Object?>> _indexByKey(
    List<Map<String, Object?>> items,
    String? Function(Map<String, Object?>) keyOf,
  ) {
    final out = <String, Map<String, Object?>>{};
    for (final item in items) {
      final key = keyOf(item);
      if (key != null && key.isNotEmpty) out[key] = item;
    }
    return out;
  }

  /// Keeps desktop-managed channels that were locally added (absent from
  /// remote) or carry locally merged field changes (e.g. a desktop favorite on
  /// a concurrently added channel) within each source's first
  /// [EncryptedLibraryDatabase.maxChannelsPerSource] managed slots.
  static List<Map<String, Object?>> _keepLocalPriorityChannelsWithinCap(
    List<Map<String, Object?>> channels, {
    required Set<String> localChannelKeys,
    required Map<String, Map<String, Object?>> remoteChannelsByKey,
  }) {
    const cap = EncryptedLibraryDatabase.maxChannelsPerSource;
    if (channels.length <= cap) return channels;

    final managedCountBySource = <String, int>{};
    final priorityKeys = <String>{};
    final priorityBySource = <String, List<Map<String, Object?>>>{};
    for (final ch in channels) {
      if (!ConnectSnapshotCodec.isDesktopManagedChannel(ch)) continue;
      final sourceId = ch['sourceId'];
      final key = _channelKey(ch);
      if (sourceId is! String || key == null) continue;
      managedCountBySource[sourceId] =
          (managedCountBySource[sourceId] ?? 0) + 1;
      final remoteCh = remoteChannelsByKey[key];
      final isPriority =
          remoteCh == null ||
          (localChannelKeys.contains(key) && !_deepEqual(ch, remoteCh));
      if (isPriority) {
        priorityKeys.add(key);
        priorityBySource
            .putIfAbsent(sourceId, () => <Map<String, Object?>>[])
            .add(ch);
      }
    }

    final overflowSources = <String>{
      for (final entry in priorityBySource.entries)
        if ((managedCountBySource[entry.key] ?? 0) > cap) entry.key,
    };
    if (overflowSources.isEmpty) return channels;

    final remoteBudgetBySource = <String, int>{
      for (final sourceId in overflowSources)
        sourceId: (cap - priorityBySource[sourceId]!.length).clamp(0, cap),
    };
    final remoteEmittedBySource = <String, int>{};
    final deferredBySource = <String, List<Map<String, Object?>>>{};
    final out = <Map<String, Object?>>[];

    for (final ch in channels) {
      final sourceId = ch['sourceId'];
      if (sourceId is! String ||
          !overflowSources.contains(sourceId) ||
          !ConnectSnapshotCodec.isDesktopManagedChannel(ch)) {
        out.add(ch);
        continue;
      }
      final key = _channelKey(ch);
      if (key != null && priorityKeys.contains(key)) {
        // Priority local channel: emitted in the guaranteed in-cap slot below.
        continue;
      }
      final emitted = remoteEmittedBySource[sourceId] ?? 0;
      if (emitted < remoteBudgetBySource[sourceId]!) {
        remoteEmittedBySource[sourceId] = emitted + 1;
        out.add(ch);
      } else {
        deferredBySource
            .putIfAbsent(sourceId, () => <Map<String, Object?>>[])
            .add(ch);
      }
    }

    for (final sourceId in overflowSources) {
      out.addAll(priorityBySource[sourceId]!);
      out.addAll(deferredBySource[sourceId] ?? const []);
    }
    return out;
  }

  static List<String> _orderedKeys(
    List<List<Map<String, Object?>>> lists,
    String? Function(Map<String, Object?>) keyOf,
  ) {
    final out = <String>[];
    final seen = <String>{};
    for (final list in lists) {
      for (final item in list) {
        final key = keyOf(item);
        if (key != null && key.isNotEmpty && seen.add(key)) {
          out.add(key);
        }
      }
    }
    return out;
  }

  static bool _deepEqual(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map<Object?, Object?> && b is Map<Object?, Object?>) {
      if (a.length != b.length) return false;
      for (final entry in a.entries) {
        if (!b.containsKey(entry.key) ||
            !_deepEqual(entry.value, b[entry.key])) {
          return false;
        }
      }
      return true;
    }
    if (a is List<Object?> && b is List<Object?>) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_deepEqual(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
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

  static Object? _deepCopy(Object? value) {
    if (value is Map<Object?, Object?>) {
      return {
        for (final entry in value.entries)
          if (entry.key is String) entry.key as String: _deepCopy(entry.value),
      };
    }
    if (value is List<Object?>) {
      return [for (final item in value) _deepCopy(item)];
    }
    return value;
  }
}

class _SourceMergeResult {
  const _SourceMergeResult({
    required this.sources,
    required this.survivingIds,
    required this.resurrectedLocalIds,
    required this.resurrectedRemoteIds,
  });

  final List<Map<String, Object?>> sources;
  final Set<String> survivingIds;
  final Set<String> resurrectedLocalIds;
  final Set<String> resurrectedRemoteIds;
}
