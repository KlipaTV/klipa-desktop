import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_theme.dart';
import '../../app/desktop_l10n.dart';
import '../../core/app_version.dart';
import 'library_controller.dart';
import 'source_dialogs.dart';

/// Everything the library can be asked to do from a button or a menu. The
/// callbacks are null while an operation runs.
class LibraryActions {
  LibraryActions({
    required BuildContext context,
    required LibraryController controller,
    required bool enabled,
    required VoidCallback onOpenConnect,
    required VoidCallback onReset,
  }) : openLocalPlaylist = enabled
           ? (() => unawaited(showLocalPlaylistWarning(context, controller)))
           : null,
       addPlaylistUrl = enabled
           ? (() => unawaited(showUrlDialog(context, controller)))
           : null,
       pastePlaylistUrl = enabled
           ? (() => unawaited(pasteAndShowUrlDialog(context, controller)))
           : null,
       useXtreamLogin = enabled
           ? (() => unawaited(showXtreamDialog(context, controller)))
           : null,
       receiveFromPhone = enabled
           ? (() => unawaited(showSourceTransferDialog(context, controller)))
           : null,
       openPublicChannels = enabled
           ? (() => unawaited(showPublicChannelsImport(context, controller)))
           : null,
       openConnect = enabled ? onOpenConnect : null,
       resetAppData = enabled ? onReset : null;

  final VoidCallback? openLocalPlaylist;
  final VoidCallback? addPlaylistUrl;
  final VoidCallback? pastePlaylistUrl;
  final VoidCallback? useXtreamLogin;
  final VoidCallback? receiveFromPhone;
  final VoidCallback? openPublicChannels;
  final VoidCallback? openConnect;
  final VoidCallback? resetAppData;
}

/// The ways to add a list, named, behind one button.
class AddSourceMenu extends StatelessWidget {
  const AddSourceMenu({required this.actions, super.key});

  final LibraryActions actions;

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    return _IconMenu(
      buttonKey: const Key('add-source-menu'),
      icon: Icons.add_rounded,
      tooltip: strings.tr('Add playlist'),
      children: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.person_outline_rounded),
          onPressed: actions.useXtreamLogin,
          child: Text(strings.tr('Xtream login')),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.link_rounded),
          onPressed: actions.addPlaylistUrl,
          child: Text(strings.m3uUrl),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.description_outlined),
          onPressed: actions.openLocalPlaylist,
          child: Text(strings.file),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.phonelink_rounded),
          onPressed: actions.receiveFromPhone,
          child: Text(strings.receiveFromPhone),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.public_rounded),
          onPressed: actions.openPublicChannels,
          child: Text(strings.publicChannels),
        ),
      ],
    );
  }
}

/// Language, the phone and TV app, the reset and the version.
class MoreMenu extends ConsumerWidget {
  const MoreMenu({required this.actions, super.key});

  final LibraryActions actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.strings;
    return _IconMenu(
      buttonKey: const Key('more-menu'),
      icon: Icons.more_horiz_rounded,
      tooltip: strings.tr('More'),
      children: [
        SubmenuButton(
          leadingIcon: const Icon(Icons.language_rounded),
          menuChildren: _languageItems(ref),
          child: Text(strings.language),
        ),
        MenuItemButton(
          key: const Key('open-klipa-website'),
          leadingIcon: const Icon(Icons.phone_android_rounded),
          onPressed: () => unawaited(_openKlipaWebsite(context)),
          child: Text(strings.klipaOnPhoneTv),
        ),
        const Divider(height: 13),
        MenuItemButton(
          leadingIcon: const Icon(Icons.delete_outline_rounded),
          onPressed: actions.resetAppData,
          child: Text(strings.tr('Reset app data')),
        ),
        const Divider(height: 13),
        const MenuItemButton(child: Text('Klipa Player $klipaPlayerVersion')),
      ],
    );
  }
}

/// The language picker of the first screen, which has no More menu.
class LanguageMenu extends ConsumerWidget {
  const LanguageMenu({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final code = context.strings.code;
    final current = desktopLocales.firstWhere(
      (option) => option.code == code,
      orElse: () => desktopLocales.first,
    );
    return MenuAnchor(
      menuChildren: _languageItems(ref),
      builder: (context, menu, _) => TextButton.icon(
        key: const Key('language-menu-onboarding'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        style: TextButton.styleFrom(
          foregroundColor: KlipaColors.foregroundMuted,
        ),
        icon: const Icon(Icons.language_rounded, size: 18),
        label: Text(current.nativeName),
      ),
    );
  }
}

List<Widget> _languageItems(WidgetRef ref) {
  final current = ref.watch(desktopLocaleProvider);
  return [
    for (final option in desktopLocales)
      MenuItemButton(
        key: Key('language-${option.code}'),
        leadingIcon: Icon(
          Icons.check_rounded,
          color: option.code == current
              ? KlipaColors.foreground
              : Colors.transparent,
        ),
        onPressed: () => ref
            .read(libraryControllerProvider.notifier)
            .chooseLanguage(option.code),
        child: Text(option.nativeName),
      ),
  ];
}

class _IconMenu extends StatelessWidget {
  const _IconMenu({
    required this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.children,
  });

  final Key buttonKey;
  final IconData icon;
  final String tooltip;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: children,
    builder: (context, menu, _) => QuietIconButton(
      key: buttonKey,
      icon: icon,
      tooltip: tooltip,
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
  );
}

/// The one size and colour of the small buttons around the lists.
class QuietIconButton extends StatelessWidget {
  const QuietIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    isSelected: selected,
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.standard,
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const Size.square(32),
      maximumSize: const Size.square(32),
      foregroundColor: selected
          ? KlipaColors.foreground
          : KlipaColors.foregroundMuted,
      backgroundColor: selected ? KlipaColors.inkHover : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KlipaRadius.chip),
      ),
    ),
    icon: Icon(icon, size: 19),
  );
}

Future<void> _openKlipaWebsite(BuildContext context) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final failure = context.tr('Could not open klipa.tv.');
  var opened = false;
  try {
    opened = await launchUrl(
      Uri.parse('https://klipa.tv'),
      mode: LaunchMode.externalApplication,
    );
  } on Object {
    // A computer without a browser integration gets the same notice.
  }
  if (!opened) messenger?.showSnackBar(SnackBar(content: Text(failure)));
}
