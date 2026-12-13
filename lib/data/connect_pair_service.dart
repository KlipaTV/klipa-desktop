import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../core/qr_matrix.dart';
import 'connect_crypto.dart';
import 'klipa_api.dart';

enum ConnectPairErrorKind { rateLimited, capacity, network, unexpected }

class ConnectPairException implements Exception {
  const ConnectPairException(this.kind, {this.statusCode, this.errorCode});

  final ConnectPairErrorKind kind;
  final int? statusCode;
  final String? errorCode;

  @override
  String toString() =>
      'ConnectPairException($kind, status=$statusCode, code=$errorCode)';
}

/// Encrypted one-time Klipa Connect household key carried over `/pair/*`.
///
/// The relay server sees only [wireKind], a 12-byte random [nonce], and 48
/// bytes of AES-256-GCM ciphertext+tag. The ephemeral 256-bit pairing key
/// stays strictly inside the QR code's URL fragment and is never transmitted
/// to the server.
final class ConnectPairEnvelope {
  ConnectPairEnvelope({
    required Uint8List nonce,
    required Uint8List ciphertextWithTag,
  }) : nonce = Uint8List.fromList(nonce),
       ciphertextWithTag = Uint8List.fromList(ciphertextWithTag) {
    if (this.nonce.length != ConnectCrypto.nonceBytes ||
        this.ciphertextWithTag.length != expectedCiphertextBytes) {
      throw const FormatException('Invalid Klipa Connect pairing envelope');
    }
  }

  static const String wireKind = 'connect_pair_v1';
  static const int expectedCiphertextBytes =
      ConnectCrypto.masterKeyBytes + ConnectCrypto.tagBytes;

  final Uint8List nonce;
  final Uint8List ciphertextWithTag;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': wireKind,
    'nonce': _encodeBase64UrlNoPad(nonce),
    'ct': _encodeBase64UrlNoPad(ciphertextWithTag),
  };

  factory ConnectPairEnvelope.fromJson(Map<String, Object?> json) {
    if (json.length != 3 ||
        !json.keys.every(const {'kind', 'nonce', 'ct'}.contains) ||
        json['kind'] != wireKind ||
        json['nonce'] is! String ||
        json['ct'] is! String) {
      throw const FormatException('Invalid Klipa Connect pairing payload');
    }
    final nonce = _decodeExactBase64UrlNoPad(
      json['nonce']! as String,
      expectedBytes: ConnectCrypto.nonceBytes,
    );
    final ct = _decodeExactBase64UrlNoPad(
      json['ct']! as String,
      expectedBytes: expectedCiphertextBytes,
    );
    return ConnectPairEnvelope(nonce: nonce, ciphertextWithTag: ct);
  }
}

/// End-to-end cryptographic helpers for zero-knowledge Klipa Connect QR
/// pairing.
abstract final class ConnectPairCrypto {
  static const int pairingKeyBytes = 32;
  static const String domain = 'klipa-connect-pair-v1';
  static const String pairingOrigin = 'https://klipa.tv';
  static const String pairingPath = '/p/sync';

  static final List<int> _hkdfSalt = utf8.encode(domain);
  static final RegExp _normalizedCodePattern = RegExp(r'^\d{3}-\d{3}$');
  static final RegExp _base64UrlNoPadPattern = RegExp(r'^[A-Za-z0-9_-]+$');

  static Uint8List generatePairingKey({Random? random}) {
    final rng = random ?? Random.secure();
    return Uint8List.fromList(
      List<int>.generate(pairingKeyBytes, (_) => rng.nextInt(256)),
    );
  }

  static String encodePairingKey(Uint8List pairingKey) {
    if (pairingKey.length != pairingKeyBytes) {
      throw ArgumentError.value(
        pairingKey.length,
        'pairingKey',
        'Expected $pairingKeyBytes bytes',
      );
    }
    return _encodeBase64UrlNoPad(pairingKey);
  }

  static Uint8List? tryDecodePairingKey(String raw) {
    try {
      return _decodeExactBase64UrlNoPad(raw, expectedBytes: pairingKeyBytes);
    } on FormatException {
      return null;
    }
  }

  static String? normalizeCode(String raw) {
    final compact = raw.replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^\d{6}$').hasMatch(compact)) return null;
    return '${compact.substring(0, 3)}-${compact.substring(3)}';
  }

