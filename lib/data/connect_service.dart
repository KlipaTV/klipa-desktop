import 'dart:typed_data';

import '../domain/playlist_source.dart';
import 'connect_client.dart';
import 'connect_crypto.dart';
import 'connect_merge.dart';
import 'connect_snapshot_codec.dart';
import 'library_store.dart';
import 'playlist_import_service.dart';

enum ConnectSyncError {
  alreadyConnected,
  notConnected,
  invalidCode,
  householdNotFound,
  householdDeletedOnServer,
  unauthorized,
  disabled,
  payloadTooLarge,
  sourceLimitExceeded,
  rateLimited,
  capacity,
  conflict,
  rollbackDetected,
  unsupportedVersion,
  corruptSnapshot,
  network,
  unexpected,
}

class ConnectSyncException implements Exception {
  const ConnectSyncException(this.error);

  final ConnectSyncError error;

  String get userMessage => switch (error) {
    ConnectSyncError.alreadyConnected =>
      'This desktop is already connected to a household.',
    ConnectSyncError.notConnected =>
      'This desktop is not connected to a household.',
    ConnectSyncError.invalidCode =>
      'Enter a valid 52-character recovery code or Klipa Connect QR link.',
    ConnectSyncError.householdNotFound =>
      'No household was found for that recovery code. Check the code and try again.',
    ConnectSyncError.householdDeletedOnServer =>
      'This household was deleted from the server. Disconnect this desktop to keep your local library or create a new household.',
    ConnectSyncError.unauthorized =>
      'The server rejected the household key. Check your recovery code.',
    ConnectSyncError.disabled =>
      'Klipa Connect is temporarily unavailable. Try again in a moment.',
    ConnectSyncError.payloadTooLarge =>
      'Your library exceeds the encrypted sync size limit.',
    ConnectSyncError.sourceLimitExceeded =>
      'Merging would exceed this desktop’s 20-source limit. Remove a source or choose Replace instead.',
    ConnectSyncError.rateLimited =>
      'Too many sync requests. Wait a minute and try again.',
    ConnectSyncError.capacity =>
      'The sync server is at capacity right now. Try again later.',
    ConnectSyncError.conflict =>
      'Another device updated the household at the same time. Sync again to finish.',
    ConnectSyncError.rollbackDetected =>
      'The server returned an inconsistent or older snapshot version. Sync was stopped to protect your library.',
    ConnectSyncError.unsupportedVersion =>
      'This household uses a newer snapshot format. Update Klipa Player before syncing.',
    ConnectSyncError.corruptSnapshot =>
      'The encrypted snapshot could not be verified or read.',
    ConnectSyncError.network =>
      'Could not reach klipa.tv. Check your connection and try again.',
    ConnectSyncError.unexpected =>
      'Sync failed unexpectedly. Try again in a moment.',
  };

  @override
  String toString() => 'ConnectSyncException($error)';
}

class ConnectStatus {
  const ConnectStatus({
    required this.isConnected,
    this.lastSyncedVersion = 0,
    this.lastSyncedAt,
  });

  const ConnectStatus.disconnected()
    : isConnected = false,
      lastSyncedVersion = 0,
      lastSyncedAt = null;

  final bool isConnected;
  final int lastSyncedVersion;
  final DateTime? lastSyncedAt;
}

enum ConnectSyncOutcomeKind {
  created,
  joined,
  upToDate,
  pulled,
  pushed,
  merged,
}

class ConnectSyncOutcome {
  const ConnectSyncOutcome({
    required this.kind,
    required this.version,
    required this.libraryChanged,
    this.syncedAt,
    this.recoveryCode,
  });

  final ConnectSyncOutcomeKind kind;
  final int version;
  final bool libraryChanged;
  final DateTime? syncedAt;
  final String? recoveryCode;
}

/// Orchestrates user-triggered end-to-end encrypted household sync against
/// klipa.tv's `/sync/v1/snapshot` endpoint.
class ConnectService {
  ConnectService({
    required ConnectLibraryStore store,
    ConnectTransport Function()? transportFactory,
    String appVersion = 'desktop-0.1.7',
    DateTime Function()? clock,
  }) : _store = store,
       _transportFactory = transportFactory ?? HttpConnectTransport.new,
       _appVersion = appVersion,
       _clock = clock ?? DateTime.now;

  static const int _maxConflictRetries = 4;

  final ConnectLibraryStore _store;
  final ConnectTransport Function() _transportFactory;
  final String _appVersion;
  final DateTime Function() _clock;

