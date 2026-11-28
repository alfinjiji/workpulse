import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';
import 'package:xterm/xterm.dart';

import '../../../core/providers.dart';

enum TabStatus { connecting, open, closed }

/// One terminal tab. Holds the xterm buffer and the live session, so tabs
/// survive navigating away from the Terminal screen.
class TerminalTab {
  TerminalTab({required this.id, required this.kind, required this.title, this.server, this.containerId})
    : terminal = Terminal(maxLines: 10000);

  final String id;
  final TerminalKind kind;
  final String title;
  final ServerProfile? server;
  final String? containerId;
  final Terminal terminal;
  TabStatus status = TabStatus.connecting;
  int? exitCode;
  TerminalSession? _session;
  StreamSubscription<Uint8List>? _sub;

  bool get isProd => server?.isProd ?? false;

  Future<void> _attach(TerminalSession session, void Function() changed) async {
    _session = session;
    status = TabStatus.open;
    final decoder = const Utf8Decoder(allowMalformed: true);
    _sub = session.output.listen((bytes) => terminal.write(decoder.convert(bytes)));
    terminal.onOutput = (data) => session.write(Uint8List.fromList(utf8.encode(data)));
    terminal.onResize = (w, h, _, _) => session.resize(w, h);
    unawaited(
      session.exitCode.then((code) {
        status = TabStatus.closed;
        exitCode = code;
        terminal.write('\r\n[session ended${code == 0 ? '' : ' with code $code'}]\r\n');
        changed();
      }),
    );
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    await _session?.close();
  }
}

class TerminalTabsState {
  const TerminalTabsState({this.tabs = const [], this.activeId});
  final List<TerminalTab> tabs;
  final String? activeId;

  TerminalTab? get active => tabs.where((t) => t.id == activeId).firstOrNull ?? tabs.lastOrNull;
}

class TerminalTabsController extends Notifier<TerminalTabsState> {
  var _seq = 0;

  /// Every open tab, for cleanup on dispose (onDispose may not read `state`).
  final _live = <TerminalTab>{};

  @override
  TerminalTabsState build() {
    ref.onDispose(() {
      for (final t in _live) {
        unawaited(t.dispose());
      }
      _live.clear();
    });
    return const TerminalTabsState();
  }

  void _changed() {
    // Sessions can end after the controller is gone (e.g. on app shutdown).
    if (!ref.mounted) return;
    state = TerminalTabsState(tabs: state.tabs, activeId: state.activeId);
  }

  Future<TerminalTab> _open(TerminalTab tab, Future<AppResult<TerminalSession>> Function() connect) async {
    state = TerminalTabsState(tabs: [...state.tabs, tab], activeId: tab.id);
    _live.add(tab);
    final result = await connect();
    switch (result) {
      case Ok(:final value):
        await tab._attach(value, _changed);
      case Err(:final error):
        tab.status = TabStatus.closed;
        tab.terminal.write("Couldn't open the session: ${error.message}\r\n");
    }
    _changed();
    return tab;
  }

  Future<TerminalTab> openHost(Project project) => _open(
    TerminalTab(id: 't${_seq++}', kind: TerminalKind.host, title: 'host · ${project.localPath ?? '~'}'),
    () => ref.read(terminalLauncherProvider).hostShell(workingDirectory: project.localPath),
  );

  Future<TerminalTab> openContainer(ContainerInfo c) {
    final existing = state.tabs
        .where((t) => t.containerId == c.id && t.status != TabStatus.closed)
        .firstOrNull;
    if (existing != null) {
      activate(existing.id);
      return Future.value(existing);
    }
    return _open(
      TerminalTab(id: 't${_seq++}', kind: TerminalKind.container, title: c.name, containerId: c.id),
      () => ref.read(terminalLauncherProvider).containerShell(c.id),
    );
  }

  Future<TerminalTab> openSsh(ServerProfile server) => _open(
    TerminalTab(
      id: 't${_seq++}',
      kind: TerminalKind.ssh,
      title: '${server.isProd ? 'PROD' : server.env.name.toUpperCase()} · ${server.name}',
      server: server,
    ),
    () => ref.read(sshConnectorProvider).open(server),
  );

  void activate(String id) => state = TerminalTabsState(tabs: state.tabs, activeId: id);

  void next() {
    final tabs = state.tabs;
    if (tabs.length < 2) return;
    final i = tabs.indexWhere((t) => t.id == state.active?.id);
    activate(tabs[(i + 1) % tabs.length].id);
  }

  Future<void> close(String id) async {
    final tab = state.tabs.where((t) => t.id == id).firstOrNull;
    if (tab == null) return;
    final rest = state.tabs.where((t) => t.id != id).toList();
    state = TerminalTabsState(
      tabs: rest,
      activeId: state.activeId == id ? rest.lastOrNull?.id : state.activeId,
    );
    _live.remove(tab);
    await tab.dispose();
  }

  /// True when a server already has an open (or connecting) tab.
  bool isConnected(ServerProfile s) =>
      state.tabs.any((t) => t.server?.id == s.id && t.status != TabStatus.closed);
}

final terminalTabsProvider = NotifierProvider<TerminalTabsController, TerminalTabsState>(
  TerminalTabsController.new,
);
