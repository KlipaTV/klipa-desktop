import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/app/klipa_player_app.dart';
import 'package:klipa_player_windows/data/connect_client.dart';
import 'package:klipa_player_windows/data/connect_crypto.dart';
import 'package:klipa_player_windows/data/connect_pair_service.dart';
import 'package:klipa_player_windows/data/library_store.dart';
import 'package:klipa_player_windows/domain/channel.dart';
import 'package:klipa_player_windows/domain/channel_identity.dart';
import 'package:klipa_player_windows/domain/library_navigation.dart';
import 'package:klipa_player_windows/domain/library_source.dart';
import 'package:klipa_player_windows/domain/playlist_source.dart';
import 'package:klipa_player_windows/features/library/channel_browser.dart';
import 'package:klipa_player_windows/features/library/connect_controller.dart';
import 'package:klipa_player_windows/features/library/library_controller.dart';

void main() {
  setUp(() {
    ConnectCrypto.runOffMainIsolate = false;
  });

  tearDown(() {
    ConnectCrypto.runOffMainIsolate = true;
  });

  testWidgets(
    'zero network calls at startup; create, copy with 60s clear, and disconnect',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? clipboardText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardText = (call.arguments as Map)['text'] as String?;
              return null;
            }
            if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': clipboardText};
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final store = _InMemoryConnectStore();
      final relay = _CountingFakeRelay();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStoreProvider.overrideWithValue(store),
            connectTransportFactoryProvider.overrideWithValue(
              () => _RelayTransport(relay),
            ),
          ],
          child: const KlipaPlayerApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Zero network requests at startup.
      expect(relay.requests, 0);

      // Open Klipa Connect from onboarding.
      await tester.ensureVisible(
        find.byKey(const Key('open-klipa-connect-onboarding')),
      );
      await tester.tap(find.byKey(const Key('open-klipa-connect-onboarding')));
      await tester.pumpAndSettle();
      expect(relay.requests, 0);

      // Switch to Start syncing and create.
      await tester.tap(find.text('Start syncing'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('connect-create-submit')));
      await tester.pumpAndSettle();

      expect(relay.requests, 1);
      expect(find.text('Connected'), findsOneWidget);
      expect(
        find.byKey(const Key('connect-recovery-code-text')),
        findsOneWidget,
      );

      // Copy recovery code and verify best-effort notice + 60s auto-clear.
      await tester.tap(find.byKey(const Key('connect-copy-code')));
      await tester.pump();
      expect(
        find.text(
          'Recovery code copied. Klipa will try to clear the clipboard in 60 seconds.',
        ),
        findsOneWidget,
      );
      expect(clipboardText, isNotNull);
      expect(clipboardText!.split('-'), hasLength(13));

      await tester.pump(const Duration(seconds: 61));
      expect(clipboardText, isEmpty);

      // Hide recovery code.
      await tester.tap(find.byKey(const Key('connect-hide-code')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('connect-recovery-code-text')), findsNothing);

      // Disconnect requires confirmation and keeps server untouched.
      await tester.tap(find.byKey(const Key('connect-disconnect')));
      await tester.pumpAndSettle();
      expect(find.text('Disconnect this computer?'), findsOneWidget);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsNothing);
      expect(relay.deletes, 0);
    },
  );

  testWidgets(
    'joining from onboarding loads household channels and replace requires confirmation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final relay = _CountingFakeRelay();
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      final code = keys.recoveryCode;
      final remotePayload = <String, Object?>{
        'contentVersion': 1,
        'createdAt': '2026-12-02T10:00:00.000Z',
        'appVersion': '0.10.3',
        'library': <String, Object?>{
          'sources': <Object?>[
            <String, Object?>{
              'id': 'src-phone',
              'name': 'Phone IPTV',
              'type': 'remoteUrl',
              'location': 'https://phone.invalid/live.m3u8',
              'importedAt': '2026-12-02T09:00:00.000Z',
              'channelCount': 1,
              'requestHeaders': <String, Object?>{},
            },
          ],
          'channels': <Object?>[
            <String, Object?>{
              'id': 'ch-phone-1',
              'sourceId': 'src-phone',
              'name': 'Phone News HD',
              'streamUrl': 'https://phone.invalid/news.m3u8',
              'channelNumber': 1,
              'groupTitle': 'News',
              'logoUrl': null,
              'tvgId': null,
              'httpHeaders': <String, Object?>{},
              'isFavorite': true,
              'kind': 'live',
            },
          ],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
          'updatedAt': '2026-12-02T10:00:00.000Z',
        },
        'settings': null,
        'hiddenCategories': <String, Object?>{},
        'recentlyWatched': <Object?>[],
        'playCounts': <String, Object?>{},
      };
      relay.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(remotePayload, keys: keys, version: 1),
      );

      final store = _InMemoryConnectStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStoreProvider.overrideWithValue(store),
            connectTransportFactoryProvider.overrideWithValue(
              () => _RelayTransport(relay),
            ),
          ],
          child: const KlipaPlayerApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Join from onboarding.
      await tester.ensureVisible(
        find.byKey(const Key('open-klipa-connect-onboarding')),
      );
      await tester.tap(find.byKey(const Key('open-klipa-connect-onboarding')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('connect-code-field')), code);
      await tester.tap(find.byKey(const Key('connect-join-submit')));
      await tester.pumpAndSettle();

      // Close dialog and confirm the synced channel now renders in the library.
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(ChannelBrowser),
          matching: find.text('Phone News HD'),
        ),
        findsOneWidget,
      );
      expect(find.text('Phone IPTV'), findsOneWidget);

      // Re-open Connect from expanded rail, disconnect, then verify Replace
      // confirmation dialog appears when unchecking merge with local sources.
      await tester.tap(find.byKey(const Key('open-klipa-connect-expanded')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('connect-disconnect')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('connect-code-field')), code);
      await tester.tap(find.byKey(const Key('connect-merge-checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('connect-join-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Replace local library?'), findsOneWidget);
      await tester.tap(find.text('Replace library'));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
    },
  );

  testWidgets('never renders raw storage exception parameters in Connect UI', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const leakedKey = 'SYNTHETIC_KEY_SECRET_4242';
    final store = _InMemoryConnectStore()
      ..throwOnWrite = Exception(
        'SqliteException(1): failed with parameters [{"k":"$leakedKey"}]',
      );
    final relay = _CountingFakeRelay();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          libraryStoreProvider.overrideWithValue(store),
          connectTransportFactoryProvider.overrideWithValue(
            () => _RelayTransport(relay),
          ),
        ],
        child: const KlipaPlayerApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const Key('open-klipa-connect-onboarding')),
    );
    await tester.tap(find.byKey(const Key('open-klipa-connect-onboarding')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start syncing'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('connect-create-submit')));
    await tester.pumpAndSettle();

    expect(find.textContaining(leakedKey), findsNothing);
    expect(find.textContaining('SqliteException'), findsNothing);
    expect(
      find.text('Sync failed unexpectedly. Try again in a moment.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'QR pairing stays offline until clicked, rejects tampered keys, joins, and confirms replace',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? clipboardText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardText = (call.arguments as Map)['text'] as String?;
              return null;
            }
            if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': clipboardText};
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final relay = _CountingFakeRelay();
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      final hostMasterKey = Uint8List.fromList(keys.masterKey);
      final remotePayload = <String, Object?>{
        'contentVersion': 1,
        'createdAt': '2026-12-02T10:00:00.000Z',
        'appVersion': '0.10.3',
        'library': <String, Object?>{
          'sources': <Object?>[
            <String, Object?>{
              'id': 'src-phone',
              'name': 'Phone IPTV',
              'type': 'remoteUrl',
              'location': 'https://phone.invalid/live.m3u8',
              'importedAt': '2026-12-02T09:00:00.000Z',
              'channelCount': 1,
              'requestHeaders': <String, Object?>{},
            },
          ],
          'channels': <Object?>[
            <String, Object?>{
              'id': 'ch-phone-1',
              'sourceId': 'src-phone',
              'name': 'Phone News HD',
              'streamUrl': 'https://phone.invalid/news.m3u8',
              'channelNumber': 1,
              'groupTitle': 'News',
              'logoUrl': null,
              'tvgId': null,
              'httpHeaders': <String, Object?>{},
              'isFavorite': true,
              'kind': 'live',
            },
          ],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
          'updatedAt': '2026-12-02T10:00:00.000Z',
        },
        'settings': null,
        'hiddenCategories': <String, Object?>{},
        'recentlyWatched': <Object?>[],
        'playCounts': <String, Object?>{},
      };
      relay.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(remotePayload, keys: keys, version: 1),
      );

      final pairHub = _FakePairRelayHub();
      final store = _InMemoryConnectStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStoreProvider.overrideWithValue(store),
            connectTransportFactoryProvider.overrideWithValue(
              () => _RelayTransport(relay),
            ),
            connectPairRelayFactoryProvider.overrideWithValue(pairHub.create),
          ],
          child: const KlipaPlayerApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Zero network requests on startup or opening the dialog.
      expect(pairHub.createCalls, 0);
      await tester.ensureVisible(
        find.byKey(const Key('open-klipa-connect-onboarding')),
      );
      await tester.tap(find.byKey(const Key('open-klipa-connect-onboarding')));
      await tester.pumpAndSettle();
      expect(pairHub.createCalls, 0);

      // Click "Pair with QR code from phone" -> mints slot and shows QR.
      await tester.tap(find.byKey(const Key('connect-start-qr')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(pairHub.createCalls, 1);
      expect(find.byKey(const Key('connect-qr-view')), findsOneWidget);
      expect(find.text('321-654'), findsOneWidget);

      // Deliver a forged envelope -> fails closed, stays disconnected.
      final forged = await ConnectPairCrypto.sealMasterKey(
        masterKey: ConnectPairCrypto.generatePairingKey(),
        pairingKey: ConnectPairCrypto.generatePairingKey(),
        code: '321-654',
      );
      pairHub.completeClaim(ConnectPairClaimEnvelope(forged));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('connect-qr-error')), findsOneWidget);
      expect(find.text('Connected'), findsNothing);

      // Retry -> copy QR link -> phone encrypts hostMasterKey -> joins!
      await tester.tap(find.byKey(const Key('connect-qr-retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(pairHub.createCalls, 2);

      await tester.tap(find.byKey(const Key('connect-qr-copy-link')));
      await tester.pump();
      expect(
        clipboardText,
        startsWith('https://klipa.tv/p/sync#code=321-654&key='),
      );

      final uri = Uri.parse(clipboardText!);
      final params = Uri.splitQueryString(uri.fragment);
      final pairingKey = ConnectPairCrypto.tryDecodePairingKey(params['key']!)!;
      final validEnvelope = await ConnectPairCrypto.sealMasterKey(
        masterKey: hostMasterKey,
        pairingKey: pairingKey,
        code: params['code']!,
      );
      pairHub.completeClaim(ConnectPairClaimEnvelope(validEnvelope));
      await tester.pumpAndSettle();

      expect(find.text('Connected'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(ChannelBrowser),
          matching: find.text('Phone News HD'),
        ),
        findsOneWidget,
      );

      // Disconnect, uncheck merge, QR join again -> Replace confirmation fires!
      await tester.tap(find.byKey(const Key('open-klipa-connect-expanded')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('connect-disconnect')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('connect-merge-checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('connect-start-qr')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const Key('connect-qr-copy-link')));
      await tester.pump();
      final uri2 = Uri.parse(clipboardText!);
      final params2 = Uri.splitQueryString(uri2.fragment);
      final pairingKey2 = ConnectPairCrypto.tryDecodePairingKey(
        params2['key']!,
      )!;
      final validEnvelope2 = await ConnectPairCrypto.sealMasterKey(
        masterKey: hostMasterKey,
        pairingKey: pairingKey2,
        code: params2['code']!,
      );
      pairHub.completeClaim(ConnectPairClaimEnvelope(validEnvelope2));
      await tester.pumpAndSettle();

      expect(find.text('Replace local library?'), findsOneWidget);
      await tester.tap(find.text('Replace library'));
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
    },
  );
}

final class _FakePairRelayHub {
  var createCalls = 0;
  Completer<ConnectPairClaimResult>? _pendingClaim;

  ConnectPairRelay create() => _FakePairRelay(this);

  void completeClaim(ConnectPairClaimResult result) {
    final completer = _pendingClaim;
    _pendingClaim = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(result);
    }
  }
}

final class _FakePairRelay implements ConnectPairRelay {
  _FakePairRelay(this._hub);

  final _FakePairRelayHub _hub;

  @override
  Future<ConnectPairSlot> createSlot() async {
    _hub.createCalls++;
    return ConnectPairSlot(
      code: '321-654',
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 5)),
      ttl: const Duration(minutes: 5),
      claimToken: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ012345',
      claimTokenRequired: true,
    );
  }

  @override
  Future<ConnectPairClaimResult> claimOnce({
    required String code,
    required String claimToken,
  }) {
    final completer = Completer<ConnectPairClaimResult>();
    _hub._pendingClaim = completer;
    return completer.future;
  }

  @override
  void close() {
    final completer = _hub._pendingClaim;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(
        const ConnectPairException(ConnectPairErrorKind.network),
      );
    }
  }
}

