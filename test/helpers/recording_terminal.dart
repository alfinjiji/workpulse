import 'dart:typed_data';

import 'package:workpulse_core/workpulse_core.dart';

/// Records the bytes a shell is sent, to show a shortcut never reaches it.
class RecordingTerminalLauncher extends FakeTerminalLauncher {
  final sent = <int>[];

  @override
  Future<AppResult<TerminalSession>> hostShell({String? workingDirectory}) async => Ok(_Recording(sent));
}

class _Recording extends FakeTerminalSession {
  _Recording(this.sent);
  final List<int> sent;

  @override
  void write(Uint8List input) => sent.addAll(input);
}
