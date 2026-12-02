import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/connect_client.dart';
import '../../data/connect_pair_service.dart';
import '../../data/connect_service.dart';
import '../../data/database_key_store.dart';
import '../../data/encrypted_library_database.dart';
import '../../data/library_store.dart';
import 'library_controller.dart';

final connectTransportFactoryProvider = Provider<ConnectTransport Function()>(
  (ref) => HttpConnectTransport.new,
);

final connectPairRelayFactoryProvider = Provider<ConnectPairRelay Function()>(
  (ref) => HttpConnectPairRelay.new,
);

final connectPairServiceProvider = Provider<ConnectPairService>((ref) {
  final relayFactory = ref.watch(connectPairRelayFactoryProvider);
  return ConnectPairService(relayFactory: relayFactory);
});

final connectServiceProvider = Provider<ConnectService?>((ref) {
  final store = ref.watch(libraryStoreProvider);
  if (store is! ConnectLibraryStore) return null;
  final transportFactory = ref.watch(connectTransportFactoryProvider);
  return ConnectService(
    store: store as ConnectLibraryStore,
    transportFactory: transportFactory,
  );
});

final connectControllerProvider =
    NotifierProvider<ConnectController, ConnectUiState>(ConnectController.new);

class ConnectUiState {
  const ConnectUiState({
    required this.isSupported,
    this.isLoadingStatus = false,
    this.isConnected = false,
    this.isBusy = false,
    this.busyMessage,
    this.lastSyncedVersion = 0,
    this.lastSyncedAt,
    this.statusMessage,
    this.errorMessage,
    this.clipboardClearPending = false,
  });

  final bool isSupported;
  final bool isLoadingStatus;
  final bool isConnected;
  final bool isBusy;
  final String? busyMessage;
  final int lastSyncedVersion;
  final DateTime? lastSyncedAt;
  final String? statusMessage;
  final String? errorMessage;
  final bool clipboardClearPending;

  ConnectUiState copyWith({
    bool? isSupported,
    bool? isLoadingStatus,
    bool? isConnected,
    bool? isBusy,
    String? busyMessage,
    bool clearBusyMessage = false,
    int? lastSyncedVersion,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    String? statusMessage,
    bool clearStatusMessage = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    bool? clipboardClearPending,
  }) => ConnectUiState(
    isSupported: isSupported ?? this.isSupported,
    isLoadingStatus: isLoadingStatus ?? this.isLoadingStatus,
    isConnected: isConnected ?? this.isConnected,
    isBusy: isBusy ?? this.isBusy,
    busyMessage: clearBusyMessage ? null : busyMessage ?? this.busyMessage,
    lastSyncedVersion: lastSyncedVersion ?? this.lastSyncedVersion,
    lastSyncedAt: clearLastSyncedAt ? null : lastSyncedAt ?? this.lastSyncedAt,
    statusMessage: clearStatusMessage
        ? null
        : statusMessage ?? this.statusMessage,
    errorMessage: clearErrorMessage ? null : errorMessage ?? this.errorMessage,
    clipboardClearPending: clipboardClearPending ?? this.clipboardClearPending,
  );
}

class ConnectController extends Notifier<ConnectUiState> {
  static const clipboardClearDelay = Duration(seconds: 60);

  var _disposed = false;
  Timer? _clipboardTimer;
  String? _pendingClipboardSecret;

  ConnectService? get _service => ref.read(connectServiceProvider);

  @override
  ConnectUiState build() {
    _disposed = false;
    final service = ref.watch(connectServiceProvider);
    ref.onDispose(() {
      _disposed = true;
      _clipboardTimer?.cancel();
      _clipboardTimer = null;
      _pendingClipboardSecret = null;
    });
    ref.listen<bool>(libraryControllerProvider.select((s) => s.isLoading), (
      previous,
      next,
    ) {
      if (previous == true && next == false) {
        unawaited(_loadLocalStatus());
      }
    });
    ref.listen<bool>(libraryControllerProvider.select((s) => s.isResetting), (
      previous,
      next,
    ) {
      if (previous == true && next == false) {
        unawaited(_loadLocalStatus());
      }
    });
    if (service != null && !ref.read(libraryControllerProvider).isLoading) {
      unawaited(Future<void>.microtask(_loadLocalStatus));
    }
    return ConnectUiState(
      isSupported: service != null,
      isLoadingStatus: service != null,
    );
  }