  Future<ConnectStatus> readStatus() async {
    final persisted = await _store.readConnectState();
    if (persisted == null) return const ConnectStatus.disconnected();
    persisted.masterKey.fillRange(0, persisted.masterKey.length, 0);
    return ConnectStatus(
      isConnected: true,
      lastSyncedVersion: persisted.lastSyncedVersion,
      lastSyncedAt: persisted.lastSyncedAt,
    );
  }

  Future<String?> readRecoveryCode() async {
    final persisted = await _store.readConnectState();
    if (persisted == null) return null;
    try {
      return ConnectCrypto.encodeRecoveryCode(persisted.masterKey);
    } finally {
      persisted.masterKey.fillRange(0, persisted.masterKey.length, 0);
    }
  }

  Future<ConnectSyncOutcome> createHousehold() async {
    final existing = await _store.readConnectState();
    if (existing != null) {
      existing.masterKey.fillRange(0, existing.masterKey.length, 0);
      throw const ConnectSyncException(ConnectSyncError.alreadyConnected);
    }

    final pendingKey = await _store.readPendingCreateKey();
    final bool reusingPending;
    final ConnectKeys keys;
    if (pendingKey != null) {
      reusingPending = true;
      try {
        keys = await ConnectCrypto.deriveKeys(pendingKey);
      } finally {
        pendingKey.fillRange(0, pendingKey.length, 0);
      }
    } else {
      reusingPending = false;
      keys = await ConnectCrypto.generate();
      await _store.writePendingCreateKey(Uint8List.fromList(keys.masterKey));
    }

    final transport = _transportFactory();
    try {
      final now = _clock().toUtc();
      if (reusingPending) {
        final probe = await _wrapTransport(() => transport.fetch(keys));
        if (probe is ConnectFetchSnapshot) {
          final remotePayload = await _openAndValidateRemote(
            probe.ciphertext,
            keys: keys,
            version: probe.version,
          );
          final syncedAt = probe.updatedAt ?? now;
          final baseEnvelope = await _sealBaseChecked(
            remotePayload,
            keys: keys,
            version: probe.version,
          );
          await _store.writeConnectStateAndBase(
            ConnectPersistedState(
              masterKey: Uint8List.fromList(keys.masterKey),
              lastSyncedVersion: probe.version,
              lastSyncedAt: syncedAt,
            ),
            base: ConnectPersistedBase(
              version: probe.version,
              envelope: baseEnvelope,
            ),
            clearPendingCreate: true,
          );
          return ConnectSyncOutcome(
            kind: ConnectSyncOutcomeKind.created,
            version: probe.version,
            libraryChanged: false,
            syncedAt: syncedAt,
            recoveryCode: keys.recoveryCode,
          );
        }
      }

      final localSources = await _store.exportConnectSources();
      final payload = ConnectSnapshotCodec.buildLocalWirePayload(
        localSources: localSources,
        basePayload: null,
        appVersion: _appVersion,
        nowUtc: now,
      );
      final Uint8List ciphertext;
      try {
        ciphertext = await _sealRemoteChecked(payload, keys: keys, version: 1);
      } on ConnectSyncException catch (error) {
        if (error.error == ConnectSyncError.payloadTooLarge) {
          await _store.clearPendingCreateKey();
        }
        rethrow;
      }

      final result = await _wrapTransport(
        () => transport.push(keys, baseVersion: 0, ciphertext: ciphertext),
      );
      if (result is! ConnectPushOk) {
        throw const ConnectSyncException(ConnectSyncError.conflict);
      }

      final syncedAt = result.updatedAt ?? now;
      final baseEnvelope = await _sealBaseChecked(
        payload,
        keys: keys,
        version: result.version,
      );
      await _store.writeConnectStateAndBase(
        ConnectPersistedState(
          masterKey: Uint8List.fromList(keys.masterKey),
          lastSyncedVersion: result.version,
          lastSyncedAt: syncedAt,
        ),
        base: ConnectPersistedBase(
          version: result.version,
          envelope: baseEnvelope,
        ),
        clearPendingCreate: true,
      );
      return ConnectSyncOutcome(
        kind: ConnectSyncOutcomeKind.created,
        version: result.version,
        libraryChanged: false,
        syncedAt: syncedAt,
        recoveryCode: keys.recoveryCode,
      );
    } finally {
      transport.close();
      keys.dispose();
    }
  }