  /// Builds the fragment-only QR link displayed on desktop so a connected
  /// phone can approve pairing without exposing [pairingKey] to the server.
  static Uri buildPairingUri(String code, Uint8List pairingKey) {
    final normalized = normalizeCode(code);
    if (normalized == null) {
      throw ArgumentError.value(code, 'code', 'Expected a six-digit code');
    }
    final encodedKey = encodePairingKey(pairingKey);
    return Uri.parse(
      '$pairingOrigin$pairingPath#code=$normalized&key=$encodedKey',
    );
  }

  /// Encrypts a 32-byte household [masterKey] to [pairingKey] and [code].
  static Future<ConnectPairEnvelope> sealMasterKey({
    required Uint8List masterKey,
    required Uint8List pairingKey,
    required String code,
    Random? random,
  }) async {
    if (masterKey.length != ConnectCrypto.masterKeyBytes) {
      throw const ConnectCryptoException(
        ConnectCryptoError.invalidRecoveryCode,
      );
    }
    if (pairingKey.length != pairingKeyBytes) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidQrUri);
    }
    final normalizedCode = _requireNormalizedCode(code);
    final transportKey = await _deriveTransportKey(pairingKey, normalizedCode);
    final rng = random ?? Random.secure();
    final nonce = Uint8List.fromList(
      List<int>.generate(ConnectCrypto.nonceBytes, (_) => rng.nextInt(256)),
    );
    final algorithm = AesGcm.with256bits();
    final box = await algorithm.encrypt(
      masterKey,
      secretKey: transportKey,
      nonce: nonce,
      aad: _aadFor(normalizedCode),
    );
    final combined = Uint8List(box.cipherText.length + box.mac.bytes.length)
      ..setRange(0, box.cipherText.length, box.cipherText)
      ..setRange(
        box.cipherText.length,
        box.cipherText.length + box.mac.bytes.length,
        box.mac.bytes,
      );
    return ConnectPairEnvelope(nonce: nonce, ciphertextWithTag: combined);
  }

  /// Authenticates and decrypts [envelope] using [pairingKey] and [code].
  ///
  /// Fails closed with [ConnectCryptoError.authenticationFailed] if the key,
  /// slot code, nonce, ciphertext, or tag does not authenticate.
  static Future<Uint8List> openMasterKey({
    required ConnectPairEnvelope envelope,
    required Uint8List pairingKey,
    required String code,
  }) async {
    if (pairingKey.length != pairingKeyBytes) {
      throw const ConnectCryptoException(
        ConnectCryptoError.authenticationFailed,
      );
    }
    final normalizedCode = _requireNormalizedCode(code);
    final transportKey = await _deriveTransportKey(pairingKey, normalizedCode);
    final ctLen = envelope.ciphertextWithTag.length - ConnectCrypto.tagBytes;
    final box = SecretBox(
      envelope.ciphertextWithTag.sublist(0, ctLen),
      nonce: envelope.nonce,
      mac: Mac(envelope.ciphertextWithTag.sublist(ctLen)),
    );
    final algorithm = AesGcm.with256bits();
    try {
      final plain = await algorithm.decrypt(
        box,
        secretKey: transportKey,
        aad: _aadFor(normalizedCode),
      );
      if (plain.length != ConnectCrypto.masterKeyBytes) {
        throw const ConnectCryptoException(
          ConnectCryptoError.authenticationFailed,
        );
      }
      return Uint8List.fromList(plain);
    } on SecretBoxAuthenticationError {
      throw const ConnectCryptoException(
        ConnectCryptoError.authenticationFailed,
      );
    }
  }

  static void zeroize(Uint8List bytes) {
    bytes.fillRange(0, bytes.length, 0);
  }

  static String _requireNormalizedCode(String code) {
    final trimmed = code.trim();
    if (!_normalizedCodePattern.hasMatch(trimmed)) {
      throw const ConnectCryptoException(ConnectCryptoError.invalidQrUri);
    }
    return trimmed;
  }

  static List<int> _aadFor(String normalizedCode) =>
      utf8.encode('$domain:$normalizedCode');

  static Future<SecretKey> _deriveTransportKey(
    Uint8List pairingKey,
    String normalizedCode,
  ) {
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return hkdf.deriveKey(
      secretKey: SecretKey(pairingKey),
      nonce: _hkdfSalt,
      info: utf8.encode(normalizedCode),
    );
  }
}

final class ConnectPairSlot {
  const ConnectPairSlot({
    required this.code,
    required this.expiresAt,
    required this.ttl,
    required this.claimToken,
    required this.claimTokenRequired,
  });

  final String code;
  final DateTime expiresAt;
  final Duration ttl;
  final String claimToken;
  final bool claimTokenRequired;
}

