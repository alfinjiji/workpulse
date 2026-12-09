import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

/// Reads `.workpulse/deploy.yml` from the project's local clone.
class FileDeployRecipeSource implements DeployRecipeSource {
  FileDeployRecipeSource({String? home}) : _home = home ?? Platform.environment['HOME'] ?? '';
  final String _home;

  String _expand(String path) => path == '~' || path.startsWith('~/') ? _home + path.substring(1) : path;

  @override
  Future<AppResult<DeployRecipe?>> load(Project project) async {
    final root = project.localPath;
    if (root == null) return const Ok(null);
    final file = File(p.join(_expand(root), kDeployRecipePath));
    // Errors name the file as the user wrote the path (`~/…`).
    final shown = p.join(root, kDeployRecipePath);
    try {
      if (!await file.exists()) return const Ok(null);
      return Ok(parseDeployRecipe(await file.readAsString(), file: shown));
    } on FormatException catch (e) {
      // Parse errors already name the file; a bad encoding doesn't.
      return Err(UnknownFailure(e.message.startsWith(shown) ? e.message : '$shown: ${e.message}'));
    } on FileSystemException catch (e) {
      return Err(UnknownFailure('$shown: ${e.osError?.message ?? e.message}'));
    }
  }
}
