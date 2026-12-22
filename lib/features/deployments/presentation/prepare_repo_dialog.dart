import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

/// Opens Prepare for [project]: a guessed `.workpulse/deploy.yml` (editable)
/// and the `deploy.yml` workflow, sent as one pull request.
Future<void> showPrepareRepoDialog(BuildContext context, Project project) => showDialog<void>(
  context: context,
  builder: (_) => PrepareRepoDialog(project: project),
);

/// Reads the repo, proposes the deploy files and opens a PR with them.
class PrepareRepoDialog extends ConsumerStatefulWidget {
  const PrepareRepoDialog({super.key, required this.project});

  final Project project;

  @override
  ConsumerState<PrepareRepoDialog> createState() => _PrepareRepoDialogState();
}

class _PrepareRepoDialogState extends ConsumerState<PrepareRepoDialog> {
  late final RepoPreparer _preparer;
  final _yaml = TextEditingController();

  AppResult<RepoProposal>? _proposal;
  String? _yamlError;
  var _busy = false;
  String? _error;
  Uri? _pr;

  @override
  void initState() {
    super.initState();
    _preparer = ref.read(repoPreparerProvider);
    unawaited(_load());
  }

  @override
  void dispose() {
    _yaml.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await _preparer.propose(widget.project);
    if (!mounted) return;
    setState(() {
      _proposal = r;
      if (r case Ok(:final value)) _yaml.text = value.recipeYaml;
    });
  }

  /// The edited recipe, or null (with [_yamlError] set) when it doesn't parse.
  DeployRecipe? _parsed() {
    try {
      final r = parseDeployRecipe(_yaml.text);
      _yamlError = null;
      return r;
    } on FormatException catch (e) {
      _yamlError = e.message;
    } on Object catch (e) {
      _yamlError = '$e';
    }
    return null;
  }

  void _edited(String _) {
    _parsed();
    setState(() {});
  }

  Future<void> _open() async {
    final proposal = _proposal?.valueOrNull;
    final recipe = _parsed();
    if (proposal == null || recipe == null) return setState(() {});
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await _preparer.openPullRequest(widget.project, proposal.copyWith(recipe: recipe));
    if (!mounted) return;
    setState(() {
      _busy = false;
      switch (r) {
        case Ok(:final value):
          _pr = value;
        case Err(:final error):
          _error = error.message;
      }
    });
  }

  Future<void> _copy() async {
    final recipe = _parsed();
    final proposal = _proposal?.valueOrNull;
    if (recipe == null || proposal == null) return setState(() {});
    final p = proposal.copyWith(recipe: recipe);
    await Clipboard.setData(
      ClipboardData(text: '# $kDeployRecipePath\n${p.recipeYaml}\n# $kDeployWorkflowPath\n${p.workflowYaml}'),
    );
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Copied both files')));
    }
  }

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 12, color: AppColors.textMuted);
    final proposal = _proposal;
    final Widget body = switch (proposal) {
      null => const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Text('Reading the repo…', key: Key('prepare.loading'), style: muted),
      ),
      Err(:final error) => Text(
        error.message,
        key: const Key('prepare.error'),
        style: const TextStyle(fontSize: 13, color: AppColors.dangerText),
      ),
      Ok(value: final p) when _pr != null => _Done(pr: _pr!, proposal: p),
      Ok(value: final p) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (p.detected.isNotEmpty) ...[
            const FieldLabel('Detected'),
            Wrap(
              key: const Key('prepare.detected'),
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final d in p.detected)
                  StatusPill(label: d, fg: AppColors.textBody, bg: AppColors.input, dot: AppColors.accent),
              ],
            ),
            const SizedBox(height: 14),
          ],
          const FieldLabel('The pull request adds'),
          _FileLine(path: kDeployRecipePath, replaces: p.hasRecipe),
          for (final f in p.files.keys) _FileLine(key: Key('prepare.file.$f'), path: f, replaces: false),
          if (p.writeWorkflow) _FileLine(path: kDeployWorkflowPath, replaces: p.hasWorkflow),
          const SizedBox(height: 14),
          const FieldLabel(kDeployRecipePath),
          TextField(
            key: const Key('prepare.yaml'),
            controller: _yaml,
            enabled: !_busy,
            minLines: 10,
            maxLines: 16,
            style: AppText.mono.copyWith(fontSize: 12),
            onChanged: _edited,
          ),
          if (_yamlError case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                e,
                key: const Key('prepare.yamlError'),
                style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
              ),
            ),
          if (p.notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final n in p.notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(Icons.info_outline, size: 13, color: AppColors.textFaint),
                    ),
                    const SizedBox(width: 6),
                    Expanded(child: Text(n, style: muted)),
                  ],
                ),
              ),
          ],
          if (_error case final e?) ...[
            const SizedBox(height: 10),
            SelectableText(
              e,
              key: const Key('prepare.prError'),
              style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
            ),
          ],
        ],
      ),
    };
    final ready = proposal is Ok && _pr == null;
    return AppDialog(
      title: 'Prepare ${widget.project.name} for deploys',
      width: 640,
      subtitle: Text(
        widget.project.repo?.fullName ?? '',
        style: AppText.mono.copyWith(color: AppColors.textMuted),
      ),
      body: body,
      footer: Row(
        children: [
          if (ready)
            TextButton.icon(
              key: const Key('prepare.copy'),
              onPressed: _busy ? null : _copy,
              icon: const Icon(Icons.copy, size: 15),
              label: const Text('Copy files'),
            ),
          const Spacer(),
          OutlinedButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(_pr == null ? 'Cancel' : 'Close'),
          ),
          if (ready) ...[
            const SizedBox(width: 10),
            FilledButton(
              key: const Key('prepare.open'),
              onPressed: _busy || _yamlError != null ? null : _open,
              child: Text(_busy ? 'Opening…' : 'Open pull request'),
            ),
          ],
        ],
      ),
    );
  }
}

class _FileLine extends StatelessWidget {
  const _FileLine({super.key, required this.path, required this.replaces});

  final String path;
  final bool replaces;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Icon(replaces ? Icons.edit_note : Icons.add, size: 15, color: AppColors.textMuted),
        const SizedBox(width: 8),
        Text(path, style: AppText.mono.copyWith(fontSize: 12, color: AppColors.textBody)),
        if (replaces)
          const Text(
            '  (replaces the current one)',
            style: TextStyle(fontSize: 12, color: AppColors.textFaint),
          ),
      ],
    ),
  );
}

class _Done extends ConsumerWidget {
  const _Done({required this.pr, required this.proposal});

  final Uri pr;
  final RepoProposal proposal;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    key: const Key('prepare.done'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Row(
        children: [
          Icon(Icons.check_circle_outline, size: 18, color: AppColors.success),
          SizedBox(width: 8),
          Text('Pull request opened', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ],
      ),
      const SizedBox(height: 8),
      TextButton(
        key: const Key('prepare.prLink'),
        onPressed: () => ref.read(linkOpenerProvider).open(pr),
        child: Text('$pr', style: AppText.mono.copyWith(fontSize: 12)),
      ),
      const SizedBox(height: 6),
      Text(
        'Review and merge it; the Release board picks the recipe up from ${proposal.repo.fullName} on its next refresh. '
        'Bind the deploy secrets in Settings → Pipelines.',
        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
      ),
    ],
  );
}
