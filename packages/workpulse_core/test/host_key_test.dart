import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  const pinned = 'SHA256:OyytULL12shqKX0XaQe4hIeDCMLTF8iJ3/nX6uLStAk';

  test('only the exact pinned fingerprint matches', () {
    expect(checkHostKey(pinned, pinned), HostKeyCheck.match);
    expect(checkHostKey(pinned, 'SHA256:XHPHlJ6I97lf0kSwLVve+BetpqO/K7Zozt4QmHjFOGs'), HostKeyCheck.mismatch);
    expect(checkHostKey(pinned, pinned.toLowerCase()), HostKeyCheck.mismatch);
    expect(checkHostKey(pinned, ''), HostKeyCheck.mismatch);
  });

  test('nothing pinned is not a match', () {
    expect(checkHostKey(null, pinned), HostKeyCheck.notPinned);
    expect(checkHostKey('', pinned), HostKeyCheck.notPinned);
  });

  test('the mismatch message names both keys and the host', () {
    const s = ServerProfile(
      id: 'p-api',
      projectId: 'p',
      name: 'api',
      env: VaultEnv.prod,
      host: 'api.example.com',
      user: 'deploy',
      authKind: SshAuthKind.key,
      vaultRef: 'p/x',
      hostKeyFingerprint: pinned,
    );
    final m = hostKeyChangedMessage(s, 'SHA256:other');
    expect(m, contains('api.example.com'));
    expect(m, contains(pinned));
    expect(m, contains('SHA256:other'));
    expect(m, contains('refused'));
  });
}