  Future<ConnectSyncOutcome> joinHousehold(
    String rawCodeOrQr, {
    required bool mergeWithLocal,
    Future<void> Function()? onLibraryApplied,
  }) async {
    final existing = await _store.readConnectState();
    if (existing != null) {
      existing.masterKey.fillRange(0, existing.masterKey.length, 0);
      throw const ConnectSyncException(ConnectSyncError.alreadyConnected);
    }

    final ConnectKeys keys;
    try {
      keys = await ConnectCrypto.fromUserInput(rawCodeOrQr);
    } on ConnectCryptoException {
      throw const ConnectSyncException(ConnectSyncError.invalidCode);
    }

    final transport = _transportFactory();
    try {
      final fetched = await _wrapTransport(() => transport.fetch(keys));
      if (fetched is ConnectFetchNotFound) {
        throw const ConnectSyncException(ConnectSyncError.householdNotFound);
      }
      if (fetched is! ConnectFetchSnapshot) {
        throw const ConnectSyncException(ConnectSyncError.unexpected);
      }

      final remotePayload = await _openAndValidateRemote(
        fetched.ciphertext,
        keys: keys,
        version: fetched.version,
      );
      final now = _clock().toUtc();
      final syncedAt = fetched.updatedAt ?? now;
      final localSources = await _store.exportConnectSources();
      final existingPrivateAccess = mergeWithLocal
          ? _privateAccessMap(localSources)
          : const <String, bool>{};
      final existingLocalFiles = mergeWithLocal
          ? _localFileLocationsMap(localSources)
          : const <String, String>{};
      final remoteBaseEnvelope = await _sealBaseChecked(
        remotePayload,
        keys: keys,
        version: fetched.version,
      );

      if (!mergeWithLocal || localSources.isEmpty) {
        final extracted = ConnectSnapshotCodec.extractDesktopLibrary(
          remotePayload,
          existingPrivateAccess: existingPrivateAccess,
          existingLocalFileLocations: existingLocalFiles,
        );
        await _store.applyConnectSources(
          extracted?.sources,
          preserveExistingPrivateAccess: false,
          connectState: ConnectPersistedState(
            masterKey: Uint8List.fromList(keys.masterKey),
            lastSyncedVersion: fetched.version,
            lastSyncedAt: syncedAt,
          ),
          base: ConnectPersistedBase(
            version: fetched.version,
            envelope: remoteBaseEnvelope,
          ),
          clearPendingCreate: true,
        );
        if (extracted != null) {
          await onLibraryApplied?.call();
        }
        return ConnectSyncOutcome(
          kind: ConnectSyncOutcomeKind.joined,
          version: fetched.version,
          libraryChanged: extracted != null,
          syncedAt: syncedAt,
        );
      }

      final localPayload = ConnectSnapshotCodec.buildLocalWirePayload(
        localSources: localSources,
        basePayload: null,
        appVersion: _appVersion,
        nowUtc: now,
      );
      final merged = await ConnectMerge.mergeAsync(
        base: null,
        local: localPayload,
        remote: remotePayload,
        appVersion: _appVersion,
        nowUtc: now,
      );

      final localIds = {for (final s in localSources) s.source.id};
      final mergedExtracted = ConnectSnapshotCodec.extractDesktopLibrary(
        merged,
        existingPrivateAccess: existingPrivateAccess,
        existingLocalFileLocations: existingLocalFiles,
      );
      if (mergedExtracted != null &&
          mergedExtracted.omittedSourceIds.any(localIds.contains)) {
        throw const ConnectSyncException(ConnectSyncError.sourceLimitExceeded);
      }

      if (await ConnectMerge.semanticallyEqualAsync(merged, remotePayload)) {
        final remoteExtracted = ConnectSnapshotCodec.extractDesktopLibrary(
          remotePayload,
          existingPrivateAccess: existingPrivateAccess,
          existingLocalFileLocations: existingLocalFiles,
        );
        if (remoteExtracted != null &&
            remoteExtracted.omittedSourceIds.any(localIds.contains)) {
          throw const ConnectSyncException(
            ConnectSyncError.sourceLimitExceeded,
          );
        }
        await _store.applyConnectSources(
          remoteExtracted?.sources,
          preserveExistingPrivateAccess: true,
          connectState: ConnectPersistedState(
            masterKey: Uint8List.fromList(keys.masterKey),
            lastSyncedVersion: fetched.version,
            lastSyncedAt: syncedAt,
          ),
          base: ConnectPersistedBase(
            version: fetched.version,
            envelope: remoteBaseEnvelope,
          ),
          clearPendingCreate: true,
        );
        if (remoteExtracted != null) {
          await onLibraryApplied?.call();
        }
        return ConnectSyncOutcome(
          kind: ConnectSyncOutcomeKind.joined,
          version: fetched.version,
          libraryChanged: remoteExtracted != null,
          syncedAt: syncedAt,
        );
      }

      // Defer SQLite mutation until the outgoing PUT converges so a failed
      // upload never leaves SQLite or connect_base half-updated.
      return await _pushWithRetries(
        transport: transport,
        keys: keys,
        baseVersion: fetched.version,
        basePayload: remotePayload,
        candidatePayload: merged,
        localSourceIds: localIds,
        hadBaseOverflow: ConnectSnapshotCodec.hasCapacityOverflow(
          remotePayload,
        ),
        existingPrivateAccess: existingPrivateAccess,
        existingLocalFiles: existingLocalFiles,
        libraryNeedsApply: mergedExtracted != null,
        clearPendingCreate: true,
        outcomeKindOnPush: ConnectSyncOutcomeKind.joined,
        onLibraryApplied: onLibraryApplied,
      );
    } finally {
      transport.close();
      keys.dispose();
    }
  }

