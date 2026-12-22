import 'programme.dart';

class ChannelSchedule {
  const ChannelSchedule({this.current, this.next});

  final Programme? current;
  final Programme? next;

  /// The schedule once [now] has passed a programme's end: what was next is on
  /// air, and nothing is claimed about what follows it.
  ChannelSchedule at(DateTime now) {
    final current = this.current;
    final next = this.next;
    final ended = current != null && !now.isBefore(current.endUtc);
    final started = next != null && !now.isBefore(next.startUtc);
    if (!ended && !started) return this;
    return ChannelSchedule(
      current: started
          ? (now.isBefore(next.endUtc) ? next : null)
          : ended
          ? null
          : current,
      next: started ? null : next,
    );
  }
}
