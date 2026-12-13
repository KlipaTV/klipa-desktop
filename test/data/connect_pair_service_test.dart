import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/core/qr_matrix.dart';
import 'package:klipa_player_windows/data/connect_crypto.dart';
import 'package:klipa_player_windows/data/connect_pair_service.dart';

void main() {
  group('ConnectPairCrypto', () {
    final masterKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final pairingKey = Uint8List.fromList(
      List<int>.generate(32, (i) => 220 - i),
    );

    test('seals, serializes, and opens a 32-byte master key', () async {
      final envelope = await ConnectPairCrypto.sealMasterKey(
        masterKey: masterKey,
        pairingKey: pairingKey,
        code: '123-456',
        random: Random(42),
      );
      final wire = envelope.toJson();
      expect(wire.keys, {'kind', 'nonce', 'ct'});
      expect(wire['kind'], ConnectPairEnvelope.wireKind);

      final parsed = ConnectPairEnvelope.fromJson(wire);
      final opened = await ConnectPairCrypto.openMasterKey(
        envelope: parsed,
        pairingKey: pairingKey,
        code: '123-456',
      );
      expect(opened, orderedEquals(masterKey));
    });

    test(
      'rejects wrong key, wrong code, tampered bytes, and bad schema',
      () async {
        final envelope = await ConnectPairCrypto.sealMasterKey(
          masterKey: masterKey,
          pairingKey: pairingKey,
          code: '123-456',
          random: Random(9),
        );

        final wrongKey = Uint8List.fromList(pairingKey)..[0] ^= 0x01;
        await expectLater(
          ConnectPairCrypto.openMasterKey(
            envelope: envelope,
            pairingKey: wrongKey,
            code: '123-456',
          ),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );

        await expectLater(
          ConnectPairCrypto.openMasterKey(
            envelope: envelope,
            pairingKey: pairingKey,
            code: '654-321',
          ),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );

        final tampered = Uint8List.fromList(envelope.ciphertextWithTag)
          ..[47] ^= 0x80;
        await expectLater(
          ConnectPairCrypto.openMasterKey(
            envelope: ConnectPairEnvelope(
              nonce: envelope.nonce,
              ciphertextWithTag: tampered,
            ),
            pairingKey: pairingKey,
            code: '123-456',
          ),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );

        final wire = envelope.toJson();
        expect(
          () => ConnectPairEnvelope.fromJson({...wire, 'extra': true}),
          throwsFormatException,
        );
        expect(
          () => ConnectPairEnvelope.fromJson({...wire, 'kind': 'm3u'}),
          throwsFormatException,
        );
        expect(
          () => ConnectPairEnvelope.fromJson({
            ...wire,
            'nonce': '${wire['nonce']}=',
          }),
          throwsFormatException,
        );
        // Non-canonical trailing bits in 43-char key.
        expect(ConnectPairCrypto.tryDecodePairingKey('${'A' * 42}B'), isNull);
      },
    );

    test('builds fragment-only sync URI with no query string', () {
      final uri = ConnectPairCrypto.buildPairingUri('123456', pairingKey);
      expect(uri.scheme, 'https');
      expect(uri.host, 'klipa.tv');
      expect(uri.path, '/p/sync');
      expect(uri.query, isEmpty);
      expect(uri.fragment, startsWith('code=123-456&key='));
    });
  });

  group('HttpConnectPairRelay & ConnectPairService', () {
    const validToken = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ012345';

    test(
      'completes full slot -> 204 pending -> 200 encrypted key flow',
      () async {
        final masterKey = Uint8List.fromList(
          List<int>.generate(32, (i) => (i * 11) & 0xff),
        );
        var claimCount = 0;
        String? capturedRequireHeader;
        String? capturedClaimHeader;
        ConnectPairEnvelope? queuedEnvelope;
        final slotReady = Completer<void>();

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        unawaited(() async {
          await for (final req in server) {
            if (req.method == 'POST' && req.uri.path == '/pair/new') {
              capturedRequireHeader = req.headers.value(
                HttpConnectPairRelay.requireClaimTokenHeader,
              );
              req.response
                ..statusCode = HttpStatus.created
                ..headers.contentType = ContentType.json
                ..write(
                  jsonEncode({
                    'code': '123-456',
                    'expiresAt': DateTime.now()
                        .toUtc()
                        .add(const Duration(minutes: 5))
                        .toIso8601String(),
                    'ttlSeconds': 300,
                    'claimToken': validToken,
                    'claimTokenRequired': true,
                  }),
                );
              await req.response.close();
            } else if (req.method == 'GET' && req.uri.path == '/pair/claim') {
              capturedClaimHeader = req.headers.value(
                HttpConnectPairRelay.claimTokenHeader,
              );
              claimCount++;
              if (claimCount == 1) {
                req.response.statusCode = HttpStatus.noContent;
                await req.response.close();
                await slotReady.future;
              } else {
                req.response
                  ..statusCode = HttpStatus.ok
                  ..headers.contentType = ContentType.json
                  ..write(jsonEncode({'payload': queuedEnvelope!.toJson()}));
                await req.response.close();
              }
            } else {
              req.response.statusCode = HttpStatus.notFound;
              await req.response.close();
            }
          }
        }());

        final baseUri = Uri.parse('http://127.0.0.1:${server.port}');
        final service = ConnectPairService(
          relayFactory: () => HttpConnectPairRelay(baseUri: baseUri),
        );
        final session = await service.startSession();
        expect(capturedRequireHeader, '1');
        expect(session.code, '123-456');
        expect(session.qrMatrix.version, 8);
        expect(session.qrMatrix.eccLevel, QrEccLevel.high);

        final waitFuture = session.waitForPayload();

        // Simulate phone parsing the fragment key and sealing masterKey.
        final parsedUri = Uri.parse(session.qrUri);
        final params = Uri.splitQueryString(parsedUri.fragment);
        final pairingKey = ConnectPairCrypto.tryDecodePairingKey(
          params['key']!,
        )!;
        queuedEnvelope = await ConnectPairCrypto.sealMasterKey(
          masterKey: masterKey,
          pairingKey: pairingKey,
          code: params['code']!,
        );
        slotReady.complete();

        final outcome = await waitFuture;
        expect(capturedClaimHeader, validToken);
        expect(claimCount, 2);
        expect(outcome, isA<ConnectPairReceived>());
        final qrPayload = (outcome as ConnectPairReceived).qrPayload;
        expect(ConnectCrypto.decodeQrUri(qrPayload), orderedEquals(masterKey));
      },
    );

    test(
      'fails closed on unprotected slot, redirect, forged ciphertext, and expired',
      () async {
        var mode = 'unprotected';
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        unawaited(() async {
          await for (final req in server) {
            if (req.uri.path == '/pair/new') {
              if (mode == 'redirect') {
                req.response
                  ..statusCode = HttpStatus.found
                  ..headers.set(
                    HttpHeaders.locationHeader,
                    'https://evil.invalid',
                  );
                await req.response.close();
                continue;
              }
              req.response
                ..statusCode = HttpStatus.created
                ..headers.contentType = ContentType.json
                ..write(
                  jsonEncode({
                    'code': '123-456',
                    'expiresAt': DateTime.now()
                        .toUtc()
                        .add(const Duration(minutes: 5))
                        .toIso8601String(),
                    'ttlSeconds': 300,
                    'claimToken': validToken,
                    'claimTokenRequired': mode != 'unprotected',
                  }),
                );
              await req.response.close();
            } else if (req.uri.path == '/pair/claim') {
              if (mode == 'expired') {
                req.response.statusCode = HttpStatus.gone;
                await req.response.close();
              } else if (mode == 'forged') {
                final forged = await ConnectPairCrypto.sealMasterKey(
                  masterKey: ConnectPairCrypto.generatePairingKey(),
                  pairingKey: ConnectPairCrypto.generatePairingKey(),
                  code: '123-456',
                );
                req.response
                  ..statusCode = HttpStatus.ok
                  ..headers.contentType = ContentType.json
                  ..write(jsonEncode({'payload': forged.toJson()}));
                await req.response.close();
              } else {
                req.response
                  ..statusCode = HttpStatus.ok
                  ..headers.contentType = ContentType.json
                  ..write(
                    jsonEncode({
                      'payload': {
                        'kind': 'm3u',
                        'url': 'https://example.invalid/a.m3u',
                      },
                    }),
                  );
                await req.response.close();
              }
            }
          }
        }());

        final baseUri = Uri.parse('http://127.0.0.1:${server.port}');
        final service = ConnectPairService(
          relayFactory: () => HttpConnectPairRelay(baseUri: baseUri),
        );

        // Unprotected slot rejected.
        await expectLater(
          service.startSession(),
          throwsA(
            isA<ConnectPairException>().having(
              (e) => e.kind,
              'kind',
              ConnectPairErrorKind.unexpected,
            ),
          ),
        );

        // Redirect rejected (followRedirects = false).
        mode = 'redirect';
        await expectLater(
          service.startSession(),
          throwsA(isA<ConnectPairException>()),
        );

        // Expired slot returns ConnectPairExpired.
        mode = 'expired';
        final expiredSession = await service.startSession();
        expect(
          await expiredSession.waitForPayload(),
          isA<ConnectPairExpired>(),
        );

        // Forged ciphertext returns ConnectPairTampered.
        mode = 'forged';
        final forgedSession = await service.startSession();
        expect(
          await forgedSession.waitForPayload(),
          isA<ConnectPairTampered>(),
        );

        // Unexpected payload kind returns ConnectPairTampered.
        mode = 'wrong_kind';
        final wrongKindSession = await service.startSession();
        expect(
          await wrongKindSession.waitForPayload(),
          isA<ConnectPairTampered>(),
        );
      },
    );

    test('cancel aborts an active long-poll immediately', () async {
      final pollStarted = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      unawaited(() async {
        await for (final req in server) {
          if (req.uri.path == '/pair/new') {
            req.response
              ..statusCode = HttpStatus.created
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'code': '123-456',
                  'expiresAt': DateTime.now()
                      .toUtc()
                      .add(const Duration(minutes: 5))
                      .toIso8601String(),
                  'ttlSeconds': 300,
                  'claimToken': validToken,
                  'claimTokenRequired': true,
                }),
              );
            await req.response.close();
          } else if (req.uri.path == '/pair/claim') {
            if (!pollStarted.isCompleted) pollStarted.complete();
            // Intentionally hang until client closes the socket.
          }
        }
      }());

      final baseUri = Uri.parse('http://127.0.0.1:${server.port}');
      final service = ConnectPairService(
        relayFactory: () => HttpConnectPairRelay(baseUri: baseUri),
      );
      final session = await service.startSession();
      final waitFuture = session.waitForPayload();
      await pollStarted.future;

      session.cancel();
      expect(await waitFuture, isA<ConnectPairCancelled>());
      expect(session.isCancelled, isTrue);
    });
  });
}