sealed class ConnectPairClaimResult {
  const ConnectPairClaimResult();
}

final class ConnectPairClaimPending extends ConnectPairClaimResult {
  const ConnectPairClaimPending();
}

final class ConnectPairClaimEnvelope extends ConnectPairClaimResult {
  const ConnectPairClaimEnvelope(this.envelope);

  final ConnectPairEnvelope envelope;
}

final class ConnectPairClaimExpired extends ConnectPairClaimResult {
  const ConnectPairClaimExpired();
}

final class ConnectPairClaimTampered extends ConnectPairClaimResult {
  const ConnectPairClaimTampered();
}

abstract interface class ConnectPairRelay {
  Future<ConnectPairSlot> createSlot();

  Future<ConnectPairClaimResult> claimOnce({
    required String code,
    required String claimToken,
  });

  void close();
}

/// Short-lived HTTPS transport to klipa.tv's `/pair/new` and `/pair/claim`
/// endpoints. Each pairing session owns its own instance so [close] cancels
/// any active long-poll immediately.
final class HttpConnectPairRelay implements ConnectPairRelay {
  HttpConnectPairRelay({@visibleForTesting Uri? baseUri})
    : _baseUri = baseUri ?? Uri.https(klipaApiHost);

  static const String requireClaimTokenHeader = 'X-Klipa-Require-Claim-Token';
  static const String claimTokenHeader = 'X-Klipa-Claim-Token';
  static const int maxResponseBytes = 64 * 1024;

  static const _createTimeout = Duration(seconds: 15);
  static const _claimTimeout = Duration(seconds: 35);
  static final RegExp _claimTokenPattern = RegExp(r'^[A-Za-z0-9_-]{32}$');

  final Uri _baseUri;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 5);

  @override
  Future<ConnectPairSlot> createSlot() {
    Future<ConnectPairSlot> send() async {
      final uri = _baseUri.resolve('/pair/new');
      final request = await _client.openUrl('POST', uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      request.headers.set(requireClaimTokenHeader, '1');

      final response = await request.close();
      final status = response.statusCode;
      final body = await _readBoundedJson(response);

      if (status != HttpStatus.created && status != HttpStatus.ok) {
        throw _mapErrorStatus(status, body);
      }
      if (body == null) {
        throw ConnectPairException(
          ConnectPairErrorKind.unexpected,
          statusCode: status,
        );
      }

      final rawCode = body['code'];
      final code = rawCode is String
          ? ConnectPairCrypto.normalizeCode(rawCode)
          : null;
      final rawToken = body['claimToken'];
      final token = rawToken is String && _claimTokenPattern.hasMatch(rawToken)
          ? rawToken
          : null;
      final required = body['claimTokenRequired'] == true;
      final rawExpires = body['expiresAt'];
      final expiresAt = rawExpires is String
          ? DateTime.tryParse(rawExpires)?.toUtc()
          : null;
      final rawTtl = body['ttlSeconds'];
      final ttlSeconds = rawTtl is num && rawTtl > 0 ? rawTtl.toInt() : 300;

      if (code == null || token == null || !required || expiresAt == null) {
        throw ConnectPairException(
          ConnectPairErrorKind.unexpected,
          statusCode: status,
          errorCode: 'invalid_slot',
        );
      }

      return ConnectPairSlot(
        code: code,
        expiresAt: expiresAt,
        ttl: Duration(seconds: ttlSeconds),
        claimToken: token,
        claimTokenRequired: required,
      );
    }

    return _guarded(send, _createTimeout);
  }

  @override
  Future<ConnectPairClaimResult> claimOnce({
    required String code,
    required String claimToken,
  }) {
    Future<ConnectPairClaimResult> send() async {
      final normalized = ConnectPairCrypto.normalizeCode(code);
      if (normalized == null || !_claimTokenPattern.hasMatch(claimToken)) {
        throw const ConnectPairException(
          ConnectPairErrorKind.unexpected,
          errorCode: 'invalid_slot',
        );
      }
      final uri = _baseUri
          .resolve('/pair/claim')
          .replace(queryParameters: {'code': normalized});
      final request = await _client.openUrl('GET', uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      request.headers.set(claimTokenHeader, claimToken);

      final response = await request.close();
      final status = response.statusCode;

      if (status == HttpStatus.noContent) {
        await response.drain<void>();
        return const ConnectPairClaimPending();
      }
      if (status == HttpStatus.gone || status == HttpStatus.notFound) {
        await response.drain<void>();
        return const ConnectPairClaimExpired();
      }
      final body = await _readBoundedJson(response);
      if (status != HttpStatus.ok) {
        throw _mapErrorStatus(status, body);
      }
      final rawPayload = body?['payload'];
      if (rawPayload is! Map<Object?, Object?>) {
        return const ConnectPairClaimTampered();
      }
      final payloadMap = <String, Object?>{};
      for (final entry in rawPayload.entries) {
        if (entry.key is! String) return const ConnectPairClaimTampered();
        payloadMap[entry.key! as String] = entry.value;
      }
      try {
        return ConnectPairClaimEnvelope(
          ConnectPairEnvelope.fromJson(payloadMap),
        );
      } on FormatException {
        return const ConnectPairClaimTampered();
      }
    }

    return _guarded(send, _claimTimeout);
  }

  @override
  void close() {
    _client.close(force: true);
  }

  Future<T> _guarded<T>(Future<T> Function() action, Duration timeout) async {
    try {
      return await action().timeout(timeout);
    } on ConnectPairException {
      rethrow;
    } on TimeoutException {
      throw const ConnectPairException(ConnectPairErrorKind.network);
    } on SocketException {
      throw const ConnectPairException(ConnectPairErrorKind.network);
    } on HandshakeException {
      throw const ConnectPairException(ConnectPairErrorKind.network);
    } on HttpException {
      throw const ConnectPairException(ConnectPairErrorKind.network);
    }
  }

  Future<Map<String, Object?>?> _readBoundedJson(
    HttpClientResponse response,
  ) async {
    if (response.contentLength > maxResponseBytes) {
      await response.drain<void>();
      return null;
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > maxResponseBytes) {
        return null;
      }
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    if (bytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<Object?, Object?>) return null;
      final out = <String, Object?>{};
      for (final entry in decoded.entries) {
        if (entry.key is String) {
          out[entry.key! as String] = entry.value;
        }
      }
      return out;
    } on Object {
      return null;
    }
  }

  ConnectPairException _mapErrorStatus(int status, Map<String, Object?>? body) {
    final code = body?['error'] is String ? body!['error']! as String : null;
    if (status == HttpStatus.tooManyRequests) {
      return ConnectPairException(
        ConnectPairErrorKind.rateLimited,
        statusCode: status,
        errorCode: code,
      );
    }
    if (status == HttpStatus.serviceUnavailable) {
      return ConnectPairException(
        ConnectPairErrorKind.capacity,
        statusCode: status,
        errorCode: code,
      );
    }
    return ConnectPairException(
      ConnectPairErrorKind.unexpected,
      statusCode: status,
      errorCode: code,
    );
  }
}

