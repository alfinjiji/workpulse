import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/providers.dart';
import '../../../core/shell/phone_shell.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/agent_avatar.dart';
import '../../../core/widgets/phone_widgets.dart';
import '../relay_providers.dart';

/// Chats on a phone (#16 phase 8): the desktop's agent runs and chats,
/// relayed end-to-end encrypted through Drive. With phone control on, the
/// phone can reply and approve or reject gates; merges and budgets also need
/// the phone's fingerprint. The desktop applies a command only while the run
/// is still where the phone saw it.
class PhoneChats extends ConsumerStatefulWidget {
  const PhoneChats({super.key});

  @override
  ConsumerState<PhoneChats> createState() => _PhoneChatsState();
}

class _PhoneChatsState extends ConsumerState<PhoneChats> {
  String? _open;

  /// Commands sent from this screen, newest last, to show how each ended.
  final _sent = <RelayCommand>[];

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(relayViewProvider);
    final c = ref.read(relayViewProvider.notifier);
    return switch (state) {
      AsyncData(value: null) => const PhoneEmpty(
        icon: Icons.cloud_off_outlined,
        title: 'Connect Google',
        text: 'Chats come from your desktop through your Google Drive. Connect Google in Settings → Sync.',
      ),
      AsyncError(:final error) when state.value == null => PhoneEmpty(
        icon: Icons.error_outline,
        title: "Couldn't reach your desktop",
        text: error is AppFailure ? error.message : '$error',
        action: OutlinedButton(onPressed: c.refresh, child: const Text('Try again')),
      ),
      AsyncValue(value: final RelayView view) => _body(view),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }

