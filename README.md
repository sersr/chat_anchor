# chat_anchor

Tap a quoted message, land on the original message — **in constant time**, no matter how far away it is.

Most "scroll to message" implementations animate the scroll offset across every pixel in between. When the quoted message is three hundred screens away, that either takes seconds or has to be interrupted half way. `chat_anchor` separates the two concerns:

1. **the list is repositioned in one step** (however far the target is), and
2. **the change is shown as a transition between exactly two views** — the one you were looking at and the one the target lives in — the same way a page view swaps one page for another.

Jump cost is therefore bounded by a couple of layout passes plus `duration`, independent of the distance, and the intermediate messages are never shown.

## Preview of the moving parts

```
 freezes the old viewport              moves the list               plays a fixed length
 ┌───────────────────┐   ┌──────────────────────┐   ┌───────────────────────────────┐
 │ message 1201      │   │  capture + relocate  │   │ two pages slide together      │
 │ message 1200      │ → │  (1..4 layout passes)│ → │ seam sweeps across the screen │
 │ message 1199      │   │                      │   │ target flashes                │
 └───────────────────┘   └──────────────────────┘   └───────────────────────────────┘
```

## Usage

```dart
class _ChatState extends State<Chat> {
  final ChatAnchorController _anchor = ChatAnchorController();

  @override
  void dispose() {
    _anchor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChatAnchorView(
      controller: _anchor,
      reverse: true,
      padding: const EdgeInsets.symmetric(vertical: 12),
      itemCount: messages.length,
      itemIdBuilder: (int index) => messages[index].id,
      itemBuilder: (BuildContext context, int index) {
        final message = messages[index];
        return MessageRow(
          message: message,
          // the reply preview of a bubble
          onTapQuote: (Object quotedId) => _anchor.jumpToMessage(quotedId),
        );
      },
    );
  }
}
```

Wrap each bubble so the landing is visible:

```dart
ChatMessageHighlight(
  messageId: message.id,
  borderRadius: BorderRadius.circular(14),
  child: Bubble(message),
)
```

That is the whole integration. `ChatAnchorView` builds the scrollable itself (`SliverList`, or `SliverVariedExtentList` when you pass `itemExtentBuilder`), so you do not need a `ScrollController` of your own — add scroll listeners to `ChatAnchorController.scrollController` instead.

## API

### `ChatAnchorView`

| parameter | default | meaning |
| --- | --- | --- |
| `controller` | required | `ChatAnchorController` that drives jumps |
| `itemCount` / `itemBuilder` | required | the messages |
| `itemIdBuilder` | `null` | index → stable message id, used by `jumpToMessage` and by the highlight |
| `itemExtentBuilder` | `null` | exact message heights; makes long jumps land in a single pass |
| `reverse` | `true` | `true` for chats (index `0` at the bottom) |
| `padding`, `physics` | — | passed to the list |
| `transition` | `ChatJumpTransition.slide` | `slide`, `fade` or `none` |
| `duration` | `300ms` | length of the whole jump, independent of distance |
| `curve` | `Curves.easeOutCubic` | curve of the transition |
| `alignment` | `0.32` | where the target ends up: `0` = top edge, `1` = bottom edge |
| `highlight` / `highlightDuration` | `true` / `1500ms` | flash the target once after landing |
| `animateWhenVisible` | `false` | play a transition even when the target is already on screen |
| `estimatedItemExtent` | `72` | starting guess when `itemExtentBuilder` is absent |
| `maxLocatePasses` | `4` | layout passes spent locating the target |
| `cacheExtent` | `null` | extra content built beyond the viewport; steadier extents |
| `autoScrollbar` | `false` | keep the scrollbar Flutter inserts on desktop; see below |
| `onJump` | `null` | callback with the outcome of every jump |


### Scrollbars

Flutter builds the desktop scrollbar *inside* the scroll view, so it would be
part of the captured frame and slide away with the old page. It is therefore
off by default: wrap the view in your own `Scrollbar` instead, which lives
outside the captured region.

```dart
Scrollbar(
  controller: controller.scrollController,
  child: ChatAnchorView(controller: controller, ...),
)
```

That scrollbar also follows the slide: while a transition runs the position
reports interpolated offsets, so the thumb travels with the pages instead of
jumping to the target first.

A list that builds lazily revises its `maxScrollExtent` on almost every frame,
because the extent is extrapolated from the items built so far. Followed frame
by frame that makes the thumb step backwards. The position therefore reports a
smoothed extent while scrolling and snaps to the real one when the scroll ends,
so the thumb moves one way only. `cacheExtent` helps too: more built content
means a better estimate.

### `ChatAnchorController`

```dart
Future<ChatJumpResult> jumpToMessage(Object messageId, {ChatJumpOptions? options});
Future<ChatJumpResult> jumpToIndex(int index, {ChatJumpOptions? options});
ScrollController get scrollController;
bool get isAttached;
bool get isJumping;
```

`ChatJumpResult.status` is `landed`, `notFound` or `cancelled` (a newer jump superseded this one). `exact` is `false` when the list hit its scroll bounds before the target could reach `alignment` — the message too close to the beginning or the end of the conversation.

`ChatJumpOptions` overrides `transition`, `duration`, `curve`, `alignment`, `highlight` and `animateWhenVisible` for a single jump.

### `ChatMessageHighlight`

Wraps one bubble and replays a fading tint whenever a jump lands on `messageId`. Outside a `ChatAnchorView` it renders its child unchanged.

## How the target is located

`ChatAnchorView` always repositions with `jumpTo`, then measures the laid-out target and corrects the offset, so the landing is exact rather than estimated:

- **with `itemExtentBuilder`** the offset is computed up front from the known extents, so a jump costs one pass. This is also the mode that keeps the scroll extent stable for very long conversations (`SliverVariedExtentList`).
- **without it** the view jumps to `index * estimatedItemExtent`, and when the target is not laid out yet it learns the real average extent from the closest message on screen and tries again, up to `maxLocatePasses` times. For chats with roughly uniform bubbles this converges in two passes.

Everything above happens while the old viewport is frozen on screen, so none of the intermediate positions are visible.

## Notes

- Each transition captures one or two viewport frames (`RenderRepaintBoundary.toImage` at the device pixel ratio, released right after the animation). If the rasterizer is unavailable the jump degrades to an instant reposition and still lands and highlights correctly.
- `alignment` is visual: `0.32` leaves roughly a third of the screen of context above the target, for reversed and non-reversed lists alike. For the last messages of a conversation it is clamped by the scroll bounds, which is reported as `exact: false`.
- Jumps are not scroll animations: the list ends at the target offset and `ScrollController` listeners fire once per reposition pass.
- Sticky date headers drawn as *list items* work; headers drawn as overlays above the list are not part of the transition.
- Message ids must be unique within the list.
- Built and tested with Flutter 3.52 / Dart 3.15. Requires `SliverVariedExtentList` (Flutter 3.13) and `Color.withValues` (Flutter 3.27).

## Example

```bash
cd example
flutter run
```

The example generates 600 messages with variable bubble heights, quotes and a bottom bar that jumps to a random message with each transition type, plus a stopwatch so you can see that the duration does not depend on the distance.

## Tests

```bash
flutter test
```

Covers reversed and non-reversed lists, the exact-extent path, missing ids, the highlight, the snapshot transition and cancellation.
