import '../../core/natural_order.dart';
import '../../domain/channel.dart';
import '../../domain/channel_identity.dart';
import '../../domain/channel_schedule.dart';
import '../../domain/library_source.dart';

class LibraryState {
  LibraryState({
    this.sources = const [],
    this.channels = const [],
    this.favoriteChannels = const {},
    this.schedules = const {},
    this.groups = const [],
    this.selectedChannel,
    this.lastChannelIdentity,
    this.selectedSourceId,
    this.selectedGroup,
    this.query = '',
    this.favoritesOnly = false,
    this.isLoading = false,
    this.isImporting = false,
    this.isResetting = false,
    this.operationMessage,
    this.recoveryRequired = false,
    this.message,
    this.error,
  });

  final List<LibrarySource> sources;
  final List<Channel> channels;
  final Set<ChannelIdentity> favoriteChannels;
  final Map<ChannelIdentity, ChannelSchedule> schedules;
  final List<String> groups;
  final Channel? selectedChannel;
  final ChannelIdentity? lastChannelIdentity;
  final String? selectedSourceId;
  final String? selectedGroup;
  final String query;
  final bool favoritesOnly;
  final bool isLoading;
  final bool isImporting;
  final bool isResetting;
  final String? operationMessage;
  final bool recoveryRequired;
  final String? message;
  final String? error;

  static List<String> deriveGroups(Iterable<Channel> channels) {
    final values = <String>{
      for (final channel in channels)
        if (channel.group case final group? when group.trim().isNotEmpty) group,
    };
    return List.unmodifiable(inNaturalOrder(values, (group) => group));
  }

  // Derived collections are memoized per instance: playlists can hold tens of
  // thousands of channels, and these scans otherwise rerun on every widget
  // rebuild — several times per frame — even when the state did not change.
  late final List<Channel> _sourceChannels = selectedSourceId == null
      ? channels
      : List.unmodifiable(
          channels.where((channel) => channel.sourceId == selectedSourceId),
        );

  late final List<String> _availableGroups = deriveGroups(_sourceChannels);

  /// Channels per source, for the whole library.
  late final Map<String, int> sourceCounts = _countBy(
    channels,
    (channel) => channel.sourceId,
  );

  /// Channels per category, for the sources on show.
  late final Map<String, int> groupCounts = _countBy(
    _sourceChannels,
    (channel) => channel.group,
  );

  static Map<String, int> _countBy(
    List<Channel> channels,
    String? Function(Channel) keyOf,
  ) {
    final counts = <String, int>{};
    for (final channel in channels) {
      if (keyOf(channel) case final key?) counts[key] = (counts[key] ?? 0) + 1;
    }
    return Map.unmodifiable(counts);
  }

  late final Channel? _resumeChannel = _resolveResumeChannel();

  late final List<Channel> _visibleChannels = _computeVisibleChannels();

  /// The favorites the player offers before a channel is chosen.
  late final List<Channel> homeFavorites = List.unmodifiable(
    channels
        .where(
          (channel) =>
              isFavorite(channel) && !identical(channel, resumeChannel),
        )
        .take(12),
  );

  List<Channel> get sourceChannels => _sourceChannels;

  List<String> get availableGroups => _availableGroups;

  bool isFavorite(Channel channel) => favoriteChannels.contains((
    sourceId: channel.sourceId,
    channelId: channel.id,
  ));

  /// What is on and what is next on [channel] at this moment.
  ChannelSchedule? scheduleFor(Channel channel) =>
      schedules[(sourceId: channel.sourceId, channelId: channel.id)]?.at(
        DateTime.now(),
      );

  Channel? get resumeChannel => _resumeChannel;

  List<Channel> get visibleChannels => _visibleChannels;

  Channel? _resolveResumeChannel() {
    final identity = lastChannelIdentity;
    if (identity == null) return null;
    for (final channel in channels) {
      if (channel.sourceId == identity.sourceId &&
          channel.id == identity.channelId) {
        return channel;
      }
    }
    return null;
  }

  List<Channel> _computeVisibleChannels() {
    final normalized = query.trim().toLowerCase();
    return List.unmodifiable(
      _sourceChannels.where((channel) {
        if (selectedGroup != null && channel.group != selectedGroup) {
          return false;
        }
        if (favoritesOnly && !isFavorite(channel)) return false;
        return normalized.isEmpty ||
            channel.name.toLowerCase().contains(normalized) ||
            (channel.group?.toLowerCase().contains(normalized) ?? false);
      }),
    );
  }

  LibraryState copyWith({
    List<LibrarySource>? sources,
    List<Channel>? channels,
    Set<ChannelIdentity>? favoriteChannels,
    Map<ChannelIdentity, ChannelSchedule>? schedules,
    List<String>? groups,
    Channel? selectedChannel,
    bool clearSelection = false,
    ChannelIdentity? lastChannelIdentity,
    bool clearLastChannel = false,
    String? selectedSourceId,
    bool clearSource = false,
    String? selectedGroup,
    bool clearGroup = false,
    String? query,
    bool? favoritesOnly,
    bool? isLoading,
    bool? isImporting,
    bool? isResetting,
    String? operationMessage,
    bool clearOperationMessage = false,
    bool? recoveryRequired,
    String? message,
    bool clearMessage = false,
    String? error,
    bool clearError = false,
  }) => LibraryState(
    sources: sources ?? this.sources,
    channels: channels ?? this.channels,
    favoriteChannels: favoriteChannels ?? this.favoriteChannels,
    schedules: schedules ?? this.schedules,
    groups: groups ?? this.groups,
    selectedChannel: clearSelection
        ? null
        : selectedChannel ?? this.selectedChannel,
    lastChannelIdentity: clearLastChannel
        ? null
        : lastChannelIdentity ?? this.lastChannelIdentity,
    selectedSourceId: clearSource
        ? null
        : selectedSourceId ?? this.selectedSourceId,
    selectedGroup: clearGroup ? null : selectedGroup ?? this.selectedGroup,
    query: query ?? this.query,
    favoritesOnly: favoritesOnly ?? this.favoritesOnly,
    isLoading: isLoading ?? this.isLoading,
    isImporting: isImporting ?? this.isImporting,
    isResetting: isResetting ?? this.isResetting,
    operationMessage: clearOperationMessage
        ? null
        : operationMessage ?? this.operationMessage,
    recoveryRequired: recoveryRequired ?? this.recoveryRequired,
    message: clearMessage ? null : message ?? this.message,
    error: clearError ? null : error ?? this.error,
  );
}
