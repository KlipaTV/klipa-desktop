import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'connect_crypto.dart';
import 'klipa_api.dart';

enum ConnectHttpErrorKind {
  disabled,
  notFound,
  unauthorized,
  payloadTooLarge,
  rateLimited,
  capacity,
  network,
  unexpected,
}

class ConnectHttpException implements Exception {
  const ConnectHttpException(this.kind, {this.statusCode, this.errorCode});

  final ConnectHttpErrorKind kind;
  final int? statusCode;
  final String? errorCode;

  @override
  String toString() =>
      'ConnectHttpException($kind, status=$statusCode, code=$errorCode)';
}

sealed class ConnectFetchResult {
  const ConnectFetchResult();
}

final class ConnectFetchSnapshot extends ConnectFetchResult {
  const ConnectFetchSnapshot({
    required this.version,
    required this.ciphertext,
    this.updatedAt,
  });

  final int version;
  final Uint8List ciphertext;
  final DateTime? updatedAt;
}

final class ConnectFetchNotModified extends ConnectFetchResult {
  const ConnectFetchNotModified(this.version);

  final int version;
}

final class ConnectFetchNotFound extends ConnectFetchResult {
  const ConnectFetchNotFound();
}

sealed class ConnectPushResult {
  const ConnectPushResult();
}

final class ConnectPushOk extends ConnectPushResult {
  const ConnectPushOk({required this.version, this.updatedAt});

  final int version;
  final DateTime? updatedAt;
}

final class ConnectPushConflict extends ConnectPushResult {
  const ConnectPushConflict(this.currentVersion);

  final int currentVersion;
}

abstract interface class ConnectTransport {
  Future<ConnectFetchResult> fetch(ConnectKeys keys, {int? ifNoneMatchVersion});

  Future<ConnectPushResult> push(
    ConnectKeys keys, {
    required int baseVersion,
    required Uint8List ciphertext,
  });

  Future<bool> deleteHousehold(ConnectKeys keys);

  void close();
}

/// Short-lived HTTPS transport to klipa.tv's `/sync/v1/snapshot` endpoint.
class HttpConnectTransport implements ConnectTransport {
  HttpConnectTransport({@visibleForTesting Uri? endpoint})
    : _endpoint = endpoint ?? Uri.https(klipaApiHost, '/sync/v1/snapshot');

  static const int maxCiphertextBytes = 2 * 1024 * 1024;
  static const int _maxErrorBytes = 16 * 1024;
  static const String baseVersionHeader = 'X-Klipa-Sync-Base-Version';
  static const String versionHeader = 'X-Klipa-Sync-Version';
  static const String updatedAtHeader = 'X-Klipa-Sync-Updated-At';

  static const _uploadTimeout = Duration(seconds: 55);
  static const _downloadTimeout = Duration(seconds: 60);
  static const _deleteTimeout = Duration(seconds: 20);