  Future<void> _loadLocalStatus() async {
    final service = _service;
    if (service == null) return;
    try {
      final status = await service.readStatus();
      if (_disposed) return;
      state = state.copyWith(
        isLoadingStatus: false,
        isConnected: status.isConnected,
        lastSyncedVersion: status.lastSyncedVersion,
        lastSyncedAt: status.lastSyncedAt,
        clearLastSyncedAt: status.lastSyncedAt == null,
      );
    } on Object {
      if (_disposed) return;
      state = state.copyWith(isLoadingStatus: false);
    }
  }

  void clearNotices() {
    state = state.copyWith(clearStatusMessage: true, clearErrorMessage: true);
  }

  Future<String?> createHousehold() async {
    final service = _service;
    if (service == null || state.isBusy) return null;
    state = state.copyWith(
      isBusy: true,
      busyMessage: 'Creating encrypted household…',
      clearStatusMessage: true,
      clearErrorMessage: true,
    );
    try {
      final libraryController = ref.read(libraryControllerProvider.notifier);
      final outcome = await libraryController.runExclusiveForConnect(
        (_) => service.createHousehold(),
        reloadOnFinish: false,
      );
      if (_disposed) return null;
      state = state.copyWith(
        isBusy: false,
        clearBusyMessage: true,
        isConnected: true,
        lastSyncedVersion: outcome.version,
        lastSyncedAt: outcome.syncedAt,
        statusMessage: 'Household created · Version ${outcome.version}.',
      );
      return outcome.recoveryCode;
    } on Object catch (error) {
      await _handleError(error);
      return null;
    }
  }

  Future<bool> joinHousehold(
    String rawCodeOrQr, {
    required bool mergeWithLocal,
    Future<void> Function()? onStopPlayback,
  }) async {
    final service = _service;
    if (service == null || state.isBusy) return false;
    state = state.copyWith(
      isBusy: true,
      busyMessage: 'Joining encrypted household…',
      clearStatusMessage: true,
      clearErrorMessage: true,
    );
    try {
      if (!mergeWithLocal && onStopPlayback != null) {
        await onStopPlayback();
        if (_disposed) return false;
      }
      final libraryController = ref.read(libraryControllerProvider.notifier);
      final outcome = await libraryController.runExclusiveForConnect(
        (onLibraryApplied) => service.joinHousehold(
          rawCodeOrQr,
          mergeWithLocal: mergeWithLocal,
          onLibraryApplied: onLibraryApplied,
        ),
        reloadOnFinish: true,
        onStopPlayback: onStopPlayback,
      );
      if (_disposed) return false;
      state = state.copyWith(
        isBusy: false,
        clearBusyMessage: true,
        isConnected: true,
        lastSyncedVersion: outcome.version,
        lastSyncedAt: outcome.syncedAt,
        statusMessage: 'Joined household · Version ${outcome.version}.',
      );
      return true;
    } on Object catch (error) {
      await _handleError(error, refreshStatus: true);
      return false;
    }
  }

  Future<bool> syncNow({Future<void> Function()? onStopPlayback}) async {
    final service = _service;
    if (service == null || state.isBusy) return false;
    state = state.copyWith(
      isBusy: true,
      busyMessage: 'Syncing encrypted library…',
      clearStatusMessage: true,
      clearErrorMessage: true,
    );
    try {
      final libraryController = ref.read(libraryControllerProvider.notifier);
      final outcome = await libraryController.runExclusiveForConnect(
        (onLibraryApplied) =>
            service.syncNow(onLibraryApplied: onLibraryApplied),
        reloadOnFinish: true,
        onStopPlayback: onStopPlayback,
      );
      if (_disposed) return false;
      final label = switch (outcome.kind) {
        ConnectSyncOutcomeKind.upToDate =>
          'Already up to date · Version ${outcome.version}.',
        ConnectSyncOutcomeKind.pulled =>
          'Updated from household · Version ${outcome.version}.',
        ConnectSyncOutcomeKind.pushed =>
          'Uploaded local changes · Version ${outcome.version}.',
        ConnectSyncOutcomeKind.merged =>
          'Merged and synced · Version ${outcome.version}.',
        ConnectSyncOutcomeKind.created ||
        ConnectSyncOutcomeKind.joined => 'Synced · Version ${outcome.version}.',
      };
      state = state.copyWith(
        isBusy: false,
        clearBusyMessage: true,
        isConnected: true,
        lastSyncedVersion: outcome.version,
        lastSyncedAt: outcome.syncedAt,
        statusMessage: label,
      );
      return true;
    } on Object catch (error) {
      await _handleError(error, refreshStatus: true);
      return false;
    }
  }

