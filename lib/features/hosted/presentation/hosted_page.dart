import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import 'add_app_dialog.dart';
import 'hosted_controller.dart';
import 'hosted_log_view.dart';

/// Apps that keep running whatever project is active. Approving what an app
/// does happens on its own web page, never here.
class HostedPage extends ConsumerWidget {
  const HostedPage({super.key});

  static Future<void> _add(BuildContext context, [HostedInstall? existing]) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AddAppDialog(existing: existing),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final apps = ref.watch(hostedControllerProvider);
    final list = apps.value ?? const <HostedEntry>[];
    return Scaffold(
      backgroundColor: AppColors.background,
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Hosted apps', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    Text(
                      'Apps that stay running, even with WorkPulse closed',
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: () => unawaited(ref.read(hostedControllerProvider.notifier).reload()),
                icon: const Icon(Icons.refresh),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('hosted.add'),
                onPressed: () => unawaited(_add(context)),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add app'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (apps.hasError)
            Text('${apps.error}', style: const TextStyle(color: AppColors.danger))
          else if (apps.hasValue && list.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 80),
              child: Column(
                children: [
                  Icon(Icons.cloud_outlined, size: 36, color: AppColors.textFaint),
                  SizedBox(height: 10),
                  Text('No hosted apps yet', style: TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    'Add a folder that has a workpulse.app.json file.',
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          for (final entry in list) _AppCard(entry: entry),
          if (list.isNotEmpty) ...[
            const _KeepAwakeCard(),
            const SizedBox(height: 14),
            const FieldLabel('Docker output'),
            const HostedLogView(),
          ],
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: AppColors.surface,
      border: Border.all(color: AppColors.border),
      borderRadius: BorderRadius.circular(AppRadii.xxl),
    ),
    child: child,
  );
}

class _AppCard extends ConsumerWidget {
  const _AppCard({required this.entry});
  final HostedEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manifest = entry.manifest;
    final status = entry.status;
    final busy = ref.watch(hostedBusyProvider)[entry.install.appId];
    final repo = ref.read(hostedAppRepoProvider);

    Future<void> act(String label, Future<AppResult<void>> Function() action) async {
      final messenger = ScaffoldMessenger.of(context);
      final failure = await ref.read(hostedBusyProvider.notifier).run(entry.install.appId, label, action);
      if (failure != null) messenger.showSnackBar(SnackBar(content: Text(failure)));
    }

    Future<bool> confirm(String title, String text, String yes) async =>
        await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(title),
            content: Text(text),
            actions: [
              TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: const Text('Cancel')),
              FilledButton(
                key: const Key('hosted.confirm'),
                onPressed: () => Navigator.of(dialog).pop(true),
                child: Text(yes),
              ),
            ],
          ),
        ) ??
        false;

    final (label, color) = switch (status?.state) {
      HostedState.running => ('Running', AppColors.success),
      HostedState.starting => ('Starting', AppColors.warning),
      HostedState.degraded => ('Needs attention', AppColors.warning),
      HostedState.stopped => ('Stopped', AppColors.textMuted),
      null => ('Unavailable', AppColors.danger),
    };
    final publicUrl = Uri.tryParse(entry.install.settings[manifest?.publicUrlSetting] ?? '');
    final approvals = manifest?.approvalsPath;
    final stopped = status?.state == HostedState.stopped;

    Widget fact(String name, String value) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            child: Text(name, style: const TextStyle(color: AppColors.textMuted)),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );

    return _Card(
      child: Column(
        key: Key('hosted.app.${entry.install.appId}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  manifest?.name ?? entry.install.appId,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              Icon(Icons.circle, size: 9, color: color),
              const SizedBox(width: 6),
              Text(busy == null ? label : '$busy…', style: TextStyle(color: color)),
            ],
          ),
          fact('Folder', entry.install.folder),
          if (publicUrl != null && publicUrl.hasScheme)
            fact(
              'Public address',
              '$publicUrl${switch (status?.publicReachable) {
                true => ' · reachable',
                false => ' · not reachable',
                null => '',
              }}',
            ),
          if (status?.account case final account?) fact('Account', '@$account'),
          if (status?.pendingApprovals case final waiting?) fact('Waiting for approval', '$waiting'),
          if (entry.problem ?? status?.problem case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(problem, style: const TextStyle(color: AppColors.warning)),
            ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (manifest != null) ...[
                if (approvals != null)
                  FilledButton.icon(
                    onPressed: () {
                      final base = publicUrl != null && publicUrl.hasScheme
                          ? publicUrl
                          : Uri.parse('http://localhost:${manifest.port}');
                      unawaited(ref.read(linkOpenerProvider).open(base.resolve(approvals)));
                    },
                    icon: const Icon(Icons.open_in_new, size: 14),
                    label: const Text('Open approvals'),
                  ),
                if (stopped)
                  OutlinedButton(
                    onPressed: busy != null
                        ? null
                        : () => unawaited(act('Starting', () => repo.start(manifest, entry.install))),
                    child: const Text('Start'),
                  )
                else ...[
                  OutlinedButton(
                    onPressed: busy != null
                        ? null
                        : () => unawaited(act('Restarting', () => repo.restart(manifest, entry.install))),
                    child: const Text('Restart'),
                  ),
                  OutlinedButton(
                    onPressed: busy != null
                        ? null
                        : () async {
                            if (await confirm(
                              'Stop ${manifest.name}?',
                              'Nothing it does will happen until you start it again. Its data is kept.',
                              'Stop',
                            )) {
                              await act('Stopping', () => repo.stop(manifest, entry.install));
                            }
                          },
                    child: const Text('Stop'),
                  ),
                ],
                OutlinedButton(
                  onPressed: busy != null
                      ? null
                      : () async {
                          if (await confirm(
                            'Update ${manifest.name}?',
                            'The data is backed up, the newest version is pulled and built, and the current '
                                'version comes back if the new one does not start.',
                            'Update',
                          )) {
                            await act('Updating', () => repo.update(manifest, entry.install));
                          }
                        },
                  child: const Text('Update'),
                ),
                OutlinedButton(
                  onPressed: busy != null ? null : () => unawaited(HostedPage._add(context, entry.install)),
                  child: const Text('Settings'),
                ),
              ],
              TextButton(
                onPressed: busy != null
                    ? null
                    : () async {
                        if (await confirm(
                          'Remove from WorkPulse?',
                          'The app, its files and its data are left as they are. Switching projects and '
                              '"Stop others" may then stop it, unless it is built in.',
                          'Remove',
                        )) {
                          await ref.read(hostedInstallsProvider).remove(entry.install.appId);
                          await ref.read(hostedControllerProvider.notifier).reload();
                        }
                      },
                child: const Text('Remove'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _KeepAwakeCard extends ConsumerStatefulWidget {
  const _KeepAwakeCard();

  @override
  ConsumerState<_KeepAwakeCard> createState() => _KeepAwakeCardState();
}

class _KeepAwakeCardState extends ConsumerState<_KeepAwakeCard> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final on = await ref.read(keepAwakeProvider).isOn();
    if (mounted) setState(() => _on = on);
  }

  Future<void> _set(bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    if (await ref.read(keepAwakeProvider).set(on: on) case Err(:final error)) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
    await _read();
  }

  @override
  Widget build(BuildContext context) => _Card(
    child: Row(
      children: [
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Keep awake on mains power', style: TextStyle(fontWeight: FontWeight.w600)),
              Text(
                'Stops idle sleep while the charger is in. Closing the lid may still suspend the laptop.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        Switch(
          key: const Key('hosted.keepAwake'),
          value: _on ?? false,
          onChanged: _on == null ? null : (v) => unawaited(_set(v)),
        ),
      ],
    ),
  );
}
