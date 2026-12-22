import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';

/// Colours of a status pill.
typedef PillColors = ({Color fg, Color bg, Color dot});

const _green = (fg: Color(0xFF7FE0B0), bg: Color(0xFF12251D), dot: AppColors.success);
const _red = (fg: AppColors.dangerText, bg: Color(0xFF2A1619), dot: AppColors.danger);
const _yellow = (fg: Color(0xFFF2C86B), bg: Color(0xFF2A2212), dot: AppColors.warning);
const _blue = (fg: AppColors.accentSoft, bg: AppColors.accentBg, dot: AppColors.accent);
const _grey = (fg: AppColors.textMuted, bg: Color(0xFF1A2130), dot: AppColors.idle);

/// A run's result label and colours: its conclusion once finished, else its status.
(String, PillColors) runLook(WorkflowRun run) => switch (run.status) {
  RunStatus.completed => switch (run.conclusion) {
    RunConclusion.success => ('Success', _green),
    RunConclusion.failure => ('Failed', _red),
    RunConclusion.timedOut => ('Timed out', _red),
    RunConclusion.startupFailure => ('Startup failed', _red),
    RunConclusion.cancelled => ('Cancelled', _grey),
    RunConclusion.skipped => ('Skipped', _grey),
    RunConclusion.actionRequired => ('Action required', _yellow),
    RunConclusion.neutral => ('Neutral', _grey),
    RunConclusion.stale => ('Stale', _grey),
    _ => ('Completed', _grey),
  },
  RunStatus.inProgress => ('Running', _blue),
  RunStatus.queued => ('Queued', _yellow),
  RunStatus.waiting => ('Waiting', _yellow),
  RunStatus.pending || RunStatus.requested => ('Pending', _grey),
  RunStatus.unknown => ('Unknown', _grey),
};

(String, PillColors) deploymentLook(DeploymentState s) => switch (s) {
  DeploymentState.success => ('Deployed', _green),
  DeploymentState.failure => ('Failed', _red),
  DeploymentState.error => ('Error', _red),
  DeploymentState.inProgress => ('Deploying', _blue),
  DeploymentState.queued => ('Queued', _yellow),
  DeploymentState.pending => ('Pending', _yellow),
  DeploymentState.inactive => ('Replaced', _grey),
  DeploymentState.unknown => ('Unknown', _grey),
};

/// Checks on a commit: label and colours.
(String, PillColors) ciLook(CiState s) => switch (s) {
  CiState.passed => ('Passed', _green),
  CiState.failed => ('Failed', _red),
  CiState.running => ('Running', _blue),
  CiState.none => ('No checks', _grey),
};

/// A published version's colours.
PillColors publishLook(PublishState s) => switch (s) {
  PublishState.ok => _green,
  PublishState.rollingOut => _blue,
  PublishState.inReview || PublishState.needsCredential => _yellow,
  PublishState.failed || PublishState.error => _red,
  PublishState.missing => _grey,
};

/// "21s", "1m 05s", "2h 03m", "4d 1h" (never negative).
String formatRunDuration(Duration d) => formatElapsed(d);

/// GitHub's trigger event in words.
String eventLabel(String event) => switch (event) {
  'push' => 'push',
  'pull_request' || 'pull_request_target' => 'pull request',
  'workflow_dispatch' => 'manual',
  'schedule' => 'schedule',
  'release' => 'release',
  '' => '—',
  _ => event.replaceAll('_', ' '),
};

/// `production` and `prod` get the red production look.
bool isProduction(String environment) => switch (environment.toLowerCase()) {
  'prod' || 'production' => true,
  _ => false,
};

/// A table's header cell (uppercase, faint), as on Pull requests.
Widget headerCell(String text, int flex) => Expanded(
  flex: flex,
  child: Text(
    text.toUpperCase(),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: .6,
      color: AppColors.textFaint,
    ),
  ),
);

/// The bordered panel tables sit in.
class TablePanel extends StatelessWidget {
  const TablePanel({super.key, required this.header, required this.body, this.banner});

  final List<Widget> header;
  final Widget body;
  final Widget? banner;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(0, 0, 24, 20),
    decoration: BoxDecoration(
      color: AppColors.column,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(AppRadii.xl),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?banner,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: header),
        ),
        const Divider(),
        Expanded(child: body),
      ],
    ),
  );
}

