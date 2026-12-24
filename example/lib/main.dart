import 'dart:math' as math;

import 'package:chat_anchor/chat_anchor.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_demo.dart';

void main() {
  runApp(const ChatAnchorExampleApp());
}

class ChatAnchorExampleApp extends StatelessWidget {
  const ChatAnchorExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'chat_anchor',
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF2196F3),
        useMaterial3: true,
      ),
      home: const ChatScreen(),
    );
  }
}

/// One chat message. Messages are ordered newest first so that index 0 sits at
/// the bottom of the reversed list.
class _Message {
  const _Message({
    required this.id,
    required this.text,
    required this.author,
    required this.time,
    this.quoteId,
    this.outgoing = false,
  });

  final int id;
  final String text;
  final String author;
  final String time;
  final int? quoteId;
  final bool outgoing;
}

const List<String> _authors = <String>[
  'Ada',
  'Lin',
  'Kai',
  'Noor',
  'Ivo',
  'Mei',
];

const List<String> _sentences = <String>[
  '今天的构建通过了，产物在 build/ 下。',
  'The jump animation now takes 300ms no matter how far the message is.',
  '我看了下 PageView 的实现，它其实也是只动两个页面。',
  'Can you check whether the quoted bubble keeps its radius?',
  '这里要注意：反向列表的偏移量是从底部开始算的。',
  '周末把段落折叠和跳转一起联调一下。',
  'Snapshot based transitions hide the intermediate positions completely.',
  '我把 600 条消息都生成了，最远的两条隔了差不多 300 屏。',
];

final List<_Message> _messages = _generateMessages(600);

final Map<int, _Message> _messagesById = <int, _Message>{
  for (final _Message message in _messages) message.id: message,
};

List<_Message> _generateMessages(int count) {
  final random = math.Random(7);
  final messages = <_Message>[];
  for (var index = 0; index < count; index++) {
    final id = count - index;
    final sentence = _sentences[random.nextInt(_sentences.length)];
    final repeats = 1 + random.nextInt(3);
    final text = List<String>.filled(repeats, sentence).join(' ');
    int? quoteId;
    if (index > 0 && index % 4 == 0) {
      final candidate = id - (2 + random.nextInt(30));
      if (candidate >= 1) {
        quoteId = candidate;
      }
    }
    messages.add(
      _Message(
        id: id,
        text: text,
        author: _authors[id % _authors.length],
        time: '${(id ~/ 60) % 24}:${(id % 60).toString().padLeft(2, '0')}',
        quoteId: quoteId,
        outgoing: id % 5 == 0,
      ),
    );
  }
  return messages;
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final ChatAnchorController _controller = ChatAnchorController();
  final math.Random _random = math.Random();
  String _status = '点一下引用气泡，跳到被引用的消息';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _jump(Object messageId, {ChatJumpOptions? options}) async {
    if (!_controller.isAttached) {
      return;
    }
    final watch = Stopwatch()..start();
    final result = await _controller.jumpToMessage(messageId, options: options);
    watch.stop();
    if (!mounted) {
      return;
    }
    setState(() {
      _status = switch (result) {
        ChatJumpResult(status: ChatJumpStatus.landed) =>
          '落到 #${result.index} · ${watch.elapsedMilliseconds}ms'
              '${result.exact ? '' : ' · 受边界限制'}'
              '${result.animated ? '' : ' · 无过渡'}',
        ChatJumpResult(status: ChatJumpStatus.notFound) => '没有找到这条消息',
        _ => '已被新的跳转取代',
      };
    });
  }

  void _jumpRandom({ChatJumpOptions? options}) {
    final target = _messages[_random.nextInt(_messages.length)];
    _jump(target.id, options: options);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('chat_anchor'),
        actions: <Widget>[
          IconButton(
            tooltip: 'ChatListView demo',
            icon: const Icon(Icons.view_list),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (BuildContext context) => const ChatListDemoPage(),
              ),
            ),
          ),
          IconButton(
            tooltip: '跳到最新',
            icon: const Icon(Icons.south),
            onPressed: () => _jump(_messages.first.id),
          ),
          IconButton(
            tooltip: '跳到最早',
            icon: const Icon(Icons.north),
            onPressed: () => _jump(_messages.last.id),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: Scrollbar(
              controller: _controller.scrollController,
              child: ChatAnchorView(
                controller: _controller,
                itemCount: _messages.length,
                itemIdBuilder: (int index) => _messages[index].id,
                itemBuilder: (BuildContext context, int index) {
                  final message = _messages[index];
                  return _MessageRow(
                    message: message,
                    quoted: _messagesById[message.quoteId],
                    onQuoteTap: _jump,
                  );
                },
              ),
            ),
          ),
          _JumpBar(
            status: _status,
            onRandom: () => _jumpRandom(),
            onRandomFade: () => _jumpRandom(
              options: const ChatJumpOptions(
                transition: ChatJumpTransition.fade,
              ),
            ),
            onRandomInstant: () => _jumpRandom(
              options: const ChatJumpOptions(
                transition: ChatJumpTransition.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _JumpBar extends StatelessWidget {
  const _JumpBar({
    required this.status,
    required this.onRandom,
    required this.onRandomFade,
    required this.onRandomInstant,
  });

  final String status;
  final VoidCallback onRandom;
  final VoidCallback onRandomFade;
  final VoidCallback onRandomInstant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                status,
                style: theme.textTheme.labelMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: onRandom,
                      child: const Text('远端跳转'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onRandomFade,
                      child: const Text('淡入'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onRandomInstant,
                      child: const Text('直跳'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({
    required this.message,
    required this.quoted,
    required this.onQuoteTap,
  });

  final _Message message;
  final _Message? quoted;
  final ValueChanged<int> onQuoteTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bubbleColor = message.outgoing
        ? scheme.primaryContainer
        : scheme.surfaceContainerHighest;
    final radius = BorderRadius.circular(14);
    final quotedMessage = quoted;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        message.outgoing ? 64 : 12,
        message.outgoing ? 12 : 2,
        message.outgoing ? 12 : 64,
        message.outgoing ? 2 : 12,
      ),
      child: Align(
        alignment: message.outgoing
            ? Alignment.centerRight
            : Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: message.outgoing
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 4, left: 6, right: 6),
              child: Text(
                '${message.author} · ${message.time}',
                style: theme.textTheme.labelSmall,
              ),
            ),
            ChatMessageHighlight(
              messageId: message.id,
              borderRadius: radius,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 320),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: bubbleColor,
                  borderRadius: radius,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (quotedMessage != null)
                      _QuotedBubble(
                        message: quotedMessage,
                        onTap: () => onQuoteTap(quotedMessage.id),
                      ),
                    Text(message.text, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuotedBubble extends StatelessWidget {
  const _QuotedBubble({required this.message, required this.onTap});

  final _Message message;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          decoration: BoxDecoration(
            color: scheme.surface.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(8),
            border: Border(left: BorderSide(color: scheme.primary, width: 3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                message.author,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                message.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
