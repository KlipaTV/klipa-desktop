import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/app/channel_logo.dart';
import 'package:klipa_player_windows/app/remote_artwork.dart';
import 'package:klipa_player_windows/core/network/bounded_http_client.dart';
import 'package:klipa_player_windows/domain/channel.dart';

/// One red pixel.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx'
  '0gAAAABJRU5ErkJggg==',
);

Uri _uri(int index) => Uri.parse('https://logos.example/$index.png');

void main() {
  group('ArtworkLoader', () {
    test('runs a few downloads at a time and drops rows long gone', () async {
      final gates = <Uri, Completer<Uint8List>>{};
      final loader = ArtworkLoader((uri, {required allowPrivateNetwork}) {
        return (gates[uri] = Completer()).future;
      });
      const asked = ArtworkLoader.maxConcurrent + ArtworkLoader.maxWaiting + 1;
      final results = <int, Object>{};
      for (var i = 0; i < asked; i++) {
        unawaited(
          loader
              .load(_uri(i), allowPrivateNetwork: false)
              .then<void>(
                (bytes) => results[i] = bytes,
                onError: (Object error) => results[i] = error,
              ),
        );
      }
      await pumpEventQueue();

      expect(gates, hasLength(ArtworkLoader.maxConcurrent));
      // The one that waited longest makes room, and may be asked for again.
      expect(results.keys, [ArtworkLoader.maxConcurrent]);
      expect(loader.hasFailed(_uri(ArtworkLoader.maxConcurrent)), isFalse);

      // The newest request goes next.
      gates[_uri(0)]!.complete(_png);
      await pumpEventQueue();
      expect(results[0], _png);
      expect(gates.keys.last, _uri(asked - 1));
      expect(gates, hasLength(ArtworkLoader.maxConcurrent + 1));
    });

    test('asks only once for a picture that failed', () async {
      var requests = 0;
      final loader = ArtworkLoader((uri, {required allowPrivateNetwork}) async {
        requests++;
        return Uint8List.fromList(utf8.encode('<svg></svg>'));
      });

      for (var i = 0; i < 2; i++) {
        await expectLater(
          loader.load(_uri(1), allowPrivateNetwork: false),
          throwsA(isA<ImageDownloadException>()),
        );
      }
      expect(requests, 1);
    });

    test('recognizes pictures by their first bytes', () {
      bool supported(List<int> bytes) =>
          ArtworkLoader.isSupportedImage(Uint8List.fromList(bytes));

      expect(supported(_png), isTrue);
      expect(supported([0xFF, 0xD8, 0xFF, 0xE0]), isTrue);
      expect(supported(ascii.encode('GIF89a')), isTrue);
      expect(supported(ascii.encode('RIFF....WEBP')), isTrue);
      expect(supported(ascii.encode('RIFF....WAVE')), isFalse);
      expect(supported(ascii.encode('<html>')), isFalse);
      expect(supported(const []), isFalse);
    });
  });

  group('isDarkOnClear', () {
    ByteData pixels(List<(int, List<int>)> runs) => ByteData.sublistView(
      Uint8List.fromList([
        for (final (count, rgba) in runs)
          for (var i = 0; i < count; i++) ...rgba,
      ]),
    );
    const clear = [0, 0, 0, 0];
    const black = [10, 10, 10, 255];
    const white = [250, 250, 250, 255];

    test('is true only for dark ink with nothing behind it', () {
      expect(isDarkOnClear(pixels([(70, clear), (30, black)])), isTrue);
      expect(isDarkOnClear(pixels([(70, clear), (30, white)])), isFalse);
      expect(isDarkOnClear(pixels([(70, white), (30, black)])), isFalse);
      expect(
        isDarkOnClear(pixels([(60, clear), (20, black), (20, white)])),
        isFalse,
      );
      expect(isDarkOnClear(pixels([(100, clear)])), isFalse);
    });
  });

  group('ChannelLogo', () {
    final channel = Channel(
      id: 'one',
      name: 'World Report',
      streamUri: Uri.parse('https://stream.example/one'),
      sourceId: 'source',
      allowsPrivateNetwork: false,
      logoUri: _uri(1),
    );
    Widget logo(ArtworkLoader? loader) => MaterialApp(
      home: ArtworkScope(
        loader: loader,
        child: Center(child: ChannelLogo(channel: channel, size: 36)),
      ),
    );

    testWidgets('shows initials and asks for nothing without a loader', (
      tester,
    ) async {
      await tester.pumpWidget(logo(null));
      expect(find.text('WR'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('replaces the initials once the picture arrives', (
      tester,
    ) async {
      final requested = <Uri>[];
      final loader = ArtworkLoader((uri, {required allowPrivateNetwork}) async {
        requested.add(uri);
        return _png;
      });
      await tester.pumpWidget(logo(loader));
      expect(find.text('WR'), findsOneWidget);

      for (var i = 0; i < 20 && find.text('WR').evaluate().isNotEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(requested, [_uri(1)]);
      expect(find.text('WR'), findsNothing);
    });

    test('takes the initials from letters and digits of any script', () {
      expect(channelInitials('World Report'), 'WR');
      expect(channelInitials('  [ES] Kanal 24 '), 'EK');
      expect(channelInitials('Zuzenean'), 'ZU');
      expect(channelInitials('Ñu'), 'ÑU');
      expect(channelInitials('***'), 'TV');
    });
  });
}
