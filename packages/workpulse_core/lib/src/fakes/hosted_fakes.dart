import '../failures.dart';
import '../hosted/manifest.dart';
import '../hosted/models.dart';
import '../ports/ports.dart';
import '../result.dart';
import 'value_stream.dart';

/// A pretend machine for hosted apps.
class FakeHostedAppRepo implements HostedAppRepo {
  final _out = ValueStream<String>('');
  final installed = <String, HostedStatus>{};

  List<HostedCheck> checks = const [HostedCheck('Docker', 'Ready')];
  AppFailure? failInstall;

  /// The secret values of the last install, to assert what was handed over.
  Map<String, String> lastSecrets = const {};

  @override
  Stream<String> get output => _out.stream;

  @override
  Future<AppResult<HostedAppManifest>> manifest(String folder) async => HostedAppManifest.parse(
    '{"id":"demo","name":"Demo","composeProject":"demo","composeFile":"compose.yaml","port":8787}',
  );

  @override
  Future<List<HostedCheck>> check(HostedAppManifest manifest, String folder) async => checks;

  @override
  Future<AppResult<void>> install(
    HostedAppManifest manifest,
    HostedInstall install, {
    Map<String, String> secrets = const {},
  }) async {
    lastSecrets = secrets;
    _out.value = 'installing ${manifest.name}';
    if (failInstall case final failure?) return Err(failure);
    installed[manifest.id] = const HostedStatus(state: HostedState.running);
    return const Ok(null);
  }

  @override
  Future<HostedStatus> status(HostedAppManifest manifest, HostedInstall install) async =>
      installed[manifest.id] ?? const HostedStatus(state: HostedState.stopped);

  @override
  Future<AppResult<void>> start(HostedAppManifest manifest, HostedInstall install) =>
      _set(manifest, HostedState.running);

  @override
  Future<AppResult<void>> stop(HostedAppManifest manifest, HostedInstall install) =>
      _set(manifest, HostedState.stopped);

  @override
  Future<AppResult<void>> restart(HostedAppManifest manifest, HostedInstall install) =>
      _set(manifest, HostedState.running);

  Future<AppResult<void>> _set(HostedAppManifest manifest, HostedState state) async {
    if (!installed.containsKey(manifest.id)) return const Err(NotFoundFailure('Not installed'));
    installed[manifest.id] = HostedStatus(state: state);
    return const Ok(null);
  }
}
