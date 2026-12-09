import 'package:drift/drift.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/db/database.dart';

/// Local deploy secret bindings in the `deploy_secret_bindings` table. Holds
/// vault entry ids only; the values stay in the vault.
class DbDeploySecretBindingStore implements DeploySecretBindingStore {
  DbDeploySecretBindingStore(this._db);
  final AppDatabase _db;

  @override
  Stream<List<DeploySecretBinding>> watch(String projectId) =>
      (_db.select(_db.deploySecretBindings)
            ..where((b) => b.projectId.equals(projectId))
            ..orderBy([
              (b) => OrderingTerm(expression: b.envVar),
              (b) => OrderingTerm(expression: b.environment),
            ]))
          .watch()
          .map((rows) => [for (final r in rows) ?_toModel(r)]);

  @override
  Future<AppResult<void>> bind(DeploySecretBinding b) async {
    if (checkDeploySecretBinding(b) case final f?) return Err(f);
    await _db
        .into(_db.deploySecretBindings)
        .insertOnConflictUpdate(
          DeploySecretBindingsCompanion.insert(
            projectId: b.projectId,
            environment: b.environment.name,
            envVar: b.envVar,
            vaultEntryId: b.vaultEntryId,
          ),
        );
    return const Ok(null);
  }

  @override
  Future<AppResult<void>> unbind(String projectId, VaultEnv environment, String envVar) async {
    await (_db.delete(_db.deploySecretBindings)..where(
          (b) =>
              b.projectId.equals(projectId) &
              b.environment.equals(environment.name) &
              b.envVar.equals(envVar),
        ))
        .go();
    return const Ok(null);
  }

  /// Null for a row with an environment this version doesn't know.
  static DeploySecretBinding? _toModel(DeploySecretBindingRow r) {
    final env = VaultEnv.values.where((e) => e.name == r.environment).firstOrNull;
    if (env == null) return null;
    return DeploySecretBinding(
      projectId: r.projectId,
      environment: env,
      envVar: r.envVar,
      vaultEntryId: r.vaultEntryId,
    );
  }
}
