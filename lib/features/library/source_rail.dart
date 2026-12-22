import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../app/brand_mark.dart';
import '../../app/desktop_l10n.dart';
import '../../domain/library_source.dart';
import '../../domain/playlist_source.dart';
import 'connect_controller.dart';
import 'library_controller.dart';
import 'library_menus.dart';
import 'library_state.dart';

/// What can be done to one source, from the rail or from the narrow window's
/// source filter.
class SourceActions {
  const SourceActions({
    required this.onRefresh,
    required this.onRename,
    required this.onDelete,
  });

  final ValueChanged<LibrarySource> onRefresh;
  final ValueChanged<LibrarySource> onRename;
  final ValueChanged<LibrarySource> onDelete;
}

/// The left column: the library, its sources and its categories. In a narrow
/// window only the buttons remain and the filters move above the channels.
class SourceRail extends StatelessWidget {
  const SourceRail({
    required this.state,
    required this.connectState,
    required this.controller,
    required this.actions,
    required this.sourceActions,
    required this.expanded,
    required this.onSyncNow,
    super.key,
  });

  static const expandedWidth = 232.0;
  static const compactWidth = 56.0;

  final LibraryState state;
  final ConnectUiState connectState;
  final LibraryController controller;
  final LibraryActions actions;
  final SourceActions sourceActions;
  final bool expanded;
  final VoidCallback onSyncNow;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: expanded ? expandedWidth : compactWidth,
    child: expanded ? _expanded(context) : _compact(context),
  );

  Widget _expanded(BuildContext context) {
    final strings = context.strings;
    final groups = state.availableGroups;
    final unfiltered =
        state.selectedSourceId == null && state.selectedGroup == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 8),
          child: Row(
            children: [
              const BrandMark(size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Klipa Player',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              MoreMenu(actions: actions),
            ],
          ),
        ),
        Expanded(
          child: CustomScrollView(
            slivers: [
              const SliverToBoxAdapter(child: SizedBox(height: 4)),
              SliverToBoxAdapter(
                child: _RailRow(
                  key: const Key('source-all'),
                  icon: Icons.live_tv_rounded,
                  label: strings.allChannels,
                  count: state.channels.length,
                  selected: unfiltered && !state.favoritesOnly,
                  onPressed: controller.showAll,
                ),
              ),
              SliverToBoxAdapter(
                child: _RailRow(
                  key: const Key('source-favorites'),
                  icon: Icons.star_border_rounded,
                  label: strings.tr('Favorites'),
                  count: state.favoriteChannels.length,
                  selected: unfiltered && state.favoritesOnly,
                  onPressed: () => controller.showAll(favoritesOnly: true),
                ),
              ),
              SliverToBoxAdapter(
                child: _RailHeading(
                  strings.sourcesHeading,
                  trailing: AddSourceMenu(actions: actions),
                ),
              ),
              SliverList.builder(
                itemCount: state.sources.length,
                itemBuilder: (context, index) =>
                    _sourceRow(context, state.sources[index]),
              ),
              if (groups.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: _RailHeading(strings.tr('Categories')),
                ),
                SliverFixedExtentList.builder(
                  itemExtent: _RailRow.height,
                  itemCount: groups.length,
                  itemBuilder: (context, index) => _groupRow(groups[index]),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
            ],
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: _RailRow(
            key: const Key('open-klipa-connect-expanded'),
            icon: Icons.sync_rounded,
            label: 'Klipa Connect',
            onPressed: actions.openConnect,
            trailing: !connectState.isConnected
                ? null
                : connectState.isBusy
                ? const SizedBox.square(
                    dimension: 32,
                    child: Center(child: DesktopTallyLoader(size: 16)),
                  )
                : QuietIconButton(
                    key: const Key('rail-sync-now'),
                    icon: Icons.refresh_rounded,
                    tooltip: strings.syncNow,
                    onPressed: onSyncNow,
                  ),
          ),
        ),
      ],
    );
  }

  Widget _sourceRow(BuildContext context, LibrarySource source) {
    final selected = state.selectedSourceId == source.id;
    return _RailRow(
      key: ValueKey('source-${source.id}'),
      icon: _sourceIcon(source.kind),
      label: source.name,
      count: state.sourceCounts[source.id] ?? 0,
      selected: selected,
      // Pressing the selected row again takes the filter off.
      onPressed: () {
        controller
          ..setFavoritesOnly(false)
          ..filterSource(selected ? null : source.id);
      },
      trailing: SourceMenu(
        source: source,
        enabled: !state.isImporting,
        actions: sourceActions,
      ),
    );
  }

  Widget _groupRow(String group) {
    final selected = state.selectedGroup == group;
    return _RailRow(
      key: ValueKey('category-$group'),
      label: group,
      count: state.groupCounts[group] ?? 0,
      selected: selected,
      onPressed: () {
        controller
          ..setFavoritesOnly(false)
          ..filterGroup(selected ? null : group);
      },
    );
  }

  Widget _compact(BuildContext context) => Column(
    children: [
      const SizedBox(height: 14),
      const BrandMark(size: 28),
      const SizedBox(height: 14),
      AddSourceMenu(actions: actions),
      const Spacer(),
      QuietIconButton(
        key: const Key('open-klipa-connect-compact'),
        icon: Icons.sync_rounded,
        tooltip: 'Klipa Connect',
        onPressed: actions.openConnect,
      ),
      const SizedBox(height: 6),
      MoreMenu(actions: actions),
      const SizedBox(height: 12),
    ],
  );
}

