import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/data/connect_client.dart';
import 'package:klipa_player_windows/data/connect_crypto.dart';

void main() {
  group('HttpConnectTransport', () {
    late HttpServer server;
    late HttpConnectTransport transport;
    late ConnectKeys keys;
    late Future<void> Function(HttpRequest) handler;

    setUp(() async {
      handler = (request) async {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      };
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) => handler(request));
      transport = HttpConnectTransport(
        endpoint: Uri.http('127.0.0.1:${server.port}', '/sync/v1/snapshot'),
      );
      keys = await ConnectCrypto.generate(random: Random(5));
    });

    tearDown(() async {
      transport.close();
      keys.dispose();
      await server.close(force: true);
    });

    test(
      'fetches snapshot with Bearer auth and requires exact version on 304',
      () async {
        String? observedAuth;
        String? observedIfNoneMatch;
        var notModVersion = '3';
        handler = (request) async {
          observedAuth = request.headers.value(HttpHeaders.authorizationHeader);
          observedIfNoneMatch = request.headers.value(
            HttpHeaders.ifNoneMatchHeader,
          );
          if (observedIfNoneMatch == '"3"') {
            request.response
              ..statusCode = HttpStatus.notModified
              ..headers.set(HttpConnectTransport.versionHeader, notModVersion);
            await request.response.close();
            return;
          }
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.set(HttpConnectTransport.versionHeader, '3')
            ..headers.set(
              HttpConnectTransport.updatedAtHeader,
              '2026-12-02T10:00:00Z',
            )
            ..add([1, 2, 3, 4]);
          await request.response.close();
        };

        final fetched = await transport.fetch(keys);
        expect(observedAuth, 'Bearer ${keys.householdId}.${keys.authToken}');
        expect(fetched, isA<ConnectFetchSnapshot>());
        final snap = fetched as ConnectFetchSnapshot;
        expect(snap.version, 3);
        expect(snap.ciphertext, equals(Uint8List.fromList([1, 2, 3, 4])));
        expect(snap.updatedAt, DateTime.utc(2026, 12, 2, 10));

        final notMod = await transport.fetch(keys, ifNoneMatchVersion: 3);
        expect(observedIfNoneMatch, '"3"');
        expect(notMod, isA<ConnectFetchNotModified>());
        expect((notMod as ConnectFetchNotModified).version, 3);

        // A 304 advertising a higher version than requested must be rejected.
        notModVersion = '4';
        await expectLater(
          transport.fetch(keys, ifNoneMatchVersion: 3),
          throwsA(
            isA<ConnectHttpException>().having(
              (e) => e.kind,
              'kind',
              ConnectHttpErrorKind.unexpected,
            ),
          ),
        );

        // A 304 missing X-Klipa-Sync-Version must also be rejected.
        handler = (request) async {
          request.response.statusCode = HttpStatus.notModified;
          await request.response.close();
        };
        await expectLater(
          transport.fetch(keys, ifNoneMatchVersion: 3),
          throwsA(
            isA<ConnectHttpException>().having(
              (e) => e.kind,
              'kind',
              ConnectHttpErrorKind.unexpected,
            ),
          ),
        );
      },
    );

    test(
      'maps relay JSON error codes (not_found, sync_disabled, sync_capacity) vs HTML 404',
      () async {
        handler = (request) async {
          request.response
            ..statusCode = HttpStatus.notFound
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'not_found'}));
          await request.response.close();
        };
        expect(await transport.fetch(keys), isA<ConnectFetchNotFound>());

        handler = (request) async {
          request.response
            ..statusCode = HttpStatus.notFound
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'sync_disabled'}));
          await request.response.close();
        };
        await expectLater(
          transport.fetch(keys),
          throwsA(
            isA<ConnectHttpException>().having(
              (e) => e.kind,
              'kind',
              ConnectHttpErrorKind.disabled,
            ),
          ),
        );

        handler = (request) async {
          request.response
            ..statusCode = HttpStatus.serviceUnavailable
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'sync_capacity'}));
          await request.response.close();
        };
        await expectLater(
          transport.fetch(keys),
          throwsA(
            isA<ConnectHttpException>().having(
              (e) => e.kind,
              'kind',
              ConnectHttpErrorKind.capacity,
            ),
          ),
        );

        handler = (request) async {
          request.response
            ..statusCode = HttpStatus.notFound
            ..headers.contentType = ContentType.html
            ..write('<html>404 Not Found</html>');
          await request.response.close();
        };
        await expectLater(
          transport.fetch(keys),
          throwsA(
            isA<ConnectHttpException>().having(
              (e) => e.kind,
              'kind',
              ConnectHttpErrorKind.unexpected,
            ),
          ),
        );
      },
    );

    test('refuses redirects on authenticated requests', () async {
      var targetHits = 0;
      handler = (request) async {
        if (request.uri.path == '/elsewhere') {
          targetHits++;
          request.response.statusCode = HttpStatus.ok;
          await request.response.close();
          return;
        }
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set(HttpHeaders.locationHeader, '/elsewhere');
        await request.response.close();
      };

      await expectLater(
        transport.fetch(keys),
        throwsA(
          isA<ConnectHttpException>().having(
            (e) => e.kind,
            'kind',
            ConnectHttpErrorKind.unexpected,
          ),
        ),
      );
      expect(targetHits, 0);
    });

    test(
      'pushes snapshot, parses relay JSON updatedAt and real 409 version_conflict',
      () async {
        String? observedBase;
        handler = (request) async {
          observedBase = request.headers.value(
            HttpConnectTransport.baseVersionHeader,
          );
          await request.drain<void>();
          if (observedBase == '2') {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..headers.set(HttpConnectTransport.versionHeader, '3')
              ..write(
                jsonEncode({'version': 3, 'updatedAt': '2026-12-02T10:05:00Z'}),
              );
            await request.response.close();
            return;
          }
          // Exact sync relay 409 contract: {"error":"version_conflict","version":5}
          // without X-Klipa-Sync-Version header.
          request.response
            ..statusCode = HttpStatus.conflict
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'version_conflict', 'version': 5}));
          await request.response.close();
        };

        final ok = await transport.push(
          keys,
          baseVersion: 2,
          ciphertext: Uint8List.fromList([9, 8, 7]),
        );
        expect(observedBase, '2');
        expect(ok, isA<ConnectPushOk>());
        expect((ok as ConnectPushOk).version, 3);
        expect(ok.updatedAt, DateTime.utc(2026, 12, 2, 10, 5));

        final conflict = await transport.push(
          keys,
          baseVersion: 1,
          ciphertext: Uint8List.fromList([9, 8, 7]),
        );
        expect(conflict, isA<ConnectPushConflict>());
        expect((conflict as ConnectPushConflict).currentVersion, 5);

        // A 409 without strict JSON {"error":"version_conflict"} must fail closed.
        handler = (request) async {
          await request.drain<void>();
          request.response
            ..statusCode = HttpStatus.conflict
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'proxy_conflict', 'version': 6}));
          await request.response.close();
        };
        await expectLater(
          transport.push(
            keys,
            baseVersion: 1,
            ciphertext: Uint8List.fromList([9, 8, 7]),
          ),
          throwsA(
            isA<ConnectHttpException>().having(
              (e) => e.kind,
              'kind',
              ConnectHttpErrorKind.unexpected,
            ),
          ),
        );

        // Canonical PUT 404 {"error":"not_found"} maps to ConnectHttpErrorKind.notFound.
        handler = (request) async {
          await request.drain<void>();
          request.response
            ..statusCode = HttpStatus.notFound
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'error': 'not_found'}));
          await request.response.close();
        };
        await expectLater(
          transport.push(
            keys,
            baseVersion: 1,
            ciphertext: Uint8List.fromList([9, 8, 7]),
          ),
          throwsA(
            isA<ConnectHttpException>().having(
              (e) => e.kind,
              'kind',
              ConnectHttpErrorKind.notFound,
            ),
          ),
        );
      },
    );

    test('rejects oversized uploads before touching the network', () async {
      var hits = 0;
      handler = (request) async {
        hits++;
        await request.response.close();
      };
      final huge = Uint8List(HttpConnectTransport.maxCiphertextBytes + 1);
      await expectLater(
        transport.push(keys, baseVersion: 0, ciphertext: huge),
        throwsA(
          isA<ConnectHttpException>().having(
            (e) => e.kind,
            'kind',
            ConnectHttpErrorKind.payloadTooLarge,
          ),
        ),
      );
      expect(hits, 0);
    });

    test(
      'deletes household and distinguishes 204 vs strict 404 vs proxy 404',
      () async {
        var mode = 0;
        handler = (request) async {
          expect(request.method, 'DELETE');
          if (mode == 0) {
            request.response.statusCode = HttpStatus.noContent;
          } else if (mode == 1) {
            request.response
              ..statusCode = HttpStatus.notFound
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({'error': 'not_found'}));
          } else {
            request.response
              ..statusCode = HttpStatus.notFound
              ..headers.contentType = ContentType.html
              ..write('proxy 404');
          }
          await request.response.close();
        };

        expect(await transport.deleteHousehold(keys), isTrue);
        mode = 1;
        expect(await transport.deleteHousehold(keys), isFalse);
        mode = 2;
        await expectLater(
          transport.deleteHousehold(keys),
          throwsA(
            isA<ConnectHttpException>().having(
              (e) => e.kind,
              'kind',
              ConnectHttpErrorKind.unexpected,
            ),
          ),
        );
      },
    );
  });
}
