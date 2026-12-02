import 'dart:convert';
import 'dart:io' show ZLibDecoder, gzip;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

enum ConnectCryptoError {
  invalidRecoveryCode,
  invalidQrUri,
  invalidEnvelope,
  authenticationFailed,
  decompressedTooLarge,
  corruptPayload,
}

class ConnectCryptoException implements Exception {
  const ConnectCryptoException(this.error);

  final ConnectCryptoError error;

  @override
  String toString() => 'ConnectCryptoException($error)';
}

/// Locally derived household credentials and encryption key material.
///
/// Only [householdId] and [authToken] are transmitted in HTTPS requests;
/// [masterKey] and [encryptionKeyBytes] stay on this device.
class ConnectKeys {
  ConnectKeys._({
    required this.masterKey,
    required this.householdId,
    required this.authToken,
    required this.encryptionKeyBytes,
  });

  final Uint8List masterKey;
  final String householdId;
  final String authToken;
  final Uint8List encryptionKeyBytes;

  String get recoveryCode => ConnectCrypto.encodeRecoveryCode(masterKey);

  String get qrUri => ConnectCrypto.encodeQrUri(masterKey);

  void dispose() {
    masterKey.fillRange(0, masterKey.length, 0);
    encryptionKeyBytes.fillRange(0, encryptionKeyBytes.length, 0);
  }
}

/// Pure-Dart cryptographic framing for the `KLC1` household snapshot format.
///
/// Wire specification:
/// - HKDF-SHA256 salt `klipa-connect-v1` with infos `household-id` (16 B),
///   `auth-token` (32 B), and `snapshot-encryption-key` (32 B).
/// - Frame layout: 4-byte ASCII `KLC1` header, 12-byte random nonce,
///   AES-256-GCM ciphertext of gzip-compressed UTF-8 JSON, and 16-byte MAC tag.
/// - Remote AAD: `klipa-connect-v1:<householdId>:<version>`.
/// - Local base AAD: `klipa-connect-base-v1:<householdId>:<version>`.
abstract final class ConnectCrypto {
  static const int masterKeyBytes = 32;
  static const int nonceBytes = 12;
  static const int tagBytes = 16;
  static const int maxDecompressedBytes = 16 * 1024 * 1024;
  static const String qrPrefix = 'klipa-connect:v1:';

  static const _frameHeader = <int>[0x4B, 0x4C, 0x43, 0x31]; // KLC1
  static const _saltLabel = 'klipa-connect-v1';

  /// Offloads JSON, compression, and AEAD work to a worker isolate in
  /// production. Widget tests under `FakeAsync` may disable isolate hops.
  @visibleForTesting
  static bool runOffMainIsolate = true;

  static Future<T> runHeavy<T>(T Function() task) =>
      runOffMainIsolate ? Isolate.run(task) : Future.sync(task);

  static Future<T> _runAsync<T>(Future<T> Function() task) =>
      runOffMainIsolate ? Isolate.run(task) : task();

  static Future<ConnectKeys> generate({Random? random}) {
    final source = random ?? Random.secure();
    final keyMaterial = Uint8List(masterKeyBytes);
    for (var i = 0; i < masterKeyBytes; i++) {
      keyMaterial[i] = source.nextInt(256);
    }
    return deriveKeys(keyMaterial);
  }

