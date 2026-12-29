import 'dart:math' as math;

import 'chat_list_extents.dart';
import 'chat_list_types.dart';

double _sanitizeExtent(double value) {
  if (!value.isFinite || value < 0) return 0.0;
  return value;
}

class ChatListItemRecord {
  ChatListItemRecord({
    required this.id,
    required this.index,
    required double estimate,
  }) : estimate = _sanitizeExtent(estimate);

  final int id;
  int index;

  /// Estimated extent supplied by the owner. It is the only value needed
  /// until the item enters the layout band.
  double estimate;

  /// Measured height of an unmaterialized single-block item. Blocks of an
  /// unmaterialized item are never built, so this is only used by a host that
  /// reports a height before its item was materialized.
  double? singleMeasuredHeight;

  bool materialized = false;
  int blockCount = 1;
  List<double> blockEstimates = const <double>[];
  List<double?> blockMeasured = const <double?>[];
  int? structureVersion;

  int _versionEpoch = -1;
  int? _itemVersion;
  int _structureEpoch = -1;
  int? _cachedStructureVersion;
  List<int?>? _blockVersions;

  int? get cachedItemVersion => _versionEpoch < 0 ? null : _itemVersion;
  int? get cachedStructureVersion =>
      _structureEpoch < 0 ? null : _cachedStructureVersion;
}

class ChatListAnchor {
  const ChatListAnchor({
    required this.id,
    required this.index,
    required this.dy,
  });

  final int id;
  final int index;

  /// Distance between the anchor top and the viewport scroll offset.
  final double dy;
}

class ChatListWindowSync {
  const ChatListWindowSync({
    required this.changed,
    required this.oldIds,
    required this.indexById,
    this.anchor,
  });

  final bool changed;
  final List<int> oldIds;
  final Map<int, int> indexById;
  final ChatListAnchor? anchor;
}

/// Granular window structure of [ChatListView].
///
/// The window is keyed by stable item ids. Window changes move records instead
/// of rebuilding extents and never ask for block counts or block estimates of
/// items that have not entered the layout band. Block structures are
/// materialized lazily for viewport/cache items, while measurements survive
/// prepends, trims and index shifts.
class ChatListStructure {
  ChatListStructure({
    required this.itemIdOf,
    required this.estimateOf,
    required this.versionOf,
    this.blockVersionOf,
    this.structureVersionOf,
    this.blockCountOf,
    this.blockEstimateOf,
    this.hasBlockBuilder = false,
  }) {
    _extents = ChatListExtents(itemCount: 0);
  }

  int Function(int index) itemIdOf;
  double Function(int index) estimateOf;
  int Function(int index) versionOf;
  ChatListItemBlockVersionBuilder? blockVersionOf;
  ChatListItemStructureVersionBuilder? structureVersionOf;
  ChatListBlockCountBuilder? blockCountOf;
  ChatListBlockEstimateBuilder? blockEstimateOf;
  bool hasBlockBuilder;

  late ChatListExtents _extents;
  List<int> _ids = const <int>[];
  final Map<int, int> _indexById = <int, int>{};
  List<ChatListItemRecord> _records = const <ChatListItemRecord>[];
  int _versionEpoch = 0;

  int get itemCount => _records.length;

  List<int> get ids => _ids;

  int idAt(int index) => _ids[index];

  int? indexOfId(int id) => _indexById[id];

  ChatListItemRecord? recordAt(int index) {
    if (index < 0 || index >= _records.length) return null;
    return _records[index];
  }

  double itemExtent(int index) {
    if (index < 0 || index >= _records.length) return 0;
    return _extents.itemExtent(index);
  }

  double offsetOfItem(int index) => _extents.offsetOfItem(index);

  double get totalExtent => _extents.total;

  int itemAtOffset(double offset) => _extents.itemAtOffset(offset);

  double blockExtent(int index, int block) {
    final record = recordAt(index);
    if (record == null) return 0;
    if (!record.materialized) {
      return block == 0 ? itemExtent(index) : 0;
    }
    return _extents.blockExtent(index, block);
  }

  double blockOffset(int index, int block) {
    final record = recordAt(index);
    if (record == null || !record.materialized) return 0;
    return _extents.blockOffset(index, block);
  }

  double offsetOfBlock(int index, int block) =>
      offsetOfItem(index) + blockOffset(index, block);

  int blockAtOffset(int index, double localOffset) {
    final record = recordAt(index);
    if (record == null || !record.materialized) return 0;
    return _extents.blockAtOffset(index, localOffset);
  }

  int blockCountAt(int index) {
    final record = recordAt(index);
    if (record == null) return 1;
    return record.materialized ? record.blockCount : 1;
  }

