import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/secure_storage.dart';
import 'package:workpulse/core/settings_store.dart';
import 'package:workpulse/core/sync/github_sync.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'github_sync_test.dart' show FakeGitHub;

void main() {
  test(
    'a phone finds the vault another device syncs, without a restart or a premature setup screen',
    () async {
      final gh = FakeGitHub();
      final secure = MemorySecureStore();
      await secure.write(SecureKeys.githubToken, 'gho_test');
      final c = ProviderContainer(
        overrides: [
          httpClientProvider.overrideWithValue(gh.client),
          secureStoreProvider.overrideWithValue(secure),
          settingsStoreProvider.overrideWithValue(MemorySettingsStore()),
          vaultRecheckProvider.overrideWithValue(const Duration(milliseconds: 40)),
        ],
      );
      addTearDown(c.dispose);
      final seen = <bool>[];
      c.listen(vaultExistsProvider, (_, next) {
        if (next case AsyncData(:final value)) seen.add(value);
      }, fireImmediately: true);

      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      await settle();
      expect(seen, isNotEmpty);
      expect(seen.toSet(), {false}, reason: 'no vault anywhere yet');
      expect(c.read(githubSyncRepoProvider), isNotNull, reason: 'decided only once signed in');

      // The desktop syncs its vault: the phone sees it at the next look.
      await EncryptedVaultRepo(
        GitHubVaultStore(gh.repo()),
        newKdf: () => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1),
      ).create('pass phrase');
      await settle();
      expect(seen.last, isTrue);
    },
  );
}
