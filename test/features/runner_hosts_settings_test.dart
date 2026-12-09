import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';
import 'pipelines_settings_test.dart' show tapKey;

void main() {
  group('Settings → Pipelines → Hosts', () {
    Future<FakeRunnerHostRepo> open(WidgetTester tester, {List<RunnerHost>? hosts}) async {
      final repo = FakeRunnerHostRepo(hosts: hosts ?? const []);
      final settings = MemorySettingsStore()..values[AppSettingsController.key] = {'pipelinesEnabled': true};
      await pumpApp(tester, settings: settings, overrides: [runnerHostRepoProvider.overrideWithValue(repo)]);
      await tapKey(tester, 'nav.settings');
      await tapKey(tester, 'settings.tab.pipelines');
      return repo;
    }

    Future<void> pickServer(WidgetTester tester, String label) async {
      await tapKey(tester, 'host.server');
      await tester.tap(find.textContaining(label).last);
      await tester.pumpAndSettle();
    }

    String text(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

    testWidgets('lists hosts with their server, capability and last seen', (tester) async {
      await open(tester, hosts: Seed.runnerHosts());
      final home = find.byKey(const Key('settings.host.home'));
      expect(find.descendant(of: home, matching: find.textContaining('this machine')), findsOneWidget);
      expect(find.descendant(of: home, matching: find.textContaining('8 cores · 31 GB RAM')), findsOneWidget);
      final office = find.byKey(const Key('settings.host.office'));
      expect(find.descendant(of: office, matching: find.textContaining('last seen 2h ago')), findsOneWidget);
    });

    testWidgets('add: pick a server, probe (cores, RAM, disk, suggested slots), add; then remove', (
      tester,
    ) async {
      final repo = await open(tester);
      expect(find.byKey(const Key('settings.hosts.empty')), findsOneWidget);
      await tapKey(tester, 'settings.hosts.add');
      expect(find.text('Add runner host'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('host.add'))).onPressed, isNull);

      await pickServer(tester, 'core-be · staging');
      expect(tester.widget<TextField>(find.byKey(const Key('host.name'))).controller!.text, 'staging');
      await tester.enterText(find.byKey(const Key('host.name')), 'Home server');
      await tester.pump();
      // Not probed yet.
      expect(tester.widget<FilledButton>(find.byKey(const Key('host.add'))).onPressed, isNull);

      await tapKey(tester, 'host.probe');
      expect(text(tester, 'host.probe.cpu'), '8 cores · x86_64 · load 0.42');
      expect(text(tester, 'host.probe.ram'), '31.1 GB');
      expect(text(tester, 'host.probe.disk'), '182 GB free of 468 GB (/var/lib/docker)');
      expect(text(tester, 'host.probe.slots'), '3 jobs at once');
      expect(text(tester, 'host.probe.source'), contains('not installed yet'));

      await tapKey(tester, 'host.add');
      expect(find.text('Add runner host'), findsNothing);
      final added = repo.hosts.single;
      expect((added.name, added.serverId, added.probe), ('Home server', 'core-be-staging', Seed.hostProbe));
      final row = find.byKey(Key('settings.host.${added.id}'));
      expect(find.descendant(of: row, matching: find.textContaining('suggested 3 slots')), findsOneWidget);
      expect(find.descendant(of: row, matching: find.textContaining('no status yet')), findsOneWidget);

      // A server that already is a host isn't offered again.
      await tapKey(tester, 'settings.hosts.add');
      await tapKey(tester, 'host.server');
      expect(find.textContaining('core-be · staging'), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await tapKey(tester, 'dialog.close');

      await tapKey(tester, 'settings.host.${added.id}.remove');
      expect(find.text('Remove Home server?'), findsOneWidget);
      await tapKey(tester, 'host.remove.confirm');
      expect(repo.hosts, isEmpty);
      expect(find.byKey(const Key('settings.hosts.empty')), findsOneWidget);
    });

    testWidgets('an unreachable server shows the SSH error and cannot be added', (tester) async {
      final repo = await open(tester);
      repo.probes['core-be-staging'] = const Err(
        SshFailure("Couldn't reach 10.0.4.20:22 (No route to host)"),
      );
      await tapKey(tester, 'settings.hosts.add');
      await pickServer(tester, 'core-be · staging');
      await tapKey(tester, 'host.probe');
      expect(text(tester, 'host.probe.error'), contains('No route to host'));
      expect(find.text('Probe again'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('host.add'))).onPressed, isNull);
    });

    testWidgets('probing a prod server asks first', (tester) async {
      await open(tester);
      await tapKey(tester, 'settings.hosts.add');
      await pickServer(tester, 'nestofar · api-1');
      await tapKey(tester, 'host.probe');
      expect(find.text('PRODUCTION'), findsOneWidget);
      expect(find.text('Probe on nestofar api-1?'), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('host.probe.result')), findsNothing);

      await tapKey(tester, 'host.probe');
      await tester.tap(find.text('Probe prod server'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('host.probe.result')), findsOneWidget);
    });
  });
}