  double? measuredBlockHeight(int index, int block) {
    final record = recordAt(index);
    if (record == null) return null;
    if (!record.materialized) {
      return block == 0 ? record.singleMeasuredHeight : null;
    }
    if (block < 0 || block >= record.blockMeasured.length) return null;
    return record.blockMeasured[block];
  }

  void invalidateVersions() {
    _versionEpoch++;
  }

  int itemVersionAt(int index) {
    final record = _records[index];
    if (record._versionEpoch == _versionEpoch && record._itemVersion != null) {
      return record._itemVersion!;
    }
    final version = versionOf(index);
    record
      .._versionEpoch = _versionEpoch
      .._itemVersion = version;
    return version;
  }

  int blockVersionAt(int index, int block) {
    final record = _records[index];
    final structureVersion = record.materialized
        ? (record.structureVersion ?? 0)
        : 0;
    final blockVersionOf = this.blockVersionOf;
    if (blockVersionOf == null) {
      return Object.hash(itemVersionAt(index), structureVersion);
    }
    if (record._versionEpoch != _versionEpoch) {
      record
        .._versionEpoch = _versionEpoch
        .._itemVersion = versionOf(index)
        .._blockVersions = null;
    }
    final versions = record._blockVersions ??= <int?>[];
    final count = math.max(
      block + 1,
      record.materialized ? record.blockCount : 1,
    );
    if (versions.length < count) {
      versions.addAll(List<int?>.filled(count - versions.length, null));
    }
    var version = versions[block];
    if (version == null) {
      version = blockVersionOf(index, block);
      versions[block] = version;
    }
    // A structure version change replaces block ranges even when the caller's
    // per-block content hash did not include the split; fold it in here.
    return Object.hash(version, structureVersion);
  }

  int _currentStructureVersion(int index, ChatListItemRecord record) {
    final callback = structureVersionOf;
    if (record._structureEpoch == _versionEpoch &&
        record._cachedStructureVersion != null) {
      return record._cachedStructureVersion!;
    }
    final version = callback != null ? callback(index) : itemVersionAt(index);
    record
      .._structureEpoch = _versionEpoch
      .._cachedStructureVersion = version;
    return version;
  }

  /// Ensures [index] has a materialized block structure before it is laid out.
  ///
  /// Returns true when the block structure was newly built or replaced.
  bool prepareItem(int index) {
    final record = _records[index];
    final structureVersion = _currentStructureVersion(index, record);
    if (record.materialized &&
        record.structureVersion == structureVersion &&
        _extents.hasBlocks(index)) {
      return false;
    }
    _materialize(index, record, structureVersion);
    return true;
  }

  void _materialize(
    int index,
    ChatListItemRecord record,
    int structureVersion,
  ) {
    var count = hasBlockBuilder && blockCountOf != null
        ? blockCountOf!(index)
        : 1;
    if (count < 1) count = 1;
    final oldCount = record.materialized ? record.blockCount : 1;
    final oldMeasured = record.blockMeasured;
    final estimates = <double>[];
    if (count <= 1) {
      estimates.add(record.estimate);
    } else {
      for (var block = 0; block < count; block++) {
        double value;
        if (blockEstimateOf != null) {
          value = blockEstimateOf!(index, block);
        } else {
          value = record.estimate / count;
        }
        estimates.add(_sanitizeExtent(value));
      }
    }
    final measured = List<double?>.filled(count, null);
    final copy = math.min(count, oldMeasured.length);
    for (var block = 0; block < copy; block++) {
      measured[block] = oldMeasured[block];
    }
    if (count == 1 &&
        measured[0] == null &&
        record.singleMeasuredHeight != null) {
      measured[0] = record.singleMeasuredHeight;
    }
    if (count == 1 &&
        measured[0] == null &&
        record.materialized &&
        oldCount == 1) {
      measured[0] = record.blockMeasured.isNotEmpty
          ? record.blockMeasured[0]
          : null;
    }
    final values = List<double>.generate(
      count,
      (block) => measured[block] ?? estimates[block],
      growable: false,
    );
    record
      ..materialized = true
      ..blockCount = count
      ..blockEstimates = estimates
      ..blockMeasured = measured
      ..structureVersion = structureVersion
      .._blockVersions = null;
    _extents.setBlocks(index, values);
  }

  bool setBlockHeight(int index, int block, double height) {
    if (index < 0 || index >= _records.length) return false;
    final record = _records[index];
    final next = _sanitizeExtent(height);
    if (!record.materialized) {
      if (block != 0) return false;
      final previous = itemExtent(index);
      record.singleMeasuredHeight = next;
      _extents.setItemExtent(index, next);
      return (previous - next).abs() > 0.0001;
    }
    if (block < 0 || block >= record.blockCount) return false;
    if (block >= record.blockMeasured.length) {
      record.blockMeasured = List<double?>.filled(record.blockCount, null);
    }
    final previous = _extents.blockExtent(index, block);
    record.blockMeasured[block] = next;
    _extents.setBlockExtent(index, block, next);
    return (previous - next).abs() > 0.0001;
  }

