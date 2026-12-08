import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'deploy_widgets.dart';
import 'deployments_providers.dart';

/// Jobs waiting for a runner slot, grouped by class in priority order
/// (deploys first), each with its repo, wait time and the hosts allowed to take it.
class QueuePanel extends StatelessWidget {
  const QueuePanel({super.key, required this.jobs, required this.now});

  final List<WaitingJob> jobs;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final classes = <String, List<WaitingJob>>{};
    for (final j in jobs) {
      classes.putIfAbsent(j.job.runnerClass, () => []).add(j);
    }
    return Container(
      key: const Key('deploy.queue'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.column,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text('QUEUE', style: AppText.overline),
              const SizedBox(width: 8),
              Text(
                '${jobs.length} waiting',
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (jobs.isEmpty)
            const Padding(
              key: Key('deploy.queue.empty'),
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No jobs waiting: every job has a slot.',
                style: TextStyle(fontSize: 13, color: AppColors.textFaint),
              ),
            ),
          for (final MapEntry(key: cls, value: list) in classes.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: Text(
                '$cls · ${list.length}',
                style: AppText.mono.copyWith(color: AppColors.textSecondary, fontWeight: FontWeight.w600),
              ),
            ),
            for (final j in list) _job(j),
          ],
        ],
      ),
    );
  }

  Widget _job(WaitingJob w) {
    final j = w.job;
    final repo = j.repo.contains('/') ? j.repo.split('/').last : j.repo;
    return Container(
      key: Key('deploy.queue.${j.jobId}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.borderStrong),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$repo · ${j.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ),
              Text(
                'waiting ${formatRunDuration(now.difference(j.queuedAt))}',
                style: const TextStyle(fontSize: 12, color: Color(0xFFF2C86B)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('can run on', style: TextStyle(fontSize: 11, color: AppColors.textFaint)),
              if (w.hosts.isEmpty) const TagChip.danger('no host serves it'),
              for (final h in w.hosts) TagChip(h),
            ],
          ),
        ],
      ),
    );
  }
}