  final Uri _endpoint;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 5);

  static String _bearer(ConnectKeys keys) =>
      'Bearer ${keys.householdId}.${keys.authToken}';

  @override
  Future<ConnectFetchResult> fetch(
    ConnectKeys keys, {
    int? ifNoneMatchVersion,
  }) async {
    Future<ConnectFetchResult> send() async {
      final request = await _client.openUrl('GET', _endpoint);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, _bearer(keys));
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (ifNoneMatchVersion != null && ifNoneMatchVersion > 0) {
        request.headers.set(
          HttpHeaders.ifNoneMatchHeader,
          '"$ifNoneMatchVersion"',
        );
      }

      final response = await request.close();
      final status = response.statusCode;

      if (status == HttpStatus.notModified) {
        await response.drain<void>();
        if (ifNoneMatchVersion == null || ifNoneMatchVersion <= 0) {
          throw const ConnectHttpException(
            ConnectHttpErrorKind.unexpected,
            statusCode: HttpStatus.notModified,
          );
        }
        final headerVer = _parsePositiveInt(
          response.headers.value(versionHeader),
        );
        if (headerVer == null || headerVer != ifNoneMatchVersion) {
          throw const ConnectHttpException(
            ConnectHttpErrorKind.unexpected,
            statusCode: HttpStatus.notModified,
          );
        }
        return ConnectFetchNotModified(headerVer);
      }

      if (status == HttpStatus.ok) {
        final version = _parsePositiveInt(
          response.headers.value(versionHeader),
        );
        if (version == null) {
          await response.drain<void>();
          throw const ConnectHttpException(
            ConnectHttpErrorKind.unexpected,
            statusCode: HttpStatus.ok,
          );
        }
        if (response.contentLength > maxCiphertextBytes) {
          await response.drain<void>();
          throw const ConnectHttpException(
            ConnectHttpErrorKind.payloadTooLarge,
            statusCode: HttpStatus.ok,
          );
        }
        final ciphertext = await _readBounded(response, maxCiphertextBytes);
        final updatedAt = _parseUtcDate(
          response.headers.value(updatedAtHeader),
        );
        return ConnectFetchSnapshot(
          version: version,
          ciphertext: ciphertext,
          updatedAt: updatedAt,
        );
      }

      final errorJson = await _readJsonError(response);
      if (status == HttpStatus.notFound &&
          _isStrictJsonError(response, errorJson, 'not_found')) {
        return const ConnectFetchNotFound();
      }
      throw _mapErrorStatus(status, response, errorJson);
    }

    return _guarded(send, _downloadTimeout);
  }

  @override
  Future<ConnectPushResult> push(
    ConnectKeys keys, {
    required int baseVersion,
    required Uint8List ciphertext,
  }) async {
    if (baseVersion < 0) {
      throw const ConnectHttpException(ConnectHttpErrorKind.unexpected);
    }
    if (ciphertext.length > maxCiphertextBytes) {
      throw const ConnectHttpException(ConnectHttpErrorKind.payloadTooLarge);
    }

    Future<ConnectPushResult> send() async {
      final request = await _client.openUrl('PUT', _endpoint);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, _bearer(keys));
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      request.headers.contentType = ContentType.binary;
      request.headers.set(baseVersionHeader, '$baseVersion');
      request.contentLength = ciphertext.length;
      request.add(ciphertext);

      final response = await request.close();
      final status = response.statusCode;

      if (status == HttpStatus.ok || status == HttpStatus.created) {
        final okJson = await _readJsonError(response);
        final version =
            _parsePositiveInt(response.headers.value(versionHeader)) ??
            _parsePositiveInt('${okJson?['version'] ?? ''}');
        if (version == null || version != baseVersion + 1) {
          throw ConnectHttpException(
            ConnectHttpErrorKind.unexpected,
            statusCode: status,
          );
        }
        final updatedAt =
            _parseUtcDate(response.headers.value(updatedAtHeader)) ??
            _parseUtcDate(
              okJson?['updatedAt'] is String
                  ? okJson!['updatedAt'] as String
                  : null,
            );
        return ConnectPushOk(version: version, updatedAt: updatedAt);
      }

      final errorJson = await _readJsonError(response);
      if (status == HttpStatus.conflict) {
        if (!_isStrictJsonError(response, errorJson, 'version_conflict')) {
          throw const ConnectHttpException(
            ConnectHttpErrorKind.unexpected,
            statusCode: HttpStatus.conflict,
          );
        }
        final currentVersion =
            _parsePositiveInt('${errorJson?['version'] ?? ''}') ??
            _parsePositiveInt(response.headers.value(versionHeader));
        if (currentVersion == null) {
          throw const ConnectHttpException(
            ConnectHttpErrorKind.unexpected,
            statusCode: HttpStatus.conflict,
          );
        }
        return ConnectPushConflict(currentVersion);
      }
      if (status == HttpStatus.notFound &&
          _isStrictJsonError(response, errorJson, 'not_found')) {
        throw const ConnectHttpException(
          ConnectHttpErrorKind.notFound,
          statusCode: HttpStatus.notFound,
          errorCode: 'not_found',
        );
      }

      throw _mapErrorStatus(status, response, errorJson);
    }

    return _guarded(send, _uploadTimeout);
  }

  @override
  Future<bool> deleteHousehold(ConnectKeys keys) async {
    Future<bool> send() async {
      final request = await _client.openUrl('DELETE', _endpoint);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, _bearer(keys));
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');

      final response = await request.close();
      final status = response.statusCode;
      if (status == HttpStatus.ok || status == HttpStatus.noContent) {
        await response.drain<void>();
        return true;
      }

      final errorJson = await _readJsonError(response);
      if (status == HttpStatus.notFound &&
          _isStrictJsonError(response, errorJson, 'not_found')) {
        return false;
      }
      throw _mapErrorStatus(status, response, errorJson);
    }

    return _guarded(send, _deleteTimeout);
  }

  @override
  void close() {
    _client.close(force: true);
  }

  Future<T> _guarded<T>(Future<T> Function() action, Duration timeout) async {
    try {
      return await action().timeout(timeout);
    } on ConnectHttpException {
      rethrow;
    } on TimeoutException {
      throw const ConnectHttpException(ConnectHttpErrorKind.network);
    } on SocketException {
      throw const ConnectHttpException(ConnectHttpErrorKind.network);
    } on HandshakeException {
      throw const ConnectHttpException(ConnectHttpErrorKind.network);
    } on HttpException {
      throw const ConnectHttpException(ConnectHttpErrorKind.network);
    } on Object {
      throw const ConnectHttpException(ConnectHttpErrorKind.unexpected);
    }
  }

  Future<Uint8List> _readBounded(HttpClientResponse response, int limit) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (builder.length + chunk.length > limit) {
        throw const ConnectHttpException(ConnectHttpErrorKind.payloadTooLarge);
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<Map<String, Object?>?> _readJsonError(
    HttpClientResponse response,
  ) async {
    try {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (builder.length + chunk.length > _maxErrorBytes) {
          return null;
        }
        builder.add(chunk);
      }
      if (builder.isEmpty) return null;
      final decoded = jsonDecode(utf8.decode(builder.takeBytes()));
      if (decoded is! Map) return null;
      return {
        for (final entry in decoded.entries)
          if (entry.key is String) entry.key as String: entry.value,
      };
    } on Object {
      return null;
    }
  }

  static bool _isStrictJsonError(
    HttpClientResponse response,
    Map<String, Object?>? json,
    String expectedCode,
  ) {
    final contentType = response.headers.contentType?.mimeType.toLowerCase();
    return contentType == 'application/json' && json?['error'] == expectedCode;
  }

  static ConnectHttpException _mapErrorStatus(
    int status,
    HttpClientResponse response,
    Map<String, Object?>? json,
  ) {
    final code = json?['error'] is String ? json!['error'] as String : null;
    if (status == HttpStatus.notFound &&
        _isStrictJsonError(response, json, 'sync_disabled')) {
      return ConnectHttpException(
        ConnectHttpErrorKind.disabled,
        statusCode: status,
        errorCode: code,
      );
    }
    final kind = switch (status) {
      HttpStatus.unauthorized ||
      HttpStatus.forbidden => ConnectHttpErrorKind.unauthorized,
      HttpStatus.requestEntityTooLarge => ConnectHttpErrorKind.payloadTooLarge,
      HttpStatus.tooManyRequests => ConnectHttpErrorKind.rateLimited,
      507 => ConnectHttpErrorKind.capacity,
      HttpStatus.serviceUnavailable =>
        code == 'sync_capacity' ||
                code == 'capacity' ||
                code == 'household_limit'
            ? ConnectHttpErrorKind.capacity
            : ConnectHttpErrorKind.disabled,
      _ => ConnectHttpErrorKind.unexpected,
    };
    return ConnectHttpException(kind, statusCode: status, errorCode: code);
  }

  static int? _parsePositiveInt(String? raw) {
    if (raw == null) return null;
    final parsed = int.tryParse(raw.trim());
    return parsed != null && parsed > 0 ? parsed : null;
  }

  static DateTime? _parseUtcDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    return DateTime.tryParse(raw.trim())?.toUtc();
  }
}