IconData _sourceIcon(PlaylistSourceKind kind) => switch (kind) {
  PlaylistSourceKind.localFile => Icons.description_outlined,
  PlaylistSourceKind.remoteUrl => Icons.link_rounded,
  PlaylistSourceKind.xtream => Icons.person_outline_rounded,
};

enum _SourceAction { refresh, rename, delete }

/// Refresh, rename and delete for one source.
class SourceMenu extends StatelessWidget {
  const SourceMenu({
    required this.source,
    required this.enabled,
    required this.actions,
    super.key,
  });

  /// Null while several sources are on show, which leaves nothing to manage.
  final LibrarySource? source;
  final bool enabled;
  final SourceActions actions;

  @override
  Widget build(BuildContext context) {
    final source = this.source;
    return SizedBox.square(
      dimension: 32,
      child: PopupMenuButton<_SourceAction>(
        tooltip: source == null
            ? context.tr('Select a source to manage')
            : context.tr('Manage {name}', {'name': source.name}),
        enabled: enabled && source != null,
        padding: EdgeInsets.zero,
        iconSize: 18,
        iconColor: KlipaColors.foregroundMuted,
        icon: const Icon(Icons.more_horiz_rounded),
        onSelected: (action) => switch (action) {
          _SourceAction.refresh => actions.onRefresh(source!),
          _SourceAction.rename => actions.onRename(source!),
          _SourceAction.delete => actions.onDelete(source!),
        },
        itemBuilder: (context) => [
          for (final (action, label) in const [
            (_SourceAction.refresh, 'Refresh'),
            (_SourceAction.rename, 'Rename'),
            (_SourceAction.delete, 'Delete'),
          ])
            PopupMenuItem(
              value: action,
              height: 40,
              child: Text(context.tr(label)),
            ),
        ],
      ),
    );
  }
}

class _RailHeading extends StatelessWidget {
  const _RailHeading(this.label, {this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(18, 14, 12, 2),
    child: SizedBox(
      height: 32,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                label,
                style: const TextStyle(
                  color: KlipaColors.foregroundDim,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

class _RailRow extends StatelessWidget {
  const _RailRow({
    required this.label,
    required this.onPressed,
    this.icon,
    this.count,
    this.selected = false,
    this.trailing,
    super.key,
  });

  static const height = 36.0;

  final IconData? icon;
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback? onPressed;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Material(
        color: selected ? KlipaColors.inkHover : Colors.transparent,
        borderRadius: BorderRadius.circular(KlipaRadius.chip),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          selected: selected,
          child: InkWell(
            onTap: onPressed,
            hoverColor: KlipaColors.inkSurface,
            child: Row(
              children: [
                const SizedBox(width: 10),
                if (icon case final icon?) ...[
                  Icon(
                    icon,
                    size: 17,
                    color: selected
                        ? KlipaColors.foreground
                        : KlipaColors.foregroundMuted,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected
                          ? KlipaColors.foreground
                          : KlipaColors.foregroundMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (count case final count?) ...[
                  const SizedBox(width: 8),
                  Text(
                    '$count',
                    style: const TextStyle(
                      color: KlipaColors.foregroundDim,
                      fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
                if (trailing case final trailing?) ...[
                  const SizedBox(width: 2),
                  trailing,
                  const SizedBox(width: 2),
                ] else
                  const SizedBox(width: 10),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
