import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';
import '../domain/linked_repo.dart';

final _candidatesProvider = FutureProvider.autoDispose<(List<RepoChoice>, List<BoardChoice>)>((ref) async {
  final registry = ref.watch(githubRegistryProvider);
  if (registry == null) return (const <RepoChoice>[], const <BoardChoice>[]);
  final r = await registry.candidates();
  return switch (r) {
    Ok(:final value) => value,
    Err(:final error) => throw error,
  };
});

/// Pick a repo, then its Projects (v2) board. Pops `true` when linked.
class LinkRepoDialog extends ConsumerStatefulWidget {
  const LinkRepoDialog({super.key, this.initialRepo});

  /// `owner/name` to start with, when linking the repo of a local folder.
  final String? initialRepo;

  @override
  ConsumerState<LinkRepoDialog> createState() => _LinkRepoDialogState();
}

class _LinkRepoDialogState extends ConsumerState<LinkRepoDialog> {
  String _q = '';
  RepoChoice? _repo;
  BoardChoice? _board;
  bool _saving = false;
  bool _preselected = false;

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(_candidatesProvider);
    final (repos, userBoards) = data.value ?? (const <RepoChoice>[], const <BoardChoice>[]);
    final wanted = repos
        .where((r) => r.fullName.toLowerCase() == widget.initialRepo?.toLowerCase())
        .firstOrNull;
    if (wanted != null && !_preselected) {
      _preselected = true;
      _repo = wanted;
      _board = wanted.boards.firstOrNull;
    }
    final q = _q.trim().toLowerCase();
    final shown = [
      ?wanted,
      ...repos.where((r) => r != wanted),
    ].where((r) => r.fullName.toLowerCase().contains(q)).take(50).toList();
    final boards = [
      ...?_repo?.boards,
      ...userBoards.where((b) => !(_repo?.boards.any((x) => x.id == b.id) ?? false)),
    ];

    return AppDialog(
      title: 'Link a repository',
      body: switch (data) {
        AsyncLoading() => const SizedBox(height: 200, child: Center(child: CircularProgressIndicator())),
        AsyncError(:final error) => Text(
          "Couldn't list your repos: $error",
          style: const TextStyle(color: AppColors.dangerText),
        ),
        _ => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SearchField(
              hint: 'Search your repositories',
              width: double.infinity,
              onChanged: (v) => setState(() => _q = v),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 260,
              child: ListView(
                children: [
                  for (final r in shown)
                    ListTile(
                      key: Key('link.repo.${r.fullName}'),
                      dense: true,
                      selected: r == _repo,
                      selectedTileColor: AppColors.navActive,
                      title: Text(
                        r.fullName,
                        style: AppText.mono.copyWith(fontSize: 13, color: AppColors.text),
                      ),
                      trailing: Text(
                        r.boards.isEmpty
                            ? 'no linked board'
                            : '${r.boards.length} board${r.boards.length == 1 ? '' : 's'}',
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                      onTap: () => setState(() {
                        _repo = r;
                        _board = r.boards.firstOrNull;
                      }),
                    ),
                  if (shown.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No repositories match.', style: TextStyle(color: AppColors.textFaint)),
                    ),
                ],
              ),
            ),
            if (_repo != null) ...[
              const SizedBox(height: 12),
              const FieldLabel('Board (Projects v2)'),
              DropdownButtonFormField<BoardChoice>(
                key: const Key('link.board'),
                initialValue: _board,
                dropdownColor: AppColors.surface,
                hint: const Text('Choose a board'),
                items: [
                  for (final b in boards)
                    DropdownMenuItem(value: b, child: Text('${b.title}  ·  ${b.owner} #${b.number}')),
                ],
                onChanged: (b) => setState(() => _board = b),
              ),
            ],
          ],
        ),
      },
      footer: Row(
        children: [
          const Expanded(
            child: Text(
              'One board per repo. Its Status field becomes the columns.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          const SizedBox(width: 10),
          FilledButton(
            key: const Key('link.save'),
            onPressed: _repo == null || _board == null || _saving
                ? null
                : () async {
                    setState(() => _saving = true);
                    await ref
                        .read(githubRegistryProvider)!
                        .link(
                          LinkedRepo(
                            owner: _repo!.owner,
                            name: _repo!.name,
                            boardId: _board!.id,
                            boardTitle: _board!.title,
                            isPrivate: _repo!.isPrivate,
                          ),
                        );
                    if (context.mounted) Navigator.of(context).pop(true);
                  },
            child: const Text('Link'),
          ),
        ],
      ),
    );
  }
}
