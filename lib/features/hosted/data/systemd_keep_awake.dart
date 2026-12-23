import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

import 'docker_hosted_app_repo.dart';

/// A user service that holds a sleep inhibitor while the charger is in.
/// Closing the lid is a separate setting of the desktop and is not covered.
class SystemdKeepAwake implements KeepAwake {
  SystemdKeepAwake({required this.unitDir, ToolRunner run = runCommand}) : _run = run;

  static const unit = 'workpulse-keep-awake.service';

  /// `~/.config/systemd/user`.
  final String unitDir;
  final ToolRunner _run;

  static const _onMains = 'grep -qx 1 /sys/class/power_supply/A*/online';

  static const unitFile =
      '''
[Unit]
Description=WorkPulse: stay awake on mains power for hosted apps

[Service]
ExecStart=/bin/sh -c 'while :; do if $_onMains; then systemd-inhibit --what=sleep:idle --who=WorkPulse --why="Hosted apps are running" --mode=block sh -c "while $_onMains; do sleep 30; done"; else sleep 30; fi; done'
Restart=on-failure

[Install]
WantedBy=default.target
''';

  Future<ToolResult> _systemctl(List<String> args) => _run('systemctl', ['--user', ...args]);

  @override
  Future<bool> isOn() async => (await _systemctl(['is-enabled', unit])).code == 0;

  @override
  Future<AppResult<void>> set({required bool on}) async {
    final file = File(p.join(unitDir, unit));
    try {
      if (on) {
        await file.parent.create(recursive: true);
        await file.writeAsString(unitFile);
        await _systemctl(['daemon-reload']);
        final r = await _systemctl(['enable', '--now', unit]);
        if (r.code != 0) return Err(UnknownFailure('Could not start the keep-awake service: ${r.out}'));
      } else {
        final r = await _systemctl(['disable', '--now', unit]);
        if (r.code != 0 && file.existsSync()) {
          return Err(UnknownFailure('Could not stop the keep-awake service: ${r.out}'));
        }
        if (file.existsSync()) await file.delete();
        await _systemctl(['daemon-reload']);
      }
      return const Ok(null);
    } on FileSystemException catch (e) {
      return Err(UnknownFailure('Could not write the service: ${e.message}'));
    }
  }
}
