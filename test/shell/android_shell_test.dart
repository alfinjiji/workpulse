import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/file_saver.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/logging/app_logging.dart';
import 'package:workpulse/core/platform/absent_docker.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/shell/window_controls.dart';
import 'package:workpulse/features/servers/data/ssh_key_scanner.dart';
import 'package:workpulse/features/update/data/github_updater.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

/// Everything switched on, as a settings file carried over from a desktop might.
MemorySettingsStore allPreviews() => MemorySettingsStore()
  ..values[AppSettingsController.key] = const AppSettings(
    pipelinesEnabled: true,
    agentsEnabled: true,
  ).toJson();

void main() {
  testWidgets('desktop-only screens have no entry and no way in', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, settings: allPreviews());
    for (final route in [AppRoute.local, AppRoute.agents, AppRoute.chats, AppRoute.deployments]) {
      expect(find.byKey(Key('nav.${route.name}')), findsNothing, reason: route.name);
    }
    final router = c.read(routerProvider);
    for (final route in [AppRoute.local, AppRoute.usage, AppRoute.agents, AppRoute.requirement]) {
      router.go(route.path);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, AppRoute.board.path, reason: route.name);
    }
    // The phone's own views: Chats relays the desktop's agents, Deployments
    // shows the synced pipeline projects' runs (both under More).
    for (final route in [AppRoute.chats, AppRoute.deployments]) {
      router.go(route.path);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, route.path, reason: route.name);
    }
    expect(c.read(agentsEnabledProvider), isFalse);
    expect(c.read(pipelinesEnabledProvider), isFalse);
  });

  testWidgets('no window buttons, project pill or desktop settings', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android, settings: allPreviews());
    for (final label in ['Minimise', 'Maximise', 'Close']) {
      expect(find.bySemanticsLabel(label), findsNothing, reason: label);
    }
    c.read(routerProvider).go(AppRoute.settings.path);
    await tester.pumpAndSettle();
    for (final tab in ['docker', 'pipelines', 'agents']) {
      expect(find.byKey(Key('settings.tab.$tab')), findsNothing, reason: tab);
    }
    await tester.tap(find.byKey(const Key('settings.tab.servers')));
    await tester.pumpAndSettle();
    expect(find.text('Log SSH sessions'), findsNothing);
    await tester.tap(find.byKey(const Key('settings.tab.updates')));
    await tester.pumpAndSettle();
    expect(find.text('Preview features'), findsNothing);
  });

  testWidgets('the terminal offers no shell on the device', (tester) async {
    final c = await pumpApp(tester, capabilities: Capabilities.android);
    c.read(routerProvider).go(AppRoute.terminal.path);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('terminal.new')), findsNothing);
    expect(find.textContaining('Host shell in'), findsNothing);
    expect(find.text('LOCAL CONTAINERS'), findsNothing);
    expect(find.text('Connect to a server from Settings → Servers.'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('No sessions open'), findsOneWidget);
  });

  testWidgets('the Update page sends an APK to the release page', (tester) async {
    final links = RecordingLinkOpener();
    final updater = FakeUpdater()..installKind = InstallKind.apk;
    final c = await pumpApp(
      tester,
      capabilities: Capabilities.android,
      links: links,
      overrides: [updaterProvider.overrideWithValue(updater)],
    );
    c.read(routerProvider).go(AppRoute.update.path);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update.command')), findsNothing);
    expect(find.textContaining('.deb'), findsNothing);
    await tester.tap(find.byKey(const Key('update.page.releasePage')));
    await tester.pumpAndSettle();
    expect(links.opened.single.path, '/alfinjiji/workpulse/releases/tag/v1.2.0');
    expect(find.byKey(const Key('update.page.apk')), findsNothing, reason: 'this release has no APK');
  });

  testWidgets('the Update page downloads the release APK on a phone', (tester) async {
    final links = RecordingLinkOpener();
    final apk = Uri.parse(
      'https://github.com/alfinjiji/workpulse/releases/download/v1.2.0/workpulse_1.2.0.apk',
    );
    final updater = FakeUpdater()
      ..installKind = InstallKind.apk
      ..offered = Release(version: '1.2.0', notes: 'New', publishedAt: DateTime(2026, 12, 1), apkUrl: apk);
    final c = await pumpApp(
      tester,
      size: const Size(390, 844),
      capabilities: Capabilities.android,
      links: links,
      overrides: [updaterProvider.overrideWithValue(updater)],
    );
    c.read(routerProvider).go(AppRoute.update.path);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('update.page.apk')));
    await tester.tap(find.byKey(const Key('update.page.apk')));
    await tester.pumpAndSettle();
    expect(links.opened.single, apk);
  });

  test('without capabilities: no window manager, no Docker socket, no folder scan', () async {
    final c = ProviderContainer.test(
      overrides: [
        capabilitiesProvider.overrideWithValue(Capabilities.android),
        githubDemoProvider.overrideWithValue(false),
      ],
    );
    expect(c.read(windowControlsProvider), isA<NoopWindowControls>());
    expect(c.read(dockerEngineProvider), isA<AbsentDockerEngine>());
    expect(c.read(workspaceSourceProvider), isA<NoWorkspaceSource>());
    expect(c.read(desktopNotifierProvider), isNull);
  });

  test('Android keeps secrets in the Keystore only, never in a file', () {
    expect(defaultSecureStore(android: true), isA<KeyringSecureStore>());
    expect(defaultSecureStore(android: false), isA<ResilientSecureStore>());
  });

  test('Android logs go into the app support folder', () async {
    final dir = await appLogDirectory(android: true, support: () async => Directory('/data/app/files'));
    expect(dir.path, '/data/app/files/logs');
  });

  test('install kind and SSH keys without a home folder', () async {
    expect(detectInstallKind(android: true), InstallKind.apk);
    expect(await SshKeyScanner(sshDir: '').scan(), isEmpty);
  });

  testWidgets('Android saves the recovery key through the system document screen', (tester) async {
    final calls = <MethodCall>[];
    Object? answer = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(AndroidFileSaver.channel, (call) async {
      calls.add(call);
      if (answer case final PlatformException error) throw error;
      return answer;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(AndroidFileSaver.channel, null),
    );
    final phone = ProviderContainer(
      overrides: [capabilitiesProvider.overrideWithValue(Capabilities.android)],
    );
    addTearDown(phone.dispose);
    final saver = phone.read(fileSaverProvider);
    expect(saver, isA<AndroidFileSaver>());

    expect(await saver.saveText('key.txt', 'secret'), isTrue);
    expect(calls.single.method, 'saveText');
    expect(calls.single.arguments, {'name': 'key.txt', 'contents': 'secret'});

    answer = false; // the user backed out
    expect(await saver.saveText('key.txt', 'secret'), isFalse);
    answer = PlatformException(code: 'write_failed');
    expect(await saver.saveText('key.txt', 'secret'), isFalse);
  });
}
