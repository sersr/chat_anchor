import 'dart:collection';
import 'dart:math' as math;

/// The part of a chat that is currently kept in memory.
///
/// Items are ordered from the oldest to the newest. Both ends remember whether
/// more exists and what the id at that end is, so an end that was trimmed can be
/// loaded again from its boundary instead of from the head of the history.
class ChatListWindow<T> {
  ChatListWindow({
    required this.idOf,
    required this.compareOf,
    required this.extentOf,
    this.maxItems = 600,
    this.trimBatch = 200,
    this.keepItems = 60,
  }) {
    _view = UnmodifiableListView<T>(_items);
  }

  final int Function(T item) idOf;
  final int Function(T a, T b) compareOf;
  final double Function(T item) extentOf;

  /// Upper bound of the items kept in memory.
  final int maxItems;

  /// How many items one trim removes.
  final int trimBatch;

  /// Items left beyond the last visible item on the end being trimmed.
  final int keepItems;

  final List<T> _items = <T>[];
  late final UnmodifiableListView<T> _view;

  List<T> get items => _view;
  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;

  bool _hasOlder = true;
  bool _hasNewer = false;

  bool get hasOlder => _hasOlder;
  bool get hasNewer => _hasNewer;

  int? get olderBoundaryId => _items.isEmpty ? null : idOf(_items.first);
  int? get newerBoundaryId => _items.isEmpty ? null : idOf(_items.last);

  int indexOfId(int id) {
    for (var index = 0; index < _items.length; index++) {
      if (idOf(_items[index]) == id) return index;
    }
    return -1;
  }

  void markOlderExhausted() => _hasOlder = false;
  void markNewerExhausted() => _hasNewer = false;
  void markOlderAvailable() => _hasOlder = true;
  void markNewerAvailable() => _hasNewer = true;

  /// Replaces the window, for a jump that loads a page around a target.
  void replaceAll(
    Iterable<T> items, {
    bool hasOlder = true,
    bool hasNewer = true,
  }) {
    _items
      ..clear()
      ..addAll(items);
    _items.sort(compareOf);
    _hasOlder = hasOlder;
    _hasNewer = hasNewer;
  }

  /// Adds whatever is not known yet and keeps the window ordered.
  bool merge(Iterable<T> incoming) {
    final known = <int>{for (final item in _items) idOf(item)};
    final added = <T>[];
    for (final item in incoming) {
      if (known.add(idOf(item))) added.add(item);
    }
    if (added.isEmpty) return false;
    _items.addAll(added);
    _items.sort(compareOf);
    return true;
  }

  /// Drops the end that is far from what the viewport shows.
  ///
  /// Trimming only ever removes items at least [keepItems] away from both ends
  /// of the visible range, so the anchor the list paints from survives.
  bool trim({required int firstVisible, required int lastVisible}) {
    var changed = false;
    while (_items.length > maxItems) {
      final olderRemovable = firstVisible - keepItems;
      final newerRemovable = _items.length - 1 - lastVisible - keepItems;
      if (olderRemovable <= 0 && newerRemovable <= 0) break;

      if (olderRemovable >= newerRemovable) {
        final count = math.min(trimBatch, olderRemovable);
        _items.removeRange(0, count);
        firstVisible -= count;
        lastVisible -= count;
        // The removed messages still exist behind this end.
        _hasOlder = true;
      } else {
        final count = math.min(trimBatch, newerRemovable);
        _items.removeRange(_items.length - count, _items.length);
        _hasNewer = true;
      }
      changed = true;
    }
    return changed;
  }

  /// Extent the view should assume for [index] before laying it out.
  double estimateAt(int index) => extentOf(_items[index]);
}