  Future<ConnectSyncOutcome> syncNow({
    Future<void> Function()? onLibraryApplied,
  }) async {
    final persisted = await _store.readConnectState();
    if (persisted == null) {
      throw const ConnectSyncException(ConnectSyncError.notConnected);
    }

    final ConnectKeys keys;
    try {
      keys = await ConnectCrypto.deriveKeys(persisted.masterKey);
    } finally {
      persisted.masterKey.fillRange(0, persisted.masterKey.length, 0);
    }

    final transport = _transportFactory();
    try {
      final basePayload = await _loadVerifiedLocalBase(
        keys,
        expectedVersion: persisted.lastSyncedVersion,
      );
      final localSources = await _store.exportConnectSources();
      final localIds = {for (final s in localSources) s.source.id};
      final existingPrivateAccess = _privateAccessMap(localSources);
      final existingLocalFiles = _localFileLocationsMap(localSources);
      final now = _clock().toUtc();
      final localPayload = ConnectSnapshotCodec.buildLocalWirePayload(
        localSources: localSources,
        basePayload: basePayload,
        appVersion: _appVersion,
        nowUtc: now,
      );

      final baseHasOverflow = ConnectSnapshotCodec.hasCapacityOverflow(
        basePayload,
      );
      final canConditionalGet =
          basePayload != null && persisted.lastSyncedVersion > 0;
      final fetched = await _wrapTransport(
        () => transport.fetch(
          keys,
          ifNoneMatchVersion: canConditionalGet
              ? persisted.lastSyncedVersion
              : null,
        ),
      );

      switch (fetched) {
        case ConnectFetchNotFound():
          if (persisted.lastSyncedVersion > 0) {
            throw const ConnectSyncException(
              ConnectSyncError.householdDeletedOnServer,
            );
          }
          return await _pushWithRetries(
            transport: transport,
            keys: keys,
            baseVersion: 0,
            basePayload: null,
            candidatePayload: localPayload,
            localSourceIds: localIds,
            hadBaseOverflow: baseHasOverflow,
            existingPrivateAccess: existingPrivateAccess,
            existingLocalFiles: existingLocalFiles,
            libraryNeedsApply: false,
            outcomeKindOnPush: ConnectSyncOutcomeKind.pushed,
            onLibraryApplied: onLibraryApplied,
          );

        case ConnectFetchNotModified(:final version):
          if (!canConditionalGet || version != persisted.lastSyncedVersion) {
            throw const ConnectSyncException(ConnectSyncError.rollbackDetected);
          }
          if (await ConnectMerge.semanticallyEqualAsync(
            localPayload,
            basePayload,
          )) {
            return ConnectSyncOutcome(
              kind: ConnectSyncOutcomeKind.upToDate,
              version: version,
              libraryChanged: false,
              syncedAt: persisted.lastSyncedAt,
            );
          }
          return await _pushWithRetries(
            transport: transport,
            keys: keys,
            baseVersion: version,
            basePayload: basePayload,
            candidatePayload: localPayload,
            localSourceIds: localIds,
            hadBaseOverflow: baseHasOverflow,
            existingPrivateAccess: existingPrivateAccess,
            existingLocalFiles: existingLocalFiles,
            libraryNeedsApply: false,
            outcomeKindOnPush: ConnectSyncOutcomeKind.pushed,
            onLibraryApplied: onLibraryApplied,
          );

        case ConnectFetchSnapshot(
          :final version,
          :final ciphertext,
          :final updatedAt,
        ):
          if (version < persisted.lastSyncedVersion) {
            throw const ConnectSyncException(ConnectSyncError.rollbackDetected);
          }
          final remotePayload = await _openAndValidateRemote(
            ciphertext,
            keys: keys,
            version: version,
          );
          final syncedAt = updatedAt ?? now;
          final remoteBaseEnvelope = await _sealBaseChecked(
            remotePayload,
            keys: keys,
            version: version,
          );

          final hasCapacityOverflow =
              baseHasOverflow ||
              ConnectSnapshotCodec.hasCapacityOverflow(remotePayload);
          final localUnchanged =
              basePayload != null &&
              await ConnectMerge.semanticallyEqualAsync(
                localPayload,
                basePayload,
              );

          if (localUnchanged) {
            // Reordering sources or channels above Desktop's capacity caps can
            // shift omitted entries inside the cap; never skip the eviction
            // guard or SQLite alignment on order-only changes when overflow exists.
            final unchangedVsRemote =
                !hasCapacityOverflow &&
                await ConnectMerge.semanticallyEqualAsync(
                  localPayload,
                  remotePayload,
                );
            if (unchangedVsRemote) {
              await _store.writeConnectStateAndBase(
                ConnectPersistedState(
                  masterKey: Uint8List.fromList(keys.masterKey),
                  lastSyncedVersion: version,
                  lastSyncedAt: syncedAt,
                ),
                base: ConnectPersistedBase(
                  version: version,
                  envelope: remoteBaseEnvelope,
                ),
              );
              return ConnectSyncOutcome(
                kind: ConnectSyncOutcomeKind.upToDate,
                version: version,
                libraryChanged: false,
                syncedAt: syncedAt,
              );
            }
            final extracted = ConnectSnapshotCodec.extractDesktopLibrary(
              remotePayload,
              existingPrivateAccess: existingPrivateAccess,
              existingLocalFileLocations: existingLocalFiles,
            );
            if (extracted != null &&
                extracted.omittedSourceIds.any(localIds.contains)) {
              throw const ConnectSyncException(
                ConnectSyncError.sourceLimitExceeded,
              );
            }
            await _store.applyConnectSources(
              extracted?.sources,
              preserveExistingPrivateAccess: true,
              connectState: ConnectPersistedState(
                masterKey: Uint8List.fromList(keys.masterKey),
                lastSyncedVersion: version,
                lastSyncedAt: syncedAt,
              ),
              base: ConnectPersistedBase(
                version: version,
                envelope: remoteBaseEnvelope,
              ),
            );
            if (extracted != null) {
              await onLibraryApplied?.call();
            }
            return ConnectSyncOutcome(
              kind: ConnectSyncOutcomeKind.pulled,
              version: version,
              libraryChanged: extracted != null,
              syncedAt: syncedAt,
            );
          }

          final merged = await ConnectMerge.mergeAsync(
            base: basePayload,
            local: localPayload,
            remote: remotePayload,
            appVersion: _appVersion,
            nowUtc: now,
          );
          final localChangedByMerge =
              !(await ConnectMerge.semanticallyEqualAsync(
                merged,
                localPayload,
              ));

          final shouldApply = localChangedByMerge || hasCapacityOverflow;
          if (shouldApply) {
            final extracted = ConnectSnapshotCodec.extractDesktopLibrary(
              merged,
              existingPrivateAccess: existingPrivateAccess,
              existingLocalFileLocations: existingLocalFiles,
            );
            if (extracted != null &&
                extracted.omittedSourceIds.any(localIds.contains)) {
              throw const ConnectSyncException(
                ConnectSyncError.sourceLimitExceeded,
              );
            }
          }

          if (await ConnectMerge.semanticallyEqualAsync(
            merged,
            remotePayload,
          )) {
            var didApplyLibrary = false;
            if (shouldApply) {
              final remoteExtracted =
                  ConnectSnapshotCodec.extractDesktopLibrary(
                    remotePayload,
                    existingPrivateAccess: existingPrivateAccess,
                    existingLocalFileLocations: existingLocalFiles,
                  );
              if (remoteExtracted != null &&
                  remoteExtracted.omittedSourceIds.any(localIds.contains)) {
                throw const ConnectSyncException(
                  ConnectSyncError.sourceLimitExceeded,
                );
              }
              await _store.applyConnectSources(
                remoteExtracted?.sources,
                preserveExistingPrivateAccess: true,
                connectState: ConnectPersistedState(
                  masterKey: Uint8List.fromList(keys.masterKey),
                  lastSyncedVersion: version,
                  lastSyncedAt: syncedAt,
                ),
                base: ConnectPersistedBase(
                  version: version,
                  envelope: remoteBaseEnvelope,
                ),
              );
              if (remoteExtracted != null) {
                didApplyLibrary = true;
                await onLibraryApplied?.call();
              }
            } else {
              await _store.writeConnectStateAndBase(
                ConnectPersistedState(
                  masterKey: Uint8List.fromList(keys.masterKey),
                  lastSyncedVersion: version,
                  lastSyncedAt: syncedAt,
                ),
                base: ConnectPersistedBase(
                  version: version,
                  envelope: remoteBaseEnvelope,
                ),
              );
            }
            return ConnectSyncOutcome(
              kind: didApplyLibrary
                  ? ConnectSyncOutcomeKind.pulled
                  : ConnectSyncOutcomeKind.upToDate,
              version: version,
              libraryChanged: didApplyLibrary,
              syncedAt: syncedAt,
            );
          }

          // Defer SQLite mutation until the outgoing PUT converges so a failed
          // upload never leaves SQLite or connect_base half-updated, and
          // revoked LAN permissions are applied with zero outgoing network gap.
          return await _pushWithRetries(
            transport: transport,
            keys: keys,
            baseVersion: version,
            basePayload: remotePayload,
            candidatePayload: merged,
            localSourceIds: localIds,
            hadBaseOverflow: hasCapacityOverflow,
            existingPrivateAccess: existingPrivateAccess,
            existingLocalFiles: existingLocalFiles,
            libraryNeedsApply: shouldApply,
            outcomeKindOnPush: localChangedByMerge
                ? ConnectSyncOutcomeKind.merged
                : ConnectSyncOutcomeKind.pushed,
            onLibraryApplied: onLibraryApplied,
          );
      }
    } finally {
      transport.close();
      keys.dispose();
    }
  }

