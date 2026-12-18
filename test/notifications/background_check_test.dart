import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/background/background_check.dart';
import 'package:workpulse/core/platform/capabilities.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/features/agents/relay_providers.dart';
import 'package:workpulse/features/notifications/data/notification_sources.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  late MemorySettingsStore store;
  late FakeNotificationCenter center;

  ProviderContainer container({bool signedIn = true, RelayDrive? relay}) {
    final c = ProviderContainer(
      overrides: [
        if (relay != null) ...[
          capabilitiesProvider.overrideWithValue(Capabilities.android),
          relayDriveProvider.overrideWithValue(relay),
        ],
        githubDemoProvider.overrideWithValue(true),
        demoLatencyProvider.overrideWithValue(Duration.zero),
        settingsStoreProvider.overrideWithValue(store),
        notificationCenterProvider.overrideWithValue(center),
        githubAuthProvider.overrideWithValue(
          FakeGitHubAuth(signedIn: signedIn ? FakeGitHubAuth.account : null),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    store = MemorySettingsStore();
    center = FakeNotificationCenter(const []);
  });

  Future<List<AppNotification>> posted() => center.watch().first;

  test('the first pass only saves a baseline; the next one notifies what changed', () async {
    expect(await runBackgroundCheck(container(), boardWait: Duration.zero), isTrue);
    expect(await posted(), isEmpty);
    final saved = (store.values[kPrBaselineKey]! as Map).cast<String, Object?>();
    final prs = Map<String, Object?>.of((saved['prs']! as Map).cast<String, Object?>());
    // Pretend one of my failing PRs was still pending when last seen.
    final failing = (await FakePullRepo().watch().first).firstWhere(
      (p) => p.author == FakeGitHubAuth.account.login && p.checks == ChecksState.failure,
    );
    prs[failing.id] = [...prs[failing.id]! as List]..[3] = ChecksState.pending.name;
    store.values[kPrBaselineKey] = {...saved, 'prs': prs};

    await runBackgroundCheck(container(), boardWait: Duration.zero);
    expect((await posted()).map((n) => n.title), contains('Checks failed on PR #${failing.number}'));
    final count = (await posted()).length;

    // Nothing new since: nothing posted.
    await runBackgroundCheck(container(), boardWait: Duration.zero);
    expect(await posted(), hasLength(count));
  });

  test('off in Settings, or signed out: nothing runs', () async {
    store.values[AppSettingsController.key] = const AppSettings(backgroundChecks: false).toJson();
    await runBackgroundCheck(container(), boardWait: Duration.zero);
    expect(store.values[kPrBaselineKey], isNull);

    store.values.remove(AppSettingsController.key);
    await runBackgroundCheck(container(signedIn: false), boardWait: Duration.zero);
    expect(store.values[kPrBaselineKey], isNull);
  });

  test('on the phone: posts when more desktop agents wait than last time', () async {
    final drive = MemoryRelayDrive();
    void publish(int needsYou) => drive.files[AgentsFile.fileName('d1')] = AgentsFile(
      desktopId: 'd1',
      desktopName: 'laptop',
      heartbeat: DateTime.now(),
      needsYou: needsYou,
      control: false,
      keyId: 'k',
      wrapped: const {},
      sealed: const {'nonce': 'n', 'body': 'b'},
    ).encode();

    publish(1);
    await runBackgroundCheck(container(relay: drive), boardWait: Duration.zero);
    expect((await posted()).map((n) => n.title), contains('An agent needs you'));
    expect(store.values[kAgentsNeedYouKey], 1);

    final count = (await posted()).length;
    await runBackgroundCheck(container(relay: drive), boardWait: Duration.zero);
    expect(await posted(), hasLength(count), reason: 'same count: nothing new');
  });
}