  static Future<ConnectKeys> deriveKeys(Uint8List masterKey) async {
    if (masterKey.length != masterKeyBytes) {
      throw const ConnectCryptoException(
        ConnectCryptoError.invalidRecoveryCode,
      );
    }
    final retainedMaster = Uint8List.fromList(masterKey);
    final saltBytes = utf8.encode(_saltLabel);
    final rootSecret = SecretKey(retainedMaster);

    Future<List<int>> expand(String label, int byteCount) async {
      final kdf = Hkdf(hmac: Hmac.sha256(), outputLength: byteCount);
      final key = await kdf.deriveKey(
        secretKey: rootSecret,
        nonce: saltBytes,
        info: utf8.encode(label),
      );
      return key.extractBytes();
    }

    final idRaw = await expand('household-id', 16);
    final tokenRaw = await expand('auth-token', 32);
    final cipherRaw = Uint8List.fromList(
      await expand('snapshot-encryption-key', 32),
    );

    final hexId = StringBuffer();
    for (final byte in idRaw) {
      hexId
        ..write(_hexDigits[byte >> 4])
        ..write(_hexDigits[byte & 0x0F]);
    }

    return ConnectKeys._(
      masterKey: retainedMaster,
      householdId: hexId.toString(),
      authToken: base64UrlEncode(tokenRaw).replaceAll('=', ''),
      encryptionKeyBytes: cipherRaw,
    );
  }

  static Future<ConnectKeys> fromUserInput(String input) {
    final trimmed = input.trim();
    if (trimmed.startsWith(qrPrefix)) {
      return deriveKeys(decodeQrUri(trimmed));
    }
    return deriveKeys(decodeRecoveryCode(trimmed));
  }

