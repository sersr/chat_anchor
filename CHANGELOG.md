# 0.1.0

- `ChatAnchorView`: chat message list that jumps to any message with a
  fixed-length two-view transition (`slide`, `fade`, `none`).
- `ChatAnchorController`: `jumpToMessage` / `jumpToIndex` with
  `landed` / `notFound` / `cancelled` results.
- Target locating by exact extents or by estimate-and-refine layout passes.
- `ChatMessageHighlight`: fading highlight on the message a jump lands on.
