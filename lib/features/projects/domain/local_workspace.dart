import 'package:path/path.dart' as p;
import 'package:workpulse_core/workpulse_core.dart';

/// A folder under a workspace root that has a compose file.
class LocalWorkspace {
  const LocalWorkspace({required this.path, required this.composeFile, this.repo});
  final String path;
  final String composeFile;

  /// The GitHub repo of `git remote get-url origin`, if any.
  final RepoRef? repo;

  String get name => p.basename(path);
}
