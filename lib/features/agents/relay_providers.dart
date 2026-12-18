import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../core/providers.dart';
import '../../core/settings_store.dart';
import '../../core/sync/drive_relay.dart';
import 'data/agent_relay.dart';
import 'presentation/agents_controller.dart';

/// Where the relay files live: Drive's app folder, or memory in demo mode
/// (one shared instance, so a demo desktop and phone see each other).
/// Null without Google.
final relayDriveProvider = Provider<RelayDrive?>((ref) {
  if (ref.watch(githubDemoProvider)) return _demoDrive;
  final google = ref.watch(googleAuthProvider);
  if (google == null || ref.watch(googleConnectedProvider).value != true) return null;
  return DriveRelay(google.client);
});

final _demoDrive = MemoryRelayDrive();

/// The desktop side, while Agents (beta) is on and Google is connected.
final relayHostProvider = Provider<AgentRelayHost?>((ref) {
  if (!ref.watch(agentsEnabledProvider)) return null;
  final drive = ref.watch(relayDriveProvider);
  if (drive == null) return null;
  final runs = ref.watch(agentRunRepoProvider);
  final chat = ref.watch(agentChatRepoProvider);
  return AgentRelayHost(
    drive: drive,
    keyring: ref.watch(secureStoreProvider),
    store: ref.watch(settingsStoreProvider),
    desktopName: Platform.localHostname,
    agents: RelayAgents(
      runs: () => runs.watchActive().first,
      threads: () => chat.watchThreads().first,
      messages: (id) => chat.watchMessages(id).first,
      approve: (r) => ref.read(agentActionsProvider).approve(r),
      reject: (r, reason) => ref.read(agentActionsProvider).reject(r, reason),
      reply: (threadId, text) async => chat.post(
        AgentMessage(
          id: 'msg-${DateTime.now().microsecondsSinceEpoch}',
          threadId: threadId,
          from: kUserAuthor,
          text: text,
          createdAt: DateTime.now(),
        ),
      ),
    ),
  );
});

/// The desktop's relay settings and phones; [RelayHostController.refresh]
/// after a change.
class RelayHostController extends AsyncNotifier<RelayHostConfig?> {
  Timer? _timer;

  @override
  Future<RelayHostConfig?> build() async {
    ref.onDispose(() => _timer?.cancel());
    final host = ref.watch(relayHostProvider);
    if (host == null) return null;
    final c = await host.config();
    if (c.share) _schedule(host);
    // Runs moving (a gate reached) publish within seconds.
    ref.listen(agentRunsProvider, (_, _) => _poke(host));
    return c;
  }

  void _schedule(AgentRelayHost host) {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(_tick(host)));
    unawaited(_tick(host));
  }

  Timer? _debounce;
  void _poke(AgentRelayHost host) {
    if (state.value?.share != true) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 5), () => unawaited(_tick(host)));
  }

  Future<void> _tick(AgentRelayHost host) async {
    try {
      await host.tick();
      if (ref.mounted) state = AsyncData(await host.config());
    } on Object catch (e) {
      if (ref.mounted) state = AsyncError(e, StackTrace.current);
    }
  }

  Future<void> _change(Future<void> Function(AgentRelayHost host, RelayHostConfig c) change) async {
    final host = ref.read(relayHostProvider);
    if (host == null) return;
    await change(host, await host.config());
    final c = await host.config();
    if (!ref.mounted) return;
    state = AsyncData(c);
    if (c.share) {
      _schedule(host);
    } else {
      _timer?.cancel();
    }
  }

  Future<void> setShare(bool on) => _change((h, c) => h.save(c.copyWith(share: on)));
  Future<void> setControl(bool on) => _change((h, c) => h.save(c.copyWith(control: on)));
  Future<void> approve(String phoneId) => _change((h, _) => h.approve(phoneId));
  Future<void> remove(String phoneId) => _change((h, _) => h.remove(phoneId));
}

final relayHostControllerProvider = AsyncNotifierProvider<RelayHostController, RelayHostConfig?>(
  RelayHostController.new,
);

/// The phone side.
final relayClientProvider = Provider<AgentRelayClient?>((ref) {
  if (ref.watch(capabilitiesProvider).hasLocalAgents) return null;
  final drive = ref.watch(relayDriveProvider);
  if (drive == null) return null;
  return AgentRelayClient(
    drive: drive,
    keyring: ref.watch(secureStoreProvider),
    store: ref.watch(settingsStoreProvider),
    phoneName: Platform.isAndroid ? 'Android phone' : Platform.localHostname,
  );
});

/// What the phone's Chats screen shows; polls every 30 s while something
/// waits (a sent command, a gate), else every 2 minutes.
class RelayViewController extends AsyncNotifier<RelayView?> {
  Timer? _timer;

  @override
  Future<RelayView?> build() async {
    ref.onDispose(() => _timer?.cancel());
    final client = ref.watch(relayClientProvider);
    if (client == null) return null;
    final v = await client.load();
    _schedule(v);
    return v;
  }

  void _schedule(RelayView v) {
    _timer?.cancel();
    final busy = v.pending.isNotEmpty || v.needsYou > 0;
    _timer = Timer(Duration(seconds: busy ? 30 : 120), () => unawaited(refresh()));
  }

  Future<void> refresh() async {
    final client = ref.read(relayClientProvider);
    if (client == null) return;
    try {
      final v = await client.load();
      if (!ref.mounted) return;
      state = AsyncData(v);
      _schedule(v);
    } on Object catch (e, st) {
      if (ref.mounted) state = AsyncError(e, st);
    }
  }

  Future<AppFailure?> send(RelayCommand cmd) async {
    final client = ref.read(relayClientProvider);
    if (client == null) return const AuthFailure('Connect Google to reach your desktop');
    final r = await client.send(cmd);
    await refresh();
    return r.errorOrNull;
  }
}

final relayViewProvider = AsyncNotifierProvider<RelayViewController, RelayView?>(RelayViewController.new);
