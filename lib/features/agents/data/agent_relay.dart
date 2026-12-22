import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/secure_storage.dart';
import '../../../core/settings_store.dart';

final _log = Logger('relay');

String _randomId() {
  final r = Random.secure();
  return List.generate(10, (_) => r.nextInt(36).toRadixString(36)).join();
}

/// What the host needs from the agents feature.
class RelayAgents {
  const RelayAgents({
    required this.runs,
    required this.threads,
    required this.messages,
    required this.approve,
    required this.reject,
    required this.reply,
  });

  final Future<List<AgentRun>> Function() runs;
  final Future<List<AgentThread>> Function() threads;
  final Future<List<AgentMessage>> Function(String threadId) messages;
  final Future<void> Function(AgentRun run) approve;
  final Future<void> Function(AgentRun run, String reason) reject;
  final Future<void> Function(String threadId, String text) reply;
}

/// The desktop side: reads phones' command files, applies what the rules
/// allow, and publishes the sealed snapshot with the relay key wrapped for
/// each approved phone.
class AgentRelayHost {
  AgentRelayHost({
    required this.drive,
    required this.keyring,
    required this.store,
    required this.agents,
    required this.desktopName,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const storeKey = 'relay.host';

  final RelayDrive drive;
  final SecureStore keyring;
  final SettingsStore store;
  final RelayAgents agents;
  final String desktopName;
  final DateTime Function() _clock;

  Future<RelayHostConfig> config() async {
    var c = RelayHostConfig.fromJson(await store.read(storeKey));
    if (c.desktopId.isEmpty) {
      c = c.copyWith(desktopId: _randomId());
      await save(c);
    }
    return c;
  }

  Future<void> save(RelayHostConfig c) => store.write(storeKey, c.toJson());

  Future<Uint8List> _key() async {
    final saved = await keyring.read(SecureKeys.relayKey);
    if (saved != null) return base64.decode(saved);
    return rotateKey();
  }

  /// A new relay key: removed phones can't read what comes next.
  Future<Uint8List> rotateKey() async {
    final key = RelayCrypto.newRelayKey();
    await keyring.write(SecureKeys.relayKey, base64.encode(key));
    return key;
  }

  Future<void> approve(String phoneId) async {
    final c = await config();
    await save(
      c.copyWith(phones: [for (final p in c.phones) p.id == phoneId ? p.copyWith(approved: true) : p]),
    );
  }

  /// Forgets the phone and rotates the key (it reaches the others re-wrapped).
  Future<void> remove(String phoneId) async {
    final c = await config();
    await save(
      c.copyWith(
        phones: [
          for (final p in c.phones)
            if (p.id != phoneId) p,
        ],
      ),
    );
    await rotateKey();
  }

  /// One pass: take in commands, then publish. Returns how many runs need you.
  Future<int> tick() async {
    var c = await config();
    if (!c.share) return 0;
    final key = await _key();
    final keyId = await RelayCrypto.keyId(key);
    final now = _clock();
    var runs = await agents.runs();

    // Commands from phones.
    final phones = {for (final p in c.phones) p.id: p};
    final results = {
      for (final e in c.results.entries)
        if (now.difference(e.value.$2) < const Duration(hours: 48)) e.key: e.value,
    };
    for (final name in await drive.list(kCommandsFilePrefix)) {
      final file = CommandsFile.decode(await drive.read(name) ?? '');
      if (file == null) continue;
      final known = phones[file.phoneId];
      if (known == null || known.publicKey != base64.encode(file.publicKey)) {
        // New (or reinstalled) phone: waits for approval.
        phones[file.phoneId] = RelayPhone(
          id: file.phoneId,
          name: file.phoneName,
          publicKey: base64.encode(file.publicKey),
          code: await RelayCrypto.code(file.publicKey),
        );
        continue;
      }
      if (file.sealed == null || file.keyId != keyId) continue; // stale key: refused
      final text = await RelayCrypto.open(key, file.sealed!, CommandsFile.context(file.phoneId));
      if (text == null) continue;
      for (final cmd in CommandsFile.decodeCommands(text)) {
        if (results.containsKey(cmd.id)) continue; // never twice
        final run = runs.where((r) => r.id == cmd.runId).firstOrNull;
        final r = checkCommand(cmd, now: now, controlOn: c.control, phoneApproved: known.approved, run: run);
        if (r == CommandResult.applied) {
          try {
            switch (cmd.kind) {
              case RelayCommandKind.approve:
                await agents.approve(run!);
              case RelayCommandKind.reject:
                await agents.reject(run!, cmd.text.isEmpty ? 'Rejected from ${known.name}' : cmd.text);
              case RelayCommandKind.reply:
                if (cmd.threadId != null && cmd.text.trim().isNotEmpty) {
                  await agents.reply(cmd.threadId!, cmd.text.trim());
                }
            }
          } on Object catch (e) {
            _log.warning('applying ${cmd.id} failed: $e');
            continue; // retried on the next pass
          }
          runs = await agents.runs(); // the next command sees the run as it is now
        }
        results[cmd.id] = (r, now);
      }
    }
    c = c.copyWith(phones: phones.values.toList(), results: results);
    await save(c);

    // Publish.
    final fresh = await agents.runs();
    final threads = await agents.threads();
    final waiting = {
      for (final r in fresh)
        if (r.status == AgentRunStatus.waiting && r.gate != null) r.id,
    };
    final snapshot = RelaySnapshot(
      runs: [for (final r in fresh) RelayRun.of(r)],
      threads: [
        for (final t in threads)
          relayThreadOf(
            t,
            await agents.messages(t.id),
            needsYou: t.runId != null && waiting.contains(t.runId),
          ),
      ],
      results: {for (final e in results.entries) e.key: e.value.$1},
    );
    final file = AgentsFile(
      desktopId: c.desktopId,
      desktopName: desktopName,
      heartbeat: now,
      needsYou: waiting.length,
      control: c.control,
      keyId: keyId,
      wrapped: {
        for (final p in c.phones)
          if (p.approved) p.id: await RelayCrypto.wrap(key, base64.decode(p.publicKey)),
      },
      sealed: await RelayCrypto.seal(key, snapshot.encode(), AgentsFile.context(c.desktopId)),
    );
    await drive.write(AgentsFile.fileName(c.desktopId), file.encode());
    return waiting.length;
  }
}

// ------------------------------------------------------------------ phone

/// The phone side: publishes its public key and commands, reads the newest
/// desktop's snapshot.
class AgentRelayClient {
  AgentRelayClient({
    required this.drive,
    required this.keyring,
    required this.store,
    required this.phoneName,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const storeKey = 'relay.phone';

  final RelayDrive drive;
  final SecureStore keyring;
  final SettingsStore store;
  final String phoneName;
  final DateTime Function() _clock;

  Future<(String, Uint8List, Uint8List)> _identity() async {
    final saved = await keyring.read(SecureKeys.relayPhoneKey);
    if (saved case final s? when s.split('|').length == 3) {
      final [id, priv, pub] = s.split('|');
      return (id, base64.decode(priv), base64.decode(pub));
    }
    final (priv, pub) = await RelayCrypto.newPhoneKey();
    final id = _randomId();
    await keyring.write(SecureKeys.relayPhoneKey, '$id|${base64.encode(priv)}|${base64.encode(pub)}');
    return (id, priv, pub);
  }

  Future<List<RelayCommand>> _pending() async {
    final raw = await store.read(storeKey);
    final list = raw is Map ? (raw['pending'] as List?) ?? const <Object?>[] : const <Object?>[];
    return [for (final c in list) ?RelayCommand.fromJson(c)];
  }

  Future<void> _savePending(List<RelayCommand> list) => store.write(storeKey, {
    'pending': [for (final c in list) c.toJson()],
  });

  /// Reads the newest desktop, drops answered or expired commands, and
  /// rewrites this phone's file (so a new desktop learns of it).
  Future<RelayView> load() async {
    final (id, priv, pub) = await _identity();
    final code = await RelayCrypto.code(pub);
    final newest = await newestHeader(drive);
    final wrapped = newest?.wrapped[id];
    final key = wrapped == null ? null : await RelayCrypto.unwrap(wrapped, priv);
    RelaySnapshot? snapshot;
    if (key != null) {
      final text = await RelayCrypto.open(key, newest!.sealed, AgentsFile.context(newest.desktopId));
      if (text != null) snapshot = RelaySnapshot.decode(text);
    }
    final now = _clock();
    final pending = [
      for (final c in await _pending())
        if (snapshot?.results[c.id] == null && now.difference(c.createdAt) < kCommandTtl) c,
    ];
    await _savePending(pending);
    await _publish(id, pub, key, pending);
    return RelayView(
      code: code,
      desktopName: newest?.desktopName,
      heartbeat: newest?.heartbeat,
      control: newest?.control ?? false,
      approved: key != null,
      needsYou: newest?.needsYou ?? 0,
      snapshot: snapshot,
      pending: pending,
    );
  }

  /// Queues [cmd] and publishes it; the desktop answers in its snapshot.
  Future<AppResult<void>> send(RelayCommand cmd) async {
    final (id, priv, pub) = await _identity();
    final view = await load();
    final wrapped = (await newestHeader(drive))?.wrapped[id];
    final key = wrapped == null ? null : await RelayCrypto.unwrap(wrapped, priv);
    if (!view.approved || key == null) {
      return const Err(AuthFailure('Approve this phone on the desktop first'));
    }
    final pending = [...view.pending, cmd];
    await _savePending(pending);
    await _publish(id, pub, key, pending);
    return const Ok(null);
  }

  Future<void> _publish(String id, Uint8List pub, Uint8List? key, List<RelayCommand> pending) async {
    final file = CommandsFile(
      phoneId: id,
      phoneName: phoneName,
      publicKey: pub,
      keyId: key == null ? null : await RelayCrypto.keyId(key),
      sealed: key == null
          ? null
          : await RelayCrypto.seal(key, CommandsFile.encodeCommands(pending), CommandsFile.context(id)),
    );
    await drive.write(CommandsFile.fileName(id), file.encode());
  }

  /// The plain header of the newest desktop (background check: no key).
  static Future<AgentsFile?> newestHeader(RelayDrive drive) async {
    AgentsFile? newest;
    for (final name in await drive.list(kAgentsFilePrefix)) {
      final f = AgentsFile.decode(await drive.read(name) ?? '');
      if (f != null && (newest == null || f.heartbeat.isAfter(newest.heartbeat))) newest = f;
    }
    return newest;
  }
}
