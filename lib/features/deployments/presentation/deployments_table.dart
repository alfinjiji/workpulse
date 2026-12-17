import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'deploy_widgets.dart';
import 'deployments_providers.dart';

String sourceLabel(DeploySource s) => switch (s) {
  DeploySource.runner => 'WorkPulse runner',
  DeploySource.hosted => 'GitHub-hosted',
  DeploySource.local => 'This machine',
  DeploySource.host => 'Runner host (direct)',
};

/// An environment name as a chip; production stands out in red.
class EnvironmentChip extends StatelessWidget {
  const EnvironmentChip(this.environment, {super.key});

  final String environment;

  @override
  Widget build(BuildContext context) => isProduction(environment)
      ? TagChip(environment, fg: AppColors.prodText, border: AppColors.dangerBorder, bg: AppColors.prodBg)
      : TagChip(environment);
}

/// A project's recent deployments.
class DeploymentsTable extends ConsumerWidget {
  const DeploymentsTable({super.key, required this.projectId});

  final String projectId;

  // Result · Environment · Version deployed · Deployed from · When
  static const _flex = [3, 3, 4, 4, 2];

  @override
  Widget build(BuildContext context, WidgetRef ref) => asyncBody(
    ref.watch(deploymentsProvider(projectId)),
    what: 'deployments',
    retry: () => ref.invalidate(deploymentsProvider(projectId)),
    data: (rows, banner) => TablePanel(
      key: const Key('deploy.deployments'),
      banner: banner,
      header: [
        headerCell('Result', _flex[0]),
        headerCell('Environment', _flex[1]),
        headerCell('Version deployed', _flex[2]),
        headerCell('Deployed from', _flex[3]),
        headerCell('When', _flex[4]),
      ],
      body: rows.isEmpty
          ? const StateMessage(
              key: Key('deploy.deployments.empty'),
              icon: Icons.rocket_launch_outlined,
              title: 'No deployments yet',
              text: 'Deployments to staging and production show here once the repo records one on GitHub.',
            )
          : ListView.separated(
              itemCount: rows.length,
              separatorBuilder: (_, _) => const Divider(),
              itemBuilder: (context, i) => _row(rows[i]),
            ),
    ),
  );

  Widget _row(Deployment d) {
    final (label, look) = deploymentLook(d.state);
    const sub = TextStyle(fontSize: 12, color: AppColors.textMuted);
    return Padding(
      key: Key('deploy.deployment.${d.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Expanded(
            flex: _flex[0],
            child: Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(label: label, fg: look.fg, bg: look.bg, dot: look.dot),
            ),
          ),
          Expanded(
            flex: _flex[1],
            child: Align(alignment: Alignment.centerLeft, child: EnvironmentChip(d.environment)),
          ),
          Expanded(
            flex: _flex[2],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(d.shortSha, style: AppText.mono.copyWith(color: AppColors.text)),
                Text(
                  d.ref,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.mono.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          Expanded(
            flex: _flex[3],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(sourceLabel(d.source), style: const TextStyle(fontSize: 13)),
                Text(
                  ['by ${d.creator}', ?d.description].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sub,
                ),
              ],
            ),
          ),
          Expanded(
            flex: _flex[4],
            child: Text(formatRelative(d.updatedAt), style: sub),
          ),
        ],
      ),
    );
  }
}
