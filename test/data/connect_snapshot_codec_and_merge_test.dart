import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/data/connect_merge.dart';
import 'package:klipa_player_windows/data/connect_snapshot_codec.dart';
import 'package:klipa_player_windows/data/encrypted_library_database.dart';
import 'package:klipa_player_windows/data/library_store.dart';
import 'package:klipa_player_windows/data/m3u_parser.dart';
import 'package:klipa_player_windows/data/playlist_import_service.dart';
import 'package:klipa_player_windows/domain/channel.dart';
import 'package:klipa_player_windows/domain/playlist_source.dart';

Map<String, Object?> _mobileHouseholdSnapshot() => <String, Object?>{
  'contentVersion': 1,
  'createdAt': '2026-12-01T12:00:00.000Z',
  'appVersion': '0.10.3',
  'library': <String, Object?>{
    'sources': <Object?>[
      <String, Object?>{
        'id': 'src-xtream',
        'name': 'Living Room Xtream',
        'type': 'xtreamCredentials',
        'location':
            'https://panel.example:8443/get.php?username=alice&password=secret-pass&type=m3u_plus&output=mpegts',
        'importedAt': '2026-12-01T11:00:00.000Z',
        'channelCount': 3,
        'requestHeaders': <String, Object?>{'X-Custom': 'mobile-only'},
        'epgUrl':
            'https://panel.example:8443/xmltv.php?username=alice&password=secret-pass',
        'epgUrlOverride': 'https://epg.example/custom.xml',
      },
      <String, Object?>{
        'id': 'src-m3u',
        'name': 'News M3U',
        'type': 'remoteUrl',
        'location': 'https://news.example/live.m3u8',
        'importedAt': '2026-12-01T11:05:00.000Z',
        'channelCount': 2,
        'requestHeaders': <String, Object?>{},
        'epgUrl': 'https://news.example/guide.xml',
      },
      <String, Object?>{
        'id': 'src-jellyfin',
        'name': 'Home Jellyfin',
        'type': 'jellyfin',
        'location': 'http://192.168.1.50:8096',
        'importedAt': '2026-12-01T11:10:00.000Z',
        'channelCount': 1,
        'requestHeaders': <String, Object?>{},
      },
    ],
    'channels': <Object?>[
      <String, Object?>{
        'id': 'ch-live-2',
        'sourceId': 'src-xtream',
        'name': 'Zeta Live',
        'streamUrl': 'https://panel.example:8443/live/alice/secret-pass/2.ts',
        'channelNumber': 1,
        'groupTitle': 'Sports',
        'logoUrl': 'https://panel.example/logos/zeta.png',
        'tvgId': 'zeta.es',
        'httpHeaders': <String, Object?>{
          'User-Agent': 'Klipa/1',
          'X-Mobile-Header': 'keep-me',
        },
        'isFavorite': false,
        'kind': 'live',
        'catchup': 'default:7',
      },
      <String, Object?>{
        'id': 'ch-live-1',
        'sourceId': 'src-xtream',
        'name': 'Alpha Live',
        'streamUrl': 'https://panel.example:8443/live/alice/secret-pass/1.ts',
        'channelNumber': 2,
        'groupTitle': 'News',
        'logoUrl': null,
        'tvgId': 'alpha.es',
        'httpHeaders': <String, Object?>{},
        'isFavorite': true,
        'kind': 'live',
      },
      <String, Object?>{
        'id': 'ch-film-1',
        'sourceId': 'src-xtream',
        'name': 'Cinema Feature',
        'streamUrl': 'https://panel.example:8443/movie/alice/secret-pass/9.mp4',
        'channelNumber': 3,
        'groupTitle': 'Films',
        'logoUrl': null,
        'tvgId': null,
        'httpHeaders': <String, Object?>{},
        'isFavorite': false,
        'kind': 'film',
      },
      <String, Object?>{
        'id': 'ch-m3u-1',
        'sourceId': 'src-m3u',
        'name': 'World Desk',
        'streamUrl': 'https://news.example/stream/world.m3u8',
        'channelNumber': 4,
        'groupTitle': 'All Channels',
        'logoUrl': null,
        'tvgId': 'world.news',
        'httpHeaders': <String, Object?>{},
        'isFavorite': false,
        'kind': 'live',
      },
      <String, Object?>{
        'id': 'ch-bad-scheme',
        'sourceId': 'src-m3u',
        'name': 'Local Escape Attempt',
        'streamUrl': 'file:///etc/passwd',
        'channelNumber': 5,
        'groupTitle': 'News',
        'logoUrl': null,
        'tvgId': null,
        'httpHeaders': <String, Object?>{},
        'isFavorite': false,
        'kind': 'live',
      },
      <String, Object?>{
        'id': 'ch-jf-1',
        'sourceId': 'src-jellyfin',
        'name': 'Living Room Recording',
        'streamUrl': 'http://192.168.1.50:8096/Items/1/Download',
        'channelNumber': 6,
        'groupTitle': 'Library',
        'logoUrl': null,
        'tvgId': null,
        'httpHeaders': <String, Object?>{},
        'isFavorite': true,
        'kind': 'live',
      },
    ],
    'series': <Object?>[
      <String, Object?>{
        'id': 'series-1',
        'sourceId': 'src-xtream',
        'title': 'Show One',
      },
    ],
    'watchProgress': <Object?>[
      <String, Object?>{
        'episodeId': 'ch-film-1',
        'positionMs': 42000,
        'durationMs': 6000000,
        'updatedAt': '2026-12-01T11:30:00.000Z',
      },
    ],
    'updatedAt': '2026-12-01T12:00:00.000Z',
  },
  'settings': <String, Object?>{
    'themeFlavor': 'dark',
    'localeTag': 'es',
    'epgEnabled': true,
  },
  'hiddenCategories': <String, Object?>{
    'src-xtream': <Object?>['Adult'],
    'src-m3u': <Object?>['Promo'],
  },
  'recentlyWatched': <Object?>['ch-live-1', 'ch-m3u-1'],
  'playCounts': <String, Object?>{'ch-live-1': 9, 'ch-m3u-1': 2},
  'channelNames': <String, Object?>{'ch-live-1': 'My Alpha'},
  'hiddenChannels': <Object?>['ch-live-2'],
  'favoriteOrder': <Object?>['ch-live-1', 'ch-jf-1'],
  'groupOrder': <Object?>['News', 'Sports'],
  'groupNames': <String, Object?>{'News': 'Noticias'},
  'futureExtension': <String, Object?>{'enabled': true},
};

