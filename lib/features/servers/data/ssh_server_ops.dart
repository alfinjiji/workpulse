import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart';

/// [ServerOps] over SSH: the probe and the allow-listed maintenance commands
/// of core `servers/server_ops.dart`, sent on stdin to `/bin/sh -s` (so the
/// login shell, fish or zsh, doesn't matter and nothing lands in argv).
class SshServerOps implements ServerOps {
  SshServerOps({required SshConnector ssh, DateTime Function()? clock})
    : _ssh = ssh,
      _clock = clock ?? DateTime.now;

  final SshConnector _ssh;
  final DateTime Function() _clock;

  static const _shell = '/bin/sh -s';

  @override
  Future<AppResult<ServerStats>> sample(ServerProfile server) async {
    final r = await _ssh.exec(
      server,
      _shell,
      stdin: utf8.encode(kServerProbeScript),
      timeout: const Duration(seconds: 30),
    );
    return switch (r) {
      Err(:final error) => Err(error),
      Ok(value: final res) => Ok(parseServerStats(res.stdout, at: _clock())),
    };
  }

  @override
  Future<AppResult<MaintenanceResult>> run(ServerProfile server, MaintenanceAction action) async {
    final String command;
    try {
      command = maintenanceCommand(action);
    } on ArgumentError catch (e) {
      return Err(UnknownFailure('${e.message}'));
    }
    final r = await _ssh.exec(
      server,
      _shell,
      stdin: utf8.encode('$command\n'),
      // Pruning a big build cache takes a while.
      timeout: const Duration(minutes: 5),
    );
    return switch (r) {
      Err(:final error) => Err(error),
      Ok(value: final res) => Ok(
        MaintenanceResult.of(
          exitCode: res.exitCode ?? -1,
          output: [res.stdout.trim(), res.stderr.trim()].where((s) => s.isNotEmpty).join('\n'),
        ),
      ),
    };
  }
}