  Future<void> disconnect() => _store.clearConnectState();

  Future<bool> deleteFromServer() async {
    final persisted = await _store.readConnectState();
    if (persisted == null) {
      throw const ConnectSyncException(ConnectSyncError.notConnected);
    }

    final ConnectKeys keys;
    try {
      keys = await ConnectCrypto.deriveKeys(persisted.masterKey);
    } finally {
      persisted.masterKey.fillRange(0, persisted.masterKey.length, 0);
    }

    final transport = _transportFactory();
    try {
      final deleted = await _wrapTransport(
        () => transport.deleteHousehold(keys),
      );
      await _store.clearConnectState();
      return deleted;
    } finally {
      transport.close();
      keys.dispose();
    }
  }

  Future<ConnectSyncOutcome> _pushWithRetries({
    required ConnectTransport transport,
    required ConnectKeys keys,
    required int baseVersion,
    required Map<String, Object?>? basePayload,
    required Map<String, Object?> candidatePayload,
    required Set<String> localSourceIds,
    required bool hadBaseOverflow,
    required Map<String, bool> existingPrivateAccess,
    required Map<String, String> existingLocalFiles,
    required bool libraryNeedsApply,
    bool clearPendingCreate = false,
    required ConnectSyncOutcomeKind outcomeKindOnPush,
    Future<void> Function()? onLibraryApplied,
  }) async {
    var currentBaseVersion = baseVersion;
    var currentBasePayload = basePayload;
    var currentCandidate = candidatePayload;
    var hadOverflow = hadBaseOverflow;
    var needsApply = libraryNeedsApply;

    for (var attempt = 0; attempt <= _maxConflictRetries; attempt++) {
      final nextVersion = currentBaseVersion + 1;
      final ciphertext = await _sealRemoteChecked(
        currentCandidate,
        keys: keys,
        version: nextVersion,
      );

      final pushResult = await _wrapTransport(
        () => transport.push(
          keys,
          baseVersion: currentBaseVersion,
          ciphertext: ciphertext,
        ),
      );

      if (pushResult is ConnectPushOk) {
        final syncedAt = pushResult.updatedAt ?? _clock().toUtc();
        final baseEnvelope = await _sealBaseChecked(
          currentCandidate,
          keys: keys,
          version: pushResult.version,
        );
        final persistedState = ConnectPersistedState(
          masterKey: Uint8List.fromList(keys.masterKey),
          lastSyncedVersion: pushResult.version,
          lastSyncedAt: syncedAt,
        );
        final persistedBase = ConnectPersistedBase(
          version: pushResult.version,
          envelope: baseEnvelope,
        );
        var libraryChanged = false;
        if (needsApply || hadOverflow) {
          // Commit the pushed snapshot's desktop projection atomically with the
          // cursor and saved base so SQLite and connect_base stay aligned.
          final extracted = ConnectSnapshotCodec.extractDesktopLibrary(
            currentCandidate,
            existingPrivateAccess: existingPrivateAccess,
            existingLocalFileLocations: existingLocalFiles,
          );
          if (extracted != null &&
              !extracted.omittedSourceIds.any(localSourceIds.contains)) {
            await _store.applyConnectSources(
              extracted.sources,
              preserveExistingPrivateAccess: true,
              connectState: persistedState,
              base: persistedBase,
              clearPendingCreate: clearPendingCreate,
            );
            libraryChanged = true;
            await onLibraryApplied?.call();
          } else {
            await _store.writeConnectStateAndBase(
              persistedState,
              base: persistedBase,
              clearPendingCreate: clearPendingCreate,
            );
          }
        } else {
          await _store.writeConnectStateAndBase(
            persistedState,
            base: persistedBase,
            clearPendingCreate: clearPendingCreate,
          );
        }
        return ConnectSyncOutcome(
          kind: outcomeKindOnPush,
          version: pushResult.version,
          libraryChanged: libraryChanged,
          syncedAt: syncedAt,
        );
      }

      final reportedVersion =
          (pushResult as ConnectPushConflict).currentVersion;
      if (reportedVersion <= currentBaseVersion) {
        throw const ConnectSyncException(ConnectSyncError.rollbackDetected);
      }

      if (attempt == _maxConflictRetries) {
        throw const ConnectSyncException(ConnectSyncError.conflict);
      }

      // Conflict: fetch fresh remote, verify strict monotonicity against the
      // conflict version reported by the relay, 3-way merge in memory, verify
      // the 20-source guard, and commit only once the sync converges.
      final fresh = await _wrapTransport(() => transport.fetch(keys));
      if (fresh is ConnectFetchNotFound) {
        throw const ConnectSyncException(
          ConnectSyncError.householdDeletedOnServer,
        );
      }
      if (fresh is! ConnectFetchSnapshot) {
        throw const ConnectSyncException(ConnectSyncError.unexpected);
      }
      if (fresh.version < reportedVersion ||
          fresh.version <= currentBaseVersion) {
        throw const ConnectSyncException(ConnectSyncError.rollbackDetected);
      }

      final freshRemote = await _openAndValidateRemote(
        fresh.ciphertext,
        keys: keys,
        version: fresh.version,
      );
      hadOverflow =
          hadOverflow || ConnectSnapshotCodec.hasCapacityOverflow(freshRemote);
      final now = _clock().toUtc();
      final merged = await ConnectMerge.mergeAsync(
        base: currentBasePayload,
        local: currentCandidate,
        remote: freshRemote,
        appVersion: _appVersion,
        nowUtc: now,
      );
      final changed = !(await ConnectMerge.semanticallyEqualAsync(
        merged,
        currentCandidate,
      ));
      if (changed || hadOverflow) {
        needsApply = true;
        final extracted = ConnectSnapshotCodec.extractDesktopLibrary(
          merged,
          existingPrivateAccess: existingPrivateAccess,
          existingLocalFileLocations: existingLocalFiles,
        );
        if (extracted != null &&
            extracted.omittedSourceIds.any(localSourceIds.contains)) {
          throw const ConnectSyncException(
            ConnectSyncError.sourceLimitExceeded,
          );
        }
      }

      currentBaseVersion = fresh.version;
      currentBasePayload = freshRemote;
      currentCandidate = merged;

      if (await ConnectMerge.semanticallyEqualAsync(
        currentCandidate,
        freshRemote,
      )) {
        final freshBaseEnvelope = await _sealBaseChecked(
          freshRemote,
          keys: keys,
          version: fresh.version,
        );
        final persistedState = ConnectPersistedState(
          masterKey: Uint8List.fromList(keys.masterKey),
          lastSyncedVersion: fresh.version,
          lastSyncedAt: fresh.updatedAt ?? now,
        );
        final persistedBase = ConnectPersistedBase(
          version: fresh.version,
          envelope: freshBaseEnvelope,
        );
        var libraryChanged = false;
        if (needsApply) {
          final remoteExtracted = ConnectSnapshotCodec.extractDesktopLibrary(
            freshRemote,
            existingPrivateAccess: existingPrivateAccess,
            existingLocalFileLocations: existingLocalFiles,
          );
          if (remoteExtracted != null &&
              remoteExtracted.omittedSourceIds.any(localSourceIds.contains)) {
            throw const ConnectSyncException(
              ConnectSyncError.sourceLimitExceeded,
            );
          }
          await _store.applyConnectSources(
            remoteExtracted?.sources,
            preserveExistingPrivateAccess: true,
            connectState: persistedState,
            base: persistedBase,
            clearPendingCreate: clearPendingCreate,
          );
          if (remoteExtracted != null) {
            libraryChanged = true;
            await onLibraryApplied?.call();
          }
        } else {
          await _store.writeConnectStateAndBase(
            persistedState,
            base: persistedBase,
            clearPendingCreate: clearPendingCreate,
          );
        }
        return ConnectSyncOutcome(
          kind: ConnectSyncOutcomeKind.merged,
          version: fresh.version,
          libraryChanged: libraryChanged,
          syncedAt: fresh.updatedAt ?? now,
        );
      }
    }

    throw const ConnectSyncException(ConnectSyncError.conflict);
  }

