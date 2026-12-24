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

  /// Extent this item got when it was laid out, if it ever was.
  double? measuredOf(int index) {
    if (index < 0 || index >= _itemCount) return null;
    return _measured[index];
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

  /// Applies measured extents and rebuilds the prefix sums if anything moved.
  void apply(Map<int, double> measured) {
    var dirty = false;
    for (final entry in measured.entries) {
      final index = entry.key;
      if (index < 0 || index >= _itemCount) continue;
      final extent = math.max(0.0, entry.value);
      if (_measured[index] == extent) continue;
      _measured[index] = extent;
      dirty = true;
    }
    if (dirty) _rebuild();
  }

  void _rebuild() {
    var offset = 0.0;
    for (var index = 0; index < _itemCount; index++) {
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