  /// Changes one block height addressed by stable id.
  ({int index, bool changed})? setBlockHeightById(
    int id,
    int block,
    double height,
  ) {
    final index = _indexById[id];
    if (index == null) return null;
    final record = _records[index];
    if (record.materialized && (block < 0 || block >= record.blockCount)) {
      return (index: index, changed: false);
    }
    if (!record.materialized && block != 0) {
      return (index: index, changed: false);
    }
    return (index: index, changed: setBlockHeight(index, block, height));
  }

  ChatListWindowSync syncWindow({
    required int itemCount,
    required double pixels,
    required double extentTop,
  }) {
    final oldIds = List<int>.from(_ids);
    final newIds = List<int>.generate(itemCount, itemIdOf);
    var same = oldIds.length == newIds.length;
    if (same) {
      for (var i = 0; i < oldIds.length; i++) {
        if (oldIds[i] != newIds[i]) {
          same = false;
          break;
        }
      }
    }
    final newIndexById = <int, int>{
      for (var i = 0; i < newIds.length; i++) newIds[i]: i,
    };
    if (same) {
      return ChatListWindowSync(
        changed: false,
        oldIds: oldIds,
        indexById: newIndexById,
      );
    }
    final anchor = _findAnchor(oldIds, newIndexById, pixels, extentTop);
    final oldIndexById = _indexById;
    final oldExtents = List<double>.generate(
      oldIds.length,
      (index) => _extents.itemExtent(index),
      growable: false,
    );
    final oldRecords = _records;
    final newRecords = List<ChatListItemRecord?>.filled(itemCount, null);
    final extents = List<double>.filled(itemCount, 0);
    final keepBlocksFrom = <int, int>{};
    for (var next = 0; next < itemCount; next++) {
      final id = newIds[next];
      final previousIndex = oldIndexById[id];
      if (previousIndex != null && previousIndex < oldRecords.length) {
        final record = oldRecords[previousIndex];
        record.index = next;
        newRecords[next] = record;
        extents[next] = oldExtents[previousIndex];
        if (_extents.hasBlocks(previousIndex)) {
          keepBlocksFrom[previousIndex] = next;
        }
      } else {
        newRecords[next] = ChatListItemRecord(
          id: id,
          index: next,
          estimate: estimateOf(next),
        );
        extents[next] = newRecords[next]!.estimate;
      }
    }
    _records = newRecords.cast<ChatListItemRecord>();
    _ids = newIds;
    _indexById
      ..clear()
      ..addAll(newIndexById);
    _extents.resetItems(extents, keepBlocksFrom: keepBlocksFrom);
    return ChatListWindowSync(
      changed: true,
      oldIds: oldIds,
      indexById: newIndexById,
      anchor: anchor,
    );
  }

  ChatListAnchor? _findAnchor(
    List<int> oldIds,
    Map<int, int> indexById,
    double pixels,
    double extentTop,
  ) {
    if (oldIds.isEmpty) return null;
    final shifts = <int, int>{};
    for (var index = 0; index < oldIds.length; index++) {
      final next = indexById[oldIds[index]];
      if (next == null) continue;
      final shift = next - index;
      shifts[shift] = (shifts[shift] ?? 0) + 1;
    }
    if (shifts.isEmpty) return null;
    var shift = shifts.keys.first;
    var best = shifts[shift]!;
    for (final entry in shifts.entries) {
      if (entry.value > best) {
        best = entry.value;
        shift = entry.key;
      }
    }
    final top = _wholeIndex(oldIds.length, extentTop);
    for (var index = top; index < oldIds.length; index++) {
      final id = oldIds[index];
      final next = indexById[id];
      if (next == null || next - index != shift) continue;
      return ChatListAnchor(
        id: id,
        index: next,
        dy: _extents.offsetOfItem(index) - pixels,
      );
    }
    for (var index = top - 1; index >= 0; index--) {
      final id = oldIds[index];
      final next = indexById[id];
      if (next == null || next - index != shift) continue;
      return ChatListAnchor(
        id: id,
        index: next,
        dy: _extents.offsetOfItem(index) - pixels,
      );
    }
    return null;
  }

  int _wholeIndex(int count, double extentTop) {
    final first = _extents.itemAtOffset(extentTop);
    if (first >= count - 1) return math.max(0, count - 1);
    return _extents.offsetOfItem(first) >= extentTop - 0.01 ? first : first + 1;
  }
}