  Widget _body(RelayView view) {
    final c = ref.read(relayViewProvider.notifier);
    if (view.desktopName == null) {
      return PhoneEmpty(
        icon: Icons.desktop_windows_outlined,
        title: 'No desktop shares its agents',
        text: 'On your desktop: Settings → Agents → Phones → Share agent chats with my phones.',
        action: OutlinedButton(onPressed: c.refresh, child: const Text('Check again')),
      );
    }
    if (!view.approved) {
      return PhoneEmpty(
        icon: Icons.verified_user_outlined,
        title: 'Approve this phone on ${view.desktopName}',
        text:
            'In Settings → Agents → Phones on the desktop, approve the phone showing this code. '
            'Check that the codes match.',
        action: Column(
          children: [
            SelectableText(
              view.code,
              key: const Key('relay.code'),
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 3),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('relay.checkAgain'),
              onPressed: c.refresh,
              child: const Text('Check again'),
            ),
          ],
        ),
      );
    }
    final snapshot = view.snapshot ?? const RelaySnapshot(runs: [], threads: []);
    final thread = snapshot.threads.where((t) => t.id == _open).firstOrNull;
    return PhoneBackHandler(
      active: thread != null,
      onBack: () => setState(() => _open = null),
      child: thread != null
          ? _ThreadDetail(
              key: Key('relay.thread.${thread.id}'),
              view: view,
              thread: thread,
              sent: _sent,
              onSend: _send,
              onClose: () => setState(() => _open = null),
            )
          : _list(view, snapshot),
    );
  }

  Widget _list(RelayView view, RelaySnapshot snapshot) {
    final gates = snapshot.runs.where((r) => r.needsYou).toList();
    final threads = [...snapshot.threads]
      ..sort((a, b) {
        if (a.needsYou != b.needsYou) return a.needsYou ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return RefreshIndicator(
      onRefresh: ref.read(relayViewProvider.notifier).refresh,
      child: ListView(
        key: const Key('relay.list'),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          _DesktopBanner(view: view),
          if (gates.isNotEmpty) ...[
            const PhoneSectionTitle('Needs you'),
            for (final r in gates)
              _GateCard(key: Key('relay.gate.${r.id}'), view: view, run: r, sent: _sent, onSend: _send),
          ],
          const PhoneSectionTitle('Chats'),
          if (threads.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('No active chats.', style: TextStyle(color: AppColors.textMuted)),
            ),
          for (final t in threads) _ThreadCard(thread: t, onTap: () => setState(() => _open = t.id)),
        ],
      ),
    );
  }

  Future<void> _send(RelayCommand cmd) async {
    setState(() => _sent.add(cmd));
    final failure = await ref.read(relayViewProvider.notifier).send(cmd);
    if (!mounted) return;
    if (failure != null) {
      setState(() => _sent.remove(cmd));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }
}

String _ago(DateTime? t) {
  if (t == null) return 'never';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

String _gateTitle(Gate g) => switch (g) {
  Gate.spec => 'Turn the spec into an issue?',
  Gate.plan => 'Approve the plan and start coding?',
  Gate.merge => 'Merge the PR?',
  Gate.budget => 'Go over the token budget?',
};

/// How a sent command stands: waiting for the desktop, or its answer.
String? _status(RelayView view, List<RelayCommand> sent, bool Function(RelayCommand) match) {
  final cmd = sent.lastWhere(match, orElse: () => _none);
  if (identical(cmd, _none)) return null;
  if (view.resultOf(cmd.id) case final r?) return r.label;
  return view.pending.any((p) => p.id == cmd.id) ? 'Sent, waiting for the desktop…' : 'Sending…';
}

final _none = RelayCommand(id: '', kind: RelayCommandKind.reply, createdAt: DateTime(0));

String _newId() => 'cmd-${DateTime.now().microsecondsSinceEpoch}';

class _DesktopBanner extends StatelessWidget {
  const _DesktopBanner({required this.view});
  final RelayView view;

  @override
  Widget build(BuildContext context) {
    final stale =
        view.heartbeat == null || DateTime.now().difference(view.heartbeat!) > const Duration(minutes: 10);
    return Container(
      key: const Key('relay.banner'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(Icons.circle, size: 10, color: stale ? AppColors.textMuted : AppColors.successText),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${view.desktopName} · seen ${_ago(view.heartbeat)}'
              '${view.control ? '' : ' · read only (phone control is off)'}',
              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThreadCard extends StatelessWidget {
  const _ThreadCard({required this.thread, required this.onTap});
  final RelayThread thread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final last = thread.messages.lastOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          side: BorderSide(color: thread.needsYou ? AgentColors.waiting : AppColors.border),
        ),
        child: InkWell(
          key: Key('relay.open.${thread.id}'),
          borderRadius: BorderRadius.circular(AppRadii.xl),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        thread.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (thread.needsYou)
                      const Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: Text(
                          'Needs you',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AgentColors.waiting,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  last == null ? thread.projectId : '${last.from}: ${last.text}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 4),
                Text(
                  '${thread.projectId} · ${_ago(thread.updatedAt)}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A run stopped at a gate: approve or reject (merge and budget also need
/// the fingerprint).
class _GateCard extends ConsumerWidget {
  const _GateCard({
    super.key,
    required this.view,
    required this.run,
    required this.sent,
    required this.onSend,
  });
  final RelayView view;
  final RelayRun run;
  final List<RelayCommand> sent;
  final Future<void> Function(RelayCommand) onSend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gate = run.gate!;
    final status = _status(view, sent, (c) => c.runId == run.id && c.kind != RelayCommandKind.reply);
    final waiting = status != null && view.pending.any((p) => p.runId == run.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AgentColors.waitingBg,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: AgentColors.waiting),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_gateTitle(gate), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            '${run.title} · ${run.projectId}${run.prNumber == null ? '' : ' · PR #${run.prNumber}'}',
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          if (status != null) ...[
            const SizedBox(height: 8),
            Text(status, key: Key('relay.status.${run.id}'), style: const TextStyle(fontSize: 12)),
          ],
          if (!view.control) ...[
            const SizedBox(height: 8),
            const Text(
              'Decide on the desktop, or turn on Allow phone control there.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ] else ...[
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton(
                  key: Key('relay.approve.${run.id}'),
                  onPressed: waiting ? null : () => _approve(context, ref),
                  child: const Text('Approve'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: Key('relay.reject.${run.id}'),
                  onPressed: waiting ? null : () => _reject(context),
                  child: const Text('Reject'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  RelayCommand _cmd(RelayCommandKind kind, [String text = '']) => RelayCommand(
    id: _newId(),
    kind: kind,
    createdAt: DateTime.now(),
    runId: run.id,
    runVersion: run.version,
    gate: run.gate,
    text: text,
  );

  Future<void> _approve(BuildContext context, WidgetRef ref) async {
    if (gateNeedsDeviceCheck(run.gate!)) {
      final auth = ref.read(deviceAuthProvider);
      if (auth != null) {
        final r = await auth.confirm('${_gateTitle(run.gate!)} ${run.title}');
        if (!context.mounted) return;
        if (r != DeviceAuthResult.ok) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                r == DeviceAuthResult.unavailable
                    ? 'Set up a fingerprint or screen lock to approve this from the phone.'
                    : 'Not approved: the check was cancelled.',
              ),
            ),
          );
          return;
        }
      }
    }
    await onSend(_cmd(RelayCommandKind.approve));
  }

  Future<void> _reject(BuildContext context) async {
    final input = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reject'),
        content: TextField(
          key: const Key('relay.rejectReason'),
          controller: input,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'What should change?'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            key: const Key('relay.rejectConfirm'),
            onPressed: () => Navigator.pop(context, input.text.trim()),
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    input.dispose();
    if (reason == null) return;
    await onSend(_cmd(RelayCommandKind.reject, reason.isEmpty ? 'Rejected from the phone' : reason));
  }
}

class _ThreadDetail extends StatefulWidget {
  const _ThreadDetail({
    super.key,
    required this.view,
    required this.thread,
    required this.sent,
    required this.onSend,
    required this.onClose,
  });
  final RelayView view;
  final RelayThread thread;
  final List<RelayCommand> sent;
  final Future<void> Function(RelayCommand) onSend;
  final VoidCallback onClose;

  @override
  State<_ThreadDetail> createState() => _ThreadDetailState();
}

class _ThreadDetailState extends State<_ThreadDetail> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _reply() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    unawaited(
      widget.onSend(
        RelayCommand(
          id: _newId(),
          kind: RelayCommandKind.reply,
          createdAt: DateTime.now(),
          threadId: widget.thread.id,
          text: text,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.thread;
    final view = widget.view;
    final run = view.snapshot?.runs.where((r) => r.id == t.runId && r.needsYou).firstOrNull;
    final replies = [
      for (final c in widget.sent)
        if (c.kind == RelayCommandKind.reply && c.threadId == t.id && view.resultOf(c.id) == null) c,
    ];
    return Column(
      key: const Key('relay.detail'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
          child: Row(
            children: [
              IconButton(
                key: const Key('relay.back'),
                tooltip: 'Back to chats',
                icon: const Icon(Icons.arrow_back),
                onPressed: widget.onClose,
              ),
              Expanded(
                child: Text(
                  t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            reverse: true,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            children: [
              for (final c in replies.reversed)
                _Bubble(from: kUserAuthor, text: c.text, note: 'Sending to the desktop…', mine: true),
              for (final m in t.messages.reversed)
                _Bubble(from: m.from, text: m.text, note: _ago(m.at), mine: m.from == kUserAuthor),
              if (run != null) _GateCard(view: view, run: run, sent: widget.sent, onSend: widget.onSend),
            ],
          ),
        ),
        if (view.control)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('relay.reply'),
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _reply(),
                      decoration: const InputDecoration(hintText: 'Reply…', isDense: true),
                    ),
                  ),
                  IconButton(
                    key: const Key('relay.send'),
                    tooltip: 'Send',
                    icon: const Icon(Icons.send),
                    onPressed: _reply,
                  ),
                ],
              ),
            ),
          )
        else
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Read only: turn on Allow phone control on the desktop to reply.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.from, required this.text, required this.note, required this.mine});
  final String from;
  final String text;
  final String note;
  final bool mine;

  @override
  Widget build(BuildContext context) => Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      constraints: const BoxConstraints(maxWidth: 320),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: mine ? AppColors.accentBg : AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!mine) Text(from, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          Text(text, style: const TextStyle(fontSize: 14, height: 1.35)),
          const SizedBox(height: 2),
          Text(note, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
        ],
      ),
    ),
  );
}
