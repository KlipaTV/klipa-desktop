/// Returns [items] ordered by name the way people count: `Channel 2` comes
/// before `Channel 10`, and capitals do not matter. Equal names keep the order
/// they came in.
List<T> inNaturalOrder<T>(Iterable<T> items, String Function(T) nameOf) {
  // Lists hold tens of thousands of channels, so each key is built once.
  final keyed = [
    for (final (index, item) in items.indexed)
      (key: naturalKey(nameOf(item)), index: index, item: item),
  ];
  keyed.sort((left, right) {
    final byKey = left.key.compareTo(right.key);
    return byKey != 0 ? byKey : left.index.compareTo(right.index);
  });
  return [for (final entry in keyed) entry.item];
}

final _digits = RegExp(r'\d+');
final _leadingZeros = RegExp('^0+(?=.)');

/// Puts the length of every number before its digits, so that comparing keys
/// letter by letter compares the numbers by value.
String naturalKey(String name) =>
    name.toLowerCase().replaceAllMapped(_digits, (match) {
      final number = match[0]!.replaceFirst(_leadingZeros, '');
      return '${'${number.length}'.padLeft(4, '0')}$number';
    });
