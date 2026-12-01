import 'package:workpulse_core/workpulse_core.dart';

import 'database.dart';

/// [RuntimeStore] on the `runtime_state` table.
class DbRuntimeStore implements RuntimeStore {
  DbRuntimeStore(this._db);
  final AppDatabase _db;

  @override
  Future<String?> read(String key) => _db.getRuntime(key);

  @override
  Future<void> write(String key, String value) => _db.setRuntime(key, value);

  @override
  Future<void> delete(String key) => _db.clearRuntime(key);
}
