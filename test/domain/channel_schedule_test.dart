import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/domain/channel_schedule.dart';
import 'package:klipa_player_windows/domain/programme.dart';

void main() {
  final nine = DateTime.utc(2026, 1, 1, 21);
  Programme programme(String title, int fromMinute, int toMinute) => Programme(
    sourceId: 'source',
    guideId: 'guide',
    title: title,
    startUtc: nine.add(Duration(minutes: fromMinute)),
    endUtc: nine.add(Duration(minutes: toMinute)),
  );
  DateTime at(int minute) => nine.add(Duration(minutes: minute));

  test('a programme reports progress only while it is on air', () {
    final news = programme('News', 0, 60);
    expect(news.progressAt(at(-1)), isNull);
    expect(news.progressAt(at(0)), 0);
    expect(news.progressAt(at(15)), 0.25);
    expect(news.minutesLeftAt(at(15)), 45);
    expect(news.progressAt(at(60)), isNull);
    expect(news.minutesLeftAt(at(60)), isNull);
    expect(programme('Empty', 0, 0).progressAt(at(0)), isNull);
  });

  test('a schedule moves on when a programme ends', () {
    final schedule = ChannelSchedule(
      current: programme('News', 0, 30),
      next: programme('Film', 35, 120),
    );
    expect(schedule.at(at(10)), same(schedule));

    final gap = schedule.at(at(32));
    expect(gap.current, isNull);
    expect(gap.next?.title, 'Film');

    final film = schedule.at(at(40));
    expect(film.current?.title, 'Film');
    expect(film.next, isNull);

    final over = schedule.at(at(130));
    expect(over.current, isNull);
    expect(over.next, isNull);
  });
}
