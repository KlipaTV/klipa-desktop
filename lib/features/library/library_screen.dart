import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop_l10n.dart';
import '../../app/remote_artwork.dart';
import '../../domain/library_source.dart';
import '../player/player_pane.dart';
import '../player/video_player_port.dart';
import 'channel_browser.dart';
import 'connect_controller.dart';
import 'connect_dialog.dart';
import 'library_controller.dart';
import 'library_feedback.dart';
import 'library_menus.dart';
import 'library_state.dart';
import 'onboarding.dart';
import 'source_dialogs.dart';
import 'source_rail.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    this.playerFactory = createMediaKitVideoPlayerPort,
    super.key,
  });

  final VideoPlayerPortFactory playerFactory;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  /// Every tick moves the programmes on; every tenth reads the saved guide
  /// again, which knows what follows the next one.
  static const _scheduleTick = Duration(minutes: 1);
  static const _ticksPerReload = 10;

  final _searchFocus = FocusNode(debugLabel: 'channel-search');
  final _playerController = PlayerPaneController();
  late final Timer _scheduleTimer;
  var _fullscreen = false;
  var _sidebarHidden = false;

  LibraryController get _controller =>
      ref.read(libraryControllerProvider.notifier);

  @override
  void initState() {
    super.initState();
    _scheduleTimer = Timer.periodic(_scheduleTick, (timer) {
      if (timer.tick % _ticksPerReload == 0) {
        unawaited(_controller.reloadSchedules());
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _scheduleTimer.cancel();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(libraryControllerProvider);
    final connectState = ref.watch(connectControllerProvider);
    final controller = _controller;
    final busy = state.isImporting || state.isResetting;
    final actions = LibraryActions(
      context: context,
      controller: controller,
      enabled: !state.isImporting && !connectState.isBusy,
      onOpenConnect: () => unawaited(_openConnect()),
      onReset: _confirmAndReset,
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () {
          if (busy) return;
          unawaited(showLocalPlaylistWarning(context, controller));
        },
        const SingleActivator(
          LogicalKeyboardKey.keyO,
          control: true,
          shift: true,
        ): () {
          if (busy) return;
          unawaited(showUrlDialog(context, controller));
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _focusSearch,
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
                const LibrarySkeleton(key: Key('library-loading'))
              else if (state.channels.isEmpty)
                Onboarding(
                  actions: actions,
                  recoveryRequired: state.recoveryRequired,
                  onReset: _confirmAndReset,
                )
              else
                ArtworkScope(
                  loader: ref.watch(artworkAccessProvider)
                      ? ref.watch(artworkLoaderProvider)
                      : null,
                  child: _library(state, connectState, actions),
                ),
              if (busy)
                Positioned.fill(
                  child: OperationOverlay(
                    message: state.isResetting
                        ? context.tr('Resetting app data…')
                        : state.operationMessage ?? context.tr('Working…'),
                  ),
                ),
              if (state.error ?? state.message case final message?)
                PositionedDirectional(
                  start: 16,
                  bottom: 16,
                  child: LibraryNotice(
                    message: message,
                    isError: state.error != null,
                    onDismiss: controller.dismissNotices,
                    actionLabel: state.recoveryRequired
                        ? context.tr('Reset app data')
                        : null,
                    onAction: state.recoveryRequired ? _confirmAndReset : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _library(
    LibraryState state,
    ConnectUiState connectState,
    LibraryActions actions,
  ) {
    final controller = _controller;
    final playing = state.selectedChannel;
    final resume = state.resumeChannel;
    final sourceActions = SourceActions(
      onRefresh: (source) => unawaited(controller.refreshSource(source.id)),
      onRename: (source) => unawaited(_renameSource(source)),
      onDelete: (source) => unawaited(_deleteSource(source)),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final expanded = constraints.maxWidth >= 1100;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_fullscreen && !_sidebarHidden) ...[
              SourceRail(
                state: state,
                connectState: connectState,
                controller: controller,
                actions: actions,
                sourceActions: sourceActions,
                expanded: expanded,
                onSyncNow: () => unawaited(
                  ref.read(connectControllerProvider.notifier).syncNow(),
                ),
              ),
              const VerticalDivider(),
              SizedBox(
                width: expanded ? 340 : 300,
                child: ChannelBrowser(
                  state: state,
                  controller: controller,
                  searchFocus: _searchFocus,
                  showFilters: !expanded,
                  sourceActions: sourceActions,
                ),
              ),
              const VerticalDivider(),
            ],
            Expanded(
              child: PlayerPane(
                channel: playing,
                programme: playing == null
                    ? null
                    : state.scheduleFor(playing)?.current,
                resumeChannel: resume,
                resumeSchedule: resume == null
                    ? null
                    : state.scheduleFor(resume),
                onResume: resume == null
                    ? null
                    : () => controller.select(resume),
                favorites: playing == null
                    ? [
                        for (final channel in state.homeFavorites)
                          (
                            channel: channel,
                            schedule: state.scheduleFor(channel),
                          ),
                      ]
                    : const [],
                onSelectChannel: controller.select,
                controller: _playerController,
                playerFactory: widget.playerFactory,
                onFullscreenChanged: (fullscreen) {
                  if (mounted) setState(() => _fullscreen = fullscreen);
                },
                sidebarHidden: _sidebarHidden,
                onToggleSidebar: _toggleSidebar,
                onPreviousChannel: () => controller.selectAdjacent(-1),
                onNextChannel: () => controller.selectAdjacent(1),
              ),
            ),
          ],
        );
      },
    );
  }

  void _toggleSidebar() {
    if (mounted) setState(() => _sidebarHidden = !_sidebarHidden);
  }

  /// The search lives in the channel list, so a hidden list comes back first.
  void _focusSearch() {
    if (!_sidebarHidden) {
      _searchFocus.requestFocus();
      return;
    }
    setState(() => _sidebarHidden = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  Future<void> _openConnect() => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => ConnectDialog(onStopPlayback: _playerController.stop),
  );

  Future<void> _confirmAndReset() async {
    final confirmed = await showResetDialog(context);
    if (confirmed != true || !mounted) return;
    await _playerController.stop();
    if (!mounted) return;
    await _controller.resetLibrary();
  }

  Future<void> _renameSource(LibrarySource source) async {
    final name = await showRenameSourceDialog(context, source);
    if (name == null || !mounted) return;
    await _controller.renameSource(source.id, name);
  }

  Future<void> _deleteSource(LibrarySource source) async {
    final confirmed = await showDeleteSourceDialog(context, source);
    if (confirmed != true || !mounted) return;
    final playing = ref.read(libraryControllerProvider).selectedChannel;
    if (playing?.sourceId == source.id) await _playerController.stop();
    if (!mounted) return;
    await _controller.deleteSource(source.id);
  }
}