sealed class ConnectPairWaitOutcome {
  const ConnectPairWaitOutcome();
}

final class ConnectPairReceived extends ConnectPairWaitOutcome {
  const ConnectPairReceived(this.qrPayload);

  /// Local `klipa-connect:v1:<b64url(masterKey)>` URI ready to pass to
  /// `ConnectService.joinHousehold`.
  final String qrPayload;
}

final class ConnectPairExpired extends ConnectPairWaitOutcome {
  const ConnectPairExpired();
}

final class ConnectPairTampered extends ConnectPairWaitOutcome {
  const ConnectPairTampered();
}

final class ConnectPairCancelled extends ConnectPairWaitOutcome {
  const ConnectPairCancelled();
}

final class ConnectPairFailed extends ConnectPairWaitOutcome {
  const ConnectPairFailed(this.kind);

  final ConnectPairErrorKind kind;
}

/// Active desktop QR pairing session holding one ephemeral 256-bit key and a
/// dedicated relay transport.
final class ConnectPairSession {
  ConnectPairSession._({
    required this.code,
    required this.qrUri,
    required this.qrMatrix,
    required this.expiresAt,
    required String claimToken,
    required Uint8List pairingKey,
    required ConnectPairRelay relay,
    required int maxPollAttempts,
  }) : _claimToken = claimToken,
       _pairingKey = pairingKey,
       _relay = relay,
       _maxPollAttempts = maxPollAttempts;

  final String code;
  final String qrUri;
  final QrMatrix qrMatrix;
  final DateTime expiresAt;

  final String _claimToken;
  final Uint8List _pairingKey;
  final ConnectPairRelay _relay;
  final int _maxPollAttempts;

  var _cancelled = false;
  var _finished = false;

  bool get isCancelled => _cancelled;

