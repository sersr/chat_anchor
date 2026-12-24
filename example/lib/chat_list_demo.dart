import 'dart:async';
import 'dart:math' as math;

import 'package:chat_anchor/chat_anchor.dart';
import 'package:material_ui/material_ui.dart';

/// How many messages one simulated `messages.getHistory` call returns.
const int _pageSize = 40;

/// One chat message. Ids grow with time, so the list is ordered oldest first.
class DemoMessage {
  const DemoMessage({
    required this.id,
    required this.text,
    required this.author,
    required this.outgoing,
  });

  final int id;
  final String text;
  final String author;
  final bool outgoing;

  String get time {
    final seconds = id * 37;
    final hour = 9 + (seconds ~/ 3600) % 12;
    final minute = (seconds ~/ 60) % 60;
    return '$hour:${minute.toString().padLeft(2, '0')}';
  }
}

const List<String> _authors = <String>['Ada', 'Lin', 'Kai', 'Noor', 'Mei'];

const List<String> _lines = <String>[
  '今天的构建通过了，产物在 build/ 下。',
  'The list keeps only the band around the viewport now.',
  '我往上划一点，它就会先把上一页取回来，不用等到边缘。',
  'Trim runs on the far end, so the near end never jumps.',
  '这条稍微长一点，用来验证估高不准时列表会自己修正：估算是固定的，实测按真实布局回填，然后再按新的前缀和定位。',
  'Jumping replaces the whole window with one page around the target.',
  'No ScrollView, no slivers: the render object paints the band itself.',
];

/// Roughly what the bubble will need. The list measures the real height after
/// layout and corrects the prefix sums, so being wrong here only costs a pass.
double _estimate(DemoMessage message) =>
    52 + (message.text.length / 46).ceil() * 18;

/// Builds [count] messages starting at [firstId], ascending.
List<DemoMessage> _page(int firstId, int count) {
  return <DemoMessage>[
    for (var index = 0; index < count; index++)
      DemoMessage(
        id: firstId + index,
        text: _lines[(firstId + index) % _lines.length],
        author: _authors[(firstId + index) % _authors.length],
        outgoing: (firstId + index) % 3 == 0,
      ),
  ];
}

/// A chat page built on [ChatListView]: lazy on both ends, trimming the far end,
/// preloading a page before the viewport reaches an edge.
class ChatListDemoPage extends StatefulWidget {
  const ChatListDemoPage({super.key});

  @override
  State<ChatListDemoPage> createState() => _ChatListDemoPageState();
}

class _ChatListDemoPageState extends State<ChatListDemoPage> {
  final ChatListController _controller = ChatListController();

  late final ChatListWindow<DemoMessage> _window = ChatListWindow<DemoMessage>(
    idOf: (DemoMessage message) => message.id,
    compareOf: (DemoMessage a, DemoMessage b) => a.id.compareTo(b.id),
    extentOf: _estimate,
    maxItems: 200,
    trimBatch: 60,
    keepItems: 40,
  );

  int _version = 0;
  bool _loadingOlder = false;
  bool _loadingNewer = false;
  int _firstVisible = 0;
  int _lastVisible = 0;
  String _note = 'opened on the newest page';

