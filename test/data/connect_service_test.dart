import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/core/network/bounded_http_client.dart';
import 'package:klipa_player_windows/core/security/secret_protector.dart';
import 'package:klipa_player_windows/data/connect_client.dart';
import 'package:klipa_player_windows/data/connect_crypto.dart';
import 'package:klipa_player_windows/data/connect_service.dart';
import 'package:klipa_player_windows/data/encrypted_library_database.dart';
import 'package:klipa_player_windows/data/library_store.dart';
import 'package:klipa_player_windows/data/playlist_import_service.dart';
import 'package:klipa_player_windows/domain/channel.dart';
import 'package:klipa_player_windows/domain/playlist_source.dart';

void main() {
  late Directory dirA;
  late Directory dirB;
  late _FakeConnectServer server;

  setUp(() async {
    dirA = await Directory.systemTemp.createTemp('klipa-connect-a-');
    dirB = await Directory.systemTemp.createTemp('klipa-connect-b-');
    server = _FakeConnectServer();
  });

  tearDown(() async {
    if (await dirA.exists()) await dirA.delete(recursive: true);
    if (await dirB.exists()) await dirB.delete(recursive: true);
  });

  EncryptedLibraryStore openStore(Directory dir) => EncryptedLibraryStore(
    rootDirectory: () async => dir,
    protector: const _XorProtector(),
    useLinuxKeyring: false,
  );

  ConnectService openService(EncryptedLibraryStore store) => ConnectService(
    store: store,
    transportFactory: () => _FakeConnectTransport(server),
  );

  test(
    'creates household, encrypts all disk artifacts, and syncs across two desktops',
    () async {
      const xtreamPass = 'SYNTHETIC_XTREAM_PASS_9911';
      const xtreamUser = 'SYNTHETIC_XTREAM_USER_8822';
      const m3uSecretPath = 'SYNTHETIC_M3U_TOKEN_7733';

      final storeA = openStore(dirA);
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'src-a',
          name: 'Panel A',
          kind: PlaylistSourceKind.xtream,
          location: 'https://panel-a.invalid:8443',
          allowsPrivateNetwork: true,
          importedAt: DateTime.utc(2026, 12, 1),
        ),
        channels: [
          Channel(
            id: 'ch-1',
            name: 'Channel One',
            streamUri: Uri.parse(
              'https://panel-a.invalid:8443/live/$xtreamUser/$xtreamPass/1.ts',
            ),
            sourceId: 'src-a',
            allowsPrivateNetwork: true,
            group: 'News',
          ),
        ],
        username: xtreamUser,
        password: xtreamPass,
      );
      await storeA.setFavorite(
        sourceId: 'src-a',
        channelId: 'ch-1',
        favorite: true,
      );

      final serviceA = openService(storeA);
      final created = await serviceA.createHousehold();
      expect(created.kind, ConnectSyncOutcomeKind.created);
      expect(created.version, 1);
      final code = created.recoveryCode!;
      expect(code.split('-'), hasLength(13));

      // Scan every file in dirA (library.db, -wal, -shm, library.key) to
      // confirm zero plaintext secrets and no stray connect_base.bin file.
      final files = (await dirA.list().toList()).whereType<File>().toList();
      expect(files.any((f) => f.path.endsWith('connect_base.bin')), isFalse);
      final forbidden = [
        xtreamPass,
        xtreamUser,
        code,
        code.replaceAll('-', ''),
        'panel-a.invalid',
      ];
      for (final file in files) {
        final text = utf8.decode(
          await file.readAsBytes(),
          allowMalformed: true,
        );
        for (final secret in forbidden) {
          expect(text, isNot(contains(secret)), reason: file.path);
        }
      }

      // Desktop B has its own local M3U source and joins with mergeWithLocal: true.
      final storeB = openStore(dirB);
      await storeB.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'src-b',
          name: 'Playlist B',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'https://provider-b.invalid/$m3uSecretPath.m3u8',
          allowsPrivateNetwork: false,
          importedAt: DateTime.utc(2026, 12, 1, 2),
        ),
        channels: [
          Channel(
            id: 'ch-2',
            name: 'Channel Two',
            streamUri: Uri.parse('https://provider-b.invalid/stream/2.m3u8'),
            sourceId: 'src-b',
            allowsPrivateNetwork: false,
            group: 'Sports',
          ),
        ],
      );

      final serviceB = openService(storeB);
      final joined = await serviceB.joinHousehold(code, mergeWithLocal: true);
      expect(joined.kind, ConnectSyncOutcomeKind.joined);
      expect(joined.version, 2);

      final snapB = await storeB.load();
      expect(snapB.sources.map((s) => s.id).toSet(), {'src-a', 'src-b'});
      expect(
        snapB.sources.firstWhere((s) => s.id == 'src-a').allowsPrivateNetwork,
        isFalse,
      );
      expect(snapB.favoriteChannels, {(sourceId: 'src-a', channelId: 'ch-1')});

      // Desktop A syncs and pulls B's source while preserving A's local
      // allowsPrivateNetwork = true flag for untouched src-a.
      final pulledA = await serviceA.syncNow();
      expect(pulledA.kind, ConnectSyncOutcomeKind.pulled);
      expect(pulledA.version, 2);
      final snapA = await storeA.load();
      expect(snapA.sources.map((s) => s.id).toSet(), {'src-a', 'src-b'});
      expect(
        snapA.sources.firstWhere((s) => s.id == 'src-a').allowsPrivateNetwork,
        isTrue,
      );

      // No-op sync hits 304 Not Modified and does not push.
      final putsBefore = server.putCount;
      final noop = await serviceA.syncNow();
      expect(noop.kind, ConnectSyncOutcomeKind.upToDate);
      expect(noop.version, 2);
      expect(server.putCount, putsBefore);
    },
  );

  test(
    'empty desktop joins without pushing and handles 409 conflicts with 3-way merge',
    () async {
      final storeA = openStore(dirA);
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'src-1',
          name: 'Shared News',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'https://news.invalid/list.m3u8',
          allowsPrivateNetwork: false,
          importedAt: DateTime.utc(2026, 12, 1),
        ),
        channels: [
          Channel(
            id: 'c1',
            name: 'News 1',
            streamUri: Uri.parse('https://news.invalid/1.m3u8'),
            sourceId: 'src-1',
            allowsPrivateNetwork: false,
          ),
          Channel(
            id: 'c2',
            name: 'News 2',
            streamUri: Uri.parse('https://news.invalid/2.m3u8'),
            sourceId: 'src-1',
            allowsPrivateNetwork: false,
          ),
        ],
      );

      final serviceA = openService(storeA);
      final created = await serviceA.createHousehold();
      final code = created.recoveryCode!;

      final putsAfterCreate = server.putCount;
      final storeB = openStore(dirB);
      final serviceB = openService(storeB);
      final joined = await serviceB.joinHousehold(code, mergeWithLocal: true);
      expect(joined.version, 1);
      expect(server.putCount, putsAfterCreate);

      await storeA.setFavorite(
        sourceId: 'src-1',
        channelId: 'c1',
        favorite: true,
      );
      await storeB.setFavorite(
        sourceId: 'src-1',
        channelId: 'c2',
        favorite: true,
      );

      final pushA = await serviceA.syncNow();
      expect(pushA.version, 2);

      server.injectStaleNotModifiedOnce = true;
      final syncB = await serviceB.syncNow();
      expect(syncB.version, 3);

      final snapB = await storeB.load();
      expect(snapB.favoriteChannels, {
        (sourceId: 'src-1', channelId: 'c1'),
        (sourceId: 'src-1', channelId: 'c2'),
      });
      await serviceA.syncNow();
      final snapA = await storeA.load();
      expect(snapA.favoriteChannels, snapB.favoriteChannels);
    },
  );

  test(
    'detects server rollback, server deletion, mismatched base version, and cleans up on reset',
    () async {
      final storeA = openStore(dirA);
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'src-1',
          name: 'Source One',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'https://one.invalid/list.m3u8',
          allowsPrivateNetwork: false,
          importedAt: DateTime.utc(2026, 12, 1),
        ),
        channels: [
          Channel(
            id: 'c1',
            name: 'One',
            streamUri: Uri.parse('https://one.invalid/1.m3u8'),
            sourceId: 'src-1',
            allowsPrivateNetwork: false,
          ),
        ],
      );
      final serviceA = openService(storeA);
      await serviceA.createHousehold();

      await storeA.renameSource(sourceId: 'src-1', name: 'Renamed One');
      final v2 = await serviceA.syncNow();
      expect(v2.version, 2);

      // Inject a version-mismatched local base in SQLite (simulating version
      // tampering or corruption): service must omit If-None-Match and rebuild.
      final persisted = (await storeA.readConnectState())!;
      await storeA.writeConnectStateAndBase(
        persisted,
        base: ConnectPersistedBase(
          version: 1,
          envelope: Uint8List.fromList([0, 1, 2, 3]),
        ),
      );
      server.observedIfNoneMatches.clear();
      final recovered = await serviceA.syncNow();
      expect(recovered.version, 2);
      expect(server.observedIfNoneMatches, [null]);

      // Rollback attack: server returns version 1 when desktop already synced v2.
      server.rollbackToVersionOne();
      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.rollbackDetected,
          ),
        ),
      );

      // Household deleted on server: strict 404 refuses to silently re-upload.
      server.clear();
      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.householdDeletedOnServer,
          ),
        ),
      );
      expect(server.isEmpty, isTrue);

      await storeA.reset();
      expect(await dirA.list().toList(), isEmpty);
      expect((await serviceA.readStatus()).isConnected, isFalse);
    },
  );

  test(
    'refuses merge join that would evict a local source at the 20-source cap',
    () async {
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      final remoteSources = [
        for (var i = 0; i < 20; i++)
          <String, Object?>{
            'id': 'remote-$i',
            'name': 'Remote $i',
            'type': 'remoteUrl',
            'location': 'https://remote-$i.invalid/list.m3u8',
            'importedAt': '2026-12-01T10:00:00.000Z',
            'channelCount': 0,
          },
      ];
      final remotePayload = <String, Object?>{
        'contentVersion': 1,
        'library': <String, Object?>{
          'sources': remoteSources,
          'channels': <Object?>[],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
        },
      };
      final sealed = await ConnectCrypto.sealRemote(
        remotePayload,
        keys: keys,
        version: 1,
      );
      server.seed(keys.householdId, 1, sealed);

      final storeB = openStore(dirB);
      await storeB.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'local-21',
          name: 'Local Precious Source',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'https://local-precious.invalid/list.m3u8',
          allowsPrivateNetwork: false,
          importedAt: DateTime.utc(2026, 12, 1),
        ),
        channels: [
          Channel(
            id: 'ch-local',
            name: 'Local Channel',
            streamUri: Uri.parse('https://local-precious.invalid/1.m3u8'),
            sourceId: 'local-21',
            allowsPrivateNetwork: false,
          ),
        ],
      );

      final serviceB = openService(storeB);
      await expectLater(
        serviceB.joinHousehold(keys.recoveryCode, mergeWithLocal: true),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.sourceLimitExceeded,
          ),
        ),
      );
      // Local source must remain untouched and desktop still disconnected.
      final snapB = await storeB.load();
      expect(snapB.sources.map((s) => s.id), ['local-21']);
      expect((await serviceB.readStatus()).isConnected, isFalse);
    },
  );

  test(
    'revokes LAN permission when synced snapshot changes source or channel origin or replaces',
    () async {
      final storeA = openStore(dirA);
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'lan-src',
          name: 'Home LAN',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'http://192.168.1.20/list.m3u8',
          allowsPrivateNetwork: true,
          importedAt: DateTime.utc(2026, 12, 1),
        ),
        channels: [
          Channel(
            id: 'ch-1',
            name: 'LAN 1',
            streamUri: Uri.parse('http://192.168.1.20/live/1.ts'),
            sourceId: 'lan-src',
            allowsPrivateNetwork: true,
          ),
        ],
      );
      final serviceA = openService(storeA);
      final created = await serviceA.createHousehold();
      final keys = await ConnectCrypto.fromUserInput(created.recoveryCode!);
      addTearDown(keys.dispose);

      // Remote pushes v2 keeping the same source ID, but pointing a channel
      // to a different private host (192.168.1.99).
      final tamperedV2 = <String, Object?>{
        'contentVersion': 1,
        'library': <String, Object?>{
          'sources': <Object?>[
            <String, Object?>{
              'id': 'lan-src',
              'name': 'Home LAN',
              'type': 'remoteUrl',
              'location': 'http://192.168.1.20/list.m3u8',
              'importedAt': '2026-12-01T10:00:00.000Z',
              'channelCount': 1,
            },
          ],
          'channels': <Object?>[
            <String, Object?>{
              'id': 'ch-1',
              'sourceId': 'lan-src',
              'name': 'LAN 1',
              'streamUrl': 'http://192.168.1.99/admin/stream.ts',
              'channelNumber': 1,
              'groupTitle': 'All Channels',
              'isFavorite': false,
              'kind': 'live',
            },
          ],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
        },
      };
      server.seed(
        keys.householdId,
        2,
        await ConnectCrypto.sealRemote(tamperedV2, keys: keys, version: 2),
      );

      await serviceA.syncNow();
      final snapAfterPull = await storeA.load();
      expect(snapAfterPull.sources.single.allowsPrivateNetwork, isFalse);

      // Re-approve LAN locally, disconnect, then confirm Replace join also
      // resets allowsPrivateNetwork to false even for an identical origin.
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'lan-src',
          name: 'Home LAN',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'http://192.168.1.20/list.m3u8',
          allowsPrivateNetwork: true,
          importedAt: DateTime.utc(2026, 12, 1),
        ),
        channels: [
          Channel(
            id: 'ch-1',
            name: 'LAN 1',
            streamUri: Uri.parse('http://192.168.1.99/admin/stream.ts'),
            sourceId: 'lan-src',
            allowsPrivateNetwork: true,
          ),
        ],
      );
      await serviceA.disconnect();
      await serviceA.joinHousehold(
        created.recoveryCode!,
        mergeWithLocal: false,
      );
      final snapAfterReplace = await storeA.load();
      expect(snapAfterReplace.sources.single.allowsPrivateNetwork, isFalse);
    },
  );

  test(
    'reconciles an interrupted createHousehold without creating an orphan household',
    () async {
      final storeA = openStore(dirA);
      final serviceA = openService(storeA);

      // Server commits v1 on PUT, then drops the response as a network error.
      server.dropResponseAfterCommitOnce = true;
      await expectLater(
        serviceA.createHousehold(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.network,
          ),
        ),
      );
      expect(server.putCount, 1);
      expect(server.householdCount, 1);

      // Retrying createHousehold must reconcile the exact same household
      // without issuing a second PUT or creating a second household.
      final reconciled = await serviceA.createHousehold();
      expect(reconciled.version, 1);
      expect(reconciled.recoveryCode, isNotNull);
      expect(server.putCount, 1);
      expect(server.householdCount, 1);
      expect((await serviceA.readStatus()).isConnected, isTrue);
    },
  );

  test(
    'refreshing an Android Xtream source on desktop preserves channel IDs, favorites, custom names, and catchup',
    () async {
      final xtreamServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => xtreamServer.close(force: true));
      xtreamServer.listen((request) async {
        final action = request.uri.queryParameters['action'];
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/player_api.php' && action == null) {
          request.response.write(
            jsonEncode({
              'user_info': {'auth': 1, 'status': 'Active'},
            }),
          );
        } else if (action == 'get_live_categories') {
          request.response.write(
            jsonEncode([
              {'category_id': '1', 'category_name': 'News'},
            ]),
          );
        } else if (action == 'get_live_streams') {
          request.response.write(
            jsonEncode([
              {
                'stream_id': 10,
                'name': 'News Live Updated',
                'category_id': '1',
                'epg_channel_id': 'news.es',
              },
            ]),
          );
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });

      final origin = 'http://127.0.0.1:${xtreamServer.port}';
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      final androidV1 = <String, Object?>{
        'contentVersion': 1,
        'library': <String, Object?>{
          'sources': <Object?>[
            <String, Object?>{
              'id': 'android-xtream',
              'name': 'Android Panel',
              'type': 'xtreamCredentials',
              'location':
                  '$origin/get.php?username=alice&password=pass&type=m3u_plus&output=ts',
              'importedAt': '2026-12-01T10:00:00.000Z',
              'channelCount': 1,
            },
          ],
          'channels': <Object?>[
            <String, Object?>{
              'id': 'android-xtream:live:10',
              'sourceId': 'android-xtream',
              'name': 'News Live',
              'streamUrl': '$origin/live/alice/pass/10.ts',
              'channelNumber': 1,
              'groupTitle': 'News',
              'tvgId': 'news.es',
              'isFavorite': true,
              'kind': 'live',
              'catchup': 'xc:7',
            },
          ],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
        },
        'channelNames': <String, Object?>{
          'android-xtream:live:10': 'My Custom News',
        },
        'favoriteOrder': <Object?>['android-xtream:live:10'],
      };
      server.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(androidV1, keys: keys, version: 1),
      );

      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await serviceA.joinHousehold(keys.recoveryCode, mergeWithLocal: true);

      // Refresh the Android Xtream source locally on desktop.
      final snapBefore = await storeA.load();
      final access = (await storeA.readSourceRefreshAccess('android-xtream'))!;
      final refreshed =
          await PlaylistImportService(httpClient: BoundedHttpClient()).refresh(
            PlaylistSource(
              id: access.source.id,
              name: access.source.name,
              kind: access.source.kind,
              location: access.source.location,
              allowsPrivateNetwork: true,
              importedAt: access.source.importedAt,
            ),
            username: access.username,
            password: access.password,
            existingChannels: snapBefore.channels,
          );
      expect(refreshed.channels.single.id, 'android-xtream:live:10');

      await storeA.replaceSourceSnapshot(
        source: refreshed.source,
        channels: refreshed.channels,
        username: access.username,
        password: access.password,
        guideLocation: access.guideLocation,
      );

      final synced = await serviceA.syncNow();
      expect(synced.version, 2);

      final v2Bytes = server.latestBytes(keys.householdId)!;
      final v2Payload = await ConnectCrypto.openRemote(
        v2Bytes,
        keys: keys,
        version: 2,
      );
      final v2Ch =
          ((v2Payload['library']! as Map)['channels']! as List).single
              as Map<String, Object?>;
      expect(v2Ch['id'], 'android-xtream:live:10');
      expect(v2Ch['name'], 'News Live Updated');
      expect(v2Ch['isFavorite'], isTrue);
      expect(v2Ch['catchup'], 'xc:7');
      expect(
        (v2Payload['channelNames']! as Map)['android-xtream:live:10'],
        'My Custom News',
      );
      expect(v2Payload['favoriteOrder'], ['android-xtream:live:10']);
    },
  );

  test(
    '409 conflict retry refuses to silently drop desktop 21st source past the 20-source cap',
    () async {
      final storeA = openStore(dirA);
      final storeB = openStore(dirB);
      final serviceA = openService(storeA);
      final serviceB = openService(storeB);

      // Seed 19 shared sources on A, create household v1, join on B.
      for (var i = 0; i < 19; i++) {
        await storeA.replaceSourceSnapshot(
          source: PlaylistSource(
            id: 'shared-$i',
            name: 'Shared $i',
            kind: PlaylistSourceKind.remoteUrl,
            location: 'https://shared-$i.invalid/list.m3u',
            allowsPrivateNetwork: false,
            importedAt: DateTime.utc(2026, 12, 1),
          ),
          channels: [
            Channel(
              id: 'ch-$i',
              name: 'Channel $i',
              streamUri: Uri.parse('https://shared-$i.invalid/live.ts'),
              sourceId: 'shared-$i',
              allowsPrivateNetwork: false,
            ),
          ],
        );
      }
      final created = await serviceA.createHousehold();
      await serviceB.joinHousehold(
        created.recoveryCode!,
        mergeWithLocal: false,
      );

      // B adds its 20th source and syncs v2.
      await storeB.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'remote-20',
          name: 'Remote 20',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'https://remote-20.invalid/list.m3u',
          allowsPrivateNetwork: false,
          importedAt: DateTime.utc(2026, 12, 2),
        ),
        channels: [
          Channel(
            id: 'ch-remote-20',
            name: 'Remote Ch 20',
            streamUri: Uri.parse('https://remote-20.invalid/live.ts'),
            sourceId: 'remote-20',
            allowsPrivateNetwork: false,
          ),
        ],
      );
      expect((await serviceB.syncNow()).version, 2);

      // A adds its own 20th source locally, then hits a stale 304 -> PUT 409
      // conflict retry where merged total becomes 21 sources.
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'local-20',
          name: 'Local 20',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'https://local-20.invalid/list.m3u',
          allowsPrivateNetwork: false,
          importedAt: DateTime.utc(2026, 12, 2),
        ),
        channels: [
          Channel(
            id: 'ch-local-20',
            name: 'Local Ch 20',
            streamUri: Uri.parse('https://local-20.invalid/live.ts'),
            sourceId: 'local-20',
            allowsPrivateNetwork: false,
          ),
        ],
      );
      server.injectStaleNotModifiedOnce = true;

      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.sourceLimitExceeded,
          ),
        ),
      );
      // Local source must still be intact in SQLite, never silently dropped.
      final snapA = await storeA.load();
      expect(snapA.sources.map((s) => s.id), contains('local-20'));
      expect((await serviceA.readStatus()).lastSyncedVersion, 1);
    },
  );

  test(
    'maps concurrent PUT 404 not_found to householdDeletedOnServer',
    () async {
      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'src-1',
          name: 'One',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'https://one.invalid/list.m3u',
          allowsPrivateNetwork: false,
          importedAt: DateTime.utc(2026, 12, 1),
        ),
        channels: [
          Channel(
            id: 'ch-1',
            name: 'Channel 1',
            streamUri: Uri.parse('https://one.invalid/1.ts'),
            sourceId: 'src-1',
            allowsPrivateNetwork: false,
          ),
        ],
      );
      await serviceA.createHousehold();
      await storeA.setFavorite(
        sourceId: 'src-1',
        channelId: 'ch-1',
        favorite: true,
      );
      server.injectNotFoundOnPutOnce = true;

      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.householdDeletedOnServer,
          ),
        ),
      );
    },
  );

  test(
    'M3U refresh with shared-URL alias keeps existing channel ID and favorite without collapsing rows',
    () async {
      final m3uServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => m3uServer.close(force: true));
      var playlistBody = '';
      m3uServer.listen((request) async {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.text
          ..write(playlistBody);
        await request.response.close();
      });

      final sourceUrl = 'http://127.0.0.1:${m3uServer.port}/live.m3u';
      final streamUrl = 'https://shared.invalid/live/1.m3u8';
      final source = PlaylistSource(
        id: 'src-m3u',
        name: 'Shared URL List',
        kind: PlaylistSourceKind.remoteUrl,
        location: sourceUrl,
        allowsPrivateNetwork: true,
        importedAt: DateTime.utc(2026, 12, 1),
      );

      final store = openStore(dirA);
      final existing = Channel(
        id: 'android-news-id',
        name: 'News',
        streamUri: Uri.parse(streamUrl),
        sourceId: source.id,
        allowsPrivateNetwork: true,
        group: 'News',
      );
      await store.replaceSourceSnapshot(source: source, channels: [existing]);
      await store.setFavorite(
        sourceId: source.id,
        channelId: existing.id,
        favorite: true,
      );

      // Refresh inserts a new alias with the SAME stream URL BEFORE 'News'.
      playlistBody =
          '''
#EXTM3U
#EXTINF:-1 group-title="News",News Backup
$streamUrl
#EXTINF:-1 group-title="News",News
$streamUrl
''';
      final refreshed = await PlaylistImportService(
        httpClient: BoundedHttpClient(),
      ).refresh(source, existingChannels: [existing]);
      expect(refreshed.channels, hasLength(2));
      final news = refreshed.channels.singleWhere((c) => c.name == 'News');
      final backup = refreshed.channels.singleWhere(
        (c) => c.name == 'News Backup',
      );
      expect(news.id, 'android-news-id');
      expect(backup.id, isNot('android-news-id'));

      await store.replaceSourceSnapshot(
        source: refreshed.source,
        channels: refreshed.channels,
      );
      final reloaded = await store.load();
      expect(reloaded.channels, hasLength(2));
      expect(reloaded.favoriteChannels, {
        (sourceId: source.id, channelId: 'android-news-id'),
      });

      // Renaming a unique-URL channel still preserves its existing ID.
      playlistBody =
          '''
#EXTM3U
#EXTINF:-1 group-title="News",News 24h
$streamUrl
''';
      final renamed = await PlaylistImportService(
        httpClient: BoundedHttpClient(),
      ).refresh(source, existingChannels: [existing]);
      expect(renamed.channels.single.id, 'android-news-id');
      expect(renamed.channels.single.name, 'News 24h');
    },
  );

  test(
    'clean pull refuses to evict an existing desktop source past the 20-source cap',
    () async {
      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      for (var i = 0; i < 20; i++) {
        await storeA.replaceSourceSnapshot(
          source: PlaylistSource(
            id: 'src-$i',
            name: 'Source $i',
            kind: PlaylistSourceKind.remoteUrl,
            location: 'https://src-$i.invalid/list.m3u',
            allowsPrivateNetwork: false,
            importedAt: DateTime.utc(2026, 12, 1),
          ),
          channels: [
            Channel(
              id: 'ch-$i',
              name: 'Channel $i',
              streamUri: Uri.parse('https://src-$i.invalid/live.ts'),
              sourceId: 'src-$i',
              allowsPrivateNetwork: false,
            ),
          ],
        );
      }
      final created = await serviceA.createHousehold();
      final keys = await ConnectCrypto.fromUserInput(created.recoveryCode!);
      addTearDown(keys.dispose);

      // Remote inserts a 21st source AHEAD of Desktop's existing 20 sources,
      // pushing src-19 past the 20-source desktop cap.
      final v1 = await ConnectCrypto.openRemote(
        server.latestBytes(keys.householdId)!,
        keys: keys,
        version: 1,
      );
      final v2Lib = Map<String, Object?>.from(
        v1['library']! as Map<String, Object?>,
      );
      final v2Sources = <Object?>[
        <String, Object?>{
          'id': 'remote-front-21',
          'name': 'Remote Inserted First',
          'type': 'remoteUrl',
          'location': 'https://front.invalid/list.m3u',
          'importedAt': '2026-12-02T00:00:00.000Z',
          'channelCount': 1,
        },
        ...(v2Lib['sources']! as List<Object?>),
      ];
      final v2Channels = <Object?>[
        <String, Object?>{
          'id': 'ch-front-21',
          'sourceId': 'remote-front-21',
          'name': 'Front Channel',
          'streamUrl': 'https://front.invalid/live.ts',
          'channelNumber': 999,
          'groupTitle': 'News',
          'isFavorite': false,
          'kind': 'live',
        },
        ...(v2Lib['channels']! as List<Object?>),
      ];
      v2Lib['sources'] = v2Sources;
      v2Lib['channels'] = v2Channels;
      final v2 = Map<String, Object?>.from(v1)..['library'] = v2Lib;
      server.seed(
        keys.householdId,
        2,
        await ConnectCrypto.sealRemote(v2, keys: keys, version: 2),
      );

      // Desktop library is unchanged vs v1, so it enters the clean-pull path.
      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.sourceLimitExceeded,
          ),
        ),
      );
      final snapA = await storeA.load();
      expect(snapA.sources.map((s) => s.id), contains('src-19'));
      expect((await serviceA.readStatus()).lastSyncedVersion, 1);
    },
  );

  test(
    'consecutive 409 retries protect a source imported during an earlier retry from eviction',
    () async {
      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      for (var i = 0; i < 18; i++) {
        await storeA.replaceSourceSnapshot(
          source: PlaylistSource(
            id: 'shared-$i',
            name: 'Shared $i',
            kind: PlaylistSourceKind.remoteUrl,
            location: 'https://shared-$i.invalid/list.m3u',
            allowsPrivateNetwork: false,
            importedAt: DateTime.utc(2026, 12, 1),
          ),
          channels: [
            Channel(
              id: 'ch-$i',
              name: 'Channel $i',
              streamUri: Uri.parse('https://shared-$i.invalid/live.ts'),
              sourceId: 'shared-$i',
              allowsPrivateNetwork: false,
            ),
          ],
        );
      }
      final created = await serviceA.createHousehold();
      final keys = await ConnectCrypto.fromUserInput(created.recoveryCode!);
      addTearDown(keys.dispose);
      final v1 = await ConnectCrypto.openRemote(
        server.latestBytes(keys.householdId)!,
        keys: keys,
        version: 1,
      );

      // Desktop adds local-19 (now 19 sources locally).
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'local-19',
          name: 'Local 19',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'https://local-19.invalid/list.m3u',
          allowsPrivateNetwork: false,
          importedAt: DateTime.utc(2026, 12, 2),
        ),
        channels: [
          Channel(
            id: 'ch-local-19',
            name: 'Local 19 Ch',
            streamUri: Uri.parse('https://local-19.invalid/live.ts'),
            sourceId: 'local-19',
            allowsPrivateNetwork: false,
          ),
        ],
      );

      // Build remote v2 (18 shared + retry1-remote = 19 sources -> merged 20 fits).
      Map<String, Object?> withExtraSources(
        Map<String, Object?> base,
        List<String> prependIds,
      ) {
        final lib = Map<String, Object?>.from(
          base['library']! as Map<String, Object?>,
        );
        lib['sources'] = <Object?>[
          for (final id in prependIds)
            <String, Object?>{
              'id': id,
              'name': 'Remote $id',
              'type': 'remoteUrl',
              'location': 'https://$id.invalid/list.m3u',
              'importedAt': '2026-12-02T01:00:00.000Z',
              'channelCount': 1,
            },
          ...(lib['sources']! as List<Object?>),
        ];
        lib['channels'] = <Object?>[
          for (final id in prependIds)
            <String, Object?>{
              'id': 'ch-$id',
              'sourceId': id,
              'name': 'Channel $id',
              'streamUrl': 'https://$id.invalid/live.ts',
              'channelNumber': 500,
              'groupTitle': 'News',
              'isFavorite': false,
              'kind': 'live',
            },
          ...(lib['channels']! as List<Object?>),
        ];
        return Map<String, Object?>.from(base)..['library'] = lib;
      }

      final v2 = withExtraSources(v1, ['retry1-remote']);
      final v3 = withExtraSources(v2, ['retry2-front']);
      server.seed(
        keys.householdId,
        2,
        await ConnectCrypto.sealRemote(v2, keys: keys, version: 2),
      );
      // Force first GET -> stale 304 (so PUT base=1 hits 409 v2), and when
      // Retry #1 tries to PUT base=2, seed v3 right beforehand so it hits 409 v3!
      server.injectStaleNotModifiedOnce = true;
      final v3Bytes = await ConnectCrypto.sealRemote(
        v3,
        keys: keys,
        version: 3,
      );
      server.onBeforePush = (baseVersion) {
        if (baseVersion == 2) {
          server.seed(keys.householdId, 3, v3Bytes);
        }
      };

      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.sourceLimitExceeded,
          ),
        ),
      );
      // Because SQLite is only committed after convergence, rejecting retry #2
      // leaves SQLite untouched at v1 with local-19 intact and no half-applied state.
      final snapA = await storeA.load();
      expect(snapA.sources.map((s) => s.id), contains('local-19'));
      expect(snapA.sources.map((s) => s.id), isNot(contains('retry2-front')));
      expect((await serviceA.readStatus()).lastSyncedVersion, 1);
    },
  );

  test(
    'two consecutive syncs after dropping channels do not delete an unimported overflow channel',
    () async {
      const cap = EncryptedLibraryDatabase.maxChannelsPerSource;
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      final v1 = <String, Object?>{
        'contentVersion': 1,
        'library': <String, Object?>{
          'sources': <Object?>[
            <String, Object?>{
              'id': 's',
              'name': 'Big',
              'type': 'remoteUrl',
              'location': 'https://a.invalid/l.m3u',
              'importedAt': '2026-12-01T10:00:00.000Z',
              'channelCount': cap + 2,
            },
          ],
          'channels': <Object?>[
            for (var i = 0; i < cap + 2; i++)
              <String, Object?>{
                'id': 'c$i',
                'sourceId': 's',
                'name': 'C$i',
                'streamUrl': 'https://a.invalid/$i',
                'channelNumber': i + 1,
                'groupTitle': 'A',
                'isFavorite': false,
                'kind': 'live',
              },
          ],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
        },
      };
      server.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(v1, keys: keys, version: 1),
      );

      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await serviceA.joinHousehold(keys.recoveryCode, mergeWithLocal: false);

      // Refresh Desktop so it drops c0 and c1 and promotes c$cap,
      // while c${cap + 1} was never imported locally.
      final source = PlaylistSource(
        id: 's',
        name: 'Big',
        kind: PlaylistSourceKind.remoteUrl,
        location: 'https://a.invalid/l.m3u',
        allowsPrivateNetwork: false,
        importedAt: DateTime.utc(2026, 12, 1, 10),
      );
      await storeA.replaceSourceSnapshot(
        source: source,
        channels: [
          for (var i = 2; i <= cap; i++)
            Channel(
              id: 'c$i',
              name: 'C$i',
              streamUri: Uri.parse('https://a.invalid/$i'),
              sourceId: 's',
              allowsPrivateNetwork: false,
              group: 'A',
            ),
        ],
      );

      // Sync 1 pushes v2 (preserving c${cap + 1}) and imports it into SQLite.
      final sync1 = await serviceA.syncNow();
      expect(sync1.version, 2);
      expect(sync1.libraryChanged, isTrue);

      // Sync 2 with no edits must stay up-to-date and NEVER delete c${cap + 1}.
      final sync2 = await serviceA.syncNow();
      expect(sync2.kind, ConnectSyncOutcomeKind.upToDate);
      expect(sync2.version, 2);

      // Sync 3 after an unrelated favorite toggle must STILL keep c${cap + 1}.
      await storeA.setFavorite(sourceId: 's', channelId: 'c2', favorite: true);
      final sync3 = await serviceA.syncNow();
      expect(sync3.version, 3);

      final v3 = await ConnectCrypto.openRemote(
        server.latestBytes(keys.householdId)!,
        keys: keys,
        version: 3,
      );
      final v3Ids = ((v3['library']! as Map)['channels']! as List)
          .cast<Map<String, Object?>>()
          .map((c) => c['id'])
          .toSet();
      expect(v3Ids.length, cap);
      expect(v3Ids, contains('c${cap + 1}'));
      expect(v3Ids, contains('c$cap'));
      expect(v3Ids, isNot(contains('c0')));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'M3U refresh with 10,000 repeated identical entries finishes linearly without collapsing IDs',
    () async {
      final m3uServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => m3uServer.close(force: true));
      final buffer = StringBuffer('#EXTM3U\n');
      for (var i = 0; i < 10000; i++) {
        buffer.writeln('#EXTINF:-1 group-title="Dup",Duplicate Channel');
        buffer.writeln('https://dup.invalid/live.ts');
      }
      final body = buffer.toString();
      m3uServer.listen((request) async {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.text
          ..write(body);
        await request.response.close();
      });

      final source = PlaylistSource(
        id: 'src-dup',
        name: 'Dup List',
        kind: PlaylistSourceKind.remoteUrl,
        location: 'http://127.0.0.1:${m3uServer.port}/dup.m3u',
        allowsPrivateNetwork: true,
        importedAt: DateTime.utc(2026, 12, 1),
      );
      final existing = Channel(
        id: 'existing-dup-id',
        name: 'Duplicate Channel',
        streamUri: Uri.parse('https://dup.invalid/live.ts'),
        sourceId: source.id,
        allowsPrivateNetwork: true,
        group: 'Dup',
      );

      final stopwatch = Stopwatch()..start();
      final refreshed = await PlaylistImportService(
        httpClient: BoundedHttpClient(),
      ).refresh(source, existingChannels: [existing]);
      stopwatch.stop();

      expect(refreshed.channels, hasLength(10000));
      expect(refreshed.channels.first.id, 'existing-dup-id');
      expect(refreshed.channels.map((c) => c.id).toSet(), hasLength(10000));
      expect(stopwatch.elapsedMilliseconds, lessThan(5000));

      // A second refresh with all 10,000 prior IDs must also run in linear time
      // and preserve every assigned ID without quadratic scans.
      stopwatch
        ..reset()
        ..start();
      final refreshedTwice = await PlaylistImportService(
        httpClient: BoundedHttpClient(),
      ).refresh(source, existingChannels: refreshed.channels);
      stopwatch.stop();
      expect(
        refreshedTwice.channels.map((c) => c.id).toList(),
        refreshed.channels.map((c) => c.id).toList(),
      );
      expect(stopwatch.elapsedMilliseconds, lessThan(5000));
    },
  );

  test(
    'reorder-only remote snapshot over 20 sources triggers eviction guard instead of deleting omitted source on next sync',
    () async {
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      Map<String, Object?> make21Snapshot(List<int> order) => <String, Object?>{
        'contentVersion': 1,
        'library': <String, Object?>{
          'sources': <Object?>[
            for (final i in order)
              <String, Object?>{
                'id': 's-$i',
                'name': 'Source $i',
                'type': 'remoteUrl',
                'location': 'https://s-$i.invalid/list.m3u',
                'importedAt': '2026-12-01T10:00:00.000Z',
                'channelCount': 1,
              },
          ],
          'channels': <Object?>[
            for (final i in order)
              <String, Object?>{
                'id': 'ch-$i',
                'sourceId': 's-$i',
                'name': 'Channel $i',
                'streamUrl': 'https://s-$i.invalid/live.ts',
                'channelNumber': i + 1,
                'groupTitle': 'News',
                'isFavorite': false,
                'kind': 'live',
              },
          ],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
        },
      };

      final v1Order = List<int>.generate(21, (i) => i);
      server.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(
          make21Snapshot(v1Order),
          keys: keys,
          version: 1,
        ),
      );

      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await serviceA.joinHousehold(keys.recoveryCode, mergeWithLocal: false);

      // Remote publishes v2 moving the omitted source s-20 to the front.
      final v2Order = [20, ...List<int>.generate(20, (i) => i)];
      server.seed(
        keys.householdId,
        2,
        await ConnectCrypto.sealRemote(
          make21Snapshot(v2Order),
          keys: keys,
          version: 2,
        ),
      );

      // Must NOT advance base silently; must fail closed with sourceLimitExceeded.
      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.sourceLimitExceeded,
          ),
        ),
      );
      expect((await serviceA.readStatus()).lastSyncedVersion, 1);
      final snapA = await storeA.load();
      expect(snapA.sources.map((s) => s.id), contains('s-19'));
      expect(server.putCount, 0);
    },
  );

  test(
    'replacing a managed channel in a 100,001-channel household preserves both the new desktop channel and the overflow channel',
    () async {
      const cap = EncryptedLibraryDatabase.maxChannelsPerSource;
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      final v1 = <String, Object?>{
        'contentVersion': 1,
        'library': <String, Object?>{
          'sources': <Object?>[
            <String, Object?>{
              'id': 's',
              'name': 'Big',
              'type': 'remoteUrl',
              'location': 'https://a.invalid/l.m3u',
              'importedAt': '2026-12-01T10:00:00.000Z',
              'channelCount': cap + 1,
            },
          ],
          'channels': <Object?>[
            for (var i = 0; i < cap + 1; i++)
              <String, Object?>{
                'id': 'c$i',
                'sourceId': 's',
                'name': 'C$i',
                'streamUrl': 'https://a.invalid/$i',
                'channelNumber': i + 1,
                'groupTitle': 'A',
                'isFavorite': false,
                'kind': 'live',
              },
          ],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
        },
      };
      server.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(v1, keys: keys, version: 1),
      );

      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await serviceA.joinHousehold(keys.recoveryCode, mergeWithLocal: false);

      // Refresh Desktop: replace c0 with c-new (staying at 100,000 local) and
      // favorite c-new.
      final source = PlaylistSource(
        id: 's',
        name: 'Big',
        kind: PlaylistSourceKind.remoteUrl,
        location: 'https://a.invalid/l.m3u',
        allowsPrivateNetwork: false,
        importedAt: DateTime.utc(2026, 12, 1, 10),
      );
      await storeA.replaceSourceSnapshot(
        source: source,
        channels: [
          for (var i = 1; i < cap; i++)
            Channel(
              id: 'c$i',
              name: 'C$i',
              streamUri: Uri.parse('https://a.invalid/$i'),
              sourceId: 's',
              allowsPrivateNetwork: false,
              group: 'A',
            ),
          Channel(
            id: 'c-new',
            name: 'New Channel',
            streamUri: Uri.parse('https://a.invalid/new'),
            sourceId: 's',
            allowsPrivateNetwork: false,
            group: 'A',
          ),
        ],
      );
      await storeA.setFavorite(
        sourceId: 's',
        channelId: 'c-new',
        favorite: true,
      );

      // Sync 1 (304 -> PUT -> ConnectPushOk): c-new and its favorite must stay
      // in SQLite, and c$cap must remain preserved in v2.
      final sync1 = await serviceA.syncNow();
      expect(sync1.version, 2);

      final snapAfter = await storeA.load();
      expect(snapAfter.channels.length, cap);
      expect(snapAfter.channels.any((c) => c.id == 'c-new'), isTrue);
      expect(
        snapAfter.favoriteChannels,
        contains((sourceId: 's', channelId: 'c-new')),
      );

      final v2 = await ConnectCrypto.openRemote(
        server.latestBytes(keys.householdId)!,
        keys: keys,
        version: 2,
      );
      final v2Ids = ((v2['library']! as Map)['channels']! as List)
          .cast<Map<String, Object?>>()
          .map((c) => c['id'])
          .toSet();
      expect(v2Ids.length, cap + 1);
      expect(v2Ids, containsAll(['c-new', 'c$cap']));
      expect(v2Ids, isNot(contains('c0')));

      // Sync 2 with no edits stays up-to-date.
      final sync2 = await serviceA.syncNow();
      expect(sync2.kind, ConnectSyncOutcomeKind.upToDate);
      expect(sync2.version, 2);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'merging a 100,001-channel household keeps a locally replaced desktop channel inside the cap even if PUT fails',
    () async {
      const cap = EncryptedLibraryDatabase.maxChannelsPerSource;
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      Map<String, Object?> makeSnapshot(String theme) => <String, Object?>{
        'contentVersion': 1,
        'library': <String, Object?>{
          'sources': <Object?>[
            <String, Object?>{
              'id': 's',
              'name': 'Big',
              'type': 'remoteUrl',
              'location': 'https://a.invalid/l.m3u',
              'importedAt': '2026-12-01T10:00:00.000Z',
              'channelCount': cap + 1,
            },
          ],
          'channels': <Object?>[
            for (var i = 0; i < cap + 1; i++)
              <String, Object?>{
                'id': 'c$i',
                'sourceId': 's',
                'name': 'C$i',
                'streamUrl': 'https://a.invalid/$i',
                'channelNumber': i + 1,
                'groupTitle': 'A',
                'isFavorite': false,
                'kind': 'live',
              },
          ],
          'series': <Object?>[],
          'watchProgress': <Object?>[],
        },
        'settings': <String, Object?>{'themeFlavor': theme},
      };

      server.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(
          makeSnapshot('dark'),
          keys: keys,
          version: 1,
        ),
      );

      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await serviceA.joinHousehold(keys.recoveryCode, mergeWithLocal: false);

      // Refresh Desktop: replace c0 with c-new (favorited), staying at 100,000.
      final source = PlaylistSource(
        id: 's',
        name: 'Big',
        kind: PlaylistSourceKind.remoteUrl,
        location: 'https://a.invalid/l.m3u',
        allowsPrivateNetwork: false,
        importedAt: DateTime.utc(2026, 12, 1, 10),
      );
      await storeA.replaceSourceSnapshot(
        source: source,
        channels: [
          for (var i = 1; i < cap; i++)
            Channel(
              id: 'c$i',
              name: 'C$i',
              streamUri: Uri.parse('https://a.invalid/$i'),
              sourceId: 's',
              allowsPrivateNetwork: false,
              group: 'A',
            ),
          Channel(
            id: 'c-new',
            name: 'New Channel',
            streamUri: Uri.parse('https://a.invalid/new'),
            sourceId: 's',
            allowsPrivateNetwork: false,
            group: 'A',
          ),
        ],
      );
      await storeA.setFavorite(
        sourceId: 's',
        channelId: 'c-new',
        favorite: true,
      );

      // Another device publishes v2 (changing settings, same 100,001 channels).
      server.seed(
        keys.householdId,
        2,
        await ConnectCrypto.sealRemote(
          makeSnapshot('light'),
          keys: keys,
          version: 2,
        ),
      );

      // Fail the outgoing PUT once so we verify pre-upload SQLite apply did
      // NOT discard c-new or its favorite.
      server.failNextPushWithNetwork = true;
      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.network,
          ),
        ),
      );
      final snapAfterFailedPut = await storeA.load();
      expect(snapAfterFailedPut.channels.any((c) => c.id == 'c-new'), isTrue);
      expect(
        snapAfterFailedPut.favoriteChannels,
        contains((sourceId: 's', channelId: 'c-new')),
      );

      // Retry sync: now succeeds, pushes v3 with both c-new and c$cap intact,
      // and keeps c-new + favorite on Desktop.
      final retried = await serviceA.syncNow();
      expect(retried.version, 3);
      final snapAfterSuccess = await storeA.load();
      expect(snapAfterSuccess.channels.any((c) => c.id == 'c-new'), isTrue);
      expect(
        snapAfterSuccess.favoriteChannels,
        contains((sourceId: 's', channelId: 'c-new')),
      );

      final v3 = await ConnectCrypto.openRemote(
        server.latestBytes(keys.householdId)!,
        keys: keys,
        version: 3,
      );
      final v3Ids = ((v3['library']! as Map)['channels']! as List)
          .cast<Map<String, Object?>>()
          .map((c) => c['id'])
          .toSet();
      expect(v3Ids.length, cap + 1);
      expect(v3Ids, containsAll(['c-new', 'c$cap']));
      expect((v3['settings']! as Map)['themeFlavor'], 'light');
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'failed PUT on reordered 100,001-channel merge and 409 retry never deletes overflow channel c100000 or loses local replacement',
    () async {
      const cap = EncryptedLibraryDatabase.maxChannelsPerSource;
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      Map<String, Object?> makeSnapshot(List<int> order, String theme) =>
          <String, Object?>{
            'contentVersion': 1,
            'library': <String, Object?>{
              'sources': <Object?>[
                <String, Object?>{
                  'id': 's',
                  'name': 'Big',
                  'type': 'remoteUrl',
                  'location': 'https://a.invalid/l.m3u',
                  'importedAt': '2026-12-01T10:00:00.000Z',
                  'channelCount': order.length,
                },
              ],
              'channels': <Object?>[
                for (var idx = 0; idx < order.length; idx++)
                  <String, Object?>{
                    'id': 'c${order[idx]}',
                    'sourceId': 's',
                    'name': 'C${order[idx]}',
                    'streamUrl': 'https://a.invalid/${order[idx]}',
                    'channelNumber': order[idx] + 1,
                    'groupTitle': 'A',
                    'isFavorite': false,
                    'kind': 'live',
                  },
              ],
              'series': <Object?>[],
              'watchProgress': <Object?>[],
            },
            'settings': <String, Object?>{'themeFlavor': theme},
          };

      final v1Order = List<int>.generate(cap + 1, (i) => i);
      server.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(
          makeSnapshot(v1Order, 'dark'),
          keys: keys,
          version: 1,
        ),
      );

      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await serviceA.joinHousehold(keys.recoveryCode, mergeWithLocal: false);

      // Replace c0 with c-new (favorited) on Desktop.
      final source = PlaylistSource(
        id: 's',
        name: 'Big',
        kind: PlaylistSourceKind.remoteUrl,
        location: 'https://a.invalid/l.m3u',
        allowsPrivateNetwork: false,
        importedAt: DateTime.utc(2026, 12, 1, 10),
      );
      await storeA.replaceSourceSnapshot(
        source: source,
        channels: [
          for (var i = 1; i < cap; i++)
            Channel(
              id: 'c$i',
              name: 'C$i',
              streamUri: Uri.parse('https://a.invalid/$i'),
              sourceId: 's',
              allowsPrivateNetwork: false,
              group: 'A',
            ),
          Channel(
            id: 'c-new',
            name: 'New Channel',
            streamUri: Uri.parse('https://a.invalid/new'),
            sourceId: 's',
            allowsPrivateNetwork: false,
            group: 'A',
          ),
        ],
      );
      await storeA.setFavorite(
        sourceId: 's',
        channelId: 'c-new',
        favorite: true,
      );

      // Remote v2 moves c0 to the end, shifting c$cap inside remote's first 100,000.
      final v2Order = [...List<int>.generate(cap, (i) => i + 1), 0];
      server.seed(
        keys.householdId,
        2,
        await ConnectCrypto.sealRemote(
          makeSnapshot(v2Order, 'light'),
          keys: keys,
          version: 2,
        ),
      );

      // First sync fails on PUT: SQLite and base must stay untouched at v1.
      server.failNextPushWithNetwork = true;
      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.network,
          ),
        ),
      );
      expect((await serviceA.readStatus()).lastSyncedVersion, 1);
      expect((await storeA.readConnectBase())?.version, 1);
      final snapAfterFailed = await storeA.load();
      expect(snapAfterFailed.channels.any((c) => c.id == 'c-new'), isTrue);
      expect(
        snapAfterFailed.favoriteChannels,
        contains((sourceId: 's', channelId: 'c-new')),
      );

      // Second sync forces stale 304 -> real 409 conflict retry against v2 -> pushes v3!
      server.injectStaleNotModifiedOnce = true;
      final merged = await serviceA.syncNow();
      expect(merged.version, 3);

      // Both c-new (with favorite) AND c$cap survive in v3; c-new + favorite stay in SQLite!
      final v3 = await ConnectCrypto.openRemote(
        server.latestBytes(keys.householdId)!,
        keys: keys,
        version: 3,
      );
      final v3Channels = ((v3['library']! as Map)['channels']! as List)
          .cast<Map<String, Object?>>();
      final v3Ids = v3Channels.map((c) => c['id']).toSet();
      expect(v3Ids.length, cap + 1);
      expect(v3Ids, containsAll(['c-new', 'c$cap']));
      expect(v3Ids, isNot(contains('c0')));
      expect(
        v3Channels.singleWhere((c) => c['id'] == 'c-new')['isFavorite'],
        isTrue,
      );

      final snapAfter = await storeA.load();
      expect(snapAfter.channels.any((c) => c.id == 'c-new'), isTrue);
      expect(
        snapAfter.favoriteChannels,
        contains((sourceId: 's', channelId: 'c-new')),
      );

      // Subsequent sync must stay upToDate and never delete c$cap.
      final followUp = await serviceA.syncNow();
      expect(followUp.kind, ConnectSyncOutcomeKind.upToDate);
      expect(followUp.version, 3);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'concurrently added channel beyond cap preserves desktop favorite across failed PUT and retry',
    () async {
      const cap = EncryptedLibraryDatabase.maxChannelsPerSource;
      final keys = await ConnectCrypto.generate();
      addTearDown(keys.dispose);
      Map<String, Object?> makeSnapshot({required bool includeRemoteNew}) =>
          <String, Object?>{
            'contentVersion': 1,
            'library': <String, Object?>{
              'sources': <Object?>[
                <String, Object?>{
                  'id': 's',
                  'name': 'Big',
                  'type': 'remoteUrl',
                  'location': 'https://a.invalid/l.m3u',
                  'importedAt': '2026-12-01T10:00:00.000Z',
                  'channelCount': cap + (includeRemoteNew ? 2 : 1),
                },
              ],
              'channels': <Object?>[
                for (var i = 0; i < cap + 1; i++)
                  <String, Object?>{
                    'id': 'c$i',
                    'sourceId': 's',
                    'name': 'C$i',
                    'streamUrl': 'https://a.invalid/$i',
                    'channelNumber': i + 1,
                    'groupTitle': 'A',
                    'isFavorite': false,
                    'kind': 'live',
                  },
                if (includeRemoteNew)
                  <String, Object?>{
                    'id': 'c-new',
                    'sourceId': 's',
                    'name': 'New Channel',
                    'streamUrl': 'https://a.invalid/new',
                    'channelNumber': cap + 2,
                    'groupTitle': 'A',
                    'isFavorite': false,
                    'kind': 'live',
                  },
              ],
              'series': <Object?>[],
              'watchProgress': <Object?>[],
            },
          };

      server.seed(
        keys.householdId,
        1,
        await ConnectCrypto.sealRemote(
          makeSnapshot(includeRemoteNew: false),
          keys: keys,
          version: 1,
        ),
      );

      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await serviceA.joinHousehold(keys.recoveryCode, mergeWithLocal: false);

      final source = PlaylistSource(
        id: 's',
        name: 'Big',
        kind: PlaylistSourceKind.remoteUrl,
        location: 'https://a.invalid/l.m3u',
        allowsPrivateNetwork: false,
        importedAt: DateTime.utc(2026, 12, 1, 10),
      );
      await storeA.replaceSourceSnapshot(
        source: source,
        channels: [
          for (var i = 1; i < cap; i++)
            Channel(
              id: 'c$i',
              name: 'C$i',
              streamUri: Uri.parse('https://a.invalid/$i'),
              sourceId: 's',
              allowsPrivateNetwork: false,
              group: 'A',
            ),
          Channel(
            id: 'c-new',
            name: 'New Channel',
            streamUri: Uri.parse('https://a.invalid/new'),
            sourceId: 's',
            allowsPrivateNetwork: false,
            group: 'A',
          ),
        ],
      );
      await storeA.setFavorite(
        sourceId: 's',
        channelId: 'c-new',
        favorite: true,
      );

      // Remote v2 independently adds c-new (isFavorite: false) beyond the cap.
      server.seed(
        keys.householdId,
        2,
        await ConnectCrypto.sealRemote(
          makeSnapshot(includeRemoteNew: true),
          keys: keys,
          version: 2,
        ),
      );

      server.failNextPushWithNetwork = true;
      await expectLater(
        serviceA.syncNow(),
        throwsA(
          isA<ConnectSyncException>().having(
            (e) => e.error,
            'error',
            ConnectSyncError.network,
          ),
        ),
      );

      // Retry must upload c-new with isFavorite: true AND keep it in SQLite.
      final pushed = await serviceA.syncNow();
      expect(pushed.version, 3);

      final v3 = await ConnectCrypto.openRemote(
        server.latestBytes(keys.householdId)!,
        keys: keys,
        version: 3,
      );
      final v3Channels = ((v3['library']! as Map)['channels']! as List)
          .cast<Map<String, Object?>>();
      expect(
        v3Channels.singleWhere((c) => c['id'] == 'c-new')['isFavorite'],
        isTrue,
      );
      final snapAfter = await storeA.load();
      expect(
        snapAfter.favoriteChannels,
        contains((sourceId: 's', channelId: 'c-new')),
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'SQLite commits revoked LAN permission only after PUT converges and immediately invokes onLibraryApplied',
    () async {
      final storeA = openStore(dirA);
      final serviceA = openService(storeA);
      await storeA.replaceSourceSnapshot(
        source: PlaylistSource(
          id: 'src-lan',
          name: 'Home Tuner',
          kind: PlaylistSourceKind.remoteUrl,
          location: 'http://192.168.1.50/list.m3u',
          allowsPrivateNetwork: true,
          importedAt: DateTime.utc(2026, 12, 1),
        ),
        channels: [
          Channel(
            id: 'ch-1',
            name: 'Channel 1',
            streamUri: Uri.parse('http://192.168.1.50/1.ts'),
            sourceId: 'src-lan',
            allowsPrivateNetwork: true,
          ),
          Channel(
            id: 'ch-2',
            name: 'Channel 2',
            streamUri: Uri.parse('http://192.168.1.50/2.ts'),
            sourceId: 'src-lan',
            allowsPrivateNetwork: true,
          ),
        ],
      );
      final created = await serviceA.createHousehold();
      final keys = await ConnectCrypto.fromUserInput(created.recoveryCode!);
      addTearDown(keys.dispose);

      // Local favorite edit on ch-1 (so Desktop will merge and then PUT v3).
      await storeA.setFavorite(
        sourceId: 'src-lan',
        channelId: 'ch-1',
        favorite: true,
      );

      // Remote v2 changes ch-2's origin, which revokes LAN approval for src-lan.
      final v1 = await ConnectCrypto.openRemote(
        server.latestBytes(keys.householdId)!,
        keys: keys,
        version: 1,
      );
      final v2 = Map<String, Object?>.from(v1);
      final v2Lib = Map<String, Object?>.from(
        v1['library']! as Map<String, Object?>,
      );
      final v2Channels = [
        for (final raw
            in (v2Lib['channels']! as List).cast<Map<String, Object?>>())
          raw['id'] == 'ch-2'
              ? {...raw, 'streamUrl': 'http://10.0.0.99/2.ts'}
              : raw,
      ];
      v2Lib['channels'] = v2Channels;
      v2['library'] = v2Lib;
      server.seed(
        keys.householdId,
        2,
        await ConnectCrypto.sealRemote(v2, keys: keys, version: 2),
      );

      // Hold outgoing PUT open: SQLite must remain untouched until PUT succeeds,
      // eliminating any mid-PUT revoked-LAN window.
      final putStarted = Completer<void>();
      final releasePut = Completer<void>();
      var appliedBeforePut = false;
      var appliedCount = 0;
      server.onBeforePushAsync = (baseVersion) async {
        appliedBeforePut = appliedCount > 0;
        if (!putStarted.isCompleted) putStarted.complete();
        await releasePut.future;
      };

      var revokedInsideCallback = false;
      final syncFuture = serviceA.syncNow(
        onLibraryApplied: () async {
          appliedCount++;
          final committed = await storeA.load();
          revokedInsideCallback =
              !committed.sources.single.allowsPrivateNetwork;
        },
      );
      await putStarted.future;
      expect(appliedBeforePut, isFalse);
      final midSnap = await storeA.load();
      expect(midSnap.sources.single.allowsPrivateNetwork, isTrue);

      releasePut.complete();
      final outcome = await syncFuture;
      expect(outcome.version, 3);
      expect(appliedCount, 1);
      expect(revokedInsideCallback, isTrue);
      final finalSnap = await storeA.load();
      expect(finalSnap.sources.single.allowsPrivateNetwork, isFalse);
    },
  );
}