final class _InMemoryConnectStore implements LibraryStore, ConnectLibraryStore {
  final _sources = <String, ConnectStoredSource>{};
  ConnectPersistedState? _connectState;
  ConnectPersistedBase? _base;
  Uint8List? _pendingCreateKey;
  Exception? throwOnWrite;

  @override
  Future<LibrarySnapshot> load() async {
    final sources = [
      for (final s in _sources.values)
        LibrarySource(
          id: s.source.id,
          name: s.source.name,
          kind: s.source.kind,
          allowsPrivateNetwork: s.source.allowsPrivateNetwork,
          importedAt: s.source.importedAt,
          refreshedAt: s.source.importedAt,
        ),
    ];
    final channels = [for (final s in _sources.values) ...s.channels];
    final favs = <ChannelIdentity>{
      for (final s in _sources.values)
        for (final id in s.favoriteChannelIds)
          (sourceId: s.source.id, channelId: id),
    };
    return LibrarySnapshot(
      sources: sources,
      channels: channels,
      favoriteChannels: favs,
    );
  }

  @override
  Future<void> replaceSourceSnapshot({
    required PlaylistSource source,
    required List<Channel> channels,
    String? username,
    String? password,
    String? guideLocation,
  }) async {
    _sources[source.id] = ConnectStoredSource(
      source: source,
      channels: channels,
      favoriteChannelIds: _sources[source.id]?.favoriteChannelIds ?? const {},
      username: username,
      password: password,
      guideLocation: guideLocation,
    );
  }