  static String encodeQrUri(Uint8List masterKey) {
    if (masterKey.length != masterKeyBytes) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidQrUri);
    }
    return '$qrPrefix${base64UrlEncode(masterKey).replaceAll('=', '')}';
  }

  static Uint8List decodeQrUri(String uri) {
    if (!uri.startsWith(qrPrefix)) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidQrUri);
    }
    final body = uri.substring(qrPrefix.length).trim();
    if (body.length < 43 || body.length > 44) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidQrUri);
    }
    try {
      final decoded = base64Url.decode(base64Url.normalize(body));
      if (decoded.length != masterKeyBytes) {
        throw const ConnectCryptoException(ConnectCryptoError.invalidQrUri);
      }
      return Uint8List.fromList(decoded);
    } on ConnectCryptoException {
      rethrow;
    } on Object {
      throw const ConnectCryptoException(ConnectCryptoError.invalidQrUri);
    }
  }

  /// Encodes a 32-byte key as 13 hyphen-separated 4-character Crockford Base32
  /// groups using six 5-byte blocks (48 symbols) and one 2-byte tail (4 symbols).
  static String encodeRecoveryCode(Uint8List masterKey) {
    if (masterKey.length != masterKeyBytes) {
      throw const ConnectCryptoException(
        ConnectCryptoError.invalidRecoveryCode,
      );
    }
    final symbols = Uint8List(52);
    var dst = 0;
    for (var src = 0; src < 30; src += 5) {
      final b0 = masterKey[src];
      final b1 = masterKey[src + 1];
      final b2 = masterKey[src + 2];
      final b3 = masterKey[src + 3];
      final b4 = masterKey[src + 4];
      symbols[dst++] = _alphabetCodes[(b0 >> 3) & 0x1F];
      symbols[dst++] = _alphabetCodes[((b0 << 2) | (b1 >> 6)) & 0x1F];
      symbols[dst++] = _alphabetCodes[(b1 >> 1) & 0x1F];
      symbols[dst++] = _alphabetCodes[((b1 << 4) | (b2 >> 4)) & 0x1F];
      symbols[dst++] = _alphabetCodes[((b2 << 1) | (b3 >> 7)) & 0x1F];
      symbols[dst++] = _alphabetCodes[(b3 >> 2) & 0x1F];
      symbols[dst++] = _alphabetCodes[((b3 << 3) | (b4 >> 5)) & 0x1F];
      symbols[dst++] = _alphabetCodes[b4 & 0x1F];
    }
    final t0 = masterKey[30];
    final t1 = masterKey[31];
    symbols[dst++] = _alphabetCodes[(t0 >> 3) & 0x1F];
    symbols[dst++] = _alphabetCodes[((t0 << 2) | (t1 >> 6)) & 0x1F];
    symbols[dst++] = _alphabetCodes[(t1 >> 1) & 0x1F];
    symbols[dst++] = _alphabetCodes[(t1 << 4) & 0x1F];

    final formatted = StringBuffer();
    for (var i = 0; i < 52; i += 4) {
      if (i > 0) formatted.write('-');
      formatted.write(String.fromCharCodes(symbols, i, i + 4));
    }
    return formatted.toString();
  }

  /// Decodes a 52-character Crockford Base32 recovery code, ignoring ASCII
  /// whitespace and hyphens, mapping `I`/`L` to `1` and `O` to `0`, and
  /// rejecting non-zero trailing padding bits.
  static Uint8List decodeRecoveryCode(String input) {
    final values = Uint8List(52);
    var count = 0;
    for (var i = 0; i < input.length; i++) {
      final codeUnit = input.codeUnitAt(i);
      if (_isIgnorableSeparator(codeUnit)) continue;
      if (codeUnit >= 128 || count >= 52) {
        throw const ConnectCryptoException(
          ConnectCryptoError.invalidRecoveryCode,
        );
      }
      final mapped = _crockfordLookup[codeUnit];
      if (mapped == 0xFF) {
        throw const ConnectCryptoException(
          ConnectCryptoError.invalidRecoveryCode,
        );
      }
      values[count++] = mapped;
    }
    if (count != 52 || (values[51] & 0x0F) != 0) {
      throw const ConnectCryptoException(
        ConnectCryptoError.invalidRecoveryCode,
      );
    }

    final key = Uint8List(masterKeyBytes);
    var out = 0;
    for (var src = 0; src < 48; src += 8) {
      final v0 = values[src];
      final v1 = values[src + 1];
      final v2 = values[src + 2];
      final v3 = values[src + 3];
      final v4 = values[src + 4];
      final v5 = values[src + 5];
      final v6 = values[src + 6];
      final v7 = values[src + 7];
      key[out++] = (v0 << 3) | (v1 >> 2);
      key[out++] = ((v1 & 0x03) << 6) | (v2 << 1) | (v3 >> 4);
      key[out++] = ((v3 & 0x0F) << 4) | (v4 >> 1);
      key[out++] = ((v4 & 0x01) << 7) | (v5 << 2) | (v6 >> 3);
      key[out++] = ((v6 & 0x07) << 5) | v7;
    }
    key[30] = (values[48] << 3) | (values[49] >> 2);
    key[31] =
        ((values[49] & 0x03) << 6) | (values[50] << 1) | (values[51] >> 4);
    return key;
  }

  static Future<Uint8List> sealRemote(
    Map<String, Object?> payload, {
    required ConnectKeys keys,
    required int version,
    int maxPlaintextBytes = maxDecompressedBytes,
    Random? random,
  }) {
    if (version <= 0) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidEnvelope);
    }
    return _encryptEnvelope(
      payload,
      keyBytes: keys.encryptionKeyBytes,
      aad: Uint8List.fromList(
        utf8.encode('klipa-connect-v1:${keys.householdId}:$version'),
      ),
      maxPlaintextBytes: maxPlaintextBytes,
      random: random,
    );
  }

  static Future<Map<String, Object?>> openRemote(
    Uint8List envelope, {
    required ConnectKeys keys,
    required int version,
    int maxBytes = maxDecompressedBytes,
  }) {
    if (version <= 0) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidEnvelope);
    }
    return _decryptEnvelope(
      envelope,
      keyBytes: keys.encryptionKeyBytes,
      aad: Uint8List.fromList(
        utf8.encode('klipa-connect-v1:${keys.householdId}:$version'),
      ),
      maxBytes: maxBytes,
    );
  }

  /// Seals the local 3-way merge base bound to both household ID and exact
  /// server version so an interrupted write or rollback can never confuse base
  /// versions.
  static Future<Uint8List> sealLocalBase(
    Map<String, Object?> payload, {
    required ConnectKeys keys,
    required int version,
    int maxPlaintextBytes = maxDecompressedBytes,
    Random? random,
  }) {
    if (version <= 0) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidEnvelope);
    }
    return _encryptEnvelope(
      payload,
      keyBytes: keys.encryptionKeyBytes,
      aad: Uint8List.fromList(
        utf8.encode('klipa-connect-base-v1:${keys.householdId}:$version'),
      ),
      maxPlaintextBytes: maxPlaintextBytes,
      random: random,
    );
  }

  static Future<Map<String, Object?>> openLocalBase(
    Uint8List envelope, {
    required ConnectKeys keys,
    required int version,
    int maxBytes = maxDecompressedBytes,
  }) {
    if (version <= 0) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidEnvelope);
    }
    return _decryptEnvelope(
      envelope,
      keyBytes: keys.encryptionKeyBytes,
      aad: Uint8List.fromList(
        utf8.encode('klipa-connect-base-v1:${keys.householdId}:$version'),
      ),
      maxBytes: maxBytes,
    );
  }

  static Future<Uint8List> _encryptEnvelope(
    Map<String, Object?> payload, {
    required Uint8List keyBytes,
    required Uint8List aad,
    required int maxPlaintextBytes,
    Random? random,
  }) async {
    final source = random ?? Random.secure();
    final nonce = Uint8List(nonceBytes);
    for (var i = 0; i < nonceBytes; i++) {
      nonce[i] = source.nextInt(256);
    }
    final keyCopy = Uint8List.fromList(keyBytes);
    try {
      return await _runAsync(
        () =>
            _sealEnvelopeTask(payload, keyCopy, nonce, aad, maxPlaintextBytes),
      );
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
  }

  static Future<Map<String, Object?>> _decryptEnvelope(
    Uint8List envelope, {
    required Uint8List keyBytes,
    required Uint8List aad,
    required int maxBytes,
  }) async {
    final keyCopy = Uint8List.fromList(keyBytes);
    final frameCopy = Uint8List.fromList(envelope);
    try {
      return await _runAsync(
        () => _openEnvelopeTask(frameCopy, keyCopy, aad, maxBytes),
      );
    } finally {
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
  }

  static bool _isIgnorableSeparator(int codeUnit) =>
      codeUnit == 0x2D || // '-'
      codeUnit == 0x20 || // ' '
      codeUnit == 0x09 || // '\t'
      codeUnit == 0x0A || // '\n'
      codeUnit == 0x0D; // '\r'

  static const _hexDigits = '0123456789abcdef';
  static final Uint8List _alphabetCodes = Uint8List.fromList(
    '0123456789ABCDEFGHJKMNPQRSTVWXYZ'.codeUnits,
  );
  static final Uint8List _crockfordLookup = _buildCrockfordTable();

  static Uint8List _buildCrockfordTable() {
    final table = Uint8List(128)..fillRange(0, 128, 0xFF);
    const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    for (var i = 0; i < alphabet.length; i++) {
      final upper = alphabet.codeUnitAt(i);
      table[upper] = i;
      if (upper >= 0x41 && upper <= 0x5A) {
        table[upper + 32] = i;
      }
    }
    for (final alias in const ['I', 'i', 'L', 'l']) {
      table[alias.codeUnitAt(0)] = 1;
    }
    for (final alias in const ['O', 'o']) {
      table[alias.codeUnitAt(0)] = 0;
    }
    return table;
  }
}

Future<Uint8List> _sealEnvelopeTask(
  Map<String, Object?> payload,
  Uint8List keyBytes,
  Uint8List nonce,
  Uint8List aad,
  int maxPlaintextBytes,
) async {
  try {
    final jsonBytes = utf8.encode(jsonEncode(payload));
    if (jsonBytes.length > maxPlaintextBytes) {
      throw const ConnectCryptoException(
        ConnectCryptoError.decompressedTooLarge,
      );
    }
    final zipped = gzip.encode(jsonBytes);
    final box = await AesGcm.with256bits().encrypt(
      zipped,
      secretKey: SecretKey(keyBytes),
      nonce: nonce,
      aad: aad,
    );
    final frame = Uint8List(
      ConnectCrypto._frameHeader.length +
          nonce.length +
          box.cipherText.length +
          box.mac.bytes.length,
    );
    var offset = 0;
    frame.setRange(offset, offset + 4, ConnectCrypto._frameHeader);
    offset += 4;
    frame.setRange(offset, offset + nonce.length, nonce);
    offset += nonce.length;
    frame.setRange(offset, offset + box.cipherText.length, box.cipherText);
    offset += box.cipherText.length;
    frame.setRange(offset, offset + box.mac.bytes.length, box.mac.bytes);
    return frame;
  } finally {
    keyBytes.fillRange(0, keyBytes.length, 0);
  }
}

Future<Map<String, Object?>> _openEnvelopeTask(
  Uint8List frame,
  Uint8List keyBytes,
  Uint8List aad,
  int maxBytes,
) async {
  try {
    const headerLength = 4;
    const minimumLength =
        headerLength + ConnectCrypto.nonceBytes + ConnectCrypto.tagBytes;
    if (frame.length < minimumLength) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidEnvelope);
    }
    for (var i = 0; i < headerLength; i++) {
      if (frame[i] != ConnectCrypto._frameHeader[i]) {
        throw const ConnectCryptoException(ConnectCryptoError.invalidEnvelope);
      }
    }
    final cipherOffset = headerLength + ConnectCrypto.nonceBytes;
    final macOffset = frame.length - ConnectCrypto.tagBytes;
    final box = SecretBox(
      Uint8List.sublistView(frame, cipherOffset, macOffset),
      nonce: Uint8List.sublistView(frame, headerLength, cipherOffset),
      mac: Mac(Uint8List.sublistView(frame, macOffset)),
    );

    final List<int> zipped;
    try {
      zipped = await AesGcm.with256bits().decrypt(
        box,
        secretKey: SecretKey(keyBytes),
        aad: aad,
      );
    } on SecretBoxAuthenticationError {
      throw const ConnectCryptoException(
        ConnectCryptoError.authenticationFailed,
      );
    }

    final inflated = _inflateWithLimit(zipped, maxBytes);
    try {
      final parsed = jsonDecode(utf8.decode(inflated));
      if (parsed is! Map<Object?, Object?>) {
        throw const ConnectCryptoException(ConnectCryptoError.corruptPayload);
      }
      return _castStringKeyMap(parsed);
    } on ConnectCryptoException {
      rethrow;
    } on Object {
      throw const ConnectCryptoException(ConnectCryptoError.corruptPayload);
    }
  } finally {
    keyBytes.fillRange(0, keyBytes.length, 0);
  }
}

