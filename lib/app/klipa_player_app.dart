import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/library/library_screen.dart';
import 'app_theme.dart';
import 'desktop_l10n.dart';

class KlipaPlayerApp extends ConsumerWidget {
  const KlipaPlayerApp({this.home = const LibraryScreen(), super.key});

  /// The first screen; renders and tests pass one with their own player.
  final Widget home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = DesktopStrings.of(ref);
    return MaterialApp(
      title: 'Klipa Player',
      debugShowCheckedModeBanner: false,
      theme: buildKlipaTheme(),
      locale: Locale(strings.code),
      supportedLocales: [
        for (final option in desktopLocales) Locale(option.code),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => DesktopStringsScope(
        strings: strings,
        child: child ?? const SizedBox.shrink(),
      ),
      home: home,
    );
  }
}
