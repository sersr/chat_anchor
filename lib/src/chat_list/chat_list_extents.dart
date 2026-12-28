import 'dart:math' as math;

/// Extent model of the items a chat list lays out.
///
/// An item keeps the extent it got when it was laid out and falls back to an
/// estimate before that, so the prefix sums hold exact values for everything
/// that was measured and a guess for the rest. Measurements arrive in a batch
/// after every layout pass and rebuild the sums once, which keeps mapping an
/// index to an offset a binary search instead of a walk.
class ChatListExtents {
  ChatListExtents({required this.estimateOf, required int itemCount})
    : _itemCount = itemCount,
      _measured = List<double?>.filled(itemCount, null),
      _estimates = List<double?>.filled(itemCount, null),
      _offsets = List<double>.filled(itemCount + 1, 0) {
    _rebuild();
  }

  /// Extent assumed for an item that was never laid out.
  double Function(int index) estimateOf;

  int _itemCount;
  int get itemCount => _itemCount;

  List<double?> _measured;
  List<double?> _estimates;
  List<double> _offsets;

  /// Drops every measurement, which is required whenever an index no longer
  /// refers to the same item. Callers that know the new ids carry the previous
  /// measurements over with [measuredOf] and [apply].
  void reset(int itemCount) {
    _itemCount = itemCount;
    _measured = List<double?>.filled(itemCount, null);
    _estimates = List<double?>.filled(itemCount, null);
    _offsets = List<double>.filled(itemCount + 1, 0);
    _rebuild();
  }

  /// Recreates the extent lists for [itemCount] items, restoring cached
  /// estimates and measurements by their new index. Estimates that are not
  /// restored are computed lazily from [estimateOf] during the single rebuild.
  void restore(
    int itemCount, {
    Map<int, double> estimates = const <int, double>{},
    Map<int, double> measured = const <int, double>{},
  }) {
    _itemCount = itemCount;
    _measured = List<double?>.filled(itemCount, null);
    _estimates = List<double?>.filled(itemCount, null);
    _offsets = List<double>.filled(itemCount + 1, 0);
    for (final entry in estimates.entries) {
      final index = entry.key;
      if (index < 0 || index >= itemCount) continue;
      _estimates[index] = math.max(0.0, entry.value);
    }
    for (final entry in measured.entries) {
      final index = entry.key;
      if (index < 0 || index >= itemCount) continue;
      _measured[index] = math.max(0.0, entry.value);
    }
    _rebuild();
  }

  /// Extent this item got when it was laid out, if it ever was.
  double? measuredOf(int index) {
    if (index < 0 || index >= _itemCount) return null;
    return _measured[index];
  }

  /// Estimate cached for this item, if one was computed before.
  double? cachedEstimateOf(int index) {
    if (index < 0 || index >= _itemCount) return null;
    return _estimates[index];
  }

  double extentOf(int index) {
    final measured = _measured[index];
    if (measured != null) return measured;
    return _estimates[index] ??= math.max(0.0, estimateOf(index));
  }

  double get total => _offsets[_itemCount];

  double offsetOf(int index) {
    if (index <= 0) return 0;
    if (index >= _itemCount) return total;
    return _offsets[index];
  }

  /// Applies measured extents and updates the prefix sums from the earliest
  /// changed item instead of rebuilding the whole window.
  void apply(Map<int, double> measured) {
    var firstChanged = _itemCount;
    for (final entry in measured.entries) {
      final index = entry.key;
      if (index < 0 || index >= _itemCount) continue;
      final extent = math.max(0.0, entry.value);
      if (_measured[index] == extent) continue;
      _measured[index] = extent;
      if (index < firstChanged) firstChanged = index;
    }
    if (firstChanged < _itemCount) _rebuildFrom(firstChanged);
  }

  void _rebuild() => _rebuildFrom(0);

  void _rebuildFrom(int start) {
    var offset = start <= 0 ? 0.0 : _offsets[start];
    for (var index = start; index < _itemCount; index++) {
      _offsets[index] = offset;
      offset += extentOf(index);
    }
    _offsets[_itemCount] = offset;
  }

  /// Index of the item containing [offset], clamped to the item range.
  int indexAtOffset(double offset) {
    if (_itemCount == 0) return 0;
    if (offset <= 0) return 0;
    if (offset >= total) return _itemCount - 1;
    var low = 0;
    var high = _itemCount - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_offsets[middle] <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }
}
