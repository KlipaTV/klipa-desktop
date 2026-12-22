import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../app/brand_mark.dart';
import '../../app/desktop_l10n.dart';
import 'library_menus.dart';

/// The first screen: what Klipa is and every way to bring channels in.
class Onboarding extends StatelessWidget {
  const Onboarding({
    required this.actions,
    required this.recoveryRequired,
    required this.onReset,
    super.key,
  });

  final LibraryActions actions;
  final bool recoveryRequired;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final strings = context.strings;
    return Stack(
      children: [
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 56, 24, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: BrandMark(size: 48)),
                  const SizedBox(height: 18),
                  Text(
                    strings.onboardingTitle,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                  const SizedBox(height: 8),
                  Text(strings.onboardingSubtitle, textAlign: TextAlign.center),
                  if (recoveryRequired) ...[
                    const SizedBox(height: 16),
                    Center(
                      child: OutlinedButton(
                        key: const Key('recover-reset-app-data'),
                        onPressed: onReset,
                        child: Text(strings.tr('Reset app data')),
                      ),
                    ),
                  ],
                  const SizedBox(height: 26),
                  _OptionGroup(
                    children: [
                      _Option(
                        key: const Key('add-xtream-login'),
                        icon: Icons.person_outline_rounded,
                        title: strings.account,
                        subtitle: strings.accountHint,
                        onTap: actions.useXtreamLogin,
                      ),
                      _Option(
                        key: const Key('add-playlist-url'),
                        icon: Icons.link_rounded,
                        title: strings.m3uUrl,
                        subtitle: strings.m3uUrlHint,
                        onTap: actions.addPlaylistUrl,
                        trailing: QuietIconButton(
                          key: const Key('paste-playlist-url'),
                          icon: Icons.content_paste_rounded,
                          tooltip: strings.paste,
                          onPressed: actions.pastePlaylistUrl,
                        ),
                      ),
                      _Option(
                        key: const Key('open-local-playlist'),
                        icon: Icons.description_outlined,
                        title: strings.file,
                        subtitle: strings.fileHint,
                        onTap: actions.openLocalPlaylist,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _OptionGroup(
                    children: [
                      _Option(
                        key: const Key('receive-from-phone'),
                        icon: Icons.phonelink_rounded,
                        title: strings.receiveFromPhone,
                        subtitle: strings.receiveFromPhoneHint,
                        onTap: actions.receiveFromPhone,
                      ),
                      _Option(
                        key: const Key('open-klipa-connect-onboarding'),
                        icon: Icons.sync_rounded,
                        title: 'Klipa Connect',
                        subtitle: strings.connectHint,
                        onTap: actions.openConnect,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _OptionGroup(
                    children: [
                      _Option(
                        key: const Key('onboarding-public-channels'),
                        icon: Icons.public_rounded,
                        title: strings.publicChannels,
                        subtitle: strings.publicChannelsPrompt,
                        onTap: actions.openPublicChannels,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(
                    strings.privacyFooter,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
        const PositionedDirectional(top: 12, end: 16, child: LanguageMenu()),
      ],
    );
  }
}

/// Rows that belong together, split by hairlines.
class _OptionGroup extends StatelessWidget {
  const _OptionGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: KlipaColors.inkRaised,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(KlipaRadius.card),
      side: const BorderSide(color: KlipaColors.border),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0) const Divider(indent: 52),
          child,
        ],
      ],
    ),
  );
}

class _Option extends StatelessWidget {
  const _Option({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    hoverColor: KlipaColors.inkSurface,
    child: Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 11, 12, 11),
      child: Row(
        children: [
          Icon(icon, size: 20, color: KlipaColors.foregroundMuted),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 1),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 10),
          trailing ??
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: KlipaColors.foregroundDim,
              ),
        ],
      ),
    ),
  );
}
