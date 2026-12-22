import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../core/security/dpapi_secret_protector.dart';
import '../core/security/secret_protector.dart';
import '../domain/channel.dart';
import '../domain/channel_identity.dart';
import '../domain/channel_schedule.dart';
import '../domain/library_navigation.dart';
import '../domain/library_source.dart';
import '../domain/playlist_source.dart';
import '../domain/programme.dart';
import 'database_key_store.dart';
import 'encrypted_library_database.dart';
import 'linux_database_key_store.dart';

class LibrarySnapshot {
  const LibrarySnapshot({
    required this.sources,
    required this.channels,
    this.favoriteChannels = const {},
    this.schedules = const {},
    this.navigation = const LibraryNavigation.empty(),
  });

  const LibrarySnapshot.empty()
    : sources = const [],
      channels = const [],
      favoriteChannels = const {},
      schedules = const {},
      navigation = const LibraryNavigation.empty();

  final List<LibrarySource> sources;
  final List<Channel> channels;
  final Set<ChannelIdentity> favoriteChannels;
  final Map<ChannelIdentity, ChannelSchedule> schedules;
  final LibraryNavigation navigation;
}

class SourceRefreshAccess {
  const SourceRefreshAccess({
    required this.source,
    required this.username,
    required this.password,
    this.guideLocation,
  });

  final PlaylistSource source;
  final String? username;
  final String? password;
  final String? guideLocation;
}

abstract interface class LibraryStore {
  Future<LibrarySnapshot> load();

  Future<void> replaceSourceSnapshot({
    required PlaylistSource source,
    required List<Channel> channels,
    String? username,
    String? password,
    String? guideLocation,
  });

  Future<void> reset();

  Future<SourceRefreshAccess?> readSourceRefreshAccess(String sourceId);

  Future<void> renameSource({required String sourceId, required String name});

  Future<void> deleteSource(String sourceId);

  Future<void> setFavorite({
    required String sourceId,
    required String channelId,
    required bool favorite,
  });

  Future<void> saveNavigation(LibraryNavigation navigation);
}

abstract interface class EpgLibraryStore {
  Future<Map<ChannelIdentity, ChannelSchedule>> replaceProgrammeSnapshot({
    required String sourceId,
    required List<Programme> programmes,
    required DateTime refreshedAt,
    required DateTime expiresAt,
  });

  Future<Map<ChannelIdentity, ChannelSchedule>> loadNowNext(DateTime nowUtc);
}

class ConnectStoredSource {
  const ConnectStoredSource({
    required this.source,
    required this.channels,
    required this.favoriteChannelIds,
    this.username,
    this.password,
    this.guideLocation,
  });

  final PlaylistSource source;
  final List<Channel> channels;
  final Set<String> favoriteChannelIds;
  final String? username;
  final String? password;
  final String? guideLocation;
}

class ConnectPersistedState {
  const ConnectPersistedState({
    required this.masterKey,
    required this.lastSyncedVersion,
    this.lastSyncedAt,
  });

  final Uint8List masterKey;
  final int lastSyncedVersion;
  final DateTime? lastSyncedAt;
}

class ConnectPersistedBase {
  const ConnectPersistedBase({required this.version, required this.envelope});

  final int version;
  final Uint8List envelope;
}

abstract interface class ConnectLibraryStore {
  Future<ConnectPersistedState?> readConnectState();

  Future<ConnectPersistedBase?> readConnectBase();

  Future<Uint8List?> readPendingCreateKey();

  Future<void> writePendingCreateKey(Uint8List masterKey);

  Future<void> clearPendingCreateKey();

  Future<void> writeConnectStateAndBase(
    ConnectPersistedState state, {
    ConnectPersistedBase? base,
    bool clearPendingCreate = false,
  });

  Future<void> clearConnectState();

  Future<List<ConnectStoredSource>> exportConnectSources();

  Future<void> applyConnectSources(
    List<ConnectStoredSource>? sources, {
    required bool preserveExistingPrivateAccess,
    ConnectPersistedState? connectState,
    ConnectPersistedBase? base,
    bool clearPendingCreate = false,
  });
}

/// Keeps non-Windows development and widget tests independent of DPAPI.
/// Production builds target Windows and use [EncryptedLibraryStore].
final class DisabledLibraryStore implements LibraryStore {
  const DisabledLibraryStore();

  @override
  Future<LibrarySnapshot> load() async => const LibrarySnapshot.empty();

