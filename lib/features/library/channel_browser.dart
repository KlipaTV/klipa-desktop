import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_theme.dart';
import '../../app/channel_logo.dart';
import '../../app/desktop_l10n.dart';
import '../../domain/channel.dart';
import '../../domain/channel_schedule.dart';
import 'library_controller.dart';
import 'library_menus.dart';
import 'library_state.dart';
import 'source_rail.dart';

/// The channel list with its search. With [showFilters] it also holds the
/// source, category and favorites filters that a wide window keeps in the rail.
class ChannelBrowser extends StatefulWidget {
  const ChannelBrowser({
    required this.state,
    required this.controller,
    required this.searchFocus,
    required this.showFilters,
    required this.sourceActions,
    super.key,
  });

  final LibraryState state;
  final LibraryController controller;
  final FocusNode searchFocus;
  final bool showFilters;
  final SourceActions sourceActions;

  @override
  State<ChannelBrowser> createState() => _ChannelBrowserState();
}

class _ChannelBrowserState extends State<ChannelBrowser> {
  static const _rowExtent = 56.0;
  static const _listPadding = 6.0;

  final _scrollController = ScrollController();

  LibraryState get state => widget.state;
  LibraryController get controller => widget.controller;

  @override
  void didUpdateWidget(ChannelBrowser oldWidget) {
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
    final top = _listPadding + index * _rowExtent;
    final bottom = top + _rowExtent;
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context, channels.length),
        if (widget.showFilters) ..._filters(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: TextField(
            key: const Key('channel-search'),
            focusNode: widget.searchFocus,
            onChanged: controller.search,
            style: Theme.of(context).textTheme.bodyLarge,
            decoration: InputDecoration(
              hintText: context.strings.searchChannels,
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              prefixIconConstraints: const BoxConstraints.tightFor(
                width: 38,
                height: 38,
              ),
            ),
          ),
        ),
        Expanded(
          child: channels.isEmpty
              ? Center(child: Text(context.tr('No matching channels')))
              : ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.symmetric(vertical: _listPadding),
                  itemCount: channels.length,
                  itemExtent: _rowExtent,
                  itemBuilder: (context, index) {
                    final channel = channels[index];
                    return _ChannelRow(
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

  Widget _header(BuildContext context, int shown) {
    final total = state.channels.length;
    final title =
        state.selectedGroup ??
        state.sources
            .where((source) => source.id == state.selectedSourceId)
            .firstOrNull
            ?.name ??
        (state.favoritesOnly
            ? context.tr('Favorites')
            : context.strings.allChannels);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 8),
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              shown == total ? '$total' : '$shown/$total',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (widget.showFilters) ...[
              const SizedBox(width: 4),
              QuietIconButton(
                key: const Key('favorites-filter'),
                icon: state.favoritesOnly
                    ? Icons.star_rounded
                    : Icons.star_border_rounded,
                tooltip: context.tr(
                  state.favoritesOnly
                      ? 'Show all channels'
                      : 'Show favorites only',
                ),
                selected: state.favoritesOnly,
                onPressed: () =>
                    controller.setFavoritesOnly(!state.favoritesOnly),
              ),
            ] else
              const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  List<Widget> _filters(BuildContext context) {
    final groups = state.availableGroups;
    final managed = state.sources.length == 1
        ? state.sources.single
        : state.sources
              .where((source) => source.id == state.selectedSourceId)
              .firstOrNull;
    return [
      if (state.sources.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: _Dropdown<String?>(
                  key: const Key('source-filter'),
                  value: state.selectedSourceId,
                  options: [
                    (null, context.strings.allSources),
                    for (final source in state.sources)
                      (source.id, source.name),
                  ],
                  onChanged: controller.filterSource,
                ),
              ),
              const SizedBox(width: 4),
              SourceMenu(
                key: const Key('compact-source-actions'),
                source: managed,
                enabled: !state.isImporting,
                actions: widget.sourceActions,
              ),
            ],
          ),
        ),
      if (groups.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: _Dropdown<String?>(
            key: const Key('category-filter'),
            value: state.selectedGroup,
            options: [
              (null, context.strings.allCategories),
              for (final group in groups) (group, group),
            ],
            onChanged: controller.filterGroup,
          ),
        ),
    ];
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.value,
    required this.options,
    required this.onChanged,
    super.key,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: KlipaColors.inkSurface,
      borderRadius: BorderRadius.circular(KlipaRadius.control),
      border: Border.all(color: KlipaColors.borderStrong),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: value,
        isExpanded: true,
        isDense: true,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        borderRadius: BorderRadius.circular(KlipaRadius.control),
        dropdownColor: KlipaColors.inkSurface,
        focusColor: KlipaColors.tallySoft,
        style: Theme.of(context).textTheme.bodyLarge,
        icon: const Icon(Icons.expand_more_rounded, size: 18),
        items: [
          for (final (value, label) in options)
            DropdownMenuItem(
              value: value,
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: onChanged,
      ),
    ),
  );
}

class _ChannelRow extends StatefulWidget {
  const _ChannelRow({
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
  State<_ChannelRow> createState() => _ChannelRowState();
}

class _ChannelRowState extends State<_ChannelRow> {
  var _hovered = false;
  var _focused = false;

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final programme = widget.schedule?.current;
    final showStar = widget.favorite || widget.selected || _hovered || _focused;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: Material(
          color: widget.selected ? KlipaColors.inkHover : Colors.transparent,
          borderRadius: BorderRadius.circular(KlipaRadius.control),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onPressed,
            onHover: (hovered) => setState(() => _hovered = hovered),
            hoverColor: KlipaColors.inkSurface,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 8, end: 4),
              child: Row(
                children: [
                  ChannelLogo(channel: channel, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (widget.selected) ...[
                              const LiveDot(),
                              const SizedBox(width: 7),
                            ],
                            Expanded(
                              child: Text(
                                channel.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: KlipaColors.foreground,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (programme?.title ?? channel.group
                            case final subtitle?)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: KlipaColors.foregroundDim,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        if (programme?.progressAt(DateTime.now())
                            case final progress?)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 2,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Semantics(
                    button: true,
                    toggled: widget.favorite,
                    label: context.tr(
                      widget.favorite
                          ? 'Remove {name} from favorites'
                          : 'Add {name} to favorites',
                      {'name': channel.name},
                    ),
                    child: Opacity(
                      opacity: showStar ? 1 : 0,
                      child: QuietIconButton(
                        key: Key('favorite-${channel.sourceId}-${channel.id}'),
                        icon: widget.favorite
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        tooltip: context.tr(
                          widget.favorite
                              ? 'Remove from favorites'
                              : 'Add to favorites',
                        ),
                        onPressed: widget.onToggleFavorite,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
