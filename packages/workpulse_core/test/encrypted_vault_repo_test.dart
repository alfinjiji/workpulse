import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// A cheap KDF so tests run fast; the default cost is covered by crypto_box_test.
KdfParams _fastKdf() => KdfParams(salt: randomBytes(16), memoryKiB: 64, iterations: 1);

/// Counts row reads, to prove a wrong passphrase never reaches them.
class _CountingStore extends MemoryVaultStore {
  int rowReads = 0;
  @override
  Future<List<VaultRow>> rows(String projectId) {
    rowReads++;
    return super.rows(projectId);
  }
}

const _stripe = NewSecret(
  env: VaultEnv.prod,
  label: 'Stripe live key',
  kind: SecretKind.apiKey,
  secret: 'sk_live_51PLAINTEXTSECRET',
  username: 'billing@shop.test',
  notes: 'rotate yearly',
  hint: 'sk_live_',
);

void main() {
  late _CountingStore store;
  EncryptedVaultRepo repo() => EncryptedVaultRepo(store, newKdf: _fastKdf);

  setUp(() => store = _CountingStore());

  test('a secret added on one machine decrypts on another with the same passphrase', () async {
    final a = repo();
    expect((await a.exists()).valueOrNull, isFalse);
    final recovery = (await a.create('correct horse battery')).valueOrNull!;
    expect(recovery, startsWith('WPRK1-'));
    final added = (await a.add('shop', _stripe)).valueOrNull!;
    expect(added.label, 'Stripe live key');

    final b = repo(); // second machine: same Sheet, fresh memory
    expect(b.isUnlocked, isFalse);
    expect((await b.unlock('correct horse battery')).isOk, isTrue);
    final entries = (await b.list('shop')).valueOrNull!;
    expect(entries.single.username, 'billing@shop.test');
    expect((await b.reveal(entries.single.id)).valueOrNull, _stripe.secret);
  });

  test('a pasted passphrase with a stray newline or space still unlocks', () async {
    await repo().create('correct horse battery');
    expect((await repo().unlock('correct horse battery\n')).isOk, isTrue);
    expect((await repo().unlock(' correct horse battery ')).isOk, isTrue);
    expect(
      (await repo().unlock('correct horse batter')).errorOrNull?.message,
      EncryptedVaultRepo.wrongPassphrase,
    );
  });

  test('a wrong passphrase is rejected before any row is read', () async {
    await repo().create('correct horse battery');
    final b = repo();
    store.rowReads = 0;
    expect((await b.unlock('wrong')).errorOrNull, isA<VaultFailure>());
    expect(b.isUnlocked, isFalse);
    expect(store.rowReads, 0);
    expect((await b.list('shop')).errorOrNull, isA<VaultFailure>());
  });

  test('the store never sees plaintext', () async {
    final a = repo();
    await a.create('correct horse battery');
    final e = (await a.add('shop', _stripe)).valueOrNull!;
    await a.update(
      e.id,
      const NewSecret(
        env: VaultEnv.prod,
        label: 'Stripe live key',
        kind: SecretKind.apiKey,
        secret: 'sk_live_51OTHERPLAINTEXT',
      ),
    );
    await a.changePassphrase('a new passphrase');
    final everything = store.written.expand((cells) => cells).join('\n');
    expect(everything, isNot(contains('PLAINTEXTSECRET')));
    expect(everything, isNot(contains('OTHERPLAINTEXT')));
    expect(everything, isNot(contains('correct horse')));
    expect(everything, isNot(contains('a new passphrase')));
  });

  test('change passphrase re-encrypts every row; the old one stops working', () async {
    final a = repo();
    final oldRecovery = (await a.create('old passphrase')).valueOrNull!;
    await a.add('shop', _stripe);
    await a.add(
      'blog',
      const NewSecret(env: VaultEnv.dev, label: 'DB', kind: SecretKind.password, secret: 'hunter2'),
    );
    final before = store.tabs['shop']!.single.secretCt;
    final newRecovery = (await a.changePassphrase('new passphrase')).valueOrNull!;
    expect(newRecovery, isNot(oldRecovery));
    expect(store.tabs['shop']!.single.secretCt, isNot(before));

    final b = repo();
    expect((await b.unlock('old passphrase')).errorOrNull, isA<VaultFailure>());
    expect((await b.unlockWithRecoveryKey(oldRecovery)).errorOrNull, isA<VaultFailure>());
    expect((await b.unlock('new passphrase')).isOk, isTrue);
    final blog = (await b.list('blog')).valueOrNull!.single;
    expect((await b.reveal(blog.id)).valueOrNull, 'hunter2');
  });

  test('the recovery key unlocks without the passphrase', () async {
    final recovery = (await repo().create('forgotten')).valueOrNull!;
    final b = repo();
    expect((await b.unlockWithRecoveryKey('nonsense')).errorOrNull, isA<VaultFailure>());
    expect((await b.unlockWithRecoveryKey(recovery)).isOk, isTrue);
    expect((await b.recoveryKey()).valueOrNull, recovery);
  });

  test('a row moved to another label or tampered with does not decrypt', () async {
    final a = repo();
    await a.create('pass phrase');
    await a.add('shop', _stripe);
    final r = store.tabs['shop']!.single;
    // Someone renames the row in the Sheet: the AAD no longer matches.
    store.tabs['shop'] = [
      VaultRow(
        id: r.id,
        env: r.env,
        label: 'Renamed',
        kind: r.kind,
        secretCt: r.secretCt,
        nonce: r.nonce,
        updatedAt: r.updatedAt,
      ),
    ];
    final e = (await a.list('shop')).valueOrNull!.single;
    expect((await a.reveal(e.id)).errorOrNull, isA<VaultFailure>());
  });

  test('lock forgets the key and the rows; delete and validation', () async {
    final a = repo();
    await a.create('pass phrase');
    final e = (await a.add('shop', _stripe)).valueOrNull!;
    expect(
      (await a.add(
        'shop',
        const NewSecret(env: VaultEnv.dev, label: ' ', kind: SecretKind.note, secret: 'x'),
      )).errorOrNull,
      isA<VaultFailure>(),
    );
    a.lock();
    expect((await a.reveal(e.id)).errorOrNull, isA<VaultFailure>());
    await a.unlock('pass phrase');
    await a.list('shop');
    await a.delete(e.id);
    expect((await a.list('shop')).valueOrNull, isEmpty);
    expect((await a.create('again')).errorOrNull, isA<ConflictFailure>());
  });

  test('an entry reads straight after unlock, without listing its project first', () async {
    final a = repo();
    await a.create('pass phrase');
    final e = (await a.add('shop', _stripe)).valueOrNull!;
    // Another app start: unlock, then a deploy reads the bound entry at once.
    final b = repo();
    await b.unlock('pass phrase');
    expect((await b.reveal(e.id)).valueOrNull, _stripe.secret);
    final c = repo();
    await c.unlock('pass phrase');
    expect(
      (await c.update(
        e.id,
        const NewSecret(
          env: VaultEnv.prod,
          label: 'Stripe live key',
          kind: SecretKind.apiKey,
          secret: 'sk_new',
        ),
      )).isOk,
      isTrue,
      reason: 'update and delete find it too',
    );
    expect((await c.reveal('shop/nope')).errorOrNull, isA<NotFoundFailure>());
    expect((await c.reveal('nope')).errorOrNull, isA<NotFoundFailure>());
  });

  test('rows round-trip through cells', () {
    const r = VaultRow(
      id: 'x',
      env: 'dev',
      label: 'L',
      kind: 'note',
      secretCt: 'Y3Q=',
      nonce: 'bm9uY2U=',
      updatedAt: 't',
    );
    expect(VaultRow.fromCells(r.toCells())!.toCells(), r.toCells());
    expect(VaultRow.fromCells(const ['', 'dev']), isNull);
  });
}
