import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_theme.dart';
import '../../app/desktop_l10n.dart';
import '../../core/smart_paste.dart';
import '../../domain/channel.dart';
import '../../domain/channel_schedule.dart';
import '../../domain/library_source.dart';
import '../../domain/playlist_source.dart';
import '../player/player_pane.dart';
import 'connect_controller.dart';
import 'connect_dialog.dart';
import 'library_controller.dart';
import 'library_state.dart';
import 'public_channels_dialog.dart';
import 'source_transfer_dialog.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _searchFocus = FocusNode(debugLabel: 'channel-search');
  final _playerController = PlayerPaneController();
  var _fullscreen = false;
  var _sidebarHidden = false;

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryControllerProvider);
    final connectState = ref.watch(connectControllerProvider);
    final controller = ref.read(libraryControllerProvider.notifier);
    final actions = _LibraryActions(
      context: context,
      controller: controller,
      enabled: !state.isImporting && !connectState.isBusy,
      onOpenConnect: () => unawaited(
        _showConnectDialog(context, onStopPlayback: _playerController.stop),
      ),
      onReset: () => _confirmAndReset(controller),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () {
          if (state.isImporting || state.isResetting) return;
          unawaited(_showLocalPlaylistWarning(context, controller));
        },
        const SingleActivator(
          LogicalKeyboardKey.keyO,
          control: true,
          shift: true,
        ): () {
          if (state.isImporting || state.isResetting) return;
          unawaited(_showUrlDialog(context, controller));
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () {
          unawaited(controller.refreshActiveSource());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Stack(
            children: [
              if (state.isLoading)
                const _DesktopLoadingSkeleton(key: Key('library-loading'))
              else if (state.channels.isEmpty)
                _Onboarding(
                  actions: actions,
                  recoveryRequired: state.recoveryRequired,
                  onReset: () => _confirmAndReset(controller),
                )
              else
                _DesktopLibrary(
                  state: state,
                  connectState: connectState,
                  controller: controller,
                  actions: actions,
                  searchFocus: _searchFocus,
                  playerController: _playerController,
                  onRenameSource: (source) => _renameSource(source, controller),
                  onRefreshSource: (source) =>
                      unawaited(controller.refreshSource(source.id)),
                  onDeleteSource: (source) => _deleteSource(source, controller),
                  fullscreen: _fullscreen,
                  sidebarHidden: _sidebarHidden,
                  onToggleSidebar: () {
                    if (mounted) {
                      setState(() => _sidebarHidden = !_sidebarHidden);
                    }
                  },
                  onFullscreenChanged: (fullscreen) {
                    if (mounted) setState(() => _fullscreen = fullscreen);
                  },
                  onSyncNow: () => unawaited(
                    ref.read(connectControllerProvider.notifier).syncNow(),
                  ),
                ),
              if (state.isImporting || state.isResetting)
                Positioned.fill(
                  child: AbsorbPointer(
                    child: _OperationOverlay(
                      message: state.isResetting
                          ? 'Resetting app data…'
                          : state.operationMessage ?? 'Working…',
                    ),
                  ),
                ),
              if (state.message != null || state.error != null)
                Positioned(
                  left: _fullscreen ? 16 : 88,
                  right: 16,
                  bottom: 16,
                  child: _Notice(
                    message: state.error ?? state.message!,
                    isError: state.error != null,
                    onDismiss: controller.dismissNotices,
                    actionLabel: state.recoveryRequired
                        ? 'Reset app data'
                        : null,
                    onAction: state.recoveryRequired
                        ? () => _confirmAndReset(controller)
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndReset(LibraryController controller) async {
    final confirmed = await _showResetDialog(context);
    if (confirmed != true || !mounted) return;
    await _playerController.stop();
    if (!mounted) return;
    await controller.resetLibrary();
  }

  Future<void> _renameSource(
    LibrarySource source,
    LibraryController controller,
  ) async {
    final name = await _showRenameSourceDialog(context, source);
    if (name == null || !mounted) return;
    await controller.renameSource(source.id, name);
  }

  Future<void> _deleteSource(
    LibrarySource source,
    LibraryController controller,
  ) async {
    final confirmed = await _showDeleteSourceDialog(context, source);
    if (confirmed != true || !mounted) return;
    final state = ref.read(libraryControllerProvider);
    if (state.selectedChannel?.sourceId == source.id) {
      await _playerController.stop();
    }
    if (!mounted) return;
    await controller.deleteSource(source.id);
  }
}

class _Onboarding extends ConsumerWidget {
  const _Onboarding({
    required this.actions,
    required this.recoveryRequired,
    required this.onReset,
  });

  final _LibraryActions actions;
  final bool recoveryRequired;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = DesktopStrings.of(ref);
    final importCards = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _OnboardingOptionCard(
          key: const Key('add-xtream-login'),
          icon: Icons.person_rounded,
          accent: true,
          title: l10n.account,
          subtitle: l10n.accountHint,
          onTap: actions.useXtreamLogin,
        ),
        const SizedBox(height: 10),
        _OnboardingOptionCard(
          key: const Key('add-playlist-url'),
          icon: Icons.link_rounded,
          title: l10n.m3uUrl,
          subtitle: l10n.m3uUrlHint,
          onTap: actions.addPlaylistUrl,
          trailing: Tooltip(
            message: l10n.paste,
            child: Semantics(
              button: true,
              label: l10n.paste,
              child: Material(
                color: KlipaColors.tallyFill,
                shape: const CircleBorder(),
                child: InkWell(
                  key: const Key('paste-playlist-url'),
                  customBorder: const CircleBorder(),
                  onTap: actions.pastePlaylistUrl,
                  child: const SizedBox.square(
                    dimension: 40,
                    child: Icon(
                      Icons.content_paste_rounded,
                      size: 19,
                      color: KlipaColors.onTally,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        _OnboardingOptionCard(
          key: const Key('open-local-playlist'),
          icon: Icons.description_rounded,
          title: l10n.file,
          subtitle: l10n.fileHint,
          onTap: actions.openLocalPlaylist,
        ),
        const SizedBox(height: 10),
        _OnboardingOptionCard(
          key: const Key('receive-from-phone'),
          icon: Icons.phonelink_rounded,
          title: l10n.receiveFromPhone,
          subtitle: l10n.receiveFromPhoneHint,
          onTap: actions.receiveFromPhone,
        ),
        const SizedBox(height: 18),
        Text(
          l10n.publicChannelsPrompt,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: KlipaColors.foregroundDim,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: OutlinedButton.icon(
            key: const Key('onboarding-public-channels'),
            onPressed: actions.openPublicChannels,
            icon: const Icon(Icons.public_rounded, size: 18),
            label: Text(l10n.publicChannels),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.lock_outline_rounded,
              size: 14,
              color: KlipaColors.foregroundDim,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                l10n.privacyFooter,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: KlipaColors.foregroundDim,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      ],
    );

    final connectFeatureCard = _KlipaConnectFeatureCard(
      key: const Key('open-klipa-connect-onboarding'),
      e2eLabel: l10n.connectE2e,
      subtitle: l10n.connectHint,
      actionLabel: l10n.connectCardAction,
      onTap: actions.openConnect,
    );

    return Stack(
      children: [
        // Subtle warm broadcast top ambient light matching Klipa's On Air studio feel.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.15, -1.1),
                  radius: 1.15,
                  colors: [
                    KlipaColors.tally.withValues(alpha: 0.11),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(top: 16, right: 20, child: _LanguageMenuButton(ref: ref)),
        LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 880;
            return Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 48 : 24,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide ? 980 : 480),
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              flex: 11,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const _BrandMark(size: 52),
                                  const SizedBox(height: 18),
                                  Text(
                                    l10n.onboardingTitle,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.displaySmall,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    l10n.onboardingSubtitle,
                                    style: const TextStyle(
                                      color: KlipaColors.foregroundDim,
                                      fontSize: 14.5,
                                      height: 1.5,
                                    ),
                                  ),
                                  if (recoveryRequired) ...[
                                    const SizedBox(height: 14),
                                    OutlinedButton.icon(
                                      key: const Key('recover-reset-app-data'),
                                      onPressed: onReset,
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                      ),
                                      label: const Text('Reset app data'),
                                    ),
                                  ],
                                  const SizedBox(height: 24),
                                  connectFeatureCard,
                                ],
                              ),
                            ),
                            const SizedBox(width: 36),
                            Expanded(flex: 10, child: importCards),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Center(child: _BrandMark(size: 48)),
                            const SizedBox(height: 14),
                            Text(
                              l10n.onboardingTitle,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.displaySmall,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              l10n.onboardingSubtitle,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: KlipaColors.foregroundDim,
                                height: 1.45,
                              ),
                            ),
                            if (recoveryRequired) ...[
                              const SizedBox(height: 14),
                              Center(
                                child: OutlinedButton.icon(
                                  key: const Key('recover-reset-app-data'),
                                  onPressed: onReset,
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                  ),
                                  label: const Text('Reset app data'),
                                ),
                              ),
                            ],
                            const SizedBox(height: 18),
                            importCards,
                            const SizedBox(height: 14),
                            connectFeatureCard,
                          ],
                        ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Signature Klipa Connect entry card shared visually across mobile, desktop,
/// TV, and web: obsidian glass surface with a warm tally-orange hairline rim,
/// explicit `E2E` badge, and one-click access to QR or recovery-code pairing
/// without making any network calls at startup.
class _KlipaConnectFeatureCard extends StatelessWidget {
  const _KlipaConnectFeatureCard({
    super.key,
    required this.e2eLabel,
    required this.subtitle,
    required this.actionLabel,
    required this.onTap,
  });

  final String e2eLabel;
  final String subtitle;
  final String actionLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(18),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      hoverColor: KlipaColors.tally.withValues(alpha: 0.07),
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              KlipaColors.tally.withValues(alpha: 0.10),
              KlipaColors.inkRaised,
              KlipaColors.inkRaised,
            ],
            stops: const [0.0, 0.45, 1.0],
          ),
          border: Border.all(color: KlipaColors.tally.withValues(alpha: 0.45)),
          boxShadow: [
            BoxShadow(
              color: KlipaColors.tally.withValues(alpha: 0.12),
              blurRadius: 28,
              spreadRadius: -14,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: KlipaColors.tally.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: KlipaColors.tally.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Icon(
                      Icons.qr_code_2_rounded,
                      size: 22,
                      color: KlipaColors.tally,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Klipa Connect',
                              style: TextStyle(
                                color: KlipaColors.foreground,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: KlipaColors.tally.withValues(
                                  alpha: 0.14,
                                ),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: KlipaColors.tally.withValues(
                                    alpha: 0.4,
                                  ),
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.lock_rounded,
                                    size: 10,
                                    color: KlipaColors.tally,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'E2E',
                                    style: TextStyle(
                                      color: KlipaColors.tally,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          e2eLabel,
                          style: const TextStyle(
                            color: KlipaColors.foregroundDim,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                subtitle,
                style: const TextStyle(
                  color: KlipaColors.foregroundMuted,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: KlipaColors.inkSurface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: KlipaColors.tally.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          actionLabel,
                          style: const TextStyle(
                            color: KlipaColors.foreground,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.arrow_forward_rounded,
                          size: 16,
                          color: KlipaColors.tally,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _OnboardingOptionCard extends StatelessWidget {
  const _OnboardingOptionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.accent = false,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool accent;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Material(
    color: KlipaColors.inkRaised,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(KlipaRadius.card),
      side: const BorderSide(color: KlipaColors.borderStrong),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      hoverColor: KlipaColors.inkHover,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: accent ? KlipaColors.tallySoft : KlipaColors.inkSurface,
                borderRadius: BorderRadius.circular(KlipaRadius.control),
              ),
              child: Icon(
                icon,
                size: 22,
                color: accent ? KlipaColors.tally : KlipaColors.foreground,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: KlipaColors.foreground,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: KlipaColors.foregroundDim,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            trailing ??
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 22,
                  color: KlipaColors.foregroundDim,
                ),
          ],
        ),
      ),
    ),
  );
}

class _DesktopLoadingSkeleton extends StatelessWidget {
  const _DesktopLoadingSkeleton({super.key});

  @override
  Widget build(BuildContext context) => DesktopSkeletonSheen(
    child: Row(
      children: [
        Container(
          width: 72,
          color: KlipaColors.inkRaised,
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: Column(
            children: [
              _skeletonBox(width: 36, height: 36, radius: 10),
              const SizedBox(height: 24),
              for (var i = 0; i < 4; i++) ...[
                _skeletonBox(width: 36, height: 36, radius: 10),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
        Container(
          width: 320,
          decoration: const BoxDecoration(
            color: KlipaColors.ink,
            border: Border(
              left: BorderSide(color: KlipaColors.border),
              right: BorderSide(color: KlipaColors.border),
            ),
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _skeletonBox(width: double.infinity, height: 40, radius: 12),
              const SizedBox(height: 16),
              for (var i = 0; i < 8; i++) ...[
                Row(
                  children: [
                    _skeletonBox(width: 38, height: 38, radius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _skeletonBox(
                            width: i.isEven ? 150 : 120,
                            height: 12,
                            radius: 6,
                          ),
                          const SizedBox(height: 6),
                          _skeletonBox(
                            width: i.isEven ? 96 : 112,
                            height: 9,
                            radius: 5,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
            ],
          ),
        ),
        Expanded(
          child: Center(child: _skeletonBox(width: 180, height: 14, radius: 6)),
        ),
      ],
    ),
  );

  static Widget _skeletonBox({
    required double width,
    required double height,
    required double radius,
  }) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: KlipaColors.inkSurface,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

class _DesktopLibrary extends ConsumerWidget {
  const _DesktopLibrary({
    required this.state,
    required this.connectState,
    required this.controller,
    required this.actions,
    required this.searchFocus,
    required this.playerController,
    required this.onRenameSource,
    required this.onRefreshSource,
    required this.onDeleteSource,
    required this.fullscreen,
    required this.sidebarHidden,
    required this.onToggleSidebar,
    required this.onFullscreenChanged,
    required this.onSyncNow,
  });

  final LibraryState state;
  final ConnectUiState connectState;
  final LibraryController controller;
  final _LibraryActions actions;
  final FocusNode searchFocus;
  final PlayerPaneController playerController;
  final ValueChanged<LibrarySource> onRenameSource;
  final ValueChanged<LibrarySource> onRefreshSource;
  final ValueChanged<LibrarySource> onDeleteSource;
  final bool fullscreen;
  final bool sidebarHidden;
  final VoidCallback onToggleSidebar;
  final ValueChanged<bool> onFullscreenChanged;
  final VoidCallback onSyncNow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = DesktopStrings(ref.watch(desktopLocaleProvider));
    final resume = state.resumeChannel;
    final featured = _buildFeaturedChannels(state, resume);
    return LayoutBuilder(
      builder: (context, constraints) {
        final expandedSources = constraints.maxWidth >= 1100;
        final compact = constraints.maxWidth < 980;
        final showPanels = !fullscreen && !sidebarHidden;
        return ColoredBox(
          color: KlipaColors.ink,
          child: Padding(
            padding: fullscreen ? EdgeInsets.zero : const EdgeInsets.all(8),
            child: Row(
              children: [
                if (showPanels) ...[
                  _ShellPanel(
                    child: _SourceRail(
                      state: state,
                      connectState: connectState,
                      controller: controller,
                      actions: actions,
                      expanded: expandedSources,
                      onRenameSource: onRenameSource,
                      onRefreshSource: onRefreshSource,
                      onDeleteSource: onDeleteSource,
                      onSyncNow: onSyncNow,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _ShellPanel(
                    child: SizedBox(
                      width: compact ? 276 : 332,
                      child: _ChannelBrowser(
                        state: state,
                        controller: controller,
                        searchFocus: searchFocus,
                        showSourceFilter: !expandedSources,
                        onRenameSource: onRenameSource,
                        onRefreshSource: onRefreshSource,
                        onDeleteSource: onDeleteSource,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: _ShellPanel(
                    rounded: !fullscreen,
                    child: PlayerPane(
                      channel: state.selectedChannel,
                      resumeChannel: resume,
                      resumeSchedule: resume == null
                          ? null
                          : state.scheduleFor(resume),
                      featuredChannels: featured,
                      onSelectChannel: controller.select,
                      strings: s,
                      onResume: resume == null
                          ? null
                          : () => controller.select(resume),
                      controller: playerController,
                      onFullscreenChanged: onFullscreenChanged,
                      sidebarHidden: sidebarHidden,
                      onToggleSidebar: onToggleSidebar,
                      onPreviousChannel: () => controller.selectAdjacent(-1),
                      onNextChannel: () => controller.selectAdjacent(1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static List<FeaturedChannelItem> _buildFeaturedChannels(
    LibraryState state,
    Channel? resume,
  ) {
    if (state.channels.length < 4 && state.favoriteChannels.length < 2) {
      return const [];
    }
    final picked = <FeaturedChannelItem>[];
    final seen = <String>{};
    bool isResume(Channel ch) =>
        resume != null && ch.sourceId == resume.sourceId && ch.id == resume.id;

    void consider(Channel ch) {
      if (picked.length >= 6 || isResume(ch)) return;
      final key = '${ch.sourceId}\x00${ch.id}';
      if (!seen.add(key)) return;
      picked.add((channel: ch, schedule: state.scheduleFor(ch)));
    }

    for (final ch in state.visibleChannels) {
      if (state.isFavorite(ch)) consider(ch);
    }
    for (final ch in state.visibleChannels) {
      consider(ch);
    }
    return picked;
  }
}

/// Elevated rounded panel surface giving the desktop shell calm spatial
/// separation without harsh full-height grid dividers.
class _ShellPanel extends StatelessWidget {
  const _ShellPanel({required this.child, this.rounded = true});

  final Widget child;
  final bool rounded;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: KlipaColors.inkRaised,
      borderRadius: rounded ? BorderRadius.circular(14) : BorderRadius.zero,
      border: rounded ? Border.all(color: KlipaColors.border) : null,
    ),
    child: ClipRRect(
      borderRadius: rounded ? BorderRadius.circular(13) : BorderRadius.zero,
      child: child,
    ),
  );
}

class _SourceRail extends ConsumerWidget {
  const _SourceRail({
    required this.state,
    required this.connectState,
    required this.controller,
    required this.actions,
    required this.expanded,
    required this.onRenameSource,
    required this.onRefreshSource,
    required this.onDeleteSource,
    required this.onSyncNow,
  });

  final LibraryState state;
  final ConnectUiState connectState;
  final LibraryController controller;
  final _LibraryActions actions;
  final bool expanded;
  final ValueChanged<LibrarySource> onRenameSource;
  final ValueChanged<LibrarySource> onRefreshSource;
  final ValueChanged<LibrarySource> onDeleteSource;
  final VoidCallback onSyncNow;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    width: expanded ? 236 : 72,
    color: KlipaColors.inkRaised,
    child: expanded ? _expanded(context, ref) : _compact(context, ref),
  );

  Widget _expanded(BuildContext context, WidgetRef ref) {
    final l10n = DesktopStrings.of(ref);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 10, 14),
          child: Row(
            children: [
              const _BrandMark(size: 34),
              const SizedBox(width: 11),
              const Expanded(
                child: Text(
                  'Klipa Player',
                  maxLines: 1,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
              _LanguageMenuButton(ref: ref, compact: true),
            ],
          ),
        ),
        const Divider(height: 1),
        const SizedBox(height: 10),
        _SourceListTile(
          key: const Key('source-all'),
          name: l10n.allChannels,
          count: state.channels.length,
          selected: state.selectedSourceId == null,
          icon: Icons.live_tv_rounded,
          onPressed: () => controller.filterSource(null),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 12, 7),
          child: Text(
            l10n.sourcesHeading,
            style: const TextStyle(
              color: KlipaColors.foregroundDim,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 1,
            ),
          ),
        ),
        Expanded(child: _sourceList()),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
          child: _ConnectRailRow(
            key: const Key('open-klipa-connect-expanded'),
            connectState: connectState,
            onTap: actions.openConnect,
            onSyncNow: connectState.isConnected && !connectState.isBusy
                ? onSyncNow
                : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _SmallRailButton(
                tooltip: 'Add local playlist',
                icon: Icons.playlist_add_rounded,
                onPressed: actions.openLocalPlaylist,
              ),
              _SmallRailButton(
                tooltip: 'Add playlist URL',
                icon: Icons.add_link_rounded,
                onPressed: actions.addPlaylistUrl,
              ),
              _SmallRailButton(
                tooltip: 'Use Xtream login',
                icon: Icons.key_rounded,
                onPressed: actions.useXtreamLogin,
              ),
              _SmallRailButton(
                tooltip: l10n.receiveFromPhone,
                icon: Icons.phonelink_rounded,
                onPressed: actions.receiveFromPhone,
              ),
              _SmallRailButton(
                tooltip: 'Reset app data',
                icon: Icons.delete_outline_rounded,
                onPressed: actions.resetAppData,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 1, 8, 8),
          child: _FooterLink(
            key: const Key('open-klipa-website-expanded'),
            tooltip: 'Open klipa.tv in your browser',
            icon: Icons.phone_android_rounded,
            label: l10n.klipaOnPhoneTv,
            onTap: () => _openKlipaPage(context, _klipaWebsite),
          ),
        ),
      ],
    );
  }

  Widget _compact(BuildContext context, WidgetRef ref) {
    final s = DesktopStrings(ref.watch(desktopLocaleProvider));
    return Column(
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 18),
          child: _BrandMark(size: 34),
        ),
        const Divider(height: 1),
        const SizedBox(height: 10),
        _RailButton(
          tooltip: s.liveTv,
          icon: Icons.live_tv_rounded,
          selected: true,
        ),
        const Spacer(),
        _RailButton(
          tooltip: 'Add local playlist',
          icon: Icons.playlist_add_rounded,
          onPressed: actions.openLocalPlaylist,
        ),
        _RailButton(
          tooltip: 'Add playlist URL',
          icon: Icons.add_link_rounded,
          onPressed: actions.addPlaylistUrl,
        ),
        _RailButton(
          tooltip: 'Use Xtream login',
          icon: Icons.key_rounded,
          onPressed: actions.useXtreamLogin,
        ),
        _RailButton(
          tooltip: 'Receive from phone',
          icon: Icons.phonelink_rounded,
          onPressed: actions.receiveFromPhone,
        ),
        _RailButton(
          key: const Key('open-klipa-connect-compact'),
          tooltip: connectState.isConnected
              ? 'Klipa Connect (v${connectState.lastSyncedVersion})'
              : 'Klipa Connect',
          icon: connectState.isConnected
              ? Icons.cloud_done_rounded
              : Icons.sync_rounded,
          onPressed: actions.openConnect,
        ),
        _LanguageMenuButton(ref: ref, compact: true),
        _RailButton(
          tooltip: 'Reset app data',
          icon: Icons.delete_outline_rounded,
          onPressed: actions.resetAppData,
        ),
        _RailButton(
          key: const Key('open-klipa-website-compact'),
          tooltip: 'Open klipa.tv for phone & TV',
          icon: Icons.phone_android_rounded,
          onPressed: () => _openKlipaPage(context, _klipaWebsite),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _sourceList() {
    final channelCounts = <String, int>{};
    for (final channel in state.channels) {
      channelCounts[channel.sourceId] =
          (channelCounts[channel.sourceId] ?? 0) + 1;
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      itemCount: state.sources.length,
      itemBuilder: (context, index) {
        final source = state.sources[index];
        return _SourceListTile(
          key: ValueKey('source-${source.id}'),
          name: source.name,
          count: channelCounts[source.id] ?? 0,
          selected: state.selectedSourceId == source.id,
          icon: _sourceIcon(source.kind),
          onPressed: () => controller.filterSource(source.id),
          menu: _SourceActionsMenu(
            tooltip: 'Manage ${source.name}',
            enabled: !state.isImporting,
            onSelected: (action) => switch (action) {
              _SourceAction.refresh => onRefreshSource(source),
              _SourceAction.rename => onRenameSource(source),
              _SourceAction.delete => onDeleteSource(source),
            },
          ),
        );
      },
    );
  }
}

enum _SourceAction { refresh, rename, delete }

class _LibraryActions {
  _LibraryActions({
    required BuildContext context,
    required LibraryController controller,
    required bool enabled,
    required VoidCallback onOpenConnect,
    required VoidCallback onReset,
  }) : openLocalPlaylist = enabled
           ? (() => unawaited(_showLocalPlaylistWarning(context, controller)))
           : null,
       addPlaylistUrl = enabled
           ? (() => unawaited(_showUrlDialog(context, controller)))
           : null,
       pastePlaylistUrl = enabled
           ? (() => unawaited(_pasteAndShowUrlDialog(context, controller)))
           : null,
       useXtreamLogin = enabled
           ? (() => unawaited(_showXtreamDialog(context, controller)))
           : null,
       receiveFromPhone = enabled
           ? (() => unawaited(_showSourceTransferDialog(context, controller)))
           : null,
       openPublicChannels = enabled
           ? (() => unawaited(_showPublicChannelsImport(context, controller)))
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

class _SourceActionsMenu extends StatelessWidget {
  const _SourceActionsMenu({
    required this.tooltip,
    required this.enabled,
    required this.onSelected,
    super.key,
  });

  final String tooltip;
  final bool enabled;
  final ValueChanged<_SourceAction> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<_SourceAction>(
    tooltip: tooltip,
    enabled: enabled,
    onSelected: onSelected,
    itemBuilder: (context) => const [
      PopupMenuItem(value: _SourceAction.refresh, child: Text('Refresh')),
      PopupMenuItem(value: _SourceAction.rename, child: Text('Rename')),
      PopupMenuDivider(),
      PopupMenuItem(value: _SourceAction.delete, child: Text('Delete')),
    ],
    icon: const Icon(Icons.more_horiz_rounded, size: 18),
  );
}

IconData _sourceIcon(PlaylistSourceKind kind) => switch (kind) {
  PlaylistSourceKind.localFile => Icons.description_outlined,
  PlaylistSourceKind.remoteUrl => Icons.link_rounded,
  PlaylistSourceKind.xtream => Icons.key_rounded,
};

class _SourceListTile extends StatelessWidget {
  const _SourceListTile({
    required this.name,
    required this.count,
    required this.selected,
    required this.icon,
    required this.onPressed,
    this.menu,
    super.key,
  });

  final String name;
  final int count;
  final bool selected;
  final IconData icon;
  final VoidCallback onPressed;
  final Widget? menu;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    child: Material(
      color: selected ? KlipaColors.inkHover : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(7),
        child: SizedBox(
          height: 42,
          child: Row(
            children: [
              const SizedBox(width: 10),
              Icon(
                icon,
                size: 18,
                color: selected
                    ? KlipaColors.foreground
                    : KlipaColors.foregroundDim,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected
                        ? KlipaColors.foreground
                        : KlipaColors.foregroundMuted,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              Text(
                '$count',
                style: const TextStyle(
                  color: KlipaColors.foregroundDim,
                  fontSize: 10,
                ),
              ),
              if (menu case final menu?)
                SizedBox(width: 36, height: 36, child: menu)
              else
                const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Elevated obsidian-glass rail card for Klipa Connect encrypted household sync.
class _ConnectRailRow extends StatelessWidget {
  const _ConnectRailRow({
    super.key,
    required this.connectState,
    required this.onTap,
    this.onSyncNow,
  });

  final ConnectUiState connectState;
  final VoidCallback? onTap;
  final VoidCallback? onSyncNow;

  @override
  Widget build(BuildContext context) {
    final connected = connectState.isConnected;
    return Tooltip(
      message: connected
          ? 'Klipa Connect · Version ${connectState.lastSyncedVersion}'
          : 'Sync encrypted library with Klipa Connect',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                (connected ? KlipaColors.success : KlipaColors.tally)
                    .withValues(alpha: 0.11),
                KlipaColors.inkSurface,
              ],
            ),
            border: Border.all(
              color: (connected ? KlipaColors.success : KlipaColors.tally)
                  .withValues(alpha: 0.34),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: onTap,
                  hoverColor: Colors.white.withValues(alpha: 0.04),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
                    child: Row(
                      children: [
                        Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color:
                                (connected
                                        ? KlipaColors.success
                                        : KlipaColors.tally)
                                    .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Icon(
                            connected
                                ? Icons.cloud_done_rounded
                                : Icons.qr_code_2_rounded,
                            size: 14,
                            color: connected
                                ? KlipaColors.success
                                : KlipaColors.tally,
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  const Flexible(
                                    child: Text(
                                      'Klipa Connect',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: KlipaColors.foreground,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          (connected
                                                  ? KlipaColors.success
                                                  : KlipaColors.tally)
                                              .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      connected
                                          ? 'v${connectState.lastSyncedVersion}'
                                          : 'E2E',
                                      style: TextStyle(
                                        color: connected
                                            ? KlipaColors.success
                                            : KlipaColors.tally,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (!connected)
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 15,
                            color: KlipaColors.foregroundDim,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (onSyncNow case final sync?)
                Tooltip(
                  message: 'Sync now',
                  child: InkWell(
                    key: const Key('rail-sync-now'),
                    onTap: sync,
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(
                        Icons.refresh_rounded,
                        size: 15,
                        color: KlipaColors.foregroundMuted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageMenuButton extends StatelessWidget {
  const _LanguageMenuButton({required this.ref, this.compact = false});

  final WidgetRef ref;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(desktopLocaleProvider);
    final l10n = DesktopStrings.forCode(current);
    return PopupMenuButton<String>(
      key: Key(compact ? 'language-menu-compact' : 'language-menu-onboarding'),
      tooltip: l10n.language,
      initialValue: current,
      onSelected: (code) =>
          ref.read(desktopLocaleProvider.notifier).setLocale(code),
      itemBuilder: (_) => [
        for (final option in desktopLocales)
          PopupMenuItem<String>(
            value: option.code,
            child: Row(
              children: [
                if (option.code == current)
                  const Icon(
                    Icons.check_rounded,
                    size: 16,
                    color: KlipaColors.tally,
                  )
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                Text(option.nativeName),
              ],
            ),
          ),
      ],
      child: compact
          ? const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(
                Icons.language_rounded,
                size: 18,
                color: KlipaColors.foregroundDim,
              ),
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: KlipaColors.inkRaised,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: KlipaColors.borderStrong),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.language_rounded,
                    size: 16,
                    color: KlipaColors.foregroundMuted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    current.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: KlipaColors.foreground,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// A quiet footer row that opens a klipa.tv page in the browser.
class _FooterLink extends StatelessWidget {
  const _FooterLink({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 7),
        child: Row(
          children: [
            Icon(icon, size: 16, color: KlipaColors.foregroundDim),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: KlipaColors.foregroundDim,
                  fontSize: 11,
                ),
              ),
            ),
            const Icon(
              Icons.open_in_new_rounded,
              size: 13,
              color: KlipaColors.foregroundDim,
            ),
          ],
        ),
      ),
    ),
  );
}

class _SmallRailButton extends StatelessWidget {
  const _SmallRailButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: SizedBox(
      width: 44,
      height: 48,
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        padding: EdgeInsets.zero,
      ),
    ),
  );
}

class _LibraryDropdown<T> extends StatelessWidget {
  const _LibraryDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
    super.key,
  });

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: KlipaColors.inkRaised,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: KlipaColors.border),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 11),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          borderRadius: BorderRadius.circular(8),
          dropdownColor: KlipaColors.inkRaised,
          icon: const Icon(Icons.expand_more_rounded, size: 19),
          items: items,
          onChanged: onChanged,
        ),
      ),
    ),
  );
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.tooltip,
    required this.icon,
    this.selected = false,
    this.onPressed,
    super.key,
  });

  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    child: Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onPressed,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(48),
          backgroundColor: selected ? KlipaColors.inkHover : Colors.transparent,
          foregroundColor: selected
              ? KlipaColors.foreground
              : KlipaColors.foregroundDim,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        icon: Icon(icon, size: 21),
      ),
    ),
  );
}

class _ChannelBrowser extends ConsumerStatefulWidget {
  const _ChannelBrowser({
    required this.state,
    required this.controller,
    required this.searchFocus,
    required this.showSourceFilter,
    required this.onRenameSource,
    required this.onRefreshSource,
    required this.onDeleteSource,
  });

  final LibraryState state;
  final LibraryController controller;
  final FocusNode searchFocus;
  final bool showSourceFilter;
  final ValueChanged<LibrarySource> onRenameSource;
  final ValueChanged<LibrarySource> onRefreshSource;
  final ValueChanged<LibrarySource> onDeleteSource;

  @override
  ConsumerState<_ChannelBrowser> createState() => _ChannelBrowserState();
}

class _ChannelBrowserState extends ConsumerState<_ChannelBrowser> {
  static const _tileExtent = 64.0;
  static const _listPadding = 6.0;

  final _scrollController = ScrollController();

  LibraryState get state => widget.state;
  LibraryController get controller => widget.controller;

  @override
  void didUpdateWidget(_ChannelBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selected = widget.state.selectedChannel;
    final previous = oldWidget.state.selectedChannel;
    if (selected != null &&
        (selected.id != previous?.id ||
            selected.sourceId != previous?.sourceId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(selected));
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Scrolls just enough to show [channel], which a viewer may have reached
  /// from the player with the keyboard.
  void _reveal(Channel channel) {
    if (!mounted || !_scrollController.hasClients) return;
    final index = state.visibleChannels.indexWhere(
      (candidate) =>
          candidate.id == channel.id && candidate.sourceId == channel.sourceId,
    );
    if (index < 0) return;
    final position = _scrollController.position;
    final top = _listPadding + index * _tileExtent;
    final bottom = top + _tileExtent;
    final double target;
    if (top < position.pixels) {
      target = top - _listPadding;
    } else if (bottom > position.pixels + position.viewportDimension) {
      target = bottom + _listPadding - position.viewportDimension;
    } else {
      return;
    }
    _scrollController.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final channels = state.visibleChannels;
    final groups = state.availableGroups;
    final filtered =
        state.query.trim().isNotEmpty ||
        state.selectedGroup != null ||
        state.selectedSourceId != null ||
        state.favoritesOnly;
    final managedSource = switch (state.selectedSourceId) {
      final id? => state.sources.where((source) => source.id == id).firstOrNull,
      _ when state.sources.length == 1 => state.sources.single,
      _ => null,
    };
    final s = DesktopStrings(ref.watch(desktopLocaleProvider));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 20, 18, 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  s.liveTv,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              Text(
                filtered
                    ? '${channels.length}/${state.channels.length}'
                    : '${state.channels.length}',
                style: const TextStyle(color: KlipaColors.foregroundDim),
              ),
              const SizedBox(width: 7),
              IconButton(
                key: const Key('favorites-filter'),
                tooltip: state.favoritesOnly
                    ? 'Show all channels'
                    : 'Show favorites only',
                isSelected: state.favoritesOnly,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    controller.setFavoritesOnly(!state.favoritesOnly),
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(36),
                  maximumSize: const Size.square(36),
                  backgroundColor: state.favoritesOnly
                      ? KlipaColors.foreground.withValues(alpha: 0.12)
                      : Colors.transparent,
                  foregroundColor: state.favoritesOnly
                      ? KlipaColors.foreground
                      : KlipaColors.foregroundDim,
                ),
                icon: Icon(
                  state.favoritesOnly
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
        if (widget.showSourceFilter && state.sources.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: _LibraryDropdown<String?>(
                    key: const Key('source-filter'),
                    value: state.selectedSourceId,
                    items: [
                      DropdownMenuItem(value: null, child: Text(s.allSources)),
                      for (final source in state.sources)
                        DropdownMenuItem(
                          value: source.id,
                          child: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: controller.filterSource,
                  ),
                ),
                const SizedBox(width: 6),
                _SourceActionsMenu(
                  key: const Key('compact-source-actions'),
                  tooltip: managedSource == null
                      ? 'Select a source to manage'
                      : 'Manage ${managedSource.name}',
                  enabled: managedSource != null && !state.isImporting,
                  onSelected: (action) {
                    final source = managedSource;
                    if (source == null) return;
                    switch (action) {
                      case _SourceAction.refresh:
                        widget.onRefreshSource(source);
                      case _SourceAction.rename:
                        widget.onRenameSource(source);
                      case _SourceAction.delete:
                        widget.onDeleteSource(source);
                    }
                  },
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: TextField(
            key: const Key('channel-search'),
            focusNode: widget.searchFocus,
            onChanged: controller.search,
            decoration: InputDecoration(
              hintText: s.searchChannels,
              prefixIcon: const Icon(Icons.search_rounded, size: 19),
              isDense: true,
            ),
          ),
        ),
        if (groups.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: _LibraryDropdown<String?>(
              key: const Key('category-filter'),
              value: state.selectedGroup,
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(s.allCategories),
                ),
                for (final group in groups)
                  DropdownMenuItem<String?>(
                    value: group,
                    child: Text(
                      group,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: controller.filterGroup,
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: channels.isEmpty
              ? const Center(child: Text('No matching channels'))
              : ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.symmetric(vertical: _listPadding),
                  itemCount: channels.length,
                  itemExtent: _tileExtent,
                  itemBuilder: (context, index) {
                    final channel = channels[index];
                    return _ChannelTile(
                      channel: channel,
                      schedule: state.scheduleFor(channel),
                      selected:
                          channel.id == state.selectedChannel?.id &&
                          channel.sourceId == state.selectedChannel?.sourceId,
                      favorite: state.isFavorite(channel),
                      onPressed: () => controller.select(channel),
                      onToggleFavorite: () =>
                          unawaited(controller.toggleFavorite(channel)),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _ChannelTile extends StatelessWidget {
  const _ChannelTile({
    required this.channel,
    required this.schedule,
    required this.selected,
    required this.favorite,
    required this.onPressed,
    required this.onToggleFavorite,
  });

  final Channel channel;
  final ChannelSchedule? schedule;
  final bool selected;
  final bool favorite;
  final VoidCallback onPressed;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final current = schedule?.current;
    double? progress;
    if (current != null) {
      final total = current.endUtc.difference(current.startUtc).inSeconds;
      if (total > 0) {
        final elapsed = DateTime.now()
            .toUtc()
            .difference(current.startUtc)
            .inSeconds;
        progress = (elapsed / total).clamp(0.0, 1.0);
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Material(
        color: selected ? KlipaColors.inkSurface : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KlipaRadius.control),
          side: BorderSide(
            color: selected
                ? KlipaColors.tally.withValues(alpha: 0.36)
                : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          hoverColor: KlipaColors.inkHover.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(KlipaRadius.control),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected
                        ? KlipaColors.tally.withValues(alpha: 0.14)
                        : KlipaColors.inkSurface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected
                          ? KlipaColors.tally.withValues(alpha: 0.40)
                          : KlipaColors.border,
                    ),
                  ),
                  child: Text(
                    channel.name.characters.first.toUpperCase(),
                    style: TextStyle(
                      color: selected
                          ? KlipaColors.tally
                          : KlipaColors.foreground,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (selected) ...[
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: KlipaColors.tally,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              channel.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: selected
                                    ? KlipaColors.foreground
                                    : KlipaColors.foregroundMuted,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (current?.title ?? channel.group
                          case final subtitle?) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: KlipaColors.foregroundDim,
                            fontSize: 10.5,
                            letterSpacing: current == null ? 0.4 : 0,
                          ),
                        ),
                      ],
                      if (progress case final fraction?) ...[
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: SizedBox(
                            height: 2.5,
                            child: LinearProgressIndicator(
                              value: fraction,
                              backgroundColor: KlipaColors.border,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                KlipaColors.tally,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Semantics(
                  button: true,
                  toggled: favorite,
                  label: favorite
                      ? 'Remove ${channel.name} from favorites'
                      : 'Add ${channel.name} to favorites',
                  child: IconButton(
                    key: Key('favorite-${channel.sourceId}-${channel.id}'),
                    tooltip: favorite
                        ? 'Remove from favorites'
                        : 'Add to favorites',
                    onPressed: onToggleFavorite,
                    icon: Icon(
                      favorite ? Icons.star_rounded : Icons.star_border_rounded,
                      color: favorite
                          ? KlipaColors.tally
                          : KlipaColors.foregroundDim,
                      size: 19,
                    ),
                  ),
                ),
                if (selected)
                  const Icon(
                    Icons.graphic_eq_rounded,
                    color: KlipaColors.tally,
                    size: 18,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OperationOverlay extends StatelessWidget {
  const _OperationOverlay({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0x78000000),
    child: Center(
      child: Material(
        elevation: 12,
        color: KlipaColors.inkRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KlipaRadius.card),
          side: const BorderSide(color: KlipaColors.borderStrong),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const DesktopTallyLoader(size: 22),
              const SizedBox(width: 14),
              Text(
                message,
                key: const Key('operation-message'),
                style: const TextStyle(
                  color: KlipaColors.foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Notice extends StatefulWidget {
  const _Notice({
    required this.message,
    required this.isError,
    required this.onDismiss,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  State<_Notice> createState() => _NoticeState();
}

class _NoticeState extends State<_Notice> with SingleTickerProviderStateMixin {
  static const _visibleDuration = Duration(seconds: 3);
  late final AnimationController _countdown;

  @override
  void initState() {
    super.initState();
    _countdown = AnimationController(vsync: this, duration: _visibleDuration);
    _countdown.addStatusListener(_onCountdownStatus);
    _syncCountdown();
  }

  void _onCountdownStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) widget.onDismiss();
  }

  @override
  void didUpdateWidget(_Notice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message ||
        oldWidget.isError != widget.isError) {
      _syncCountdown();
    }
  }

  void _syncCountdown() {
    _countdown.stop();
    _countdown.reset();
    if (widget.isError) return;
    unawaited(_countdown.forward());
  }

  @override
  void dispose() {
    _countdown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    elevation: 8,
    color: widget.isError ? const Color(0xFF3B2024) : KlipaColors.inkHover,
    borderRadius: BorderRadius.circular(8),
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Row(
            children: [
              Icon(
                widget.isError
                    ? Icons.error_outline_rounded
                    : Icons.check_circle_outline,
                color: widget.isError
                    ? Theme.of(context).colorScheme.error
                    : KlipaColors.success,
                size: 19,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(widget.message, maxLines: 3)),
              if (widget.actionLabel case final label?)
                TextButton(onPressed: widget.onAction, child: Text(label)),
              IconButton(
                tooltip: 'Dismiss',
                onPressed: widget.onDismiss,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
        if (!widget.isError)
          AnimatedBuilder(
            animation: _countdown,
            builder: (context, _) => LinearProgressIndicator(
              key: const Key('notice-countdown'),
              value: 1 - _countdown.value,
              minHeight: 3,
              color: KlipaColors.foregroundMuted,
              backgroundColor: Colors.transparent,
            ),
          ),
      ],
    ),
  );
}

final _klipaWebsite = Uri.parse('https://klipa.tv');

Future<void> _openKlipaPage(BuildContext context, Uri page) async {
  var opened = false;
  try {
    opened = await launchUrl(page, mode: LaunchMode.externalApplication);
  } on Object {
    // The same user-facing fallback covers missing browser integrations.
  }
  if (!opened && context.mounted) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(const SnackBar(content: Text('Could not open klipa.tv.')));
  }
}

Future<bool?> _showResetDialog(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Reset app data?'),
    content: const Text(
      'This permanently removes all saved playlists and channels, provider '
      'credentials, favorites, guide/cache data, and settings from this PC.\n\n'
      'This cannot be undone.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('confirm-reset-app-data'),
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Reset app data'),
      ),
    ],
  ),
);

Future<String?> _showRenameSourceDialog(
  BuildContext context,
  LibrarySource source,
) => showDialog<String>(
  context: context,
  builder: (context) => _RenameSourceDialog(source: source),
);

class _RenameSourceDialog extends StatefulWidget {
  const _RenameSourceDialog({required this.source});

  final LibrarySource source;

  @override
  State<_RenameSourceDialog> createState() => _RenameSourceDialogState();
}

class _RenameSourceDialogState extends State<_RenameSourceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.source.name,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Rename source'),
    content: TextField(
      key: const Key('source-name-field'),
      controller: _controller,
      autofocus: true,
      maxLength: 120,
      textInputAction: TextInputAction.done,
      onSubmitted: _submit,
      decoration: const InputDecoration(labelText: 'Source name'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('confirm-rename-source'),
        onPressed: () => _submit(_controller.text),
        child: const Text('Rename'),
      ),
    ],
  );

  void _submit(String value) {
    final normalized = value.trim();
    if (normalized.isNotEmpty) Navigator.pop(context, normalized);
  }
}

Future<bool?> _showDeleteSourceDialog(
  BuildContext context,
  LibrarySource source,
) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Delete source?'),
    content: Text(
      'Delete “${source.name}” and its cached channels, saved login, '
      'favorites, and guide data from this PC?\n\nThis cannot be undone.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('confirm-delete-source'),
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Delete source'),
      ),
    ],
  ),
);

class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.24);
    // The mark is drawn on ink, so a hairline keeps its edge on the ink UI.
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: KlipaColors.border),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Image.asset(
          'assets/branding/logo_mark.png',
          width: size,
          height: size,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}

Future<void> _showLocalPlaylistWarning(
  BuildContext context,
  LibraryController controller,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Open trusted playlist?'),
      content: const SizedBox(
        width: 500,
        child: ProviderTrustNotice(key: Key('local-playlist-trust-warning')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm-local-playlist'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Choose file'),
        ),
      ],
    ),
  );
  if (confirmed == true) await controller.importFile();
}

Future<void> _pasteAndShowUrlDialog(
  BuildContext context,
  LibraryController controller,
) async {
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  final text = data?.text?.trim() ?? '';
  if (!context.mounted) return;
  final xtream = SmartPaste.extractXtream(text);
  if (xtream != null) {
    await _showXtreamDialog(context, controller, initial: xtream);
    return;
  }
  final initialUrl = SmartPaste.extractDirectUrl(text);
  await _showUrlDialog(context, controller, initialUrl: initialUrl);
}

Future<void> _showPublicChannelsImport(
  BuildContext context,
  LibraryController controller,
) async {
  final url = await showPublicChannelsDialog(context);
  if (url == null || !context.mounted) return;
  await controller.importUrl(url, allowPrivateNetwork: false);
}

Future<void> _showUrlDialog(
  BuildContext context,
  LibraryController controller, {
  String? initialUrl,
}) async {
  final request = await showDialog<_UrlImportRequest>(
    context: context,
    builder: (context) => _UrlImportDialog(initialUrl: initialUrl),
  );
  if (request == null) return;
  await controller.importUrl(
    request.url,
    allowPrivateNetwork: request.allowPrivateNetwork,
    guideUrl: request.guideUrl,
  );
}

Future<void> _showConnectDialog(
  BuildContext context, {
  required Future<void> Function() onStopPlayback,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) => ConnectDialog(onStopPlayback: onStopPlayback),
);

Future<void> _showSourceTransferDialog(
  BuildContext context,
  LibraryController controller,
) async {
  final received = await showDialog<SourceTransferImport>(
    context: context,
    builder: (context) => const SourceTransferDialog(),
  );
  if (received == null || !context.mounted) return;
  final (:source, :allowPrivateNetwork) = received;
  final login = source.xtreamLogin;
  if (login == null) {
    await controller.importUrl(
      source.address.toString(),
      allowPrivateNetwork: allowPrivateNetwork,
    );
  } else {
    await controller.importXtream(
      server: source.address.toString(),
      username: login.username,
      password: login.password,
      allowPrivateNetwork: allowPrivateNetwork,
    );
  }
}

Future<void> _showXtreamDialog(
  BuildContext context,
  LibraryController controller, {
  ParsedXtreamCredentials? initial,
}) async {
  final request = await showDialog<_XtreamImportRequest>(
    context: context,
    builder: (context) => _XtreamImportDialog(initial: initial),
  );
  if (request == null) return;
  await controller.importXtream(
    server: request.server,
    username: request.username,
    password: request.password,
    allowPrivateNetwork: request.allowPrivateNetwork,
  );
}

class _UrlImportRequest {
  const _UrlImportRequest({
    required this.url,
    required this.allowPrivateNetwork,
    this.guideUrl,
  });

  final String url;
  final bool allowPrivateNetwork;
  final String? guideUrl;
}

class _UrlImportDialog extends StatefulWidget {
  const _UrlImportDialog({this.initialUrl});

  final String? initialUrl;

  @override
  State<_UrlImportDialog> createState() => _UrlImportDialogState();
}

class _UrlImportDialogState extends State<_UrlImportDialog> {
  late final _controller = TextEditingController(text: widget.initialUrl ?? '');
  final _guideController = TextEditingController();
  var _allowPrivateNetwork = false;

  @override
  void dispose() {
    _controller.dispose();
    _guideController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add playlist URL'),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The address is fetched directly by this app. HTTPS is recommended.',
            ),
            const SizedBox(height: 10),
            const ProviderTrustNotice(),
            const SizedBox(height: 16),
            TextField(
              key: const Key('playlist-url-field'),
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: 'Playlist address',
                hintText: 'https://provider.example/playlist.m3u',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('guide-url-field'),
              controller: _guideController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'XMLTV guide address (optional)',
                hintText: 'https://provider.example/guide.xml',
              ),
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              value: _allowPrivateNetwork,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Allow local/private network addresses'),
              subtitle: const Text(
                'Only enable this for a trusted provider or a server on your LAN.',
              ),
              onChanged: (value) =>
                  setState(() => _allowPrivateNetwork = value ?? false),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Import')),
    ],
  );

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    Navigator.pop(
      context,
      _UrlImportRequest(
        url: value,
        guideUrl: _guideController.text.trim().isEmpty
            ? null
            : _guideController.text.trim(),
        allowPrivateNetwork: _allowPrivateNetwork,
      ),
    );
  }
}

class _XtreamImportRequest {
  const _XtreamImportRequest({
    required this.server,
    required this.username,
    required this.password,
    required this.allowPrivateNetwork,
  });

  final String server;
  final String username;
  final String password;
  final bool allowPrivateNetwork;
}

class _XtreamImportDialog extends StatefulWidget {
  const _XtreamImportDialog({this.initial});

  final ParsedXtreamCredentials? initial;

  @override
  State<_XtreamImportDialog> createState() => _XtreamImportDialogState();
}

class _XtreamImportDialogState extends State<_XtreamImportDialog> {
  late final _serverController = TextEditingController(
    text: widget.initial?.server ?? '',
  );
  late final _usernameController = TextEditingController(
    text: widget.initial?.username ?? '',
  );
  late final _passwordController = TextEditingController(
    text: widget.initial?.password ?? '',
  );
  var _allowPrivateNetwork = false;

  void _applyParsed(ParsedXtreamCredentials creds) {
    _serverController.text = creds.server;
    _usernameController.text = creds.username;
    _passwordController.text = creds.password;
  }

  Future<void> _pasteCredentials() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty) return;
    final parsed = SmartPaste.extractXtream(text);
    if (parsed != null) {
      setState(() => _applyParsed(parsed));
    }
  }

  @override
  void dispose() {
    _serverController.clear();
    _usernameController.clear();
    _passwordController.clear();
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Use Xtream login'),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter the login issued by a provider you are authorized to use.',
            ),
            const SizedBox(height: 10),
            const ProviderTrustNotice(),
            const SizedBox(height: 10),
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: KlipaColors.warning,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Use HTTPS when available. HTTP exposes the login and '
                    'stream traffic to the network.',
                    style: TextStyle(
                      color: KlipaColors.foregroundDim,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('xtream-paste-credentials'),
                onPressed: () => unawaited(_pasteCredentials()),
                icon: const Icon(Icons.content_paste_rounded, size: 17),
                label: const Text('Paste credentials'),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('xtream-server-field'),
              controller: _serverController,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (value) {
                final parsed = SmartPaste.extractXtream(value);
                if (parsed != null) {
                  setState(() => _applyParsed(parsed));
                }
              },
              decoration: const InputDecoration(
                labelText: 'Server address',
                hintText: 'https://provider.example:443',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('xtream-username-field'),
              controller: _usernameController,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Username'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('xtream-password-field'),
              controller: _passwordController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'Password'),
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              value: _allowPrivateNetwork,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Allow local/private network addresses'),
              subtitle: const Text(
                'Only enable this for a trusted provider or a server on your LAN.',
              ),
              onChanged: (value) =>
                  setState(() => _allowPrivateNetwork = value ?? false),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Import live TV')),
    ],
  );

  void _submit() {
    final server = _serverController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (server.isEmpty || username.isEmpty || password.isEmpty) return;
    final request = _XtreamImportRequest(
      server: server,
      username: username,
      password: password,
      allowPrivateNetwork: _allowPrivateNetwork,
    );
    _serverController.clear();
    _usernameController.clear();
    _passwordController.clear();
    Navigator.pop(context, request);
  }
}
