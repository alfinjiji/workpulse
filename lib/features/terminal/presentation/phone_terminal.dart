import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart' as xt;

import '../../../core/router/routes.dart';
import '../../../core/theme/app_theme.dart';
import 'terminal_controller.dart';
import 'terminal_page.dart' show terminalTheme;

/// The terminal on a phone: full screen, a slim bar (red for production),
/// and rows of keys the soft keyboard lacks.
///
/// It opens read-first: no soft keyboard and no extra keys, so the whole
/// screen shows output. The keyboard button in the bar brings both up (and
/// puts them away); tapping the terminal opens just the soft keyboard.
class PhoneTerminal extends ConsumerStatefulWidget {
  const PhoneTerminal({super.key});

  @override
  ConsumerState<PhoneTerminal> createState() => _PhoneTerminalState();
}

class _PhoneTerminalState extends ConsumerState<PhoneTerminal> {
  final _focus = FocusNode(debugLabel: 'phone terminal');
  bool _keys = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _toggleKeys() {
    setState(() => _keys = !_keys);
    if (_keys) {
      _focus.requestFocus();
    } else {
      _focus.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = ref.watch(terminalTabsProvider);
    final active = tabs.active;
    if (active == null) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: const Key('phone.back'),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.go(AppRoute.servers.path),
          ),
          title: const Text('Terminal'),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'No open sessions. Pick a server on the Servers tab to connect.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textMuted),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: terminalTheme.background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PhoneTerminalBar(
              tab: active,
              count: tabs.tabs.length,
              keysShown: _keys,
              onToggleKeys: active.isLive ? _toggleKeys : null,
            ),
            Expanded(
              child: Container(
                key: Key('terminal.view.${active.id}'),
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
                child: xt.TerminalView(
                  active.terminal,
                  key: ValueKey(active.id),
                  theme: terminalTheme,
                  focusNode: _focus,
                  keyboardType: TextInputType.visiblePassword, // no autocorrect or suggestions
                  textStyle: const xt.TerminalStyle(fontFamily: AppFonts.mono, fontSize: 12),
                ),
              ),
            ),
            // Slides up from the bottom, so the terminal never jumps behind it.
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: active.isLive && _keys ? ExtraKeys(tab: active) : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhoneTerminalBar extends ConsumerWidget {
  const _PhoneTerminalBar({
    required this.tab,
    required this.count,
    required this.keysShown,
    required this.onToggleKeys,
  });

  final TerminalTab tab;
  final int count;
  final bool keysShown;

  /// Null while the session is not live: there is nothing to type into.
  final VoidCallback? onToggleKeys;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = tab.server;
    final prod = tab.isProd;
    final fg = prod ? AppColors.prodText : AppColors.text;
    final controller = ref.read(terminalTabsProvider.notifier);
    final state = tab.connectionLost
        ? 'connection lost'
        : switch (tab.status) {
            TabStatus.connecting => 'connecting…',
            TabStatus.open => s?.hostKeyFingerprint != null ? 'host key verified' : 'connected',
            TabStatus.closed => 'disconnected',
          };
    return Container(
      key: const Key('terminal.sshBanner'),
      height: 52,
      decoration: BoxDecoration(
        color: prod ? AppColors.prodBg : AppColors.surface,
        border: Border(
          bottom: BorderSide(color: prod ? AppColors.danger : AppColors.border, width: prod ? 2 : 1),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            key: const Key('phone.back'),
            tooltip: 'Back to servers',
            color: fg,
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.go(AppRoute.servers.path),
          ),
          Expanded(
            child: InkWell(
              key: const Key('terminal.switch'),
              onTap: count > 1 ? () => _pickTab(context, ref) : null,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (prod) ...[
                        Icon(Icons.warning_amber_rounded, size: 15, color: fg),
                        const SizedBox(width: 4),
                        Text(
                          'PROD',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                            color: fg,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          s == null ? tab.title : '${s.user}@${s.host}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.mono.copyWith(fontSize: 13, color: fg, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (count > 1) Icon(Icons.arrow_drop_down, size: 18, color: fg),
                    ],
                  ),
                  Text(
                    count > 1 ? '$state · $count sessions' : state,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: prod ? fg : AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ),
          if (tab.connectionLost && !tab.isLive)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: FilledButton(
                key: const Key('terminal.reconnect'),
                style: FilledButton.styleFrom(
                  backgroundColor: prod ? AppColors.danger : AppColors.accent,
                  minimumSize: const Size(0, 36),
                ),
                onPressed: () => controller.reconnect(tab.id),
                child: const Text('Reconnect'),
              ),
            ),
          if (onToggleKeys != null)
            IconButton(
              key: const Key('terminal.keysToggle'),
              tooltip: keysShown ? 'Hide keyboard' : 'Show keyboard',
              color: fg,
              isSelected: keysShown,
              style: IconButton.styleFrom(
                backgroundColor: keysShown ? (prod ? AppColors.danger : AppColors.accentBg) : null,
              ),
              icon: const Icon(Icons.keyboard_outlined),
              selectedIcon: Icon(Icons.keyboard_hide_outlined, color: prod ? Colors.white : AppColors.accent),
              onPressed: onToggleKeys,
            ),
          IconButton(
            key: const Key('terminal.close'),
            tooltip: tab.isLive ? 'Disconnect' : 'Close',
            color: fg,
            icon: Icon(tab.isLive ? Icons.link_off : Icons.close),
            onPressed: () => controller.close(tab.id),
          ),
        ],
      ),
    );
  }