  Future<String?> revealRecoveryCode() async {
    final service = _service;
    if (service == null || state.isBusy) return null;
    try {
      return await service.readRecoveryCode();
    } on Object catch (error) {
      await _handleError(error);
      return null;
    }
  }

  Future<void> copyRecoveryCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (_disposed) return;
    _clipboardTimer?.cancel();
    _pendingClipboardSecret = code;
    state = state.copyWith(
      clipboardClearPending: true,
      statusMessage:
          'Recovery code copied. Klipa will try to clear the clipboard in 60 seconds.',
      clearErrorMessage: true,
    );
    _clipboardTimer = Timer(clipboardClearDelay, () {
      unawaited(_clearClipboardIfUnchanged(code));
    });
  }

  Future<void> _clearClipboardIfUnchanged(String expected) async {
    if (_disposed || _pendingClipboardSecret != expected) return;
    _pendingClipboardSecret = null;
    try {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      if (current?.text == expected) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } on Object {
      // Ignore platform clipboard unavailability on teardown.
    }
    if (_disposed) return;
    state = state.copyWith(clipboardClearPending: false);
  }

  Future<bool> disconnect() async {
    final service = _service;
    if (service == null || state.isBusy) return false;
    state = state.copyWith(
      isBusy: true,
      busyMessage: 'Disconnecting desktop…',
      clearStatusMessage: true,
      clearErrorMessage: true,
    );
    try {
      final libraryController = ref.read(libraryControllerProvider.notifier);
      await libraryController.runExclusiveForConnect(
        (_) => service.disconnect(),
        reloadOnFinish: false,
      );
      if (_disposed) return false;
      state = state.copyWith(
        isBusy: false,
        clearBusyMessage: true,
        isConnected: false,
        lastSyncedVersion: 0,
        clearLastSyncedAt: true,
        statusMessage:
            'Disconnected. Your local library was kept on this desktop.',
      );
      return true;
    } on Object catch (error) {
      await _handleError(error);
      return false;
    }
  }

  Future<bool> deleteFromServer() async {
    final service = _service;
    if (service == null || state.isBusy) return false;
    state = state.copyWith(
      isBusy: true,
      busyMessage: 'Deleting household from server…',
      clearStatusMessage: true,
      clearErrorMessage: true,
    );
    try {
      final libraryController = ref.read(libraryControllerProvider.notifier);
      await libraryController.runExclusiveForConnect(
        (_) => service.deleteFromServer(),
        reloadOnFinish: false,
      );
      if (_disposed) return false;
      state = state.copyWith(
        isBusy: false,
        clearBusyMessage: true,
        isConnected: false,
        lastSyncedVersion: 0,
        clearLastSyncedAt: true,
        statusMessage:
            'Household deleted from klipa.tv. Your local library was kept.',
      );
      return true;
    } on Object catch (error) {
      await _handleError(error, refreshStatus: true);
      return false;
    }
  }

  Future<void> _handleError(Object error, {bool refreshStatus = false}) async {
    if (_disposed) return;
    // Never forward raw exception strings (e.g. SqliteException bound
    // parameters) to the UI; map only known secret-free exception types.
    final message = switch (error) {
      ConnectSyncException() => error.userMessage,
      DatabaseKeyException() => error.message,
      LibraryDatabaseException() => error.message,
      StateError() => 'Wait for the current library operation to finish.',
      _ => 'Sync failed unexpectedly. Try again in a moment.',
    };
    if (refreshStatus) {
      await _loadLocalStatus();
      if (_disposed) return;
    }
    state = state.copyWith(
      isBusy: false,
      clearBusyMessage: true,
      errorMessage: message,
      clearStatusMessage: true,
    );
  }
}
