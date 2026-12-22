import 'channel_identity.dart';

class LibraryNavigation {
  const LibraryNavigation({
    this.selectedSourceId,
    this.selectedGroup,
    this.lastChannel,
    this.language,
  });

  const LibraryNavigation.empty()
    : selectedSourceId = null,
      selectedGroup = null,
      lastChannel = null,
      language = null;

  final String? selectedSourceId;
  final String? selectedGroup;
  final ChannelIdentity? lastChannel;

  /// The interface language the user picked; null follows the system.
  final String? language;
}