/// Centered icon, title, text and actions: empty and error states.
class StateMessage extends StatelessWidget {
  const StateMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: AppColors.textFaint),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 16),
              Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: actions),
            ],
          ],
        ),
      ),
    ),
  );
}

String _clock(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// What went wrong loading [what], in words.
({IconData icon, String title, String text}) describeFailure(Object error, String what) => switch (error) {
  RateLimitedFailure(:final resetAt) => (
    icon: Icons.hourglass_bottom,
    title: 'GitHub rate limit reached',
    text: 'GitHub is limiting requests until ${_clock(resetAt)}. WorkPulse tries again after that.',
  ),
  AuthFailure(:final message) => (
    icon: Icons.lock_outline,
    title: 'Sign in to GitHub again',
    text: '$message. Sign in again to load $what.',
  ),
  NetworkFailure() => (
    icon: Icons.cloud_off_outlined,
    title: "Couldn't load $what",
    text: 'GitHub is not reachable. Check the connection and retry.',
  ),
  AppFailure(:final message) => (icon: Icons.error_outline, title: "Couldn't load $what", text: message),
  _ => (icon: Icons.error_outline, title: "Couldn't load $what", text: '$error'),
};

/// The buttons for an error: Retry, plus Sign in for an expired sign-in.
List<Widget> failureActions(WidgetRef ref, Object error, VoidCallback retry, {String keyPrefix = 'deploy'}) =>
    [
      if (error is AuthFailure)
        FilledButton(
          key: Key('$keyPrefix.signIn'),
          // Signing out sends the router to Sign in.
          onPressed: () => ref.read(githubAuthProvider).signOut(),
          child: const Text('Sign in'),
        ),
      OutlinedButton(key: Key('$keyPrefix.retry'), onPressed: retry, child: const Text('Retry')),
    ];

/// Full-page state for a provider with nothing to show yet.
class FailureMessage extends ConsumerWidget {
  const FailureMessage({super.key, required this.error, required this.what, required this.retry});

  final Object error;
  final String what;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = describeFailure(error, what);
    return StateMessage(
      key: Key('deploy.error.${error is RateLimitedFailure ? 'rateLimited' : 'failed'}'),
      icon: d.icon,
      title: d.title,
      text: d.text,
      actions: failureActions(ref, error, retry),
    );
  }
}

/// A one-line warning over data that is still shown (cache first): the last
/// refresh failed or GitHub is rate limiting.
class StaleBanner extends ConsumerWidget {
  const StaleBanner({super.key, required this.error, required this.what, required this.retry});

  final Object error;
  final String what;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = describeFailure(error, what);
    return Container(
      key: const Key('deploy.staleBanner'),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      color: const Color(0xFF2A2212),
      child: Row(
        children: [
          Icon(d.icon, size: 15, color: AppColors.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${d.title}. Showing the last ${what.split(' ').last} WorkPulse loaded.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFFF2C86B)),
            ),
          ),
          const SizedBox(width: 8),
          if (error is AuthFailure)
            TextButton(
              key: const Key('deploy.banner.signIn'),
              onPressed: () => ref.read(githubAuthProvider).signOut(),
              child: const Text('Sign in'),
            ),
          TextButton(key: const Key('deploy.banner.retry'), onPressed: retry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

/// Spinner shown until the first data (later refreshes keep the data on screen).
class LoadingMessage extends StatelessWidget {
  const LoadingMessage({super.key, required this.what});

  final String what;

  @override
  Widget build(BuildContext context) => Center(
    key: const Key('deploy.loading'),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
        const SizedBox(height: 12),
        Text('Loading $what…', style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
      ],
    ),
  );
}

/// Renders [value]: data (with a banner if the last refresh failed),
/// loading until the first data, or an error with Retry.
Widget asyncBody<T>(
  AsyncValue<T> value, {
  required String what,
  required VoidCallback retry,
  required Widget Function(T data, Widget? banner) data,
}) {
  if (value.hasValue) {
    final banner = value.hasError ? StaleBanner(error: value.error!, what: what, retry: retry) : null;
    return data(value.requireValue, banner);
  }
  if (value.hasError) return FailureMessage(error: value.error!, what: what, retry: retry);
  return LoadingMessage(what: what);
}
