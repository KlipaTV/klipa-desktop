import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/network/bounded_http_client.dart';

typedef ArtworkFetch =
    Future<Uint8List> Function(Uri uri, {required bool allowPrivateNetwork});

/// Whether pictures named by a playlist or guide may be downloaded.
///
/// It starts closed and opens when the user plays, imports, refreshes or syncs,
/// so opening the app never causes a request.
class ArtworkAccess extends Notifier<bool> {
  @override
  bool build() => false;

  void open() => state = true;

  void close() => state = false;
}

final artworkAccessProvider = NotifierProvider<ArtworkAccess, bool>(
  ArtworkAccess.new,
);

final artworkLoaderProvider = Provider<ArtworkLoader>(
  (ref) => ArtworkLoader(BoundedHttpClient().getImage),
);

/// Downloads pictures a few at a time and remembers the ones that failed, so a
/// long channel list never floods a host or asks twice for a broken logo.
class ArtworkLoader {
  ArtworkLoader(this._fetch);

  static const maxConcurrent = 6;

  /// Requests beyond this are for rows that scrolled away; the oldest go.
  static const maxWaiting = 48;
  static const maxRemembered = 4096;

  /// Pictures larger than this are not decoded, whatever their file size.
  static const maxSide = 4096;
  static const maxPixels = 16 * 1000 * 1000;

  final ArtworkFetch _fetch;
  final _failed = <Uri>{};
  final _dark = <Uri>{};
  final _waiting = Queue<Completer<void>>();
  var _active = 0;

  bool hasFailed(Uri uri) => _failed.contains(uri);

  void markFailed(Uri uri) {
    if (_failed.length >= maxRemembered) _failed.clear();
    _failed.add(uri);
  }

  /// Whether [uri] is a dark mark on a clear background, which the dark
  /// interface would swallow.
  bool isDarkMark(Uri uri) => _dark.contains(uri);

  void _noteDarkMark(Uri uri) {
    if (_dark.length >= maxRemembered) _dark.clear();
    _dark.add(uri);
  }