  @override
  void initState() {
    super.initState();
    // A chat opens on the newest messages; older ones come from the server.
    _window.replaceAll(
      _page(1000, _pageSize * 2),
      hasOlder: true,
      hasNewer: false,
    );
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || !_window.hasOlder) return;
    setState(() {
      _loadingOlder = true;
      _note = 'fetching an older page…';
    });
    final int boundary = _window.olderBoundaryId!;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    _window.merge(_page(boundary - _pageSize, _pageSize));
    setState(() {
      _loadingOlder = false;
      _note = 'older page of $_pageSize arrived';
      _version++;
      _trim();
    });
  }

  Future<void> _loadNewer() async {
    if (_loadingNewer || !_window.hasNewer) return;
    setState(() {
      _loadingNewer = true;
      _note = 'fetching a newer page…';
    });
    final int boundary = _window.newerBoundaryId!;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    _window.merge(_page(boundary + 1, _pageSize));
    setState(() {
      _loadingNewer = false;
      _note = 'newer page of $_pageSize arrived';
      _version++;
      _trim();
    });
  }

  /// Trims right after a page lands: a merge does not move the viewport, so
  /// the visible range does not change and the callback below never sees it.
  void _trim() {
    final first = _controller.firstVisibleIndex ?? _firstVisible;
    final last = _controller.lastVisibleIndex ?? _lastVisible;
    if (_window.trim(firstVisible: first, lastVisible: last)) {
      _version++;
      _note = 'trimmed the far end to ${_window.length} messages';
    }
  }

  /// Called after a frame, so loading and trimming are safe here.
  void _onVisibleRange(int first, int last) {
    _firstVisible = first;
    _lastVisible = last;

    _trim();

    setState(() {});

    if (first <= 6 && _window.hasOlder && !_loadingOlder) {
      unawaited(_loadOlder());
    }
    if (last >= _window.length - 7 && _window.hasNewer && !_loadingNewer) {
      unawaited(_loadNewer());
    }
  }

  /// Jumps to [id], loading a page around it when the window does not hold it.
  void _jumpTo(int id) {
    if (_window.indexOfId(id) < 0) {
      _window.replaceAll(_page(id - _pageSize, _pageSize * 2));
      setState(() {
        _version++;
        _note = 'loaded one page around $id, then jumped';
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _controller.jumpToId(id, fraction: 0.5);
      });
      return;
    }
    _controller.jumpToId(id, fraction: 0.5);
    setState(() => _note = 'jumped to $id');
  }

  void _pushNewest() {
    final int id = _window.newerBoundaryId! + 1;
    _window.merge(<DemoMessage>[
      DemoMessage(
        id: id,
        text: '新消息 $id：列表底部又长了一条。',
        author: 'Ada',
        outgoing: false,
      ),
    ]);
    setState(() {
      _version++;
      _note = 'new message $id appended';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _controller.jumpTo(_controller.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<DemoMessage> items = _window.items;

    return Scaffold(
      appBar: AppBar(title: const Text('ChatListView demo')),
      body: Column(
        children: <Widget>[
          _StatusBar(
            window: _window,
            first: _firstVisible,
            last: _lastVisible,
            pixels: _controller.pixels,
            maxScrollExtent: _controller.maxScrollExtent,
            note: _note,
            loading: _loadingOlder || _loadingNewer,
          ),
          const Divider(height: 1),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(color: theme.colorScheme.surface),
              child: ChatListView(
                controller: _controller,
                itemCount: items.length,
                windowVersion: _version,
                preloadItems: 20,
                initialAtEnd: true,
                itemIdBuilder: (int index) => items[index].id,
                itemEstimateBuilder: (int index) => _estimate(items[index]),
                onVisibleRangeChanged: _onVisibleRange,
                itemBuilder: (BuildContext context, int index) =>
                    _MessageBubble(message: items[index]),
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: <Widget>[
                FilledButton.tonal(
                  onPressed: () => _jumpTo(_window.olderBoundaryId! - 5000),
                  child: const Text('Jump far up'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () =>
                      _jumpTo(items[math.max(0, items.length ~/ 2)].id),
                  child: const Text('Jump to middle'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: _pushNewest,
                  child: const Text('Push a message'),
                ),
                const Spacer(),
                Text(
                  'window ${_window.length}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.window,
    required this.first,
    required this.last,
    required this.pixels,
    required this.maxScrollExtent,
    required this.note,
    required this.loading,
  });

  final ChatListWindow<DemoMessage> window;
  final int first;
  final int last;
  final double pixels;
  final double maxScrollExtent;
  final String note;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle? style = theme.textTheme.bodySmall?.copyWith(
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              _Chip(
                label: 'holding ${window.length}',
                hint: 'maxItems 200, trimBatch 60',
              ),
              _Chip(
                label: 'older ${window.hasOlder ? 'yes' : 'no'}',
                hint: 'from ${window.olderBoundaryId}',
              ),
              _Chip(
                label: 'newer ${window.hasNewer ? 'yes' : 'no'}',
                hint: 'to ${window.newerBoundaryId}',
              ),
              _Chip(label: 'visible $first..$last', hint: 'band + preload 20'),
              _Chip(
                label: 'px ${pixels.round()}',
                hint: 'max ${maxScrollExtent.round()}',
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              if (loading)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              Text(note, style: style),
            ],
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.hint});

  final String label;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Tooltip(
      message: hint,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSecondaryContainer,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message});

  final DemoMessage message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color background = message.outgoing
        ? theme.colorScheme.primaryContainer
        : theme.colorScheme.surfaceContainerHighest;
    final Color foreground = message.outgoing
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Align(
        alignment: message.outgoing
            ? Alignment.centerRight
            : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 7, 10, 5),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (!message.outgoing)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      message.author,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                Text(
                  message.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '#${message.id} · ${message.time}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: foreground.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
