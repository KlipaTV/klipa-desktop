import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/data/connect_crypto.dart';

void main() {
  group('ConnectCrypto', () {
    test(
      'derives deterministic HKDF subkeys and Crockford recovery code',
      () async {
        for (final master in [
          Uint8List.fromList(List<int>.generate(32, (i) => i)),
          Uint8List(32),
          Uint8List(32)..fillRange(0, 32, 0xFF),
          Uint8List.fromList(
            List<int>.generate(32, (i) => i.isEven ? 0xAA : 0x55),
          ),
        ]) {
          final keys = await ConnectCrypto.deriveKeys(master);
          addTearDown(keys.dispose);

          expect(keys.householdId.length, 32);
          expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(keys.householdId), isTrue);
          expect(keys.authToken.length, 43);
          expect(
            RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(keys.authToken),
            isTrue,
          );
          expect(keys.encryptionKeyBytes.length, 32);

          final code = keys.recoveryCode;
          expect(code.split('-'), hasLength(13));
          expect(code.replaceAll('-', '').length, 52);
          expect(ConnectCrypto.decodeRecoveryCode(code), equals(master));

          final messy = code
              .toLowerCase()
              .replaceAll('-', ' ')
              .replaceAll('0', 'o')
              .replaceAll('1', 'l');
          expect(ConnectCrypto.decodeRecoveryCode(messy), equals(master));

          final qr = keys.qrUri;
          expect(qr, startsWith('klipa-connect:v1:'));
          expect(ConnectCrypto.decodeQrUri(qr), equals(master));

          final fromQr = await ConnectCrypto.fromUserInput(qr);
          addTearDown(fromQr.dispose);
          expect(fromQr.householdId, keys.householdId);
          expect(fromQr.authToken, keys.authToken);
          expect(fromQr.encryptionKeyBytes, equals(keys.encryptionKeyBytes));
        }
      },
    );

    test('rejects malformed recovery codes and QR URIs', () {
      expect(
        () => ConnectCrypto.decodeRecoveryCode('SHORT'),
        throwsA(
          isA<ConnectCryptoException>().having(
            (e) => e.error,
            'error',
            ConnectCryptoError.invalidRecoveryCode,
          ),
        ),
      );
      final badPadding = '${'0' * 51}Z';
      expect(
        () => ConnectCrypto.decodeRecoveryCode(badPadding),
        throwsA(
          isA<ConnectCryptoException>().having(
            (e) => e.error,
            'error',
            ConnectCryptoError.invalidRecoveryCode,
          ),
        ),
      );
      expect(
        () => ConnectCrypto.decodeQrUri('https://example.invalid/not-qr'),
        throwsA(
          isA<ConnectCryptoException>().having(
            (e) => e.error,
            'error',
            ConnectCryptoError.invalidQrUri,
          ),
        ),
      );
      expect(
        () => ConnectCrypto.decodeQrUri('klipa-connect:v1:AAAA'),
        throwsA(
          isA<ConnectCryptoException>().having(
            (e) => e.error,
            'error',
            ConnectCryptoError.invalidQrUri,
          ),
        ),
      );
    });

    test(
      'seals and opens KLC1 envelopes with version-bound remote and local-base AAD',
      () async {
        final keys = await ConnectCrypto.generate(random: Random(7));
        final otherKeys = await ConnectCrypto.generate(random: Random(99));
        addTearDown(keys.dispose);
        addTearDown(otherKeys.dispose);

        final payload = <String, Object?>{
          'contentVersion': 1,
          'library': {
            'sources': [
              {'id': 'src-1', 'name': 'Synthetic News'},
            ],
            'channels': <Object?>[],
          },
        };

        final sealed = await ConnectCrypto.sealRemote(
          payload,
          keys: keys,
          version: 3,
          random: Random(11),
        );
        expect(utf8.decode(sealed.sublist(0, 4)), 'KLC1');
        expect(
          await ConnectCrypto.openRemote(sealed, keys: keys, version: 3),
          equals(payload),
        );

        await expectLater(
          ConnectCrypto.openRemote(sealed, keys: keys, version: 4),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );
        await expectLater(
          ConnectCrypto.openRemote(sealed, keys: otherKeys, version: 3),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );
        await expectLater(
          ConnectCrypto.openLocalBase(sealed, keys: keys, version: 3),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );

        final localBase = await ConnectCrypto.sealLocalBase(
          payload,
          keys: keys,
          version: 3,
        );
        expect(
          await ConnectCrypto.openLocalBase(localBase, keys: keys, version: 3),
          equals(payload),
        );
        // Version mismatch on local base fails authentication.
        await expectLater(
          ConnectCrypto.openLocalBase(localBase, keys: keys, version: 4),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );
        await expectLater(
          ConnectCrypto.openRemote(localBase, keys: keys, version: 3),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );

        final tampered = Uint8List.fromList(sealed);
        tampered[tampered.length - 1] ^= 0xFF;
        await expectLater(
          ConnectCrypto.openRemote(tampered, keys: keys, version: 3),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.authenticationFailed,
            ),
          ),
        );
      },
    );

    test(
      'enforces plaintext size ceiling before upload and during streaming gunzip',
      () async {
        final keys = await ConnectCrypto.generate(random: Random(42));
        addTearDown(keys.dispose);

        final huge = <String, Object?>{
          'contentVersion': 1,
          'pad': 'A' * (256 * 1024),
        };
        // Pre-seal plaintext guard rejects unreadable compressible snapshots.
        await expectLater(
          ConnectCrypto.sealRemote(
            huge,
            keys: keys,
            version: 1,
            maxPlaintextBytes: 4096,
          ),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.decompressedTooLarge,
            ),
          ),
        );

        // Streaming decompression guard blocks gzip bombs on open.
        final sealed = await ConnectCrypto.sealRemote(
          huge,
          keys: keys,
          version: 1,
        );
        expect(sealed.length, lessThan(4096));
        await expectLater(
          ConnectCrypto.openRemote(
            sealed,
            keys: keys,
            version: 1,
            maxBytes: 4096,
          ),
          throwsA(
            isA<ConnectCryptoException>().having(
              (e) => e.error,
              'error',
              ConnectCryptoError.decompressedTooLarge,
            ),
          ),
        );
      },
    );
  });
}