  Future<Uint8List> load(Uri uri, {required bool allowPrivateNetwork}) async {
    if (hasFailed(uri)) throw const ImageDownloadException('No picture.');
    if (_active >= maxConcurrent) {
      final turn = Completer<void>();
      // The rows on screen asked last, so they go first.
      _waiting.addFirst(turn);
      if (_waiting.length > maxWaiting) {
        _waiting.removeLast().completeError(
          const ImageDownloadException('No longer needed.'),
        );
      }
      await turn.future;
    } else {
      _active++;
    }
    try {
      final bytes = await _fetch(uri, allowPrivateNetwork: allowPrivateNetwork);
      if (!isSupportedImage(bytes)) {
        throw const ImageDownloadException('Not a supported picture.');
      }
      return bytes;
    } on Object {
      markFailed(uri);
      rethrow;
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  /// PNG, JPEG, WebP and GIF by their first bytes, whatever the server says.
  @visibleForTesting
  static bool isSupportedImage(Uint8List bytes) {
    bool starts(List<int> signature, [int offset = 0]) {
      if (bytes.length < offset + signature.length) return false;
      for (var i = 0; i < signature.length; i++) {
        if (bytes[offset + i] != signature[i]) return false;
      }
      return true;
    }

    return starts(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) ||
        starts(const [0xFF, 0xD8, 0xFF]) ||
        starts(const [0x47, 0x49, 0x46, 0x38]) ||
        (starts(const [0x52, 0x49, 0x46, 0x46]) &&
            starts(const [0x57, 0x45, 0x42, 0x50], 8));
  }
}

/// Whether RGBA [pixels] hold mostly black ink with nothing behind it.
@visibleForTesting
bool isDarkOnClear(ByteData pixels) {
  var clear = 0, dark = 0, bright = 0;
  final count = pixels.lengthInBytes ~/ 4;
  for (var i = 0; i < count; i++) {
    final offset = i * 4;
    final alpha = pixels.getUint8(offset + 3);
    if (alpha < 32) {
      clear++;
      continue;
    }
    if (alpha < 160) continue;
    final light =
        0.2126 * pixels.getUint8(offset) +
        0.7152 * pixels.getUint8(offset + 1) +
        0.0722 * pixels.getUint8(offset + 2);
    if (light < 72) {
      dark++;
    } else if (light > 140) {
      bright++;
    }
  }
  return clear > count * 0.08 && dark > bright * 4 && dark > count * 0.02;
}

/// A picture fetched by an [ArtworkLoader] and decoded no larger than needed.
@immutable
class RemoteArtworkImage extends ImageProvider<RemoteArtworkImage> {
  const RemoteArtworkImage(
    this.uri, {
    required this.loader,
    required this.allowPrivateNetwork,
    required this.decodeWidth,
  });

  final Uri uri;
  final ArtworkLoader loader;
  final bool allowPrivateNetwork;
  final int decodeWidth;

  @override
  Future<RemoteArtworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    RemoteArtworkImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(_load(decode));

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    final Uint8List bytes;
    try {
      bytes = await loader.load(uri, allowPrivateNetwork: allowPrivateNetwork);
    } on Object {
      // Forget the attempt, so a row that scrolls back can ask again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
    try {
      final codec = await decode(
        await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: (width, height) {
          if (width > ArtworkLoader.maxSide ||
              height > ArtworkLoader.maxSide ||
              width * height > ArtworkLoader.maxPixels) {
            throw const ImageDownloadException('The picture is too large.');
          }
          return ui.TargetImageSize(
            width: width > decodeWidth ? decodeWidth : width,
          );
        },
      );
      try {
        // Only the first frame: a list of moving logos would be noise.
        final image = (await codec.getNextFrame()).image;
        if (image.width <= 256) {
          final pixels = await image.toByteData();
          if (pixels != null && isDarkOnClear(pixels)) {
            loader._noteDarkMark(uri);
          }
        }
        return ImageInfo(image: image);
      } finally {
        codec.dispose();
      }
    } on Object {
      loader.markFailed(uri);
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteArtworkImage &&
      other.uri == uri &&
      other.decodeWidth == decodeWidth &&
      other.allowPrivateNetwork == allowPrivateNetwork &&
      identical(other.loader, loader);

  @override
  int get hashCode =>
      Object.hash(uri, decodeWidth, allowPrivateNetwork, loader);
}

/// Gives the widgets below it a loader; without one they never use the network.
class ArtworkScope extends InheritedWidget {
  const ArtworkScope({required this.loader, required super.child, super.key});

  /// Null while pictures may not be downloaded.
  final ArtworkLoader? loader;

  static ArtworkLoader? loaderOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ArtworkScope>()?.loader;

  @override
  bool updateShouldNotify(ArtworkScope oldWidget) =>
      !identical(loader, oldWidget.loader);
}

/// Shows [uri] when it can be downloaded and decoded, and [fallback] otherwise.
class RemoteArtwork extends StatelessWidget {
  const RemoteArtwork({
    required this.uri,
    required this.allowPrivateNetwork,
    required this.width,
    required this.fallback,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.frame,
    super.key,
  });

  final Uri? uri;
  final bool allowPrivateNetwork;

  /// The width the picture takes on screen, in logical pixels.
  final double width;
  final Widget fallback;
  final BoxFit fit;
  final AlignmentGeometry alignment;

  /// Wraps the picture once it is there. The flag says it is a dark mark.
  final Widget Function(Widget picture, bool darkMark)? frame;

  @override
  Widget build(BuildContext context) {
    final loader = ArtworkScope.loaderOf(context);
    final uri = this.uri;
    if (loader == null || uri == null || loader.hasFailed(uri)) return fallback;
    return Image(
      image: RemoteArtworkImage(
        uri,
        loader: loader,
        allowPrivateNetwork: allowPrivateNetwork,
        decodeWidth: (width * MediaQuery.devicePixelRatioOf(context)).ceil(),
      ),
      fit: fit,
      alignment: alignment,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
      gaplessPlayback: true,
      frameBuilder: (_, child, loaded, _) => loaded == null
          ? fallback
          : frame?.call(child, loader.isDarkMark(uri)) ?? child,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
