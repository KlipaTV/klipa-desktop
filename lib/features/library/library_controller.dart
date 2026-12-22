import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop_l10n.dart';
import '../../app/remote_artwork.dart';
import '../../core/natural_order.dart';
import '../../core/security/network_policy.dart';
import '../../core/security/sensitive_data_redactor.dart';
import '../../data/encrypted_library_database.dart';
import '../../data/library_store.dart';
import '../../data/local_epg_service.dart';
import '../../data/playlist_import_service.dart';
import '../../domain/channel.dart';
import '../../domain/channel_identity.dart';
import '../../domain/channel_schedule.dart';
import '../../domain/library_navigation.dart';
import '../../domain/library_source.dart';
import '../../domain/playlist_source.dart';
import 'library_state.dart';

final playlistImportServiceProvider = Provider<PlaylistImportService>(
  (ref) => PlaylistImportService(),
);

final localEpgServiceProvider = Provider<LocalEpgService>(
  (ref) => LocalEpgService(),
);

final libraryStoreProvider = Provider<LibraryStore>(
  (ref) => Platform.isWindows || Platform.isLinux
      ? EncryptedLibraryStore()
      : const DisabledLibraryStore(),
);

final libraryControllerProvider =
    NotifierProvider<LibraryController, LibraryState>(LibraryController.new);

class LibraryController extends Notifier<LibraryState> {
  var _disposed = false;
  var _connectInProgress = false;
  final _favoriteWrites = <ChannelIdentity>{};
  Future<void> _navigationWrites = Future.value();
  Future<void> _favoriteWriteChain = Future.value();

  PlaylistImportService get _importer =>
      ref.read(playlistImportServiceProvider);

  LibraryStore get _store => ref.read(libraryStoreProvider);

  String _tr(String english, [Map<String, Object> values = const {}]) =>
      DesktopStrings(ref.read(desktopLocaleProvider)).tr(english, values);

  String _describe(Object error) =>
      _tr(const SensitiveDataRedactor().text(error.toString()));

  /// The user asked for something that reaches their provider, so logos and
  /// programme pictures may load too.
  void _allowArtwork() => ref.read(artworkAccessProvider.notifier).open();

