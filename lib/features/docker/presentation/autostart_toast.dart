import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';

/// "Starting `project` in 10 s · Cancel", then starts it unless cancelled.
void showAutostartToast(BuildContext context, WidgetRef ref, Project project) {
  const delay = Duration(seconds: 10);
  final switcher = ref.read(projectSwitcherProvider);
  final controller = ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      duration: delay,
      // Times out (then starts the project) even though it has an action; no
      // close icon, so the only choices are Cancel or waiting.
      persist: false,
      showCloseIcon: false,
      content: _Countdown(name: project.name, from: delay.inSeconds),
      action: SnackBarAction(label: 'Cancel', onPressed: () {}),
    ),
  );
  unawaited(
    controller.closed.then((reason) {
      if (reason != SnackBarClosedReason.action) unawaited(switcher.activate(project));
    }),
  );
}

class _Countdown extends StatefulWidget {
  const _Countdown({required this.name, required this.from});
  final String name;
  final int from;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  late int _left = widget.from;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_left > 1) setState(() => _left--);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text('Starting ${widget.name} in $_left s');
}
