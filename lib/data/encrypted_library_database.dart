import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import '../core/security/network_policy.dart';
import '../domain/channel.dart';
import '../domain/channel_identity.dart';
import '../domain/channel_schedule.dart';
import '../domain/playlist_source.dart';
import '../domain/programme.dart';

class LibraryDatabaseException implements Exception {
  const LibraryDatabaseException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LibraryMigrationException extends LibraryDatabaseException {
  const LibraryMigrationException(super.message);
}

class LibrarySourceSummary {
  const LibrarySourceSummary({
    required this.id,
    required this.name,
    required this.kind,
    required this.allowsPrivateNetwork,
    required this.importedAt,
    required this.refreshedAt,
    required this.secretReference,
  });

  final String id;
  final String name;
  final PlaylistSourceKind kind;
  final bool allowsPrivateNetwork;
  final DateTime importedAt;
  final DateTime refreshedAt;
  final String secretReference;
}

class LibraryChannelSummary {
  const LibraryChannelSummary({
    required this.id,
    required this.sourceId,
    required this.name,
    required this.group,
    required this.secretReference,
    required this.isFavorite,
  });

  final String id;
  final String sourceId;
  final String name;
  final String? group;
  final String secretReference;
  final bool isFavorite;
}

class StoredSourceSecret {
  const StoredSourceSecret({
    required this.location,
    required this.username,
    required this.password,
    required this.guideLocation,
  });

  final String location;
  final String? username;
  final String? password;
  final String? guideLocation;
}

class StoredChannelSecret {
  const StoredChannelSecret({
    required this.streamUri,
    required this.logoUri,
    required this.httpHeaders,
  });

  final Uri streamUri;
  final Uri? logoUri;
  final Map<String, String> httpHeaders;
}

class EncryptedLibraryDatabase {
  EncryptedLibraryDatabase._(this._database);

  static const int schemaVersion = 6;
  static const int maxSources = 20;
  static const int maxChannelsPerSource = 100000;
  static const int maxProgrammesPerSource = 500000;
  static const int maxConnectBaseBytes = 2 * 1024 * 1024;

  final Database _database;

  static Future<void> deleteFiles(String path) async {
    for (final candidate in [path, '$path-wal', '$path-shm']) {
      final file = File(candidate);
      if (await file.exists()) await file.delete();
    }
  }

  static const int _maxOpenBusyAttempts = 20;
  static const int _sqliteBusyResultCode = 5;