  @override
  Future<void> reset() async {
    _sources.clear();
    _connectState = null;
    _base = null;
    _pendingCreateKey = null;
  }

  @override
  Future<SourceRefreshAccess?> readSourceRefreshAccess(String sourceId) async =>
      null;

  @override
  Future<void> renameSource({
    required String sourceId,
    required String name,
  }) async {}

  @override
  Future<void> deleteSource(String sourceId) async => _sources.remove(sourceId);

  @override
  Future<void> setFavorite({
    required String sourceId,
    required String channelId,
    required bool favorite,
  }) async {}

  @override
  Future<void> saveNavigation(LibraryNavigation navigation) async {}

  @override
  Future<ConnectPersistedState?> readConnectState() async {
    final s = _connectState;
    if (s == null) return null;
    return ConnectPersistedState(
      masterKey: Uint8List.fromList(s.masterKey),
      lastSyncedVersion: s.lastSyncedVersion,
      lastSyncedAt: s.lastSyncedAt,
    );
  }

  @override
  Future<ConnectPersistedBase?> readConnectBase() async {
    final b = _base;
    if (b == null) return null;
    return ConnectPersistedBase(
      version: b.version,
      envelope: Uint8List.fromList(b.envelope),
    );
  }

  @override
  Future<Uint8List?> readPendingCreateKey() async =>
      _pendingCreateKey == null ? null : Uint8List.fromList(_pendingCreateKey!);