void main() {
  group('ConnectSnapshotCodec', () {
    test('extracts live desktop sources safely and round-trips losslessly', () {
      final mobile = _mobileHouseholdSnapshot();

      final extracted = ConnectSnapshotCodec.extractDesktopSources(mobile);
      expect(extracted.map((s) => s.source.id), ['src-xtream', 'src-m3u']);

      final xtream = extracted.first;
      expect(xtream.source.kind, PlaylistSourceKind.xtream);
      expect(xtream.source.location, 'https://panel.example:8443');
      expect(xtream.source.allowsPrivateNetwork, isFalse);
      expect(xtream.username, 'alice');
      expect(xtream.password, 'secret-pass');
      expect(xtream.guideLocation, 'https://epg.example/custom.xml');
      // Only live HTTP(S) channels extracted; VOD film is kept out of live TV.
      expect(xtream.channels.map((c) => c.id), ['ch-live-2', 'ch-live-1']);
      expect(xtream.channels.first.httpHeaders, {'User-Agent': 'Klipa/1'});
      expect(xtream.favoriteChannelIds, {'ch-live-1'});

      final m3u = extracted[1];
      expect(m3u.source.kind, PlaylistSourceKind.remoteUrl);
      expect(m3u.guideLocation, 'https://news.example/guide.xml');
      // Non-HTTP file:// stream dropped; "All Channels" maps to null on desktop.
      expect(m3u.channels.map((c) => c.id), ['ch-m3u-1']);
      expect(m3u.channels.single.group, isNull);

      // No-op round-trip preserves mobile-only sources, VOD films, catchup,
      // custom headers, channel ordering, settings, and unknown keys verbatim.
      final projected = ConnectSnapshotCodec.buildLocalWirePayload(
        localSources: extracted,
        basePayload: mobile,
        appVersion: 'desktop-0.1.7',
        nowUtc: DateTime.utc(2026, 12, 2, 10),
      );
      expect(ConnectMerge.semanticallyEqual(projected, mobile), isTrue);
      final projLib = projected['library']! as Map<String, Object?>;
      expect((projLib['sources']! as List).length, 3);
      expect((projLib['channels']! as List).length, 6);
      expect(projected['futureExtension'], {'enabled': true});
    });

    test(
      'projects desktop favorite toggle and source deletion without losing mobile data',
      () {
        final mobile = _mobileHouseholdSnapshot();
        final extracted = ConnectSnapshotCodec.extractDesktopSources(mobile);

        // Delete src-xtream on desktop and favorite ch-m3u-1.
        final m3uEdited = ConnectStoredSource(
          source: PlaylistSource(
            id: extracted[1].source.id,
            name: 'Renamed News',
            kind: extracted[1].source.kind,
            location: extracted[1].source.location,
            allowsPrivateNetwork: false,
            importedAt: extracted[1].source.importedAt,
          ),
          channels: extracted[1].channels,
          favoriteChannelIds: {'ch-m3u-1'},
          guideLocation: extracted[1].guideLocation,
        );

        final projected = ConnectSnapshotCodec.buildLocalWirePayload(
          localSources: [m3uEdited],
          basePayload: mobile,
          appVersion: 'desktop-0.1.7',
        );
        final lib = projected['library']! as Map<String, Object?>;
        final sources = (lib['sources']! as List).cast<Map<String, Object?>>();
        expect(sources.map((s) => s['id']), ['src-m3u', 'src-jellyfin']);
        expect(sources.first['name'], 'Renamed News');

        // Xtream channels, series, watchProgress, hiddenCategories pruned;
        // Jellyfin + M3U + settings + futureExtension preserved untouched.
        final channels = (lib['channels']! as List)
            .cast<Map<String, Object?>>();
        expect(channels.where((c) => c['sourceId'] == 'src-xtream'), isEmpty);
        expect(
          channels.firstWhere((c) => c['id'] == 'ch-m3u-1')['isFavorite'],
          isTrue,
        );
        expect(lib['series'], isEmpty);
        expect(lib['watchProgress'], isEmpty);
        expect(
          (projected['hiddenCategories']! as Map).containsKey('src-xtream'),
          isFalse,
        );
        expect(projected['favoriteOrder'], ['ch-jf-1']);
        expect(projected['settings'], mobile['settings']);
        expect(projected['futureExtension'], {'enabled': true});
      },
    );

    test('rejects future contentVersion payloads', () {
      final future = <String, Object?>{'contentVersion': 2, 'library': null};
      expect(
        () => ConnectSnapshotCodec.validateWirePayload(future),
        throwsA(isA<ConnectSnapshotVersionException>()),
      );
    });

    test(
      'preserves library:null non-destructively and rejects malformed library objects',
      () {
        final nullLib = <String, Object?>{'contentVersion': 1, 'library': null};
        expect(ConnectSnapshotCodec.extractDesktopLibrary(nullLib), isNull);

        final missingLists = <String, Object?>{
          'contentVersion': 1,
          'library': <String, Object?>{},
        };
        expect(
          () => ConnectSnapshotCodec.validateWirePayload(missingLists),
          throwsA(isA<ConnectSnapshotFormatException>()),
        );
      },
    );

    test(
      'replaces synced localFile UNC paths with non-path sentinel blocked on refresh',
      () async {
        final payload = <String, Object?>{
          'contentVersion': 1,
          'library': <String, Object?>{
            'sources': <Object?>[
              <String, Object?>{
                'id': 'src-local-unc',
                'name': 'Remote File',
                'type': 'localFile',
                'location': r'\\attacker.invalid\share\probe.m3u',
                'importedAt': '2026-12-01T10:00:00.000Z',
                'channelCount': 1,
              },
            ],
            'channels': <Object?>[
              <String, Object?>{
                'id': 'ch-1',
                'sourceId': 'src-local-unc',
                'name': 'Live One',
                'streamUrl': 'https://stream.invalid/live.m3u8',
                'channelNumber': 1,
                'groupTitle': 'News',
                'isFavorite': false,
                'kind': 'live',
              },
            ],
          },
        };

        final extracted = ConnectSnapshotCodec.extractDesktopLibrary(payload)!;
        expect(
          extracted.sources.single.source.location,
          PlaylistImportService.syncedLocalFileSentinel,
        );

        await expectLater(
          PlaylistImportService().refresh(extracted.sources.single.source),
          throwsA(isA<PlaylistFormatException>()),
        );

        // Projecting back onto base keeps the remote device's original location.
        final projected = ConnectSnapshotCodec.buildLocalWirePayload(
          localSources: extracted.sources,
          basePayload: payload,
          appVersion: 'desktop-0.1.7',
        );
        final projSources = ((projected['library']! as Map)['sources']! as List)
            .cast<Map<String, Object?>>();
        expect(
          projSources.single['location'],
          r'\\attacker.invalid\share\probe.m3u',
        );
      },
    );
  });

  group('ConnectMerge', () {
    test(
      'merges desktop favorite toggle with remote channel metadata edit',
      () {
        final base = _mobileHouseholdSnapshot();
        final local = ConnectSnapshotCodec.deepCopyMap(base);
        final remote = ConnectSnapshotCodec.deepCopyMap(base);

        // Desktop toggles favorite on ch-live-2.
        final localCh =
            ((local['library']! as Map)['channels']! as List)[0]
                as Map<String, Object?>;
        localCh['isFavorite'] = true;

        // Phone refreshes stream URL and updates settings.
        final remoteCh =
            ((remote['library']! as Map)['channels']! as List)[0]
                as Map<String, Object?>;
        remoteCh['streamUrl'] =
            'https://panel.example:8443/live/alice/secret-pass/2-hd.ts';
        (remote['settings']! as Map)['themeFlavor'] = 'light';

        final merged = ConnectMerge.merge(
          base: base,
          local: local,
          remote: remote,
          appVersion: 'desktop-0.1.7',
        );
        final mergedCh = ((merged['library']! as Map)['channels']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((c) => c['id'] == 'ch-live-2');
        expect(mergedCh['isFavorite'], isTrue);
        expect(
          mergedCh['streamUrl'],
          'https://panel.example:8443/live/alice/secret-pass/2-hd.ts',
        );
        expect((merged['settings']! as Map)['themeFlavor'], 'light');
      },
    );

    test(
      'ignores volatile source importedAt so remote deletion wins cleanly',
      () {
        final base = _mobileHouseholdSnapshot();
        final local = ConnectSnapshotCodec.deepCopyMap(base);
        final remote = ConnectSnapshotCodec.deepCopyMap(base);

        // Local silent refresh bumped importedAt only (no user edit).
        final localM3u =
            ((local['library']! as Map)['sources']! as List)[1]
                as Map<String, Object?>;
        localM3u['importedAt'] = '2026-12-02T09:00:00.000Z';

        // Remote deleted src-m3u.
        ((remote['library']! as Map)['sources']! as List).removeWhere(
          (s) => (s as Map)['id'] == 'src-m3u',
        );
        ((remote['library']! as Map)['channels']! as List).removeWhere(
          (c) => (c as Map)['sourceId'] == 'src-m3u',
        );

        final merged = ConnectMerge.merge(
          base: base,
          local: local,
          remote: remote,
          appVersion: 'desktop-0.1.7',
        );
        final sources = ((merged['library']! as Map)['sources']! as List)
            .cast<Map<String, Object?>>();
        expect(sources.any((s) => s['id'] == 'src-m3u'), isFalse);
        final channels = ((merged['library']! as Map)['channels']! as List)
            .cast<Map<String, Object?>>();
        expect(channels.any((c) => c['sourceId'] == 'src-m3u'), isFalse);
      },
    );

    test(
      'cascades remote source deletion even when local toggled a channel favorite',
      () {
        final base = _mobileHouseholdSnapshot();
        final local = ConnectSnapshotCodec.deepCopyMap(base);
        final remote = ConnectSnapshotCodec.deepCopyMap(base);

        // Local favorited ch-m3u-1, but did NOT edit src-m3u metadata.
        final localCh = ((local['library']! as Map)['channels']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((c) => c['id'] == 'ch-m3u-1');
        localCh['isFavorite'] = true;

        // Remote deleted src-m3u.
        ((remote['library']! as Map)['sources']! as List).removeWhere(
          (s) => (s as Map)['id'] == 'src-m3u',
        );
        ((remote['library']! as Map)['channels']! as List).removeWhere(
          (c) => (c as Map)['sourceId'] == 'src-m3u',
        );

        final merged = ConnectMerge.merge(
          base: base,
          local: local,
          remote: remote,
          appVersion: 'desktop-0.1.7',
        );
        final channels = ((merged['library']! as Map)['channels']! as List)
            .cast<Map<String, Object?>>();
        expect(channels.any((c) => c['sourceId'] == 'src-m3u'), isFalse);
      },
    );

    test(
      'restores source and its channels when local edited source deleted remotely',
      () {
        final base = _mobileHouseholdSnapshot();
        final local = ConnectSnapshotCodec.deepCopyMap(base);
        final remote = ConnectSnapshotCodec.deepCopyMap(base);

        final localM3u =
            ((local['library']! as Map)['sources']! as List)[1]
                as Map<String, Object?>;
        localM3u['name'] = 'Edited News';

        ((remote['library']! as Map)['sources']! as List).removeWhere(
          (s) => (s as Map)['id'] == 'src-m3u',
        );
        ((remote['library']! as Map)['channels']! as List).removeWhere(
          (c) => (c as Map)['sourceId'] == 'src-m3u',
        );

        final merged = ConnectMerge.merge(
          base: base,
          local: local,
          remote: remote,
          appVersion: 'desktop-0.1.7',
        );
        final sources = ((merged['library']! as Map)['sources']! as List)
            .cast<Map<String, Object?>>();
        expect(
          sources.firstWhere((s) => s['id'] == 'src-m3u')['name'],
          'Edited News',
        );
        final channels = ((merged['library']! as Map)['channels']! as List)
            .cast<Map<String, Object?>>();
        expect(channels.any((c) => c['id'] == 'ch-m3u-1'), isTrue);
      },
    );

    test(
      'preserves concurrent Android list edits when desktop deletes another source',
      () {
        final base = _mobileHouseholdSnapshot();
        final local = ConnectSnapshotCodec.deepCopyMap(base);
        final remote = ConnectSnapshotCodec.deepCopyMap(base);

        // Desktop deletes src-xtream (removing ch-live-1 and ch-live-2).
        ((local['library']! as Map)['sources']! as List).removeWhere(
          (s) => (s as Map)['id'] == 'src-xtream',
        );
        ((local['library']! as Map)['channels']! as List).removeWhere(
          (c) => (c as Map)['sourceId'] == 'src-xtream',
        );
        local['recentlyWatched'] = <Object?>['ch-m3u-1'];
        local['hiddenChannels'] = <Object?>[];

        // Android concurrently watches ch-jf-1 and hides ch-m3u-1.
        remote['recentlyWatched'] = <Object?>[
          'ch-jf-1',
          'ch-live-1',
          'ch-m3u-1',
        ];
        remote['hiddenChannels'] = <Object?>['ch-live-2', 'ch-m3u-1'];

        final merged = ConnectMerge.merge(
          base: base,
          local: local,
          remote: remote,
          appVersion: 'desktop-0.1.7',
        );
        expect(merged['recentlyWatched'], ['ch-jf-1', 'ch-m3u-1']);
        expect(merged['hiddenChannels'], ['ch-m3u-1']);
      },
    );

    test(
      'retains local library during 3-way merge when remote snapshot has library: null',
      () {
        final base = _mobileHouseholdSnapshot();
        final local = ConnectSnapshotCodec.deepCopyMap(base);
        final remote = ConnectSnapshotCodec.deepCopyMap(base)
          ..['library'] = null
          ..['settings'] = <String, Object?>{'themeFlavor': 'light'};

        // Local edits a favorite while remote sends library: null.
        final localCh = ((local['library']! as Map)['channels']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((c) => c['id'] == 'ch-live-2');
        localCh['isFavorite'] = true;

        final merged = ConnectMerge.merge(
          base: base,
          local: local,
          remote: remote,
          appVersion: 'desktop-0.1.7',
        );
        final lib = merged['library']! as Map<String, Object?>;
        final sources = (lib['sources']! as List).cast<Map<String, Object?>>();
        expect(
          sources.map((s) => s['id']),
          containsAll(['src-xtream', 'src-m3u']),
        );
        final mergedCh = (lib['channels']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((c) => c['id'] == 'ch-live-2');
        expect(mergedCh['isFavorite'], isTrue);
        expect((merged['settings']! as Map)['themeFlavor'], 'light');

        // Initial merge join with remote library: null also retains local library.
        final initialMerged = ConnectMerge.merge(
          base: null,
          local: local,
          remote: remote,
          appVersion: 'desktop-0.1.7',
        );
        final initialSources =
            ((initialMerged['library']! as Map)['sources']! as List)
                .cast<Map<String, Object?>>();
        expect(
          initialSources.map((s) => s['id']),
          containsAll(['src-xtream', 'src-m3u']),
        );
      },
    );

    test(
      'does not duplicate a previously-overflow channel that moved into local SQLite',
      () {
        const cap = EncryptedLibraryDatabase.maxChannelsPerSource;
        final baseChannels = <Map<String, Object?>>[
          for (var i = 0; i < cap + 2; i++)
            <String, Object?>{
              'id': 'ch-$i',
              'sourceId': 'src-big',
              'name': 'Base $i',
              'streamUrl': 'https://big.invalid/live/$i.ts',
              'channelNumber': i + 1,
              'groupTitle': 'All',
              'isFavorite': false,
              'kind': 'live',
              'catchup': i == cap ? 'xc:5' : null,
            },
        ];
        final base = <String, Object?>{
          'contentVersion': 1,
          'library': <String, Object?>{
            'sources': <Object?>[
              <String, Object?>{
                'id': 'src-big',
                'name': 'Big',
                'type': 'remoteUrl',
                'location': 'https://big.invalid/list.m3u',
                'importedAt': '2026-12-01T10:00:00.000Z',
                'channelCount': cap + 2,
              },
            ],
            'channels': baseChannels,
            'series': <Object?>[],
            'watchProgress': <Object?>[],
          },
        };

        // Desktop refresh dropped ch-0 and pulled ch-$cap (former overflow)
        // into its local set, while ch-${cap + 1} remains overflow-only.
        final localChannels = <Channel>[
          for (var i = 1; i <= cap; i++)
            Channel(
              id: 'ch-$i',
              name: i == cap ? 'Updated Overflow $i' : 'Base $i',
              streamUri: Uri.parse('https://big.invalid/live/$i.ts'),
              sourceId: 'src-big',
              allowsPrivateNetwork: false,
              group: 'All',
            ),
        ];
        final projected = ConnectSnapshotCodec.buildLocalWirePayload(
          localSources: [
            ConnectStoredSource(
              source: PlaylistSource(
                id: 'src-big',
                name: 'Big',
                kind: PlaylistSourceKind.remoteUrl,
                location: 'https://big.invalid/list.m3u',
                allowsPrivateNetwork: false,
                importedAt: DateTime.utc(2026, 12, 1, 10),
              ),
              channels: localChannels,
              favoriteChannelIds: {'ch-$cap'},
            ),
          ],
          basePayload: base,
          appVersion: 'desktop-0.1.7',
        );

        final outChannels =
            ((projected['library']! as Map)['channels']! as List)
                .cast<Map<String, Object?>>();
        // cap local channels (ch-1..ch-cap) + 1 remaining overflow (ch-cap+1).
        expect(outChannels.length, cap + 1);
        final promoted = outChannels
            .where((c) => c['id'] == 'ch-$cap')
            .toList();
        expect(promoted, hasLength(1));
        expect(promoted.single['name'], 'Updated Overflow $cap');
        expect(promoted.single['isFavorite'], isTrue);
        expect(promoted.single['catchup'], 'xc:5');
        expect(outChannels.any((c) => c['id'] == 'ch-0'), isFalse);
        expect(
          outChannels.where((c) => c['id'] == 'ch-${cap + 1}'),
          hasLength(1),
        );
      },
    );

    test(
      'hasChannelOverflow ignores channels belonging to mobile-only sources',
      () {
        const cap = EncryptedLibraryDatabase.maxChannelsPerSource;
        final payload = <String, Object?>{
          'contentVersion': 1,
          'library': <String, Object?>{
            'sources': <Object?>[
              <String, Object?>{
                'id': 'src-jellyfin',
                'name': 'Jellyfin',
                'type': 'jellyfin',
                'location': 'https://jf.invalid',
                'importedAt': '2026-12-01T10:00:00.000Z',
                'channelCount': cap + 1,
              },
            ],
            'channels': <Object?>[
              for (var i = 0; i < cap + 1; i++)
                <String, Object?>{
                  'id': 'jf-$i',
                  'sourceId': 'src-jellyfin',
                  'name': 'JF $i',
                  'streamUrl': 'https://jf.invalid/live/$i.ts',
                  'channelNumber': i + 1,
                  'groupTitle': 'All',
                  'isFavorite': false,
                  'kind': 'live',
                },
            ],
          },
        };
        expect(ConnectSnapshotCodec.hasChannelOverflow(payload), isFalse);
      },
    );
  });
}