  @override
  LibraryState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    unawaited(Future<void>.microtask(_restoreLibrary));
    return LibraryState(isLoading: true);
  }

  Future<void> importUrl(
    String value, {
    required bool allowPrivateNetwork,
    String? guideUrl,
  }) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !_isValidHttpShape(uri)) {
      state = state.copyWith(error: _tr('Enter a valid playlist address.'));
      return;
    }
    final normalizedGuide = guideUrl?.trim();
    if (normalizedGuide != null && normalizedGuide.isNotEmpty) {
      final guideUri = Uri.tryParse(normalizedGuide);
      if (guideUri == null || !_isValidHttpShape(guideUri)) {
        state = state.copyWith(
          error: _tr('Enter a valid XMLTV guide address.'),
        );
        return;
      }
    }
    await _import(
      () => _importer.fromUrl(uri, allowPrivateNetwork: allowPrivateNetwork),
      operationMessage: _tr('Importing channels…'),
      guideLocation: normalizedGuide?.isEmpty ?? true ? null : normalizedGuide,
    );
  }

  Future<void> importFile() async {
    await _import(
      _importer.fromFilePicker,
      operationMessage: _tr('Importing channels…'),
    );
  }

  Future<void> importXtream({
    required String server,
    required String username,
    required String password,
    required bool allowPrivateNetwork,
  }) async {
    final uri = Uri.tryParse(server.trim());
    if (uri == null) {
      state = state.copyWith(
        error: _tr('Enter a valid Xtream server address.'),
      );
      return;
    }
    await _import(
      () => _importer.fromXtream(
        server: uri,
        username: username.trim(),
        password: password,
        allowPrivateNetwork: allowPrivateNetwork,
      ),
      operationMessage: _tr('Signing in and importing channels…'),
      username: username.trim(),
      password: password,
    );
  }

  void search(String value) {
    state = state.copyWith(query: value);
  }

  void filterGroup(String? value) {
    if (state.isResetting || state.recoveryRequired || _connectInProgress) {
      return;
    }
    state = state.copyWith(selectedGroup: value, clearGroup: value == null);
    _queueNavigationSave();
  }

  void filterSource(String? sourceId) {
    if (state.isResetting || state.recoveryRequired || _connectInProgress) {
      return;
    }
    final sourceChannels = sourceId == null
        ? state.channels
        : state.channels
              .where((channel) => channel.sourceId == sourceId)
              .toList(growable: false);
    final keepGroup =
        state.selectedGroup == null ||
        sourceChannels.any((channel) => channel.group == state.selectedGroup);
    state = state.copyWith(
      selectedSourceId: sourceId,
      clearSource: sourceId == null,
      clearGroup: !keepGroup,
    );
    _queueNavigationSave();
  }

  void setFavoritesOnly(bool value) {
    state = state.copyWith(favoritesOnly: value);
  }

  /// Clears the source and category filters and shows the whole library, or
  /// only its favorites.
  void showAll({bool favoritesOnly = false}) {
    if (state.isResetting || state.recoveryRequired || _connectInProgress) {
      return;
    }
    state = state.copyWith(
      clearSource: true,
      clearGroup: true,
      favoritesOnly: favoritesOnly,
    );
    _queueNavigationSave();
  }

  /// Changes the interface language and keeps it with the library. Before the
  /// first import there is no library to keep it in, so the import saves it.
  void chooseLanguage(String code) {
    ref.read(desktopLocaleProvider.notifier).setLocale(code);
    if (state.sources.isNotEmpty) _queueNavigationSave();
  }

  Future<void> toggleFavorite(Channel channel) async {
    final identity = (sourceId: channel.sourceId, channelId: channel.id);
    if (!_favoriteWrites.add(identity)) return;
    try {
      if (state.isLoading ||
          state.isImporting ||
          state.isResetting ||
          state.recoveryRequired ||
          _connectInProgress) {
        return;
      }
      final favorite = !state.favoriteChannels.contains(identity);
      // Serialize the store writes so a burst of toggles across many channels
      // does not spawn one isolate (and one key derivation) per channel at once.
      final write = _favoriteWriteChain.then((_) async {
        await _navigationWrites;
        await _store.setFavorite(
          sourceId: identity.sourceId,
          channelId: identity.channelId,
          favorite: favorite,
        );
      });
      _favoriteWriteChain = write.then((_) {}, onError: (_) {});
      await write;
      if (_disposed) return;
      final favorites = state.favoriteChannels.toSet();
      favorite ? favorites.add(identity) : favorites.remove(identity);
      state = state.copyWith(
        favoriteChannels: Set.unmodifiable(favorites),
        clearError: true,
      );
    } on Object catch (error) {
      if (_disposed) return;
      state = state.copyWith(error: _describe(error), clearMessage: true);
    } finally {
      _favoriteWrites.remove(identity);
    }
  }

  void select(Channel channel) {
    if (state.isResetting || state.recoveryRequired || _connectInProgress) {
      return;
    }
    state = state.copyWith(
      selectedChannel: channel,
      lastChannelIdentity: (sourceId: channel.sourceId, channelId: channel.id),
      clearError: true,
    );
    _allowArtwork();
    _queueNavigationSave();
  }

  /// Moves the selection [offset] places through the list the browser shows,
  /// wrapping at either end, so a viewer can change channel from the player.
  void selectAdjacent(int offset) {
    final channels = state.visibleChannels;
    if (channels.isEmpty ||
        state.isResetting ||
        state.recoveryRequired ||
        _connectInProgress) {
      return;
    }
    final current = state.selectedChannel;
    final index = current == null
        ? -1
        : channels.indexWhere(
            (channel) =>
                channel.id == current.id &&
                channel.sourceId == current.sourceId,
          );
    final target = index < 0
        ? (offset > 0 ? 0 : channels.length - 1)
        : (index + offset) % channels.length;
    select(channels[target]);
  }

  /// Reads what is on now from the guide saved on this computer. The library
  /// can stay open for days, and what was on when it opened ends.
  Future<void> reloadSchedules() async {
    final store = _store;
    if (store is! EpgLibraryStore ||
        state.schedules.isEmpty ||
        state.recoveryRequired ||
        _operationInProgress) {
      return;
    }
    try {
      final before = state.schedules;
      // In line with the writes, which every operation waits for: no reset
      // finds the library open.
      final reading = _navigationWrites.then(
        (_) => (store as EpgLibraryStore).loadNowNext(DateTime.now().toUtc()),
      );
      _navigationWrites = reading.then((_) {}, onError: (_) {});
      final schedules = await reading;
      // An import or a sync that finished meanwhile brought newer ones.
      if (_disposed || !identical(state.schedules, before)) return;
      state = state.copyWith(schedules: Map.unmodifiable(schedules));
    } on Object {
      // The guide on screen stays; the next reload tries again.
    }
  }

  void dismissNotices() {
    state = state.copyWith(clearMessage: true, clearError: true);
  }

  Future<void> refreshActiveSource() async {
    final sourceId =
        state.selectedSourceId ??
        state.selectedChannel?.sourceId ??
        (state.sources.length == 1 ? state.sources.single.id : null);
    if (sourceId == null) {
      state = state.copyWith(
        error: _tr('Select a source before refreshing.'),
        clearMessage: true,
      );
      return;
    }
    await refreshSource(sourceId);
  }

  Future<void> refreshSource(String sourceId) async {
    if (_operationInProgress || state.recoveryRequired) return;
    _startOperation(_tr('Refreshing channels…'));
    try {
      await _navigationWrites;
      final access = await _store.readSourceRefreshAccess(sourceId);
      if (access == null) {
        throw const LibraryDatabaseException('The source no longer exists.');
      }
      final existingChannels = state.channels
          .where((channel) => channel.sourceId == sourceId)
          .toList(growable: false);
      final result = await _importer.refresh(
        access.source,
        username: access.username,
        password: access.password,
        existingChannels: existingChannels,
      );
      await _store.replaceSourceSnapshot(
        source: result.source,
        channels: result.channels,
        username: access.username,
        password: access.password,
        guideLocation: access.guideLocation,
      );
      final guide = await _refreshGuide(
        result.source,
        username: access.username,
        password: access.password,
        guideLocation: access.guideLocation,
      );
      if (_disposed) return;
      _publishSourceSnapshot(
        result,
        summary: 'Refreshed {n} channels.',
        guide: guide,
      );
    } on Object catch (error) {
      _failOperation(error);
    }
  }

  Future<void> renameSource(String sourceId, String name) async {
    final normalized = name.trim();
    if (normalized.isEmpty) {
      state = state.copyWith(error: _tr('Enter a valid source name.'));
      return;
    }
    if (_operationInProgress || state.recoveryRequired) return;
    _startOperation(_tr('Renaming source…'));
    try {
      await _navigationWrites;
      await _store.renameSource(sourceId: sourceId, name: normalized);
      if (_disposed) return;
      state = state.copyWith(
        sources: List.unmodifiable(
          _orderedSources([
            for (final source in state.sources)
              source.id == sourceId
                  ? source.copyWith(name: normalized)
                  : source,
          ]),
        ),
        isImporting: false,
        clearOperationMessage: true,
        message: _tr('Renamed source.'),
      );
    } on Object catch (error) {
      _failOperation(error);
    }
  }

  Future<void> deleteSource(String sourceId) async {
    if (_operationInProgress || state.recoveryRequired) return;
    _startOperation(_tr('Deleting source…'));
    try {
      await _navigationWrites;
      await _store.deleteSource(sourceId);
      if (_disposed) return;
      final channels = state.channels
          .where((channel) => channel.sourceId != sourceId)
          .toList(growable: false);
      final selectedWasDeleted = state.selectedChannel?.sourceId == sourceId;
      final lastChannelWasDeleted =
          state.lastChannelIdentity?.sourceId == sourceId;
      final sourceFilterWasDeleted = state.selectedSourceId == sourceId;
      final relevantChannels = state.selectedSourceId == null
          ? channels
          : channels
                .where((channel) => channel.sourceId == state.selectedSourceId)
                .toList(growable: false);
      final keepSelectedGroup =
          state.selectedGroup == null ||
          relevantChannels.any(
            (channel) => channel.group == state.selectedGroup,
          );
      state = state.copyWith(
        sources: List.unmodifiable(
          state.sources.where((source) => source.id != sourceId),
        ),
        channels: List.unmodifiable(channels),
        groups: LibraryState.deriveGroups(channels),
        favoriteChannels: Set.unmodifiable(
          state.favoriteChannels.where(
            (favorite) => favorite.sourceId != sourceId,
          ),
        ),
        schedules: Map.unmodifiable(
          Map<ChannelIdentity, ChannelSchedule>.of(state.schedules)
            ..removeWhere((identity, _) => identity.sourceId == sourceId),
        ),
        clearSelection: selectedWasDeleted,
        clearLastChannel: lastChannelWasDeleted,
        clearSource: sourceFilterWasDeleted,
        clearGroup: !keepSelectedGroup,
        isImporting: false,
        clearOperationMessage: true,
        message: _tr('Deleted source.'),
      );
      _queueNavigationSave();
    } on Object catch (error) {
      _failOperation(error);
    }
  }

  bool get _operationInProgress =>
      state.isLoading ||
      state.isImporting ||
      state.isResetting ||
      _connectInProgress ||
      _favoriteWrites.isNotEmpty;

  /// Serializes Klipa Connect operations against local imports, refreshes,
  /// deletions, resets, and pending favorite/navigation writes.
  ///
  /// The supplied `onLibraryApplied` hook reloads the encrypted library and
  /// stops affected playback (including revoked LAN streams) immediately after
  /// any SQLite commit, before any subsequent network upload begins.
  Future<T> runExclusiveForConnect<T>(
    Future<T> Function(Future<void> Function() onLibraryApplied) action, {
    required bool reloadOnFinish,
    Future<void> Function()? onStopPlayback,
  }) async {
    if (state.recoveryRequired) {
      throw const LibraryDatabaseException(
        'Restart or reset app data before importing sources.',
      );
    }
    if (_operationInProgress) {
      throw StateError('Another operation is in progress.');
    }
    _connectInProgress = true;
    var shouldQueueNavSave = false;
    var reloadedDuringAction = false;

    Future<void> handleLibraryApplied() async {
      if (!reloadOnFinish || _disposed) return;
      try {
        await _reloadAfterConnect(onStopPlayback: onStopPlayback);
        shouldQueueNavSave = true;
        reloadedDuringAction = true;
      } on Object {
        await _enterReloadRecoveryState(onStopPlayback: onStopPlayback);
        rethrow;
      }
    }

    try {
      await _favoriteWriteChain;
      await _navigationWrites;
      final T result;
      try {
        result = await action(handleLibraryApplied);
      } on Object {
        if (reloadOnFinish && !_disposed && !state.recoveryRequired) {
          try {
            await _reloadAfterConnect(onStopPlayback: onStopPlayback);
            shouldQueueNavSave = true;
          } on Object {
            await _enterReloadRecoveryState(onStopPlayback: onStopPlayback);
          }
        }
        rethrow;
      }
      if (reloadOnFinish && !_disposed && !reloadedDuringAction) {
        try {
          await _reloadAfterConnect(onStopPlayback: onStopPlayback);
          shouldQueueNavSave = true;
        } on Object {
          await _enterReloadRecoveryState(onStopPlayback: onStopPlayback);
          rethrow;
        }
      }
      return result;
    } finally {
      _connectInProgress = false;
      if (shouldQueueNavSave && !_disposed && !state.recoveryRequired) {
        _queueNavigationSave();
      }
    }
  }

  Future<void> _reloadAfterConnect({
    Future<void> Function()? onStopPlayback,
  }) async {
    final snapshot = await _store.load();
    if (_disposed) return;
    final channels = _ordered(snapshot.channels);
    final sources = _orderedSources(snapshot.sources);

    final previousSelected = state.selectedChannel;
    Channel? refreshedSelected;
    if (previousSelected != null) {
      for (final candidate in channels) {
        if (candidate.sourceId == previousSelected.sourceId &&
            candidate.id == previousSelected.id) {
          refreshedSelected = candidate;
          break;
        }
      }
    }
    final streamChanged =
        previousSelected != null &&
        (refreshedSelected == null ||
            refreshedSelected.streamUri != previousSelected.streamUri ||
            refreshedSelected.allowsPrivateNetwork !=
                previousSelected.allowsPrivateNetwork ||
            !_headersEqual(
              refreshedSelected.httpHeaders,
              previousSelected.httpHeaders,
            ));
    if (streamChanged && onStopPlayback != null) {
      await onStopPlayback();
      if (_disposed) return;
    }

    final selectedSourceId =
        state.selectedSourceId != null &&
            sources.any((source) => source.id == state.selectedSourceId)
        ? state.selectedSourceId
        : null;
    final relevantChannels = selectedSourceId == null
        ? channels
        : channels
              .where((channel) => channel.sourceId == selectedSourceId)
              .toList(growable: false);
    final selectedGroup =
        state.selectedGroup != null &&
            relevantChannels.any(
              (channel) => channel.group == state.selectedGroup,
            )
        ? state.selectedGroup
        : null;
    final lastIdentity = state.lastChannelIdentity;
    final keepLast =
        lastIdentity != null &&
        channels.any(
          (channel) =>
              channel.sourceId == lastIdentity.sourceId &&
              channel.id == lastIdentity.channelId,
        );

    state = state.copyWith(
      sources: List.unmodifiable(sources),
      channels: List.unmodifiable(channels),
      favoriteChannels: Set.unmodifiable(snapshot.favoriteChannels),
      schedules: Map.unmodifiable(snapshot.schedules),
      groups: LibraryState.deriveGroups(channels),
      selectedChannel: streamChanged ? null : refreshedSelected,
      clearSelection: streamChanged,
      selectedSourceId: selectedSourceId,
      clearSource: selectedSourceId == null,
      selectedGroup: selectedGroup,
      clearGroup: selectedGroup == null,
      lastChannelIdentity: keepLast ? lastIdentity : null,
      clearLastChannel: !keepLast,
      recoveryRequired: false,
    );
    _allowArtwork();
  }

  Future<void> _enterReloadRecoveryState({
    Future<void> Function()? onStopPlayback,
  }) async {
    if (onStopPlayback != null) {
      try {
        await onStopPlayback();
      } on Object {
        // Ensure recovery state is still entered if stopping playback throws.
      }
    }
    if (_disposed) return;
    state = LibraryState(
      recoveryRequired: true,
      error: _tr(
        'The encrypted library could not be reloaded. Restart or reset app data before making further changes.',
      ),
    );
  }

  static bool _headersEqual(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  void _startOperation(String operationMessage) {
    state = state.copyWith(
      isImporting: true,
      operationMessage: operationMessage,
      clearError: true,
      clearMessage: true,
    );
  }

  void _failOperation(Object error) {
    if (_disposed) return;
    state = state.copyWith(
      isImporting: false,
      clearOperationMessage: true,
      error: _describe(error),
    );
  }

  Future<void> resetLibrary() async {
    if (_operationInProgress) return;
    final wasRecoveryRequired = state.recoveryRequired;
    state = state.copyWith(
      clearSelection: true,
      isResetting: true,
      clearError: true,
      clearMessage: true,
    );
    try {
      await _navigationWrites;
      await _store.reset();
      if (_disposed) return;
      state = LibraryState(message: _tr('App data was reset.'));
    } on Object catch (error) {
      if (_disposed) return;
      state = state.copyWith(
        isResetting: false,
        recoveryRequired: wasRecoveryRequired,
        error: _describe(error),
      );
    }
  }

  Future<void> _import(
    Future<PlaylistImportResult?> Function() operation, {
    required String operationMessage,
    String? username,
    String? password,
    String? guideLocation,
  }) async {
    if (state.recoveryRequired) {
      state = state.copyWith(
        error: _tr('Restart or reset app data before importing sources.'),
        clearMessage: true,
      );
      return;
    }
    if (_operationInProgress) {
      state = state.copyWith(
        error: _tr('Another operation is in progress.'),
        clearMessage: true,
      );
      return;
    }
    _startOperation(operationMessage);
    try {
      final result = await operation();
      if (_disposed) return;
      if (result == null) {
        state = state.copyWith(isImporting: false, clearOperationMessage: true);
        return;
      }

      await _navigationWrites;
      await _store.replaceSourceSnapshot(
        source: result.source,
        channels: result.channels,
        username: username,
        password: password,
        guideLocation: guideLocation,
      );
      final guide = await _refreshGuide(
        result.source,
        username: username,
        password: password,
        guideLocation: guideLocation,
      );
      if (_disposed) return;

      _publishSourceSnapshot(
        result,
        summary: 'Imported {n} channels.',
        guide: guide,
      );
    } on Object catch (error) {
      _failOperation(error);
    }
  }

  void _publishSourceSnapshot(
    PlaylistImportResult result, {
    required String summary,
    required _GuideRefresh guide,
  }) {
    final otherChannels = state.channels
        .where((channel) => channel.sourceId != result.source.id)
        .toList();
    final previousSource = state.sources
        .where((source) => source.id == result.source.id)
        .firstOrNull;
    final otherSources = state.sources
        .where((source) => source.id != result.source.id)
        .toList();
    final channels = _ordered([...otherChannels, ...result.channels]);
    final refreshedChannelIds = {
      for (final channel in result.channels) channel.id,
    };
    final favorites = state.favoriteChannels.where(
      (favorite) =>
          favorite.sourceId != result.source.id ||
          refreshedChannelIds.contains(favorite.channelId),
    );
    final source = LibrarySource.fromImported(
      result.source,
      refreshedAt: DateTime.now().toUtc(),
    );
    final selectedId = state.selectedChannel?.sourceId == result.source.id
        ? state.selectedChannel?.id
        : null;
    Channel? refreshedSelection;
    if (selectedId != null) {
      for (final channel in result.channels) {
        if (channel.id == selectedId) {
          refreshedSelection = channel;
          break;
        }
      }
    }
    final lastIdentity = state.lastChannelIdentity;
    final keepLastChannel =
        lastIdentity == null ||
        lastIdentity.sourceId != result.source.id ||
        refreshedChannelIds.contains(lastIdentity.channelId);
    final relevantChannels = state.selectedSourceId == null
        ? channels
        : channels
              .where((channel) => channel.sourceId == state.selectedSourceId)
              .toList(growable: false);
    final keepSelectedGroup =
        state.selectedGroup == null ||
        relevantChannels.any((channel) => channel.group == state.selectedGroup);
    final message = [
      _tr(summary, {'n': result.channels.length}),
      if (result.warnings.isNotEmpty)
        _tr('{n} entries were skipped or limited.', {
          'n': result.warnings.length,
        }),
      if (guide.error case final error?)
        _tr('The guide could not be loaded: {error}', {'error': error}),
      if (guide.truncated)
        _tr('The guide was too large and was loaded only in part.'),
    ].join(' ');
    final schedules =
        guide.schedules ??
        Map<ChannelIdentity, ChannelSchedule>.unmodifiable(
          Map<ChannelIdentity, ChannelSchedule>.of(state.schedules)
            ..removeWhere(
              (identity, _) =>
                  identity.sourceId == result.source.id &&
                  !refreshedChannelIds.contains(identity.channelId),
            ),
        );
    final sources = _orderedSources([
      ...otherSources,
      previousSource == null
          ? source
          : source.copyWith(name: previousSource.name),
    ]);
    state = state.copyWith(
      sources: List.unmodifiable(sources),
      channels: List.unmodifiable(channels),
      favoriteChannels: Set.unmodifiable(favorites),
      schedules: schedules,
      groups: LibraryState.deriveGroups(channels),
      selectedChannel: refreshedSelection,
      clearSelection: selectedId != null && refreshedSelection == null,
      clearLastChannel: !keepLastChannel,
      clearGroup: !keepSelectedGroup,
      isImporting: false,
      clearOperationMessage: true,
      clearError: true,
      message: message,
    );
    _allowArtwork();
    _queueNavigationSave();
  }

  Future<void> _restoreLibrary() async {
    try {
      final snapshot = await _store.load();
      if (_disposed) return;
      final channels = _ordered(snapshot.channels);
      final sources = _orderedSources(snapshot.sources);
      if (snapshot.navigation.language case final language?) {
        ref.read(desktopLocaleProvider.notifier).setLocale(language);
      }
      state = state.copyWith(
        sources: List.unmodifiable(sources),
        channels: List.unmodifiable(channels),
        favoriteChannels: Set.unmodifiable(snapshot.favoriteChannels),
        schedules: Map.unmodifiable(snapshot.schedules),
        selectedSourceId: snapshot.navigation.selectedSourceId,
        selectedGroup: snapshot.navigation.selectedGroup,
        lastChannelIdentity: snapshot.navigation.lastChannel,
        groups: LibraryState.deriveGroups(channels),
        isLoading: false,
        recoveryRequired: false,
        clearError: true,
      );
    } on Object catch (error) {
      if (_disposed) return;
      state = state.copyWith(
        isLoading: false,
        recoveryRequired: true,
        error: _describe(error),
      );
    }
  }

  Future<_GuideRefresh> _refreshGuide(
    PlaylistSource source, {
    String? username,
    String? password,
    String? guideLocation,
  }) async {
    final store = _store;
    if (source.kind != PlaylistSourceKind.xtream && guideLocation == null ||
        store is! EpgLibraryStore) {
      return (schedules: null, error: null, truncated: false);
    }
    final epgStore = store as EpgLibraryStore;
    try {
      final guide = await ref
          .read(localEpgServiceProvider)
          .refresh(
            source: source,
            nowUtc: DateTime.now().toUtc(),
            username: username,
            password: password,
            attachedGuideUri: guideLocation == null
                ? null
                : Uri.parse(guideLocation),
          );
      final schedules = await epgStore.replaceProgrammeSnapshot(
        sourceId: source.id,
        programmes: guide.programmes,
        refreshedAt: guide.refreshedAt,
        expiresAt: guide.expiresAt,
      );
      return (schedules: schedules, error: null, truncated: guide.truncated);
    } on Object catch (error) {
      return (schedules: null, error: _describe(error), truncated: false);
    }
  }

  void _queueNavigationSave() {
    if (state.isResetting || state.recoveryRequired) return;
    final store = _store;
    final navigation = LibraryNavigation(
      selectedSourceId: state.selectedSourceId,
      selectedGroup: state.selectedGroup,
      lastChannel: state.lastChannelIdentity,
      language: ref.read(desktopLocaleProvider.notifier).chosen,
    );
    _navigationWrites = _navigationWrites
        .then((_) => store.saveNavigation(navigation))
        .onError<Object>((error, _) {
          if (_disposed) return;
          state = state.copyWith(error: _describe(error), clearMessage: true);
        });
  }

  bool _isValidHttpShape(Uri uri) {
    try {
      const NetworkPolicy().validateHttpUriShape(uri);
      return true;
    } on Object {
      return false;
    }
  }

  // The ID settles equal names, so a list looks the same after a restart.
  static List<Channel> _ordered(Iterable<Channel> channels) =>
      inNaturalOrder(channels, (channel) => '${channel.name}\n${channel.id}');

  static List<LibrarySource> _orderedSources(Iterable<LibrarySource> sources) =>
      inNaturalOrder(sources, (source) => '${source.name}\n${source.id}');
}

typedef _GuideRefresh = ({
  Map<ChannelIdentity, ChannelSchedule>? schedules,
  String? error,
  bool truncated,
});
