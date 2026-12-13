import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/library/library_screen.dart';
import 'app_theme.dart';
import 'desktop_l10n.dart';

class KlipaPlayerApp extends ConsumerWidget {
  const KlipaPlayerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = DesktopStrings.of(ref);
    return MaterialApp(
      title: 'Klipa Player',
      debugShowCheckedModeBanner: false,
      theme: buildKlipaTheme(),
      builder: (context, child) => Directionality(
        textDirection: l10n.isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const LibraryScreen(),
    );
  }
}
