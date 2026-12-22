import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/settings_row.dart';
import '../../agents/relay_providers.dart';

/// Settings → Agents → Phones (#16 phase 8): share agent chats with phones
/// through Drive, approve each phone by its code, and choose whether a phone
/// may answer gates. Both are off until turned on.
class RelayPhonesSection extends ConsumerWidget {
  const RelayPhonesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(relayHostControllerProvider);
    final c = ref.read(relayHostControllerProvider.notifier);
    final config = state.value;
    return SettingsSection(
      title: 'Phones',
      subtitle:
          'Read agent chats on your phone and answer them. Everything is end-to-end encrypted in your '
          'Google Drive; only phones you approve can read it.',
      children: [
        if (config == null && !state.isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Connect Google in Settings → Sync to share agents with your phone.',
              key: Key('relay.noGoogle'),
              style: TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          ),
        if (config != null) ...[
          SettingsRow(
            title: 'Share agent chats with my phones',
            subtitle: 'This desktop publishes active runs and chats every minute while it is open.',
            trailing: SettingsSwitch(
              key: const Key('relay.share'),
              label: 'Share agent chats',
              value: config.share,
              onChanged: c.setShare,
            ),
          ),
          SettingsRow(
            title: 'Allow phone control',
            subtitle:
                'Phones may reply and approve or reject gates. Merges and budgets also need the '
                'phone\'s fingerprint. Off: phones only read.',
            trailing: SettingsSwitch(
              key: const Key('relay.control'),
              label: 'Allow phone control',
              value: config.control,
              onChanged: config.share ? c.setControl : null,
            ),
          ),
          if (state.hasError)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Last sync failed: ${state.error}',
                style: const TextStyle(fontSize: 12, color: AppColors.dangerText),
              ),
            ),
          if (config.share && config.phones.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No phones yet. Open Chats in WorkPulse on your phone, signed in to the same Google account.',
                key: Key('relay.noPhones'),
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
            ),
          for (final p in config.phones) _PhoneRow(phone: p),
        ],
      ],
    );
  }
}

class _PhoneRow extends ConsumerWidget {
  const _PhoneRow({required this.phone});
  final RelayPhone phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.read(relayHostControllerProvider.notifier);
    return Padding(
      key: Key('relay.phone.${phone.id}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          const Icon(Icons.smartphone_outlined, size: 18, color: AppColors.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(phone.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                Text(
                  phone.approved
                      ? 'Approved'
                      : 'Waiting: approve only if your phone shows the code ${phone.code}',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          if (!phone.approved)
            FilledButton(
              key: Key('relay.approve.${phone.id}'),
              onPressed: () => c.approve(phone.id),
              child: Text('Approve ${phone.code}'),
            ),
          const SizedBox(width: 8),
          TextButton(
            key: Key('relay.remove.${phone.id}'),
            onPressed: () => c.remove(phone.id),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }
}
