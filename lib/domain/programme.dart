class Programme {
  const Programme({
    required this.sourceId,
    required this.guideId,
    required this.title,
    required this.startUtc,
    required this.endUtc,
    this.description,
    this.artworkUrl,
  });

  final String sourceId;
  final String guideId;
  final String title;
  final DateTime startUtc;
  final DateTime endUtc;
  final String? description;
  final String? artworkUrl;

  /// How much of the programme has been broadcast at [now], from 0 to 1, or
  /// null when it is not on air.
  double? progressAt(DateTime now) {
    final total = endUtc.difference(startUtc).inSeconds;
    if (total <= 0 || now.isBefore(startUtc) || !now.isBefore(endUtc)) {
      return null;
    }
    return now.difference(startUtc).inSeconds / total;
  }

  /// The minutes left at [now], or null when it is not on air.
  int? minutesLeftAt(DateTime now) => progressAt(now) == null
      ? null
      : (endUtc.difference(now).inSeconds / 60).ceil();

  /// The start and end on this computer's clock, as `21:00 – 22:30`.
  String get localHours => '${_clock(startUtc)} – ${_clock(endUtc)}';

  static String _clock(DateTime time) {
    final local = time.toLocal();
    return '${'${local.hour}'.padLeft(2, '0')}:'
        '${'${local.minute}'.padLeft(2, '0')}';
  }
}
