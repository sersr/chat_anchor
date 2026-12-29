import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Creates a block child and returns its render object.
typedef ChatListEnsureChild =
    RenderBox Function(
      int index,
      int block,
      int id,
      int blockCount,
      int version,
    );

/// Builds the widget of the item at [index].
typedef ChatListItemBuilder = Widget Function(BuildContext context, int index);

/// Number of layout blocks of the item at [index].
///
/// A long message can be divided into independent blocks so the list lays out
/// only the blocks that intersect the viewport instead of the whole message.
typedef ChatListBlockCountBuilder = int Function(int index);

/// Extent assumed for one block of an item before it is laid out.
typedef ChatListBlockEstimateBuilder = double Function(int index, int block);

/// Builds one block of a multi-block item.
typedef ChatListItemBlockBuilder =
    Widget Function(BuildContext context, int index, int block);

/// Wraps a built item and reports whether it is inside the viewport.
///
/// The same [ValueListenable] stays attached to the item while it is cached,
/// so pausing work for cached offscreen items does not rebuild the list.
typedef ChatListItemVisibilityBuilder =
    Widget Function(
      BuildContext context,
      int index,
      ValueListenable<bool> visible,
      Widget child,
    );

/// Version of one block of an item.
///
/// The list only rebuilds the block whose version changed while keeping the
/// other blocks of the same item alive.
typedef ChatListItemBlockVersionBuilder = int Function(int index, int block);

/// Version of the block structure (block count and split ranges) of an item.
///
/// Structural changes are rare compared with meta, reaction or selection
/// updates. When this callback is supplied, the list does not ask for the
/// block count again unless this version changes.
typedef ChatListItemStructureVersionBuilder = int Function(int index);