final class _XorProtector implements SecretProtector {
  const _XorProtector();

  @override
  Uint8List protect(Uint8List clearText) =>
      Uint8List.fromList([for (final b in clearText) b ^ 0x5A]);

  @override
  Uint8List unprotect(Uint8List protectedData) =>
      Uint8List.fromList([for (final b in protectedData) b ^ 0x5A]);
}

class _StoredVersion {
  const _StoredVersion(this.version, this.ciphertext, this.updatedAt);

  final int version;
  final Uint8List ciphertext;
  final DateTime updatedAt;
}

class _FakeConnectServer {
  final _households = <String, List<_StoredVersion>>{};
  final observedIfNoneMatches = <int?>[];
  int putCount = 0;
  bool injectStaleNotModifiedOnce = false;
  bool dropResponseAfterCommitOnce = false;
  bool injectNotFoundOnPutOnce = false;
  bool failNextPushWithNetwork = false;
  void Function(int baseVersion)? onBeforePush;
  Future<void> Function(int baseVersion)? onBeforePushAsync;

  bool get isEmpty => _households.isEmpty;

  int get householdCount => _households.length;

  void seed(String hid, int version, Uint8List bytes) {
    final list = _households.putIfAbsent(hid, () => <_StoredVersion>[]);
    list.add(
      _StoredVersion(
        version,
        Uint8List.fromList(bytes),
        DateTime.now().toUtc(),
      ),
    );
  }