  /// Long-polls until the phone pushes an encrypted household master key, the
  /// slot expires, verification fails, or [cancel] is called.
  Future<ConnectPairWaitOutcome> waitForPayload() async {
    if (_finished) return const ConnectPairCancelled();
    try {
      for (var attempt = 0; attempt < _maxPollAttempts; attempt++) {
        if (_cancelled) return const ConnectPairCancelled();
        final claim = await _relay.claimOnce(
          code: code,
          claimToken: _claimToken,
        );
        if (_cancelled) return const ConnectPairCancelled();
        switch (claim) {
          case ConnectPairClaimPending():
            continue;
          case ConnectPairClaimExpired():
            return const ConnectPairExpired();
          case ConnectPairClaimTampered():
            return const ConnectPairTampered();
          case ConnectPairClaimEnvelope(:final envelope):
            Uint8List? masterKey;
            try {
              masterKey = await ConnectPairCrypto.openMasterKey(
                envelope: envelope,
                pairingKey: _pairingKey,
                code: code,
              );
              return ConnectPairReceived(ConnectCrypto.encodeQrUri(masterKey));
            } on ConnectCryptoException {
              return const ConnectPairTampered();
            } finally {
              if (masterKey != null) {
                ConnectPairCrypto.zeroize(masterKey);
              }
            }
        }
      }
      return const ConnectPairExpired();
    } on ConnectPairException catch (error) {
      if (_cancelled) return const ConnectPairCancelled();
      return ConnectPairFailed(error.kind);
    } on Object {
      if (_cancelled) return const ConnectPairCancelled();
      return const ConnectPairFailed(ConnectPairErrorKind.network);
    } finally {
      _cleanup();
    }
  }

  /// Cancels waiting, aborts any in-flight long-poll socket, and zeroes the
  /// ephemeral pairing key.
  void cancel() {
    _cancelled = true;
    _cleanup();
  }

  void _cleanup() {
    if (_finished) return;
    _finished = true;
    ConnectPairCrypto.zeroize(_pairingKey);
    _relay.close();
  }
}

/// Orchestrates one-shot zero-knowledge QR pairing sessions for desktop.
///
/// Makes zero network requests until [startSession] is explicitly called.
final class ConnectPairService {
  ConnectPairService({
    ConnectPairRelay Function()? relayFactory,
    Random? random,
    this.maxPollAttempts = 24,
  }) : _relayFactory = relayFactory ?? HttpConnectPairRelay.new,
       _random = random;

  final ConnectPairRelay Function() _relayFactory;
  final Random? _random;
  final int maxPollAttempts;

  Future<ConnectPairSession> startSession() async {
    final relay = _relayFactory();
    Uint8List? pairingKey;
    try {
      final slot = await relay.createSlot();
      if (!slot.claimTokenRequired || slot.claimToken.isEmpty) {
        throw const ConnectPairException(
          ConnectPairErrorKind.unexpected,
          errorCode: 'unprotected_slot',
        );
      }
      pairingKey = ConnectPairCrypto.generatePairingKey(random: _random);
      final qrUri = ConnectPairCrypto.buildPairingUri(
        slot.code,
        pairingKey,
      ).toString();
      final qrMatrix = QrMatrix.encodeHigh(qrUri);
      final session = ConnectPairSession._(
        code: slot.code,
        qrUri: qrUri,
        qrMatrix: qrMatrix,
        expiresAt: slot.expiresAt,
        claimToken: slot.claimToken,
        pairingKey: pairingKey,
        relay: relay,
        maxPollAttempts: maxPollAttempts,
      );
      pairingKey = null;
      return session;
    } on Object {
      if (pairingKey != null) ConnectPairCrypto.zeroize(pairingKey);
      relay.close();
      rethrow;
    }
  }
}

String _encodeBase64UrlNoPad(Uint8List bytes) =>
    base64UrlEncode(bytes).replaceAll('=', '');

Uint8List _decodeExactBase64UrlNoPad(String raw, {required int expectedBytes}) {
  final expectedLen = ((expectedBytes * 4) + 2) ~/ 3;
  if (raw.length != expectedLen ||
      !ConnectPairCrypto._base64UrlNoPadPattern.hasMatch(raw)) {
    throw const FormatException('Invalid base64url field');
  }
  final normalized = base64Url.normalize(raw);
  final bytes = Uint8List.fromList(base64Url.decode(normalized));
  if (bytes.length != expectedBytes || _encodeBase64UrlNoPad(bytes) != raw) {
    throw const FormatException('Non-canonical base64url field');
  }
  return bytes;
}