  static EncryptedLibraryDatabase open({
    required String path,
    required Uint8List key,
  }) {
    if (key.length != 32) {
      throw ArgumentError.value(key.length, 'key', 'Expected a 256-bit key.');
    }

    final hexKey = key
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    try {
      for (var attempt = 1; attempt <= _maxOpenBusyAttempts; attempt++) {
        Database? database;
        try {
          database = sqlite3.open(path);
          database.execute("PRAGMA key = '$hexKey'");
          final cipher = database.select('PRAGMA cipher');
          if (cipher.isEmpty) {
            throw const LibraryDatabaseException(
              'The loaded SQLite library does not support encryption.',
            );
          }

          // Configure busy_timeout before any PRAGMA or query that inspects
          // the database header so concurrent startup opens wait cleanly.
          database
            ..execute('PRAGMA busy_timeout = 5000')
            ..execute('PRAGMA foreign_keys = ON')
            ..execute('PRAGMA trusted_schema = OFF')
            ..execute('PRAGMA secure_delete = ON')
            ..execute('PRAGMA synchronous = FULL');
          final journalMode = database
              .select('PRAGMA journal_mode')
              .single
              .values
              .single
              ?.toString()
              .toLowerCase();
          if (journalMode != 'wal') {
            database.execute('PRAGMA journal_mode = WAL');
          }
          _migrate(database);
          database.select('SELECT count(*) FROM app_metadata');
          return EncryptedLibraryDatabase._(database);
        } on LibraryDatabaseException {
          database?.close();
          rethrow;
        } on SqliteException catch (error) {
          database?.close();
          if (error.resultCode == _sqliteBusyResultCode &&
              attempt < _maxOpenBusyAttempts) {
            sleep(Duration(milliseconds: 10 * attempt));
            continue;
          }
          throw const LibraryDatabaseException(
            'The encrypted library could not be opened. Reset may be required.',
          );
        } on Object {
          database?.close();
          throw const LibraryDatabaseException(
            'The encrypted library could not be opened. Reset may be required.',
          );
        }
      }
      throw const LibraryDatabaseException(
        'The encrypted library could not be opened. Reset may be required.',
      );
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  static void _migrate(Database database) {
    final fastVersion = _tryReadSchemaVersion(database);
    if (fastVersion == schemaVersion) return;

    while (true) {
      database.execute('BEGIN IMMEDIATE');
      try {
        database
          ..execute('''
            CREATE TABLE IF NOT EXISTS app_metadata (
              key TEXT PRIMARY KEY NOT NULL,
              value TEXT NOT NULL
            ) WITHOUT ROWID
          ''')
          ..execute('''
            INSERT OR IGNORE INTO app_metadata (key, value)
            VALUES ('schema_version', '1')
          ''');
        // Re-read schema_version inside the write lock so two concurrent
        // startup opens cannot apply the same migration twice.
        final lockedVersion = _readRequiredSchemaVersion(database);
        if (lockedVersion == schemaVersion) {
          database.execute('ROLLBACK');
          return;
        }
        final next = lockedVersion + 1;
        database.execute(
          '''
          INSERT INTO app_metadata (key, value) VALUES ('migration_status', ?)
          ON CONFLICT(key) DO UPDATE SET value = excluded.value
          ''',
          ['in_progress:$lockedVersion:$next'],
        );
        switch (lockedVersion) {
          case 1:
            _migrateV1ToV2(database);
          case 2:
            _migrateV2ToV3(database);
          case 3:
            _migrateV3ToV4(database);
          case 4:
            _migrateV4ToV5(database);
          case 5:
            _migrateV5ToV6(database);
          default:
            throw LibraryMigrationException(
              'No migration exists from schema version $lockedVersion.',
            );
        }
        database
          ..execute(
            "UPDATE app_metadata SET value = ? WHERE key = 'schema_version'",
            [next.toString()],
          )
          ..execute(
            "UPDATE app_metadata SET value = 'clean' "
            "WHERE key = 'migration_status'",
          )
          ..execute('COMMIT');
        if (next == schemaVersion) return;
      } on Object {
        try {
          database.execute('ROLLBACK');
        } on Object {
          // Ignore rollback errors if the transaction is already inactive.
        }
        rethrow;
      }
    }
  }

  static int? _tryReadSchemaVersion(Database database) {
    try {
      final row = database
          .select("SELECT value FROM app_metadata WHERE key = 'schema_version'")
          .firstOrNull;
      if (row == null) return null;
      return _validateSchemaVersion(row['value']);
    } on SqliteException catch (error) {
      if (error.resultCode == _sqliteBusyResultCode) rethrow;
      return null;
    }
  }

  static int _readRequiredSchemaVersion(Database database) {
    final raw = database
        .select("SELECT value FROM app_metadata WHERE key = 'schema_version'")
        .single['value'];
    return _validateSchemaVersion(raw);
  }

  static int _validateSchemaVersion(Object? raw) {
    final version = raw is String ? int.tryParse(raw) : null;
    if (version == null || version < 1) {
      throw const LibraryMigrationException(
        'The encrypted library schema metadata is invalid.',
      );
    }
    if (version > schemaVersion) {
      throw const LibraryMigrationException(
        'This library was created by a newer version of Klipa Player.',
      );
    }
    return version;
  }

  static void _migrateV1ToV2(Database database) {
    database
      ..execute('''
        CREATE TABLE playlist_sources (
          id TEXT PRIMARY KEY NOT NULL,
          name TEXT NOT NULL,
          kind TEXT NOT NULL,
          allows_private_network INTEGER NOT NULL CHECK (
            allows_private_network IN (0, 1)
          ),
          imported_at TEXT NOT NULL,
          refreshed_at TEXT NOT NULL
        ) WITHOUT ROWID
      ''')
      ..execute('''
        CREATE TABLE source_secrets (
          source_id TEXT PRIMARY KEY NOT NULL,
          location TEXT NOT NULL,
          username TEXT,
          password TEXT,
          FOREIGN KEY (source_id) REFERENCES playlist_sources(id)
            ON DELETE CASCADE
        ) WITHOUT ROWID
      ''')
      ..execute('''
        CREATE TABLE channels (
          source_id TEXT NOT NULL,
          id TEXT NOT NULL,
          name TEXT NOT NULL,
          group_name TEXT,
          PRIMARY KEY (source_id, id),
          FOREIGN KEY (source_id) REFERENCES playlist_sources(id)
            ON DELETE CASCADE
        ) WITHOUT ROWID
      ''')
      ..execute('''
        CREATE INDEX channels_source_name
        ON channels(source_id, name COLLATE NOCASE)
      ''')
      ..execute('''
        CREATE TABLE channel_secrets (
          source_id TEXT NOT NULL,
          channel_id TEXT NOT NULL,
          stream_uri TEXT NOT NULL,
          logo_uri TEXT,
          http_headers_json TEXT NOT NULL,
          PRIMARY KEY (source_id, channel_id),
          FOREIGN KEY (source_id, channel_id) REFERENCES channels(source_id, id)
            ON DELETE CASCADE
        ) WITHOUT ROWID
      ''')
      ..execute('''
        CREATE TABLE favorites (
          source_id TEXT NOT NULL,
          channel_id TEXT NOT NULL,
          created_at TEXT NOT NULL,
          PRIMARY KEY (source_id, channel_id),
          FOREIGN KEY (source_id, channel_id) REFERENCES channels(source_id, id)
            ON DELETE CASCADE
        ) WITHOUT ROWID
      ''')
      ..execute('''
        CREATE TABLE app_settings (
          key TEXT PRIMARY KEY NOT NULL,
          value TEXT NOT NULL
        ) WITHOUT ROWID
      ''');
  }

  static void _migrateV2ToV3(Database database) {
    database
      ..execute('ALTER TABLE channels ADD COLUMN guide_id TEXT')
      ..execute('''
        CREATE INDEX channels_source_guide
        ON channels(source_id, guide_id)
        WHERE guide_id IS NOT NULL
      ''')
      ..execute('''
        CREATE TABLE epg_snapshots (
          source_id TEXT PRIMARY KEY NOT NULL,
          refreshed_at TEXT NOT NULL,
          expires_at TEXT NOT NULL,
          FOREIGN KEY (source_id) REFERENCES playlist_sources(id)
            ON DELETE CASCADE
        ) WITHOUT ROWID
      ''')
      ..execute('''
        CREATE TABLE programmes (
          source_id TEXT NOT NULL,
          guide_id TEXT NOT NULL,
          start_utc TEXT NOT NULL,
          end_utc TEXT NOT NULL,
          title TEXT NOT NULL,
          description TEXT,
          PRIMARY KEY (source_id, guide_id, start_utc),
          FOREIGN KEY (source_id) REFERENCES playlist_sources(id)
            ON DELETE CASCADE
        ) WITHOUT ROWID
      ''')
      ..execute('''
        CREATE INDEX programmes_lookup
        ON programmes(source_id, guide_id, start_utc, end_utc)
      ''');
  }

  static void _migrateV3ToV4(Database database) {
    database.execute(
      'ALTER TABLE source_secrets ADD COLUMN guide_location TEXT',
    );
  }

  static void _migrateV4ToV5(Database database) {
    database.execute('''
      CREATE TABLE IF NOT EXISTS connect_base (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        version INTEGER NOT NULL CHECK (version > 0),
        envelope BLOB NOT NULL
      ) WITHOUT ROWID
    ''');
  }

  static void _migrateV5ToV6(Database database) {
    final columns = database
        .select('PRAGMA table_info(programmes)')
        .map((row) => row['name'] as String)
        .toSet();
    if (!columns.contains('artwork_url')) {
      database.execute('ALTER TABLE programmes ADD COLUMN artwork_url TEXT');
    }
  }

  int get currentSchemaVersion {
    try {
      return int.parse(
        _database
                .select(
                  "SELECT value FROM app_metadata WHERE key = 'schema_version'",
                )
                .single['value']
            as String,
      );
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  String get migrationStatus {
    try {
      return _database
                  .select(
                    "SELECT value FROM app_metadata "
                    "WHERE key = 'migration_status'",
                  )
                  .firstOrNull?['value']
              as String? ??
          'clean';
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  void replaceSourceSnapshot({
    required PlaylistSource source,
    required Iterable<Channel> channels,
    String? username,
    String? password,
    String? guideLocation,
  }) {
    var inTransaction = false;
    try {
      _database.execute('BEGIN IMMEDIATE');
      inTransaction = true;
      final sourceExists = _database.select(
        'SELECT 1 FROM playlist_sources WHERE id = ?',
        [source.id],
      ).isNotEmpty;
      final sourceCount =
          _database
                  .select('SELECT count(*) AS count FROM playlist_sources')
                  .single['count']
              as int;
      if (!sourceExists && sourceCount >= maxSources) {
        throw const LibraryDatabaseException(
          'The library supports up to 20 sources.',
        );
      }
      final refreshedAt = DateTime.now().toUtc().toIso8601String();
      _database
        ..execute(
          '''
          INSERT INTO playlist_sources (
            id, name, kind, allows_private_network, imported_at, refreshed_at
          ) VALUES (?, ?, ?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            kind = excluded.kind,
            allows_private_network = excluded.allows_private_network,
            refreshed_at = excluded.refreshed_at
          ''',
          [
            source.id,
            source.name,
            source.kind.name,
            source.allowsPrivateNetwork ? 1 : 0,
            source.importedAt.toUtc().toIso8601String(),
            refreshedAt,
          ],
        )
        ..execute(
          '''
          INSERT INTO source_secrets (
            source_id, location, username, password, guide_location
          ) VALUES (?, ?, ?, ?, ?)
          ON CONFLICT(source_id) DO UPDATE SET
            location = excluded.location,
            username = excluded.username,
            password = excluded.password,
            guide_location = excluded.guide_location
          ''',
          [source.id, source.location, username, password, guideLocation],
        )
        ..execute('''
          CREATE TEMP TABLE IF NOT EXISTS refresh_channel_ids (
            channel_id TEXT PRIMARY KEY NOT NULL
          ) WITHOUT ROWID
        ''')
        ..execute('DELETE FROM refresh_channel_ids');

      final stageId = _database.prepare(
        'INSERT INTO refresh_channel_ids (channel_id) VALUES (?) '
        'ON CONFLICT(channel_id) DO NOTHING',
      );
      final upsertChannel = _database.prepare('''
        INSERT INTO channels (source_id, id, name, group_name, guide_id)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(source_id, id) DO UPDATE SET
          name = excluded.name,
          group_name = excluded.group_name,
          guide_id = excluded.guide_id
      ''');
      final upsertSecret = _database.prepare('''
        INSERT INTO channel_secrets (
          source_id, channel_id, stream_uri, logo_uri, http_headers_json
        ) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(source_id, channel_id) DO UPDATE SET
          stream_uri = excluded.stream_uri,
          logo_uri = excluded.logo_uri,
          http_headers_json = excluded.http_headers_json
      ''');
      try {
        var count = 0;
        for (final channel in channels) {
          count++;
          if (count > maxChannelsPerSource) {
            throw const LibraryDatabaseException(
              'The channel snapshot exceeds the 100,000 entry limit.',
            );
          }
          if (channel.sourceId != source.id) {
            throw ArgumentError(
              'A channel snapshot cannot contain a different source ID.',
            );
          }
          stageId.execute([channel.id]);
          upsertChannel.execute([
            source.id,
            channel.id,
            channel.name,
            channel.group,
            channel.guideId,
          ]);
          upsertSecret.execute([
            source.id,
            channel.id,
            channel.streamUri.toString(),
            channel.logoUri?.toString(),
            jsonEncode(channel.httpHeaders),
          ]);
        }
      } finally {
        stageId.close();
        upsertChannel.close();
        upsertSecret.close();
      }

      _database
        ..execute(
          '''
          DELETE FROM channels
          WHERE source_id = ?
            AND id NOT IN (SELECT channel_id FROM refresh_channel_ids)
          ''',
          [source.id],
        )
        ..execute('DELETE FROM refresh_channel_ids')
        ..execute('COMMIT');
      inTransaction = false;
    } on SqliteException {
      if (inTransaction) _safeRollback();
      throw const LibraryDatabaseException(
        'The encrypted library could not be updated.',
      );
    } on Object {
      if (inTransaction) _safeRollback();
      rethrow;
    }
  }

  List<LibrarySourceSummary> loadSourceSummaries() {
    try {
      return _database
          .select('''
            SELECT id, name, kind, allows_private_network, imported_at, refreshed_at
            FROM playlist_sources
            ORDER BY name COLLATE NOCASE, id
          ''')
          .map(
            (row) => LibrarySourceSummary(
              id: row['id'] as String,
              name: row['name'] as String,
              kind: PlaylistSourceKind.values.byName(row['kind'] as String),
              allowsPrivateNetwork: row['allows_private_network'] == 1,
              importedAt: DateTime.parse(row['imported_at'] as String),
              refreshedAt: DateTime.parse(row['refreshed_at'] as String),
              secretReference: 'source:${row['id']}',
            ),
          )
          .toList(growable: false);
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  List<LibraryChannelSummary> loadChannelSummaries({String? sourceId}) {
    try {
      final where = sourceId == null ? '' : 'WHERE c.source_id = ?';
      return _database
          .select('''
            SELECT c.source_id, c.id, c.name, c.group_name,
              CASE WHEN f.channel_id IS NULL THEN 0 ELSE 1 END AS is_favorite
            FROM channels c
            LEFT JOIN favorites f
              ON f.source_id = c.source_id AND f.channel_id = c.id
            $where
            ORDER BY c.name COLLATE NOCASE, c.id
            ''', sourceId == null ? const [] : [sourceId])
          .map(
            (row) => LibraryChannelSummary(
              id: row['id'] as String,
              sourceId: row['source_id'] as String,
              name: row['name'] as String,
              group: row['group_name'] as String?,
              secretReference: 'channel:${row['source_id']}:${row['id']}',
              isFavorite: row['is_favorite'] == 1,
            ),
          )
          .toList(growable: false);
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  List<Channel> loadChannels() {
    try {
      return _database
          .select('''
            SELECT c.source_id, c.id, c.name, c.group_name, c.guide_id,
              s.allows_private_network, x.stream_uri, x.logo_uri,
              x.http_headers_json
            FROM channels c
            INNER JOIN playlist_sources s ON s.id = c.source_id
            INNER JOIN channel_secrets x
              ON x.source_id = c.source_id AND x.channel_id = c.id
            ORDER BY c.name COLLATE NOCASE, c.id
          ''')
          .map(_channelFromRow)
          .toList(growable: false);
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  void replaceProgrammeSnapshot({
    required String sourceId,
    required Iterable<Programme> programmes,
    required DateTime refreshedAt,
    required DateTime expiresAt,
  }) {
    final refreshedUtc = refreshedAt.toUtc();
    final expiresUtc = expiresAt.toUtc();
    if (!expiresUtc.isAfter(refreshedUtc)) {
      throw const LibraryDatabaseException(
        'The programme snapshot expiry must be after its refresh time.',
      );
    }

    var inTransaction = false;
    try {
      _database.execute('BEGIN IMMEDIATE');
      inTransaction = true;
      final sourceExists = _database.select(
        'SELECT 1 FROM playlist_sources WHERE id = ?',
        [sourceId],
      ).isNotEmpty;
      if (!sourceExists) {
        throw const LibraryDatabaseException(
          'The programme source no longer exists.',
        );
      }

      _database.execute('DELETE FROM programmes WHERE source_id = ?', [
        sourceId,
      ]);
      final insert = _database.prepare('''
        INSERT INTO programmes (
          source_id, guide_id, start_utc, end_utc, title, description,
          artwork_url
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(source_id, guide_id, start_utc) DO UPDATE SET
          end_utc = excluded.end_utc,
          title = excluded.title,
          description = excluded.description,
          artwork_url = excluded.artwork_url
      ''');
      try {
        var count = 0;
        for (final programme in programmes) {
          count++;
          if (count > maxProgrammesPerSource) {
            throw const LibraryDatabaseException(
              'The programme snapshot exceeds the 500,000 entry limit.',
            );
          }
          _validateProgramme(programme, sourceId: sourceId);
          insert.execute([
            sourceId,
            programme.guideId,
            programme.startUtc.toUtc().toIso8601String(),
            programme.endUtc.toUtc().toIso8601String(),
            programme.title,
            programme.description,
            programme.artworkUrl,
          ]);
        }
      } finally {
        insert.close();
      }

      _database
        ..execute(
          '''
          INSERT INTO epg_snapshots (source_id, refreshed_at, expires_at)
          VALUES (?, ?, ?)
          ON CONFLICT(source_id) DO UPDATE SET
            refreshed_at = excluded.refreshed_at,
            expires_at = excluded.expires_at
          ''',
          [
            sourceId,
            refreshedUtc.toIso8601String(),
            expiresUtc.toIso8601String(),
          ],
        )
        ..execute('COMMIT');
      inTransaction = false;
    } on SqliteException {
      if (inTransaction) _safeRollback();
      throw const LibraryDatabaseException(
        'The encrypted guide could not be updated.',
      );
    } on Object {
      if (inTransaction) _safeRollback();
      rethrow;
    }
  }

  Map<ChannelIdentity, ChannelSchedule> loadNowNext({
    required DateTime nowUtc,
  }) {
    try {
      final now = nowUtc.toUtc().toIso8601String();
      final schedules = <ChannelIdentity, ChannelSchedule>{};
      for (final row in _database.select(
        '''
        WITH candidates AS (
          SELECT
            c.source_id,
            c.id AS channel_id,
            p.guide_id,
            p.start_utc,
            p.end_utc,
            p.title,
            p.description,
            p.artwork_url,
            CASE WHEN p.start_utc <= ? AND p.end_utc > ? THEN 0 ELSE 1 END
              AS schedule_slot
          FROM channels c
          INNER JOIN epg_snapshots e
            ON e.source_id = c.source_id AND e.expires_at > ?
          INNER JOIN programmes p
            ON p.source_id = c.source_id AND p.guide_id = c.guide_id
          WHERE c.guide_id IS NOT NULL AND p.end_utc > ?
        ), ranked AS (
          SELECT *, ROW_NUMBER() OVER (
            PARTITION BY source_id, channel_id, schedule_slot
            ORDER BY start_utc, end_utc, title
          ) AS schedule_rank
          FROM candidates
        )
        SELECT source_id, channel_id, guide_id, start_utc, end_utc,
          title, description, artwork_url, schedule_slot
        FROM ranked
        WHERE schedule_rank = 1
        ORDER BY source_id, channel_id, schedule_slot
        ''',
        [now, now, now, now],
      )) {
        final identity = (
          sourceId: row['source_id'] as String,
          channelId: row['channel_id'] as String,
        );
        final programme = _programmeFromRow(row);
        final existing = schedules[identity] ?? const ChannelSchedule();
        schedules[identity] = row['schedule_slot'] == 0
            ? ChannelSchedule(current: programme, next: existing.next)
            : ChannelSchedule(current: existing.current, next: programme);
      }
      return Map.unmodifiable(schedules);
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted guide could not be read.',
      );
    }
  }

  static void _validateProgramme(
    Programme programme, {
    required String sourceId,
  }) {
    if (programme.sourceId != sourceId) {
      throw ArgumentError(
        'A programme snapshot cannot contain a different source ID.',
      );
    }
    if (programme.guideId.isEmpty || programme.guideId.length > 512) {
      throw const LibraryDatabaseException(
        'The programme snapshot contains an invalid guide ID.',
      );
    }
    if (programme.title.isEmpty ||
        programme.title.length > 8192 ||
        (programme.description?.length ?? 0) > 8192 ||
        !programme.endUtc.toUtc().isAfter(programme.startUtc.toUtc())) {
      throw const LibraryDatabaseException(
        'The programme snapshot contains an invalid entry.',
      );
    }
  }

  static Programme _programmeFromRow(Row row) => Programme(
    sourceId: row['source_id'] as String,
    guideId: row['guide_id'] as String,
    title: row['title'] as String,
    startUtc: DateTime.parse(row['start_utc'] as String).toUtc(),
    endUtc: DateTime.parse(row['end_utc'] as String).toUtc(),
    description: row['description'] as String?,
    artworkUrl: row['artwork_url'] as String?,
  );

  Set<ChannelIdentity> loadFavoriteChannels() {
    try {
      return {
        for (final row in _database.select('''
          SELECT source_id, channel_id
          FROM favorites
          ORDER BY source_id, channel_id
        '''))
          (
            sourceId: row['source_id'] as String,
            channelId: row['channel_id'] as String,
          ),
      };
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  Channel _channelFromRow(Row row) {
    final streamUri = Uri.parse(row['stream_uri'] as String);
    const NetworkPolicy().validateHttpUriShape(streamUri);
    final logoUri = switch (row['logo_uri']) {
      final String value => Uri.parse(value),
      _ => null,
    };
    if (logoUri != null) const NetworkPolicy().validateHttpUriShape(logoUri);

    final headers = _decodeHeaders(row['http_headers_json'] as String);
    return Channel(
      id: row['id'] as String,
      name: row['name'] as String,
      streamUri: streamUri,
      sourceId: row['source_id'] as String,
      allowsPrivateNetwork: row['allows_private_network'] == 1,
      guideId: row['guide_id'] as String?,
      group: row['group_name'] as String?,
      logoUri: logoUri,
      httpHeaders: headers,
    );
  }

  StoredSourceSecret? readSourceSecret(String sourceId) {
    try {
      final row = _database
          .select(
            '''
            SELECT location, username, password, guide_location
            FROM source_secrets WHERE source_id = ?
            ''',
            [sourceId],
          )
          .firstOrNull;
      if (row == null) return null;
      return StoredSourceSecret(
        location: row['location'] as String,
        username: row['username'] as String?,
        password: row['password'] as String?,
        guideLocation: row['guide_location'] as String?,
      );
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  Map<String, StoredSourceSecret> loadAllSourceSecrets() {
    try {
      return {
        for (final row in _database.select('''
          SELECT source_id, location, username, password, guide_location
          FROM source_secrets
        '''))
          row['source_id'] as String: StoredSourceSecret(
            location: row['location'] as String,
            username: row['username'] as String?,
            password: row['password'] as String?,
            guideLocation: row['guide_location'] as String?,
          ),
      };
    } on Object {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  ({int version, Uint8List envelope})? readConnectBase() {
    try {
      final row = _database
          .select('SELECT version, envelope FROM connect_base WHERE id = 1')
          .firstOrNull;
      if (row == null) return null;
      final version = row['version'];
      final envelope = row['envelope'];
      if (version is! int ||
          version <= 0 ||
          envelope is! Uint8List ||
          envelope.isEmpty ||
          envelope.length > maxConnectBaseBytes) {
        return null;
      }
      return (version: version, envelope: Uint8List.fromList(envelope));
    } on Object {
      throw const LibraryDatabaseException(
        'The encrypted sync state could not be read.',
      );
    }
  }

  void writeConnectMetadata({
    required String stateKey,
    required String stateValue,
    int? baseVersion,
    Uint8List? baseEnvelope,
    String? deleteSettingKey,
  }) {
    if (baseEnvelope != null &&
        (baseVersion == null ||
            baseVersion <= 0 ||
            baseEnvelope.isEmpty ||
            baseEnvelope.length > maxConnectBaseBytes)) {
      throw const LibraryDatabaseException(
        'The sync base snapshot exceeds the local storage limit.',
      );
    }
    var inTransaction = false;
    try {
      _database.execute('BEGIN IMMEDIATE');
      inTransaction = true;
      _writeAppSettingUnwrapped(key: stateKey, value: stateValue);
      if (deleteSettingKey != null) {
        _database.execute('DELETE FROM app_settings WHERE key = ?', [
          deleteSettingKey,
        ]);
      }
      if (baseEnvelope != null && baseVersion != null) {
        _database.execute(
          '''
          INSERT INTO connect_base (id, version, envelope) VALUES (1, ?, ?)
          ON CONFLICT(id) DO UPDATE SET
            version = excluded.version,
            envelope = excluded.envelope
          ''',
          [baseVersion, baseEnvelope],
        );
      }
      _database.execute('COMMIT');
      inTransaction = false;
    } on LibraryDatabaseException {
      if (inTransaction) _safeRollback();
      rethrow;
    } on Object {
      if (inTransaction) _safeRollback();
      throw const LibraryDatabaseException(
        'The encrypted sync state could not be saved.',
      );
    }
  }

  void clearConnectMetadata(List<String> settingKeys) {
    var inTransaction = false;
    try {
      _database.execute('BEGIN IMMEDIATE');
      inTransaction = true;
      for (final key in settingKeys) {
        _database.execute('DELETE FROM app_settings WHERE key = ?', [key]);
      }
      _database
        ..execute('DELETE FROM connect_base')
        ..execute('COMMIT');
      inTransaction = false;
    } on Object {
      if (inTransaction) _safeRollback();
      throw const LibraryDatabaseException(
        'The encrypted sync state could not be cleared.',
      );
    }
  }

  void applyConnectSnapshot({
    List<
      ({
        PlaylistSource source,
        List<Channel> channels,
        Set<String> favoriteChannelIds,
        String? username,
        String? password,
        String? guideLocation,
      })
    >?
    sources,
    required bool preserveExistingPrivateAccess,
    String? connectStateKey,
    String? connectStateValue,
    int? connectBaseVersion,
    Uint8List? connectBaseEnvelope,
    String? deleteSettingKey,
  }) {
    if (sources != null && sources.length > maxSources) {
      throw const LibraryDatabaseException(
        'The library supports up to 20 sources.',
      );
    }
    if (connectBaseEnvelope != null &&
        (connectBaseVersion == null ||
            connectBaseVersion <= 0 ||
            connectBaseEnvelope.isEmpty ||
            connectBaseEnvelope.length > maxConnectBaseBytes)) {
      throw const LibraryDatabaseException(
        'The sync base snapshot exceeds the local storage limit.',
      );
    }

    var inTransaction = false;
    try {
      _database.execute('BEGIN IMMEDIATE');
      inTransaction = true;
      if (sources != null) {
        final approvedPrivateSources = preserveExistingPrivateAccess
            ? _loadApprovedPrivateDestinations()
            : const <String, _ApprovedPrivateDestination>{};

        _database
          ..execute('''
            CREATE TEMP TABLE IF NOT EXISTS connect_source_ids (
              source_id TEXT PRIMARY KEY NOT NULL
            ) WITHOUT ROWID
          ''')
          ..execute('DELETE FROM connect_source_ids')
          ..execute('''
            CREATE TEMP TABLE IF NOT EXISTS refresh_channel_ids (
              channel_id TEXT PRIMARY KEY NOT NULL
            ) WITHOUT ROWID
          ''')
          ..execute('''
            CREATE TEMP TABLE IF NOT EXISTS connect_favorite_ids (
              channel_id TEXT PRIMARY KEY NOT NULL
            ) WITHOUT ROWID
          ''');

        final stageSource = _database.prepare(
          'INSERT INTO connect_source_ids (source_id) VALUES (?) '
          'ON CONFLICT(source_id) DO NOTHING',
        );
        try {
          for (final entry in sources) {
            stageSource.execute([entry.source.id]);
          }
        } finally {
          stageSource.close();
        }

        _database.execute('''
          DELETE FROM playlist_sources
          WHERE id NOT IN (SELECT source_id FROM connect_source_ids)
        ''');

        final nowIso = DateTime.now().toUtc().toIso8601String();
        final stageChannel = _database.prepare(
          'INSERT INTO refresh_channel_ids (channel_id) VALUES (?) '
          'ON CONFLICT(channel_id) DO NOTHING',
        );
        final stageFavorite = _database.prepare(
          'INSERT INTO connect_favorite_ids (channel_id) VALUES (?) '
          'ON CONFLICT(channel_id) DO NOTHING',
        );
        final upsertChannel = _database.prepare('''
          INSERT INTO channels (source_id, id, name, group_name, guide_id)
          VALUES (?, ?, ?, ?, ?)
          ON CONFLICT(source_id, id) DO UPDATE SET
            name = excluded.name,
            group_name = excluded.group_name,
            guide_id = excluded.guide_id
        ''');
        final upsertSecret = _database.prepare('''
          INSERT INTO channel_secrets (
            source_id, channel_id, stream_uri, logo_uri, http_headers_json
          ) VALUES (?, ?, ?, ?, ?)
          ON CONFLICT(source_id, channel_id) DO UPDATE SET
            stream_uri = excluded.stream_uri,
            logo_uri = excluded.logo_uri,
            http_headers_json = excluded.http_headers_json
        ''');
        final insertFavorite = _database.prepare('''
          INSERT OR IGNORE INTO favorites (source_id, channel_id, created_at)
          VALUES (?, ?, ?)
        ''');

        try {
          for (final entry in sources) {
            final source = entry.source;
            final approved = approvedPrivateSources[source.id];
            final allowsPrivate =
                approved != null &&
                approved.matches(
                  kind: source.kind.name,
                  location: source.location,
                  guideLocation: entry.guideLocation,
                  channels: entry.channels,
                );
            _database
              ..execute(
                '''
                INSERT INTO playlist_sources (
                  id, name, kind, allows_private_network, imported_at, refreshed_at
                ) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                  name = excluded.name,
                  kind = excluded.kind,
                  allows_private_network = excluded.allows_private_network,
                  refreshed_at = excluded.refreshed_at
                ''',
                [
                  source.id,
                  source.name,
                  source.kind.name,
                  allowsPrivate ? 1 : 0,
                  source.importedAt.toUtc().toIso8601String(),
                  nowIso,
                ],
              )
              ..execute(
                '''
                INSERT INTO source_secrets (
                  source_id, location, username, password, guide_location
                ) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(source_id) DO UPDATE SET
                  location = excluded.location,
                  username = excluded.username,
                  password = excluded.password,
                  guide_location = excluded.guide_location
                ''',
                [
                  source.id,
                  source.location,
                  entry.username,
                  entry.password,
                  entry.guideLocation,
                ],
              )
              ..execute('DELETE FROM refresh_channel_ids')
              ..execute('DELETE FROM connect_favorite_ids');

            final validIds = <String>{};
            var count = 0;
            for (final channel in entry.channels) {
              count++;
              if (count > maxChannelsPerSource) {
                throw const LibraryDatabaseException(
                  'The channel snapshot exceeds the 100,000 entry limit.',
                );
              }
              if (channel.sourceId != source.id) {
                throw const LibraryDatabaseException(
                  'The channel snapshot contains an invalid source reference.',
                );
              }
              validIds.add(channel.id);
              stageChannel.execute([channel.id]);
              upsertChannel.execute([
                source.id,
                channel.id,
                channel.name,
                channel.group,
                channel.guideId,
              ]);
              upsertSecret.execute([
                source.id,
                channel.id,
                channel.streamUri.toString(),
                channel.logoUri?.toString(),
                jsonEncode(channel.httpHeaders),
              ]);
            }

            _database.execute(
              '''
              DELETE FROM channels
              WHERE source_id = ?
                AND id NOT IN (SELECT channel_id FROM refresh_channel_ids)
              ''',
              [source.id],
            );

            for (final favoriteId in entry.favoriteChannelIds) {
              if (!validIds.contains(favoriteId)) continue;
              stageFavorite.execute([favoriteId]);
              insertFavorite.execute([source.id, favoriteId, nowIso]);
            }

            _database.execute(
              '''
              DELETE FROM favorites
              WHERE source_id = ?
                AND channel_id NOT IN (SELECT channel_id FROM connect_favorite_ids)
              ''',
              [source.id],
            );
          }
        } finally {
          stageChannel.close();
          stageFavorite.close();
          upsertChannel.close();
          upsertSecret.close();
          insertFavorite.close();
        }

        _database
          ..execute('DELETE FROM connect_source_ids')
          ..execute('DELETE FROM refresh_channel_ids')
          ..execute('DELETE FROM connect_favorite_ids');
      }

      if (connectStateKey != null && connectStateValue != null) {
        _writeAppSettingUnwrapped(
          key: connectStateKey,
          value: connectStateValue,
        );
      }
      if (deleteSettingKey != null) {
        _database.execute('DELETE FROM app_settings WHERE key = ?', [
          deleteSettingKey,
        ]);
      }
      if (connectBaseEnvelope != null && connectBaseVersion != null) {
        _database.execute(
          '''
          INSERT INTO connect_base (id, version, envelope) VALUES (1, ?, ?)
          ON CONFLICT(id) DO UPDATE SET
            version = excluded.version,
            envelope = excluded.envelope
          ''',
          [connectBaseVersion, connectBaseEnvelope],
        );
      }

      _database.execute('COMMIT');
      inTransaction = false;
    } on LibraryDatabaseException {
      if (inTransaction) _safeRollback();
      rethrow;
    } on Object {
      if (inTransaction) _safeRollback();
      throw const LibraryDatabaseException(
        'The encrypted library could not be updated.',
      );
    }
  }

  Map<String, _ApprovedPrivateDestination> _loadApprovedPrivateDestinations() {
    final originsBySource = <String, Set<String>>{};
    for (final row in _database.select('''
      SELECT cs.source_id, cs.stream_uri, cs.logo_uri
      FROM channel_secrets cs
      INNER JOIN playlist_sources ps ON ps.id = cs.source_id
      WHERE ps.allows_private_network = 1
    ''')) {
      final sourceId = row['source_id'] as String;
      final origins = originsBySource.putIfAbsent(sourceId, () => <String>{});
      final streamOrigin = _originKey(
        Uri.tryParse(row['stream_uri'] as String),
      );
      if (streamOrigin != null) origins.add(streamOrigin);
      final logoRaw = row['logo_uri'] as String?;
      if (logoRaw != null) {
        final logoOrigin = _originKey(Uri.tryParse(logoRaw));
        if (logoOrigin != null) origins.add(logoOrigin);
      }
    }

    final approved = <String, _ApprovedPrivateDestination>{};
    for (final row in _database.select('''
      SELECT ps.id, ps.kind, ss.location, ss.guide_location
      FROM playlist_sources ps
      INNER JOIN source_secrets ss ON ss.source_id = ps.id
      WHERE ps.allows_private_network = 1
    ''')) {
      final id = row['id'] as String;
      approved[id] = _ApprovedPrivateDestination(
        kind: row['kind'] as String,
        location: row['location'] as String,
        guideLocation: row['guide_location'] as String?,
        approvedChannelOrigins: originsBySource[id] ?? const <String>{},
      );
    }
    return approved;
  }

  void _safeRollback() {
    try {
      _database.execute('ROLLBACK');
    } on Object {
      // Ignore rollback errors if the transaction is already inactive.
    }
  }

  static String? _originKey(Uri? uri) {
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}:${uri.port}';
  }

  StoredChannelSecret? readChannelSecret({
    required String sourceId,
    required String channelId,
  }) {
    try {
      final row = _database
          .select(
            '''
            SELECT stream_uri, logo_uri, http_headers_json
            FROM channel_secrets WHERE source_id = ? AND channel_id = ?
            ''',
            [sourceId, channelId],
          )
          .firstOrNull;
      if (row == null) return null;
      return StoredChannelSecret(
        streamUri: Uri.parse(row['stream_uri'] as String),
        logoUri: switch (row['logo_uri']) {
          final String value => Uri.parse(value),
          _ => null,
        },
        httpHeaders: Map.unmodifiable(
          _decodeHeaders(row['http_headers_json'] as String),
        ),
      );
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  static Map<String, String> _decodeHeaders(String json) {
    final decoded = jsonDecode(json);
    if (decoded is! Map) {
      throw const LibraryDatabaseException(
        'The encrypted library contains invalid channel data.',
      );
    }
    final headers = <String, String>{};
    const allowedHeaders = {'User-Agent', 'Referer', 'Origin'};
    for (final entry in decoded.entries) {
      if (entry.key is! String ||
          entry.value is! String ||
          !allowedHeaders.contains(entry.key) ||
          (entry.value as String).length > 8192 ||
          (entry.value as String).contains('\r') ||
          (entry.value as String).contains('\n')) {
        throw const LibraryDatabaseException(
          'The encrypted library contains invalid channel data.',
        );
      }
      headers[entry.key as String] = entry.value as String;
    }
    return headers;
  }

  void setFavorite({
    required String sourceId,
    required String channelId,
    required bool favorite,
  }) {
    try {
      if (favorite) {
        _database.execute(
          '''
          INSERT OR IGNORE INTO favorites (source_id, channel_id, created_at)
          VALUES (?, ?, ?)
          ''',
          [sourceId, channelId, DateTime.now().toUtc().toIso8601String()],
        );
      } else {
        _database.execute(
          'DELETE FROM favorites WHERE source_id = ? AND channel_id = ?',
          [sourceId, channelId],
        );
      }
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be updated.',
      );
    }
  }

  String? readAppSetting(String key) {
    try {
      return _database.select('SELECT value FROM app_settings WHERE key = ?', [
            key,
          ]).firstOrNull?['value']
          as String?;
    } on Object {
      throw const LibraryDatabaseException(
        'The application setting could not be read.',
      );
    }
  }

  void writeAppSetting({required String key, required String value}) {
    try {
      _writeAppSettingUnwrapped(key: key, value: value);
    } on LibraryDatabaseException {
      rethrow;
    } on Object {
      throw const LibraryDatabaseException(
        'The application setting could not be saved.',
      );
    }
  }

  void _writeAppSettingUnwrapped({required String key, required String value}) {
    if (key.isEmpty || key.length > 120 || value.length > 4096) {
      throw const LibraryDatabaseException(
        'The application setting could not be saved.',
      );
    }
    _database.execute(
      '''
      INSERT INTO app_settings (key, value) VALUES (?, ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value
      ''',
      [key, value],
    );
  }

  void deleteAppSetting(String key) {
    try {
      _database.execute('DELETE FROM app_settings WHERE key = ?', [key]);
    } on Object {
      throw const LibraryDatabaseException(
        'The application setting could not be cleared.',
      );
    }
  }

  void renameSource({required String sourceId, required String name}) {
    final normalized = name.trim();
    if (normalized.isEmpty ||
        normalized.length > 120 ||
        normalized.contains('\r') ||
        normalized.contains('\n')) {
      throw const LibraryDatabaseException('Enter a valid source name.');
    }
    try {
      _database.execute('UPDATE playlist_sources SET name = ? WHERE id = ?', [
        normalized,
        sourceId,
      ]);
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be updated.',
      );
    }
    if (_database.updatedRows == 0) {
      throw const LibraryDatabaseException('The source no longer exists.');
    }
  }

  void deleteSource(String sourceId) {
    try {
      _database.execute('DELETE FROM playlist_sources WHERE id = ?', [
        sourceId,
      ]);
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be updated.',
      );
    }
  }

  void writeProbeForTest(String value) {
    try {
      _database.execute(
        '''
        INSERT INTO app_metadata (key, value) VALUES ('test_probe', ?)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value
        ''',
        [value],
      );
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be updated.',
      );
    }
  }

  String? readProbeForTest() {
    try {
      return _database
              .select("SELECT value FROM app_metadata WHERE key = 'test_probe'")
              .firstOrNull?['value']
          as String?;
    } on SqliteException {
      throw const LibraryDatabaseException(
        'The encrypted library could not be read.',
      );
    }
  }

  void close() => _database.close();
}

final class _ApprovedPrivateDestination {
  const _ApprovedPrivateDestination({
    required this.kind,
    required this.location,
    required this.guideLocation,
    required this.approvedChannelOrigins,
  });

  final String kind;
  final String location;
  final String? guideLocation;
  final Set<String> approvedChannelOrigins;

  bool matches({
    required String kind,
    required String location,
    required String? guideLocation,
    required List<Channel> channels,
  }) {
    if (this.kind != kind ||
        this.location != location ||
        this.guideLocation != guideLocation) {
      return false;
    }
    for (final channel in channels) {
      final streamOrigin = EncryptedLibraryDatabase._originKey(
        channel.streamUri,
      );
      if (streamOrigin == null ||
          !approvedChannelOrigins.contains(streamOrigin)) {
        return false;
      }
      if (channel.logoUri case final logo?) {
        final logoOrigin = EncryptedLibraryDatabase._originKey(logo);
        if (logoOrigin == null ||
            !approvedChannelOrigins.contains(logoOrigin)) {
          return false;
        }
      }
    }
    return true;
  }
}