  Uint8List? latestBytes(String hid) => _households[hid]?.last.ciphertext;

  void rollbackToVersionOne() {
    for (final history in _households.values) {
      if (history.length > 1) {
        history.removeRange(1, history.length);
      }
    }
  }

  void clear() => _households.clear();
}

final class _FakeConnectTransport implements ConnectTransport {
  _FakeConnectTransport(this._server);

  final _FakeConnectServer _server;

  @override
  Future<ConnectFetchResult> fetch(
    ConnectKeys keys, {
    int? ifNoneMatchVersion,
  }) async {
    _server.observedIfNoneMatches.add(ifNoneMatchVersion);
    final history = _server._households[keys.householdId];
    if (history == null || history.isEmpty) {
      return const ConnectFetchNotFound();
    }
    if (_server.injectStaleNotModifiedOnce && ifNoneMatchVersion != null) {
      _server.injectStaleNotModifiedOnce = false;
      return ConnectFetchNotModified(ifNoneMatchVersion);
    }
    final latest = history.last;
    if (ifNoneMatchVersion != null && ifNoneMatchVersion == latest.version) {
      return ConnectFetchNotModified(latest.version);
    }
    return ConnectFetchSnapshot(
      version: latest.version,
      ciphertext: Uint8List.fromList(latest.ciphertext),
      updatedAt: latest.updatedAt,
    );
  }