  Future<Map<String, Object?>?> _loadVerifiedLocalBase(
    ConnectKeys keys, {
    required int expectedVersion,
  }) async {
    if (expectedVersion <= 0) return null;
    final stored = await _store.readConnectBase();
    if (stored == null || stored.version != expectedVersion) return null;
    try {
      final decoded = await ConnectCrypto.openLocalBase(
        stored.envelope,
        keys: keys,
        version: expectedVersion,
      );
      ConnectSnapshotCodec.validateWirePayload(decoded);
      return decoded;
    } on ConnectCryptoException {
      return null;
    } on ConnectSnapshotFormatException {
      return null;
    } on ConnectSnapshotVersionException {
      return null;
    }
  }

  Future<Uint8List> _sealRemoteChecked(
    Map<String, Object?> payload, {
    required ConnectKeys keys,
    required int version,
  }) async {
    try {
      final ciphertext = await ConnectCrypto.sealRemote(
        payload,
        keys: keys,
        version: version,
      );
      if (ciphertext.length > HttpConnectTransport.maxCiphertextBytes) {
        throw const ConnectSyncException(ConnectSyncError.payloadTooLarge);
      }
      return ciphertext;
    } on ConnectCryptoException catch (error) {
      throw switch (error.error) {
        ConnectCryptoError.decompressedTooLarge => const ConnectSyncException(
          ConnectSyncError.payloadTooLarge,
        ),
        _ => const ConnectSyncException(ConnectSyncError.unexpected),
      };
    }
  }