  @override
  Future<void> replaceSourceSnapshot({
    required PlaylistSource source,
    required List<Channel> channels,
    String? username,
    String? password,
    String? guideLocation,
  }) async {}

  @override
  Future<void> reset() async {}

  @override
  Future<SourceRefreshAccess?> readSourceRefreshAccess(String sourceId) async =>
      null;

  @override
  Future<void> renameSource({
    required String sourceId,
    required String name,
  }) async {}

  @override
  Future<void> deleteSource(String sourceId) async {}

  @override
  Future<void> setFavorite({
    required String sourceId,
    required String channelId,
    required bool favorite,
  }) async {}

  @override
  Future<void> saveNavigation(LibraryNavigation navigation) async {}
}

final class EncryptedLibraryStore
    implements LibraryStore, EpgLibraryStore, ConnectLibraryStore {
  EncryptedLibraryStore({
    Future<Directory> Function()? rootDirectory,
    SecretProtector protector = const DpapiSecretProtector(),
    LinuxDatabaseKeyStore? linuxKeyStore,
    bool useLinuxKeyring = true,
  }) : _rootDirectory = rootDirectory ?? _defaultLibraryDirectory,
       _protector = protector,
       _linuxKeyStore = linuxKeyStore ?? LinuxDatabaseKeyStore(),
       _useLinuxKeyring = useLinuxKeyring;

  final Future<Directory> Function() _rootDirectory;
  final SecretProtector _protector;
  final LinuxDatabaseKeyStore _linuxKeyStore;
  final bool _useLinuxKeyring;

  @override
  Future<LibrarySnapshot> load() async {
    final paths = await _paths();
    if (!await File(paths.databasePath).exists() &&
        !await File(paths.keyPath).exists()) {
      return const LibrarySnapshot.empty();
    }
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      return await Isolate.run(
        () => _loadEncryptedLibrary(paths, protector, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> replaceSourceSnapshot({
    required PlaylistSource source,
    required List<Channel> channels,
    String? username,
    String? password,
    String? guideLocation,
  }) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      await Isolate.run(
        () => _replaceEncryptedSource(
          paths,
          protector,
          source,
          channels,
          username,
          password,
          guideLocation,
          key,
        ),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<Map<ChannelIdentity, ChannelSchedule>> replaceProgrammeSnapshot({
    required String sourceId,
    required List<Programme> programmes,
    required DateTime refreshedAt,
    required DateTime expiresAt,
  }) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      return await Isolate.run(() async {
        final database = await _openEncryptedLibrary(paths, protector, key);
        try {
          database.replaceProgrammeSnapshot(
            sourceId: sourceId,
            programmes: programmes,
            refreshedAt: refreshedAt,
            expiresAt: expiresAt,
          );
          return database.loadNowNext(nowUtc: refreshedAt);
        } finally {
          database.close();
        }
      });
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<Map<ChannelIdentity, ChannelSchedule>> loadNowNext(
    DateTime nowUtc,
  ) async {
    final paths = await _paths();
    if (!await File(paths.databasePath).exists()) return const {};
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      return await Isolate.run(() async {
        final database = await _openEncryptedLibrary(paths, protector, key);
        try {
          return database.loadNowNext(nowUtc: nowUtc);
        } finally {
          database.close();
        }
      });
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> reset() async {
    final paths = await _paths();
    await Isolate.run(() => _resetEncryptedLibrary(paths));
    if (Platform.isLinux && _useLinuxKeyring) await _linuxKeyStore.delete();
  }

  @override
  Future<SourceRefreshAccess?> readSourceRefreshAccess(String sourceId) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      return await Isolate.run(
        () => _readSourceRefreshAccess(paths, protector, sourceId, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> renameSource({
    required String sourceId,
    required String name,
  }) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      await Isolate.run(
        () => _renameEncryptedSource(paths, protector, sourceId, name, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> deleteSource(String sourceId) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      await Isolate.run(
        () => _deleteEncryptedSource(paths, protector, sourceId, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> setFavorite({
    required String sourceId,
    required String channelId,
    required bool favorite,
  }) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      await Isolate.run(
        () => _setEncryptedFavorite(
          paths,
          protector,
          sourceId,
          channelId,
          favorite,
          key,
        ),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> saveNavigation(LibraryNavigation navigation) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      await Isolate.run(
        () => _saveEncryptedNavigation(paths, protector, navigation, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<ConnectPersistedState?> readConnectState() async {
    final paths = await _paths();
    if (!await File(paths.databasePath).exists() &&
        !await File(paths.keyPath).exists()) {
      return null;
    }
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      return await Isolate.run(
        () => _readEncryptedConnectState(paths, protector, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<ConnectPersistedBase?> readConnectBase() async {
    final paths = await _paths();
    if (!await File(paths.databasePath).exists() &&
        !await File(paths.keyPath).exists()) {
      return null;
    }
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      return await Isolate.run(
        () => _readEncryptedConnectBase(paths, protector, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<Uint8List?> readPendingCreateKey() async {
    final paths = await _paths();
    if (!await File(paths.databasePath).exists() &&
        !await File(paths.keyPath).exists()) {
      return null;
    }
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      return await Isolate.run(
        () => _readEncryptedPendingCreateKey(paths, protector, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> writePendingCreateKey(Uint8List masterKey) async {
    if (masterKey.length != 32) {
      throw const LibraryDatabaseException('Invalid Klipa Connect key.');
    }
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    final encoded = base64UrlEncode(masterKey).replaceAll('=', '');
    try {
      await Isolate.run(
        () => _writeEncryptedPendingCreateKey(paths, protector, encoded, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> clearPendingCreateKey() async {
    final paths = await _paths();
    if (!await File(paths.databasePath).exists()) return;
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      await Isolate.run(
        () => _clearEncryptedPendingCreateKey(paths, protector, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> writeConnectStateAndBase(
    ConnectPersistedState state, {
    ConnectPersistedBase? base,
    bool clearPendingCreate = false,
  }) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    final encoded = _encodeConnectState(state);
    try {
      await Isolate.run(
        () => _writeEncryptedConnectMetadata(
          paths,
          protector,
          encoded,
          base,
          clearPendingCreate,
          key,
        ),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> clearConnectState() async {
    final paths = await _paths();
    if (!await File(paths.databasePath).exists()) return;
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      await Isolate.run(
        () => _clearEncryptedConnectState(paths, protector, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<List<ConnectStoredSource>> exportConnectSources() async {
    final paths = await _paths();
    if (!await File(paths.databasePath).exists() &&
        !await File(paths.keyPath).exists()) {
      return const [];
    }
    final protector = _protector;
    final key = await _linuxKey(paths);
    try {
      return await Isolate.run(
        () => _exportEncryptedConnectSources(paths, protector, key),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  @override
  Future<void> applyConnectSources(
    List<ConnectStoredSource>? sources, {
    required bool preserveExistingPrivateAccess,
    ConnectPersistedState? connectState,
    ConnectPersistedBase? base,
    bool clearPendingCreate = false,
  }) async {
    final paths = await _paths();
    final protector = _protector;
    final key = await _linuxKey(paths);
    final encodedState = connectState == null
        ? null
        : _encodeConnectState(connectState);
    try {
      await Isolate.run(
        () => _applyEncryptedConnectSources(
          paths,
          protector,
          sources,
          preserveExistingPrivateAccess,
          encodedState,
          base,
          clearPendingCreate,
          key,
        ),
      );
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  Future<_LibraryPaths> _paths() async {
    final root = await _rootDirectory();
    final separator = Platform.pathSeparator;
    return _LibraryPaths(
      databasePath: '${root.path}${separator}library.db',
      keyPath: '${root.path}${separator}library.key',
    );
  }

  Future<Uint8List?> _linuxKey(_LibraryPaths paths) async {
    if (!Platform.isLinux || !_useLinuxKeyring) return null;
    return _linuxKeyStore.loadOrCreate(
      databaseExists: await File(paths.databasePath).exists(),
    );
  }
}

Future<Directory> _defaultLibraryDirectory() => Platform.isLinux
    ? getApplicationSupportDirectory()
    : getApplicationCacheDirectory();

class _LibraryPaths {
  const _LibraryPaths({required this.databasePath, required this.keyPath});

  final String databasePath;
  final String keyPath;
}

Future<EncryptedLibraryDatabase> _openEncryptedLibrary(
  _LibraryPaths paths,
  SecretProtector protector, [
  Uint8List? suppliedKey,
]) async {
  final databaseFile = File(paths.databasePath);
  final key =
      suppliedKey ??
      await DatabaseKeyStore(protector: protector).loadOrCreate(
        keyFile: File(paths.keyPath),
        databaseExists: await databaseFile.exists(),
      );
  try {
    return EncryptedLibraryDatabase.open(path: databaseFile.path, key: key);
  } finally {
    key.fillRange(0, key.length, 0);
  }
}

Future<LibrarySnapshot> _loadEncryptedLibrary(
  _LibraryPaths paths,
  SecretProtector protector,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    final sourceSummaries = database.loadSourceSummaries();
    final channels = List<Channel>.unmodifiable(database.loadChannels());
    final sources = List<LibrarySource>.unmodifiable(
      sourceSummaries.map(
        (source) => LibrarySource(
          id: source.id,
          name: source.name,
          kind: source.kind,
          allowsPrivateNetwork: source.allowsPrivateNetwork,
          importedAt: source.importedAt,
          refreshedAt: source.refreshedAt,
        ),
      ),
    );
    return LibrarySnapshot(
      sources: sources,
      channels: channels,
      favoriteChannels: Set.unmodifiable(database.loadFavoriteChannels()),
      schedules: database.loadNowNext(nowUtc: DateTime.now().toUtc()),
      navigation: _decodeNavigation(
        database.readAppSetting(_libraryNavigationKey),
        sources: sources,
        channels: channels,
      ),
    );
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted library could not be read. Reset may be required.',
    );
  } finally {
    database?.close();
  }
}

Future<void> _replaceEncryptedSource(
  _LibraryPaths paths,
  SecretProtector protector,
  PlaylistSource source,
  List<Channel> channels,
  String? username,
  String? password,
  String? guideLocation,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.replaceSourceSnapshot(
      source: source,
      channels: channels,
      username: username,
      password: password,
      guideLocation: guideLocation,
    );
  } finally {
    database?.close();
  }
}

Future<void> _resetEncryptedLibrary(_LibraryPaths paths) async {
  await EncryptedLibraryDatabase.deleteFiles(paths.databasePath);
  await DatabaseKeyStore(
    protector: const DpapiSecretProtector(),
  ).delete(File(paths.keyPath));
}

Future<SourceRefreshAccess?> _readSourceRefreshAccess(
  _LibraryPaths paths,
  SecretProtector protector,
  String sourceId,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    final summaries = database.loadSourceSummaries();
    LibrarySourceSummary? summary;
    for (final candidate in summaries) {
      if (candidate.id == sourceId) {
        summary = candidate;
        break;
      }
    }
    final secret = database.readSourceSecret(sourceId);
    if (summary == null || secret == null) return null;
    return SourceRefreshAccess(
      source: PlaylistSource(
        id: summary.id,
        name: summary.name,
        kind: summary.kind,
        location: secret.location,
        allowsPrivateNetwork: summary.allowsPrivateNetwork,
        importedAt: summary.importedAt,
      ),
      username: secret.username,
      password: secret.password,
      guideLocation: secret.guideLocation,
    );
  } finally {
    database?.close();
  }
}

Future<void> _renameEncryptedSource(
  _LibraryPaths paths,
  SecretProtector protector,
  String sourceId,
  String name,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.renameSource(sourceId: sourceId, name: name);
  } finally {
    database?.close();
  }
}

Future<void> _deleteEncryptedSource(
  _LibraryPaths paths,
  SecretProtector protector,
  String sourceId,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.deleteSource(sourceId);
  } finally {
    database?.close();
  }
}

Future<void> _setEncryptedFavorite(
  _LibraryPaths paths,
  SecretProtector protector,
  String sourceId,
  String channelId,
  bool favorite,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.setFavorite(
      sourceId: sourceId,
      channelId: channelId,
      favorite: favorite,
    );
  } finally {
    database?.close();
  }
}

const _libraryNavigationKey = 'library.navigation.v1';

Future<void> _saveEncryptedNavigation(
  _LibraryPaths paths,
  SecretProtector protector,
  LibraryNavigation navigation,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.writeAppSetting(
      key: _libraryNavigationKey,
      value: jsonEncode({
        'source': navigation.selectedSourceId,
        'group': navigation.selectedGroup,
        'lastSource': navigation.lastChannel?.sourceId,
        'lastChannel': navigation.lastChannel?.channelId,
        'language': ?navigation.language,
      }),
    );
  } finally {
    database?.close();
  }
}

LibraryNavigation _decodeNavigation(
  String? value, {
  required List<LibrarySource> sources,
  required List<Channel> channels,
}) {
  if (value == null || value.length > 4096) {
    return const LibraryNavigation.empty();
  }
  try {
    final decoded = jsonDecode(value);
    if (decoded is! Map<String, dynamic>) {
      return const LibraryNavigation.empty();
    }
    String? safeString(String key) {
      final candidate = decoded[key];
      return candidate is String &&
              candidate.isNotEmpty &&
              candidate.length <= 512 &&
              !candidate.contains('\r') &&
              !candidate.contains('\n')
          ? candidate
          : null;
    }

    final storedSource = safeString('source');
    final sourceIsValid =
        decoded['source'] == null ||
        (storedSource != null &&
            sources.any((source) => source.id == storedSource));
    final selectedSourceId = sourceIsValid && storedSource != null
        ? storedSource
        : null;
    final storedGroup = safeString('group');
    final selectedGroup =
        sourceIsValid &&
            channels.any(
              (channel) =>
                  (selectedSourceId == null ||
                      channel.sourceId == selectedSourceId) &&
                  channel.group == storedGroup,
            )
        ? storedGroup
        : null;
    final lastSource = safeString('lastSource');
    final lastChannel = safeString('lastChannel');
    final hasLastChannel = channels.any(
      (channel) => channel.sourceId == lastSource && channel.id == lastChannel,
    );
    return LibraryNavigation(
      selectedSourceId: selectedSourceId,
      selectedGroup: selectedGroup,
      lastChannel: hasLastChannel
          ? (sourceId: lastSource!, channelId: lastChannel!)
          : null,
      language: safeString('language'),
    );
  } on FormatException {
    return const LibraryNavigation.empty();
  }
}

const _connectStateKey = 'connect.state.v1';
const _connectPendingCreateKey = 'connect.pending_create.v1';

String _encodeConnectState(ConnectPersistedState state) {
  if (state.masterKey.length != 32 || state.lastSyncedVersion < 0) {
    throw const LibraryDatabaseException('Invalid Klipa Connect state.');
  }
  return jsonEncode({
    'k': base64UrlEncode(state.masterKey).replaceAll('=', ''),
    'v': state.lastSyncedVersion,
    if (state.lastSyncedAt case final syncedAt?)
      't': syncedAt.toUtc().toIso8601String(),
  });
}

ConnectPersistedState? _decodeConnectState(String? raw) {
  if (raw == null || raw.isEmpty || raw.length > 4096) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    final keyText = decoded['k'];
    final version = decoded['v'];
    if (keyText is! String || version is! int || version < 0) return null;
    final keyBytes = _decodeMasterKey(keyText);
    if (keyBytes == null) return null;
    final syncedAtRaw = decoded['t'];
    final syncedAt = syncedAtRaw is String
        ? DateTime.tryParse(syncedAtRaw)?.toUtc()
        : null;
    return ConnectPersistedState(
      masterKey: keyBytes,
      lastSyncedVersion: version,
      lastSyncedAt: syncedAt,
    );
  } on Object {
    return null;
  }
}

Uint8List? _decodeMasterKey(String? encoded) {
  if (encoded == null || encoded.isEmpty || encoded.length > 64) return null;
  try {
    final bytes = Uint8List.fromList(
      base64Url.decode(base64Url.normalize(encoded)),
    );
    if (bytes.length != 32) {
      bytes.fillRange(0, bytes.length, 0);
      return null;
    }
    return bytes;
  } on Object {
    return null;
  }
}

Future<ConnectPersistedState?> _readEncryptedConnectState(
  _LibraryPaths paths,
  SecretProtector protector,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    return _decodeConnectState(database.readAppSetting(_connectStateKey));
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted sync state could not be read.',
    );
  } finally {
    database?.close();
  }
}

Future<ConnectPersistedBase?> _readEncryptedConnectBase(
  _LibraryPaths paths,
  SecretProtector protector,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    final stored = database.readConnectBase();
    if (stored == null) return null;
    return ConnectPersistedBase(
      version: stored.version,
      envelope: stored.envelope,
    );
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted sync base could not be read.',
    );
  } finally {
    database?.close();
  }
}

Future<Uint8List?> _readEncryptedPendingCreateKey(
  _LibraryPaths paths,
  SecretProtector protector,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    return _decodeMasterKey(database.readAppSetting(_connectPendingCreateKey));
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted sync state could not be read.',
    );
  } finally {
    database?.close();
  }
}

Future<void> _writeEncryptedPendingCreateKey(
  _LibraryPaths paths,
  SecretProtector protector,
  String encodedKey,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.writeAppSetting(key: _connectPendingCreateKey, value: encodedKey);
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted sync state could not be saved.',
    );
  } finally {
    database?.close();
  }
}

Future<void> _clearEncryptedPendingCreateKey(
  _LibraryPaths paths,
  SecretProtector protector,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.deleteAppSetting(_connectPendingCreateKey);
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted sync state could not be cleared.',
    );
  } finally {
    database?.close();
  }
}

Future<void> _writeEncryptedConnectMetadata(
  _LibraryPaths paths,
  SecretProtector protector,
  String encodedState,
  ConnectPersistedBase? base,
  bool clearPendingCreate,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.writeConnectMetadata(
      stateKey: _connectStateKey,
      stateValue: encodedState,
      baseVersion: base?.version,
      baseEnvelope: base?.envelope,
      deleteSettingKey: clearPendingCreate ? _connectPendingCreateKey : null,
    );
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted sync state could not be saved.',
    );
  } finally {
    database?.close();
  }
}

Future<void> _clearEncryptedConnectState(
  _LibraryPaths paths,
  SecretProtector protector,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.clearConnectMetadata(const [
      _connectStateKey,
      _connectPendingCreateKey,
    ]);
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted sync state could not be cleared.',
    );
  } finally {
    database?.close();
  }
}

Future<List<ConnectStoredSource>> _exportEncryptedConnectSources(
  _LibraryPaths paths,
  SecretProtector protector,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    final summaries = database.loadSourceSummaries();
    final secrets = database.loadAllSourceSecrets();
    final channels = database.loadChannels();
    final favorites = database.loadFavoriteChannels();

    final channelsBySource = <String, List<Channel>>{};
    for (final channel in channels) {
      channelsBySource
          .putIfAbsent(channel.sourceId, () => <Channel>[])
          .add(channel);
    }

    final favoritesBySource = <String, Set<String>>{};
    for (final fav in favorites) {
      favoritesBySource
          .putIfAbsent(fav.sourceId, () => <String>{})
          .add(fav.channelId);
    }

    final out = <ConnectStoredSource>[];
    for (final summary in summaries) {
      final secret = secrets[summary.id];
      if (secret == null) continue;
      out.add(
        ConnectStoredSource(
          source: PlaylistSource(
            id: summary.id,
            name: summary.name,
            kind: summary.kind,
            location: secret.location,
            allowsPrivateNetwork: summary.allowsPrivateNetwork,
            importedAt: summary.importedAt,
          ),
          channels: List<Channel>.unmodifiable(
            channelsBySource[summary.id] ?? const <Channel>[],
          ),
          favoriteChannelIds: Set<String>.unmodifiable(
            favoritesBySource[summary.id] ?? const <String>{},
          ),
          username: secret.username,
          password: secret.password,
          guideLocation: secret.guideLocation,
        ),
      );
    }
    return List<ConnectStoredSource>.unmodifiable(out);
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted library could not be read.',
    );
  } finally {
    database?.close();
  }
}

Future<void> _applyEncryptedConnectSources(
  _LibraryPaths paths,
  SecretProtector protector,
  List<ConnectStoredSource>? sources,
  bool preserveExistingPrivateAccess,
  String? encodedConnectState,
  ConnectPersistedBase? base,
  bool clearPendingCreate,
  Uint8List? key,
) async {
  EncryptedLibraryDatabase? database;
  try {
    database = await _openEncryptedLibrary(paths, protector, key);
    database.applyConnectSnapshot(
      sources: sources == null
          ? null
          : [
              for (final entry in sources)
                (
                  source: entry.source,
                  channels: entry.channels,
                  favoriteChannelIds: entry.favoriteChannelIds,
                  username: entry.username,
                  password: entry.password,
                  guideLocation: entry.guideLocation,
                ),
            ],
      preserveExistingPrivateAccess: preserveExistingPrivateAccess,
      connectStateKey: encodedConnectState == null ? null : _connectStateKey,
      connectStateValue: encodedConnectState,
      connectBaseVersion: base?.version,
      connectBaseEnvelope: base?.envelope,
      deleteSettingKey: clearPendingCreate ? _connectPendingCreateKey : null,
    );
  } on DatabaseKeyException {
    rethrow;
  } on LibraryDatabaseException {
    rethrow;
  } on Object {
    throw const LibraryDatabaseException(
      'The encrypted library could not be updated.',
    );
  } finally {
    database?.close();
  }
}