  Future<void> _pickTab(BuildContext context, WidgetRef ref) async {
    final state = ref.read(terminalTabsProvider);
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final t in state.tabs)
              ListTile(
                key: Key('terminal.pick.${t.id}'),
                leading: Icon(
                  t.isProd ? Icons.warning_amber_rounded : Icons.terminal,
                  color: t.isProd ? AppColors.dangerText : AppColors.textSecondary,
                ),
                title: Text(t.title),
                subtitle: Text(t.isLive ? 'open' : 'disconnected'),
                selected: t.id == state.active?.id,
                onTap: () => Navigator.pop(context, t.id),
              ),
          ],
        ),
      ),
    );
    if (id != null) ref.read(terminalTabsProvider.notifier).activate(id);
  }
}

/// Esc, Tab, sticky Ctrl, arrows and the symbols that hide on a soft keyboard.
class ExtraKeys extends StatelessWidget {
  const ExtraKeys({super.key, required this.tab});

  final TerminalTab tab;

  static const _symbols = ['|', '/', '~', '-'];

  @override
  Widget build(BuildContext context) {
    final t = tab.terminal;
    Widget key(String label, VoidCallback onTap, {Key? k, String? tooltip, bool on = false}) => Expanded(
      child: Tooltip(
        message: tooltip ?? label,
        child: InkWell(
          key: k ?? Key('terminal.key.$label'),
          onTap: onTap,
          child: Container(
            height: 44,
            alignment: Alignment.center,
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: on ? AppColors.accent : AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Text(
              label,
              style: AppText.mono.copyWith(fontSize: 13, color: on ? Colors.white : AppColors.text),
            ),
          ),
        ),
      ),
    );
    void send(xt.TerminalKey k) {
      final ctrl = tab.ctrl.value;
      tab.ctrl.value = false;
      t.keyInput(k, ctrl: ctrl);
    }

    return Container(
      key: const Key('terminal.extraKeys'),
      color: AppColors.titleBar,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: ValueListenableBuilder<bool>(
        valueListenable: tab.ctrl,
        builder: (context, ctrl, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                key('Esc', () => send(xt.TerminalKey.escape)),
                key('Tab', () => send(xt.TerminalKey.tab)),
                key('Ctrl', () => tab.ctrl.value = !ctrl, tooltip: 'Hold Ctrl for the next key', on: ctrl),
                key('↑', () => send(xt.TerminalKey.arrowUp), k: const Key('terminal.key.up'), tooltip: 'Up'),
                for (final c in _symbols) key(c, () => t.textInput(c)),
              ],
            ),
            Row(
              children: [
                key('^C', () => t.textInput('\x03'), k: const Key('terminal.key.ctrlC'), tooltip: 'Ctrl+C'),
                key('^D', () => t.textInput('\x04'), k: const Key('terminal.key.ctrlD'), tooltip: 'Ctrl+D'),
                key(
                  '←',
                  () => send(xt.TerminalKey.arrowLeft),
                  k: const Key('terminal.key.left'),
                  tooltip: 'Left',
                ),
                key(
                  '↓',
                  () => send(xt.TerminalKey.arrowDown),
                  k: const Key('terminal.key.down'),
                  tooltip: 'Down',
                ),
                key(
                  '→',
                  () => send(xt.TerminalKey.arrowRight),
                  k: const Key('terminal.key.right'),
                  tooltip: 'Right',
                ),
                key('Home', () => send(xt.TerminalKey.home)),
                key('End', () => send(xt.TerminalKey.end)),
                key('PgUp', () => send(xt.TerminalKey.pageUp)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