Uint8List _inflateWithLimit(List<int> compressed, int limit) {
  final sink = _CappedBytesSink(limit);
  final converter = ZLibDecoder(gzip: true).startChunkedConversion(sink);
  try {
    const step = 16 * 1024;
    for (var start = 0; start < compressed.length; start += step) {
      final end = min(start + step, compressed.length);
      converter.add(compressed.sublist(start, end));
    }
    converter.close();
  } on ConnectCryptoException {
    rethrow;
  } on Object {
    throw const ConnectCryptoException(ConnectCryptoError.corruptPayload);
  }
  return sink.bytes();
}

final class _CappedBytesSink extends ByteConversionSinkBase {
  _CappedBytesSink(this._limit);

  final int _limit;
  final _buffer = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (_buffer.length + chunk.length > _limit) {
      throw const ConnectCryptoException(
        ConnectCryptoError.decompressedTooLarge,
      );
    }
    _buffer.add(chunk);
  }

  @override
  void close() {}

  Uint8List bytes() => _buffer.takeBytes();
}

Map<String, Object?> _castStringKeyMap(Map<Object?, Object?> raw) {
  final result = <String, Object?>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) {
      throw const ConnectCryptoException(ConnectCryptoError.corruptPayload);
    }
    result[key] = _castValue(entry.value);
  }
  return result;
}

Object? _castValue(Object? value) {
  if (value is Map<Object?, Object?>) return _castStringKeyMap(value);
  if (value is List<Object?>) {
    return [for (final item in value) _castValue(item)];
  }
  return value;
}