  @override
  Future<ConnectPushResult> push(
    ConnectKeys keys, {
    required int baseVersion,
    required Uint8List ciphertext,
  }) async {
    _server.putCount++;
    _server.onBeforePush?.call(baseVersion);
    if (_server.onBeforePushAsync case final hook?) {
      await hook(baseVersion);
    }
    if (_server.failNextPushWithNetwork) {
      _server.failNextPushWithNetwork = false;
      throw const ConnectHttpException(ConnectHttpErrorKind.network);
    }
    if (_server.injectNotFoundOnPutOnce) {
      _server.injectNotFoundOnPutOnce = false;
      throw const ConnectHttpException(
        ConnectHttpErrorKind.notFound,
        statusCode: 404,
        errorCode: 'not_found',
      );
    }
    final history = _server._households.putIfAbsent(
      keys.householdId,
      () => <_StoredVersion>[],
    );
    final currentVersion = history.isEmpty ? 0 : history.last.version;
    if (baseVersion != currentVersion) {
      return ConnectPushConflict(currentVersion);
    }
    final nextVersion = currentVersion + 1;
    final now = DateTime.now().toUtc();
    history.add(
      _StoredVersion(nextVersion, Uint8List.fromList(ciphertext), now),
    );
    if (_server.dropResponseAfterCommitOnce) {
      _server.dropResponseAfterCommitOnce = false;
      throw const ConnectHttpException(ConnectHttpErrorKind.network);
    }
    return ConnectPushOk(version: nextVersion, updatedAt: now);
  }

  @override
  Future<bool> deleteHousehold(ConnectKeys keys) async =>
      _server._households.remove(keys.householdId) != null;

  @override
  void close() {}
}