  @override
  Future<void> writePendingCreateKey(Uint8List masterKey) async {
    if (throwOnWrite case final err?) throw err;
    _pendingCreateKey = Uint8List.fromList(masterKey);
  }

  @override
  Future<void> clearPendingCreateKey() async {
    _pendingCreateKey = null;
  }

  @override
  Future<void> writeConnectStateAndBase(
    ConnectPersistedState state, {
    ConnectPersistedBase? base,
    bool clearPendingCreate = false,
  }) async {
    if (throwOnWrite case final err?) throw err;
    _connectState = ConnectPersistedState(
      masterKey: Uint8List.fromList(state.masterKey),
      lastSyncedVersion: state.lastSyncedVersion,
      lastSyncedAt: state.lastSyncedAt,
    );
    if (base != null) {
      _base = ConnectPersistedBase(
        version: base.version,
        envelope: Uint8List.fromList(base.envelope),
      );
    }
    if (clearPendingCreate) _pendingCreateKey = null;
  }

  @override
  Future<void> clearConnectState() async {
    _connectState = null;
    _base = null;
    _pendingCreateKey = null;
  }

  @override
  Future<List<ConnectStoredSource>> exportConnectSources() async =>
      _sources.values.toList(growable: false);

  @override
  Future<void> applyConnectSources(
    List<ConnectStoredSource>? sources, {
    required bool preserveExistingPrivateAccess,
    ConnectPersistedState? connectState,
    ConnectPersistedBase? base,
    bool clearPendingCreate = false,
  }) async {
    if (throwOnWrite case final err?) throw err;
    if (sources != null) {
      _sources
        ..clear()
        ..addEntries([for (final s in sources) MapEntry(s.source.id, s)]);
    }
    if (connectState != null) {
      await writeConnectStateAndBase(
        connectState,
        base: base,
        clearPendingCreate: clearPendingCreate,
      );
    }
  }
}

