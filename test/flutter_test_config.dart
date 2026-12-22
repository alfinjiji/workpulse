import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/widgets/agent_avatar.dart';
import 'package:workpulse/features/deployments/presentation/running_deploys.dart';

/// Loads the app's bundled fonts so widget tests lay out text the way the
/// app does (the default test font is much wider than Inter), and stops the
/// agent avatars' endless animation.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> load(String family, String path) async {
    final bytes = File(path).readAsBytesSync();
    final loader = FontLoader(family)..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
  }

  await load('Inter', 'assets/fonts/Inter.ttf');
  await load('JetBrainsMono', 'assets/fonts/JetBrainsMono.ttf');
  // The thinking ring spins forever; pumpAndSettle would never settle.
  AgentAvatar.animate = false;
  // A running deploy's elapsed time ticks every second: same reason.
  ElapsedText.tick = false;
  await testMain();
}
