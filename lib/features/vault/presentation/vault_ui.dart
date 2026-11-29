import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/atoms.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String shortDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';

String envLabel(VaultEnv e) => switch (e) {
  VaultEnv.dev => 'Dev',
  VaultEnv.staging => 'Staging',
  VaultEnv.prod => 'Prod',
};

String kindLabel(SecretKind k) => switch (k) {
  SecretKind.password => 'Password',
  SecretKind.apiKey => 'API key',
  SecretKind.sshKey => 'SSH key',
  SecretKind.url => 'URL',
  SecretKind.note => 'Note',
};

String kindCode(SecretKind k) => switch (k) {
  SecretKind.password => 'password',
  SecretKind.apiKey => 'api_key',
  SecretKind.sshKey => 'ssh_key',
  SecretKind.url => 'url',
  SecretKind.note => 'note',
};

IconData kindIcon(SecretKind k) => switch (k) {
  SecretKind.password => Icons.key,
  SecretKind.apiKey => Icons.code,
  SecretKind.sshKey => Icons.terminal,
  SecretKind.url => Icons.link,
  SecretKind.note => Icons.description_outlined,
};

class EnvPill extends StatelessWidget {
  const EnvPill(this.env, {super.key});
  final VaultEnv env;

  @override
  Widget build(BuildContext context) => switch (env) {
    VaultEnv.prod => const StatusPill(label: 'PROD', fg: AppColors.prodText, bg: AppColors.prodBg),
    VaultEnv.staging => const StatusPill(label: 'STAGING', fg: Color(0xFFF2C86B), bg: Color(0xFF2A2212)),
    VaultEnv.dev => const StatusPill(label: 'DEV', fg: AppColors.textSecondary, bg: AppColors.navActive),
  };
}

/// Dev / Staging / Prod picker; Prod is drawn in red.
class EnvSegmented extends StatelessWidget {
  const EnvSegmented({super.key, required this.value, required this.onChanged});
  final VaultEnv value;
  final ValueChanged<VaultEnv> onChanged;

  @override
  Widget build(BuildContext context) => Segmented<VaultEnv>(
    semanticLabel: 'Environment',
    options: {for (final e in VaultEnv.values) e: envLabel(e)},
    value: value,
    onChanged: onChanged,
    selectedBg: value == VaultEnv.prod ? AppColors.prodBg : AppColors.navActive,
    selectedFg: value == VaultEnv.prod ? AppColors.prodText : AppColors.textStrong,
  );
}
