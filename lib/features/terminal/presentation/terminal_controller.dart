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
  StreamSubscription<String>? _sub;

  /// When the current session was opened (a container restart after this
  /// reconnects the tab).
  DateTime connectedAt = DateTime.now();

  bool get isProd => server?.isProd ?? false;

  /// Open or still connecting.
  bool get isLive => status != TabStatus.closed;

  Future<void> _attach(TerminalSession session, void Function() changed) async {
    _session = session;
    status = TabStatus.open;
    connectedAt = DateTime.now();
    // A chunk can end mid-character; the stream decoder keeps the rest.
    _sub = session.output
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(terminal.write);
    terminal.onOutput = (data) => session.write(Uint8List.fromList(utf8.encode(data)));
    terminal.onResize = (w, h, _, _) => session.resize(w, h);
    // The view may already have a size: start the new session at it.
    session.resize(terminal.viewWidth, terminal.viewHeight);
    unawaited(
      session.exitCode.then((code) {
        if (_session != session) return; // replaced by a reconnect
        status = TabStatus.closed;
        exitCode = code;
        terminal.write('\r\n[session ended${code == 0 ? '' : ' with code $code'}]\r\n');
        changed();
      }),
    );
  }

  Future<void> _detach() async {
    final sub = _sub, session = _session;
    _sub = null;
    _session = null;
    await sub?.cancel();
    await session?.close();
  }

  Future<void> dispose() => _detach();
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
    // A container that (re)starts outside WorkPulse reconnects its tabs.
    final events = ref
        .watch(dockerEngineProvider)
        .events()
        .where((e) => e.kind == DockerEventKind.start || e.kind == DockerEventKind.restart)
        .listen((e) {
          for (final t in _live.where(
            (t) => t.containerId == e.containerId && t.connectedAt.isBefore(e.at),
          )) {
            unawaited(_reconnect(t));
          }
        });
    ref.onDispose(events.cancel);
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

  /// Restarts a container, then reconnects every tab open on it.
  Future<AppFailure?> restartContainer(ContainerInfo c) async {
    final r = await ref.read(dockerEngineProvider).restart(c.id);
    if (r case Err(:final error)) return error;
    for (final t in _live.where((t) => t.containerId == c.id).toList()) {
      await _reconnect(t);
    }
    return null;
  }

  Future<void> _reconnect(TerminalTab tab) async {
    final id = tab.containerId;
    if (id == null || !_live.contains(tab)) return;
    tab.connectedAt = DateTime.now();
    await tab._detach();
    tab
      ..status = TabStatus.connecting
      ..terminal.write('\r\n[container restarted · reconnecting…]\r\n');
    _changed();
    final result = await ref.read(terminalLauncherProvider).containerShell(id);
    if (!ref.mounted || !_live.contains(tab)) {
      if (result case Ok(:final value)) await value.close();
      return;
    }
    switch (result) {
      case Ok(:final value):
        await tab._attach(value, _changed);
      case Err(:final error):
        tab.status = TabStatus.closed;
        tab.terminal.write("Couldn't reconnect: ${error.message}\r\n");
    }
    _changed();
  }

  /// Tabs whose session is still running (asked about before the window closes).
  int get liveCount => _live.where((t) => t.isLive).length;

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