  Future<Uint8List> _sealBaseChecked(
    Map<String, Object?> payload, {
    required ConnectKeys keys,
    required int version,
  }) async {
    try {
      final envelope = await ConnectCrypto.sealLocalBase(
        payload,
        keys: keys,
        version: version,
      );
      if (envelope.length > HttpConnectTransport.maxCiphertextBytes) {
        throw const ConnectSyncException(ConnectSyncError.payloadTooLarge);
      }
      return envelope;
    } on ConnectCryptoException catch (error) {
      throw switch (error.error) {
        ConnectCryptoError.decompressedTooLarge => const ConnectSyncException(
          ConnectSyncError.payloadTooLarge,
        ),
        _ => const ConnectSyncException(ConnectSyncError.unexpected),
      };
    }
  }

  Future<Map<String, Object?>> _openAndValidateRemote(
    Uint8List ciphertext, {
    required ConnectKeys keys,
    required int version,
  }) async {
    try {
      final payload = await ConnectCrypto.openRemote(
        ciphertext,
        keys: keys,
        version: version,
      );
      ConnectSnapshotCodec.validateWirePayload(payload);
      return payload;
    } on ConnectSnapshotVersionException {
      throw const ConnectSyncException(ConnectSyncError.unsupportedVersion);
    } on ConnectSnapshotFormatException {
      throw const ConnectSyncException(ConnectSyncError.corruptSnapshot);
    } on ConnectCryptoException catch (error) {
      throw switch (error.error) {
        ConnectCryptoError.decompressedTooLarge => const ConnectSyncException(
          ConnectSyncError.payloadTooLarge,
        ),
        _ => const ConnectSyncException(ConnectSyncError.corruptSnapshot),
      };
    }
  }

