import 'dart:math' as math;

/// Fenwick tree over non-negative extents.
///
/// It keeps offset lookups and single extent updates logarithmic instead of
/// rebuilding every suffix of the window after one block changes.
class _FenwickExtents {
  _FenwickExtents(List<double> values) : length = values.length {
    _values = List<double>.filled(length, 0);
    _tree = List<double>.filled(length + 1, 0);
    for (var i = 0; i < length; i++) {
      final value = _sanitize(values[i]);
      _values[i] = value;
      _tree[i + 1] += value;
      final parent = (i + 1) + ((i + 1) & -(i + 1));
      if (parent <= length) _tree[parent] += _tree[i + 1];
    }
  }

  factory _FenwickExtents.filled(int length, double value) =>
      _FenwickExtents(List<double>.filled(length, value));

  final int length;
  late List<double> _values;
  late List<double> _tree;
  double get total {
    var sum = 0.0;
    for (var i = length; i > 0; i -= i & -i) {
      sum += _tree[i];
    }
    return sum;
  }

  double valueAt(int index) {
    if (index < 0 || index >= length) return 0;
    return _values[index];
  }

  double prefix(int end) {
    if (end <= 0) return 0;
    if (end >= length) return total;
    var sum = 0.0;
    for (var i = end; i > 0; i -= i & -i) {
      sum += _tree[i];
    }
    return sum;
  }

  void setValue(int index, double value) {
    if (index < 0 || index >= length) return;
    final next = _sanitize(value);
    final previous = _values[index];
    if (previous == next) return;
    _values[index] = next;
    final delta = next - previous;
    for (var i = index + 1; i <= length; i += i & -i) {
      _tree[i] += delta;
    }
  }

  /// Index of the entry containing [offset], clamped to the populated range.
  int indexAtOffset(double offset) {
    if (length == 0) return 0;
    if (offset <= 0) return 0;
    if (offset >= total) return length - 1;
    var low = 0;
    var high = length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (prefix(middle) <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  static double _sanitize(double value) {
    if (!value.isFinite || value < 0) return 0.0;
    return value;
  }
}

/// Two-level extent model: items in the outer tree and materialized blocks in
/// a small inner tree owned by each item.
///
/// An item that was never materialized only has its estimated extent in the
/// outer tree. Its block count and block extents are not queried until it
/// enters the layout band, so a large window or a very long message does not
/// force eager splitting or estimating during the first layout.
class ChatListExtents {
  ChatListExtents({int itemCount = 0})
    : _items = _FenwickExtents.filled(math.max(0, itemCount), 0);

  _FenwickExtents _items;
  final Map<int, _FenwickExtents> _blocks = <int, _FenwickExtents>{};

  int get itemCount => _items.length;

  double get total => _items.total;

  double itemExtent(int index) => _items.valueAt(index);

  double offsetOfItem(int index) {
    if (index <= 0) return 0;
    if (index >= _items.length) return total;
    return _items.prefix(index);
  }

  /// Index of the item containing [offset], clamped to the item range.
  int itemAtOffset(double offset) {
    if (_items.length == 0) return 0;
    return _items.indexAtOffset(offset);
  }

  void setItemExtent(int index, double extent) {
    _items.setValue(index, extent);
  }

  /// Rebuilds the item tree for a new window while keeping block trees that
  /// belong to [keep] and were moved to their new indices by the caller.
  void resetItems(
    List<double> extents, {
    required Map<int, int> keepBlocksFrom,
  }) {
    _items = _FenwickExtents(extents);
    final moved = <int, _FenwickExtents>{};
    keepBlocksFrom.forEach((oldIndex, newIndex) {
      final blocks = _blocks[oldIndex];
      if (blocks == null) return;
      if (newIndex < 0 || newIndex >= extents.length) return;
      moved[newIndex] = blocks;
    });
    _blocks
      ..clear()
      ..addAll(moved);
    // Keep the outer tree in sync with the kept inner trees.
    for (final entry in _blocks.entries) {
      _items.setValue(entry.key, entry.value.total);
    }
  }

  bool hasBlocks(int item) => _blocks.containsKey(item);

  int blockCount(int item) {
    final blocks = _blocks[item];
    return blocks == null ? 1 : blocks.length;
  }

  double blockExtent(int item, int block) {
    final blocks = _blocks[item];
    if (blocks == null) {
      if (block != 0) return 0;
      return _items.valueAt(item);
    }
    return blocks.valueAt(block);
  }

  double blockOffset(int item, int block) {
    final blocks = _blocks[item];
    if (blocks == null) return 0;
    return blocks.prefix(block);
  }

  double offsetOfBlock(int item, int block) =>
      offsetOfItem(item) + blockOffset(item, block);

  int blockAtOffset(int item, double localOffset) {
    final blocks = _blocks[item];
    if (blocks == null) return 0;
    return blocks.indexAtOffset(localOffset);
  }

  /// Replaces the materialized block extents of [item] and updates its total
  /// extent in the outer tree.
  void setBlocks(int item, List<double> extents) {
    if (item < 0 || item >= _items.length) return;
    final blocks = _FenwickExtents(extents);
    _blocks[item] = blocks;
    _items.setValue(item, blocks.total);
  }

  void setBlockExtent(int item, int block, double extent) {
    final blocks = _blocks[item];
    if (blocks == null) {
      if (block == 0) _items.setValue(item, extent);
      return;
    }
    if (block < 0 || block >= blocks.length) return;
    blocks.setValue(block, extent);
    _items.setValue(item, blocks.total);
  }

  List<double>? blockExtentsOf(int item) {
    final blocks = _blocks[item];
    if (blocks == null) return null;
    return List<double>.generate(
      blocks.length,
      (index) => blocks.valueAt(index),
      growable: false,
    );
  }
}
