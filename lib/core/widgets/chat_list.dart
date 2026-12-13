import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// One message in a [ChatList].
@immutable
class ChatEntry {
  const ChatEntry({required this.id, required this.child, this.mine = false});
  final String id;

  /// Written by the user.
  final bool mine;
  final Widget child;
}

/// A chat's messages, kept in view: the user's own message scrolls to the
/// bottom, a new reply scrolls to where it starts, and someone reading further
/// up gets a "New message" button instead of being moved.
class ChatList extends StatefulWidget {
  const ChatList({
    super.key,
    required this.conversation,
    required this.entries,
    this.header,
    this.padding = const EdgeInsets.fromLTRB(22, 16, 22, 16),
  });

  /// Changes when another chat is shown.
  final Object? conversation;
  final List<ChatEntry> entries;

  /// Shown above the first message.
  final Widget? header;
  final EdgeInsets padding;

  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  /// How close to the end still counts as reading the newest message.
  static const _nearEnd = 80.0;

  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};

  /// The first reply the user hasn't been shown.
  String? _unseen;

  /// A scroll to the end is waiting for the next frame.
  var _following = false;
  var _height = 0.0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _after(_toEnd);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool get _atEnd {
    if (_following || !_scroll.hasClients || !_scroll.position.hasContentDimensions) return true;
    return _scroll.position.maxScrollExtent - _scroll.position.pixels <= _nearEnd;
  }

  void _onScroll() {
    if (_unseen != null && _atEnd) setState(() => _unseen = null);
  }

  void _after(VoidCallback f) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) f();
  });

  void _toEnd() {
    _following = false;
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  void _toStartOf(String id) {
    final target = _keys[id]?.currentContext;
    if (target != null) Scrollable.ensureVisible(target);
  }

  void _follow() {
    _following = true;
    _after(_toEnd);
  }

  @override
  void didUpdateWidget(ChatList old) {
    super.didUpdateWidget(old);
    final switched = old.conversation != widget.conversation;
    if (switched) _unseen = null;
    if (switched || old.entries.isEmpty) {
      if (widget.entries.isNotEmpty) _follow();
      return;
    }
    final known = {for (final e in old.entries) e.id};
    final added = [
      for (final e in widget.entries)
        if (!known.contains(e.id)) e,
    ];
    if (added.isEmpty) return;
    final reply = added.skip(added.lastIndexWhere((e) => e.mine) + 1).firstOrNull;
    final sent = added.any((e) => e.mine);
    if (reply == null) {
      _unseen = null;
      _follow();
    } else if (sent || _atEnd) {
      _unseen = null;
      _after(() {
        _following = false;
        _toStartOf(reply.id);
      });
    } else {
      _unseen ??= reply.id;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ids = {for (final e in widget.entries) e.id};
    _keys.removeWhere((id, _) => !ids.contains(id));
    return LayoutBuilder(
      builder: (context, box) {
        // The pinned rows below (thinking, composer) resize the list: stay
        // on the newest message if the user was there.
        if (box.maxHeight < _height && _atEnd) _follow();
        _height = box.maxHeight;
        return Stack(
          children: [
            Positioned.fill(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: widget.padding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ?widget.header,
                    for (final e in widget.entries)
                      KeyedSubtree(key: _keys.putIfAbsent(e.id, GlobalKey.new), child: e.child),
                  ],
                ),
              ),
            ),
            if (_unseen case final id?)
              Positioned(
                left: 0,
                right: 0,
                bottom: 10,
                child: Center(
                  child: OutlinedButton.icon(
                    key: const Key('chat.newMessage'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: AppColors.navActive,
                      minimumSize: const Size(0, 32),
                    ),
                    onPressed: () {
                      setState(() => _unseen = null);
                      _toStartOf(id);
                    },
                    icon: const Icon(Icons.arrow_downward, size: 14),
                    label: const Text('New message'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