  Future<T> _wrapTransport<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on ConnectHttpException catch (error) {
      throw ConnectSyncException(switch (error.kind) {
        ConnectHttpErrorKind.disabled => ConnectSyncError.disabled,
        ConnectHttpErrorKind.notFound =>
          ConnectSyncError.householdDeletedOnServer,
        ConnectHttpErrorKind.unauthorized => ConnectSyncError.unauthorized,
        ConnectHttpErrorKind.payloadTooLarge =>
          ConnectSyncError.payloadTooLarge,
        ConnectHttpErrorKind.rateLimited => ConnectSyncError.rateLimited,
        ConnectHttpErrorKind.capacity => ConnectSyncError.capacity,
        ConnectHttpErrorKind.network => ConnectSyncError.network,
        ConnectHttpErrorKind.unexpected => ConnectSyncError.unexpected,
      });
    }
  }

  static Map<String, bool> _privateAccessMap(
    List<ConnectStoredSource> sources,
  ) => {for (final s in sources) s.source.id: s.source.allowsPrivateNetwork};

  static Map<String, String> _localFileLocationsMap(
    List<ConnectStoredSource> sources,
  ) => {
    for (final s in sources)
      if (s.source.kind == PlaylistSourceKind.localFile &&
          s.source.location != PlaylistImportService.syncedLocalFileSentinel)
        s.source.id: s.source.location,
  };
}
