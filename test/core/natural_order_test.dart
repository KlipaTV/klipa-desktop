import 'package:flutter_test/flutter_test.dart';
import 'package:klipa_player_windows/core/natural_order.dart';

void main() {
  test('numbers count by value and capitals do not matter', () {
    expect(
      inNaturalOrder([
        'Channel 10',
        'channel 2',
        'Channel 007',
        'Arts',
        'Channel',
        'La 1',
        'la 0',
      ], (name) => name),
      [
        'Arts',
        'Channel',
        'channel 2',
        'Channel 007',
        'Channel 10',
        'la 0',
        'La 1',
      ],
    );
  });

  test('equal names keep the order they came in', () {
    expect(inNaturalOrder([('b', 1), ('B', 2), ('a', 3)], (item) => item.$1), [
      ('a', 3),
      ('b', 1),
      ('B', 2),
    ]);
  });
}