class _CountingFakeRelay {
  final _snapshots = <String, ({int version, Uint8List bytes})>{};
  int requests = 0;
  int deletes = 0;

  void seed(String hid, int version, Uint8List bytes) {
    _snapshots[hid] = (version: version, bytes: bytes);
  }
}

final class _RelayTransport implements ConnectTransport {
  _RelayTransport(this._relay);

  final _CountingFakeRelay _relay;

  @override
  Future<ConnectFetchResult> fetch(
    ConnectKeys keys, {
    int? ifNoneMatchVersion,
  }) async {
    _relay.requests++;
    final snap = _relay._snapshots[keys.householdId];
    if (snap == null) return const ConnectFetchNotFound();
    if (ifNoneMatchVersion != null && ifNoneMatchVersion == snap.version) {
      return ConnectFetchNotModified(snap.version);
    }
    return ConnectFetchSnapshot(
      version: snap.version,
      ciphertext: Uint8List.fromList(snap.bytes),
      updatedAt: DateTime.utc(2026, 12, 2, 10),
    );
  }

  @override
  Future<ConnectPushResult> push(
    ConnectKeys keys, {
    required int baseVersion,
    required Uint8List ciphertext,
  }) async {
    _relay.requests++;
    final current = _relay._snapshots[keys.householdId]?.version ?? 0;
    if (baseVersion != current) return ConnectPushConflict(current);
    final next = current + 1;
    _relay._snapshots[keys.householdId] = (
      version: next,
      bytes: Uint8List.fromList(ciphertext),
    );
    return ConnectPushOk(
      version: next,
      updatedAt: DateTime.utc(2026, 12, 2, 10),
    );
  }

  @override
  Future<bool> deleteHousehold(ConnectKeys keys) async {
    _relay.requests++;
    _relay.deletes++;
    return _relay._snapshots.remove(keys.householdId) != null;
  }

  @override
  void close() {}
}
