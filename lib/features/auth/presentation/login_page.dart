import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/link_opener.dart';
import '../../../core/theme/app_theme.dart';
import 'login_controller.dart';

/// First screen: Sign in with GitHub (OAuth device flow).
class LoginPage extends ConsumerWidget {
  const LoginPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(loginControllerProvider);
    final controller = ref.read(loginControllerProvider.notifier);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 48),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AppColors.accent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.monitor_heart_outlined, size: 30, color: AppColors.onAccent),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Sign in to WorkPulse',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.2),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Your GitHub account is your WorkPulse login. It also gives the app access to your boards and pull requests.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, height: 1.5, color: AppColors.textMuted),
                ),
                const SizedBox(height: 28),
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.borderStrong),
                    borderRadius: BorderRadius.circular(AppRadii.xxl),
                  ),
                  child: switch (state) {
                    LoginStart(:final error) => _StartStep(error: error, controller: controller),
                    LoginRequesting() => const _Busy('Asking GitHub for a code…'),
                    LoginAwaitingApproval(:final code) => _CodeStep(code: code, controller: controller),
                    LoginWithToken(:final busy, :final error) => _TokenStep(
                      busy: busy,
                      error: error,
                      controller: controller,
                    ),
                    LoginDone() => const _Busy('Signed in. Loading your boards…'),
                  },
                ),
                const SizedBox(height: 28),
                Text(
                  Platform.isAndroid
                      ? "Your token is kept in this phone's secure storage and never leaves it. You'll stay signed in next time."
                      : "Your token is kept in the system keyring (or a private file only you can read) and never leaves this device. You'll stay signed in next time.",
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, height: 1.5, color: AppColors.textFaint),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StartStep extends StatelessWidget {
  const _StartStep({required this.error, required this.controller});

  final String? error;
  final LoginController controller;

  @override
  Widget build(BuildContext context) {
    Widget scope(String text) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          const Icon(Icons.check, size: 15, color: AppColors.success),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) ...[_ErrorLine(error!), const SizedBox(height: 14)],
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFF0F3F7),
            minimumSize: const Size.fromHeight(44),
            textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, fontFamily: AppFonts.sans),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.lg)),
          ),
          onPressed: controller.startDeviceFlow,
          icon: const Icon(Icons.login, size: 18),
          label: const Text('Sign in with GitHub'),
        ),
        const SizedBox(height: 20),
        const Text('WORKPULSE WILL ASK FOR', style: AppText.overline),
        scope('Repositories: read and write issues and pull requests'),
        scope('Projects: read and update your boards'),
        scope('Organizations: read membership'),
        const SizedBox(height: 16),
        TextButton(
          onPressed: controller.useToken,
          child: const Text('Use a personal access token instead', style: TextStyle(fontSize: 12)),
        ),
      ],
    );
  }
}

class _CodeStep extends ConsumerStatefulWidget {
  const _CodeStep({required this.code, required this.controller});

  final DeviceCode code;
  final LoginController controller;

  @override
  ConsumerState<_CodeStep> createState() => _CodeStepState();
}

class _CodeStepState extends ConsumerState<_CodeStep> {
  Timer? _ticker;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final links = ref.read(linkOpenerProvider);
    final left = widget.code.expiresAt.difference(DateTime.now());
    final expired = left.isNegative;
    final mmss =
        '${left.inMinutes.clamp(0, 99)}:${(left.inSeconds % 60).clamp(0, 59).toString().padLeft(2, '0')}';

    return Column(
      children: [
        Text.rich(
          TextSpan(
            style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
            children: [
              const TextSpan(text: 'Enter this code at '),
              TextSpan(
                text: widget.code.verificationUri.host + widget.code.verificationUri.path,
                style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.text),
              ),
            ],
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(color: const Color(0xFF3B5BA8)),
          ),
          child: SelectableText(
            widget.code.userCode,
            key: const Key('login.userCode'),
            style: const TextStyle(
              fontFamily: AppFonts.mono,
              fontSize: 34,
              fontWeight: FontWeight.w700,
              letterSpacing: 4,
            ),
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () async {
                await links.copy(widget.code.userCode);
                if (mounted) setState(() => _copied = true);
              },
              icon: Icon(_copied ? Icons.check : Icons.copy, size: 15),
              label: Text(_copied ? 'Copied' : 'Copy code'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => links.open(widget.code.verificationUri),
              child: const Text('Open GitHub ↗'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (!expired) ...[
              const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                expired
                    ? 'The code expired. Start over to get a new one.'
                    : 'Waiting for you to approve on GitHub… code expires in $mmss',
                style: TextStyle(fontSize: 13, color: expired ? AppColors.dangerText : AppColors.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextButton(
          onPressed: widget.controller.reset,
          child: const Text('Start over', style: TextStyle(fontSize: 12)),
        ),
      ],
    );
  }
}

class _TokenStep extends StatefulWidget {
  const _TokenStep({required this.busy, required this.error, required this.controller});

  final bool busy;
  final String? error;
  final LoginController controller;

  @override
  State<_TokenStep> createState() => _TokenStepState();
}

class _TokenStepState extends State<_TokenStep> {
  final _token = TextEditingController();

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Paste a fine-grained personal access token with read and write access to issues, pull requests and projects.',
        style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.textSecondary),
      ),
      const SizedBox(height: 14),
      TextField(
        key: const Key('login.token'),
        controller: _token,
        obscureText: true,
        enabled: !widget.busy,
        style: AppText.mono.copyWith(fontSize: 13),
        decoration: const InputDecoration(hintText: 'github_pat_…'),
        onSubmitted: widget.controller.submitToken,
      ),
      if (widget.error != null) ...[const SizedBox(height: 10), _ErrorLine(widget.error!)],
      const SizedBox(height: 14),
      FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(40)),
        onPressed: widget.busy ? null : () => widget.controller.submitToken(_token.text),
        child: Text(widget.busy ? 'Checking…' : 'Sign in with token'),
      ),
      const SizedBox(height: 8),
      TextButton(
        onPressed: widget.controller.reset,
        child: const Text('Back', style: TextStyle(fontSize: 12)),
      ),
    ],
  );
}

class _Busy extends StatelessWidget {
  const _Busy(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 10),
        Text(text, style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
      ],
    ),
  );
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(Icons.error_outline, size: 15, color: AppColors.dangerText),
      const SizedBox(width: 8),
      Expanded(
        child: Text(text, style: const TextStyle(fontSize: 13, color: AppColors.dangerText)),
      ),
    ],
  );
}
