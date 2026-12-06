import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse_core/workpulse_core.dart';

import 'app_settings.dart';
import 'providers.dart';
import 'theme/app_theme.dart';

/// Palette index for every project id: hand-picked ones first, then each
/// remaining project (in id order) takes its preferred slot — a stable hash
/// of its id — or the next free one. Projects keep their colour when others
/// are linked or removed, and up to [paletteSize] projects never share one.
Map<String, int> assignProjectColors(Iterable<String> ids, Map<String, int> picked, {int paletteSize = 10}) {
  final out = <String, int>{};
  final used = <int>{};
  final sorted = ids.toSet().toList()..sort();
  for (final id in sorted) {
    final i = picked[id];
    if (i != null && i >= 0 && i < paletteSize) {
      out[id] = i;
      used.add(i);
    }
  }
  for (final id in sorted) {
    if (out.containsKey(id)) continue;
    final preferred = stableHash(id) % paletteSize;
    var slot = preferred;
    for (var k = 0; k < paletteSize; k++) {
      final candidate = (preferred + k) % paletteSize;
      if (!used.contains(candidate)) {
        slot = candidate;
        break;
      }
    }
    out[id] = slot;
    used.add(slot);
  }
  return out;
}

/// FNV-1a over the UTF-16 code units: the same on every run and machine.
int stableHash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

/// Palette index per project id.
final projectColorIndexProvider = Provider<Map<String, int>>((ref) {
  // A combined project has one colour: its first repo's.
  final groups = ProjectGroup.of(ref.watch(projectsProvider).value ?? const <Project>[]);
  final picked = ref.watch(appSettingsProvider.select((s) => s.projectColors));
  final lead = assignProjectColors(
    [for (final g in groups) g.members.first.id],
    picked,
    paletteSize: AppColors.projectPalette.length,
  );
  return {
    for (final g in groups)
      for (final m in g.members) m.id: lead[g.members.first.id]!,
  };
});

/// The colour of project [id] (the first palette colour for an unknown id).
final projectColorProvider = Provider.family<Color, String>((ref, id) {
  final i = ref.watch(projectColorIndexProvider)[id];
  return i == null
      ? AppColors.projectPalette[stableHash(id) % AppColors.projectPalette.length]
      : AppColors.projectPalette[i];
});

/// A project's colour: a small rounded square, so it never reads as one of
/// the round status dots (running, check state…).
class ProjectSwatch extends ConsumerWidget {
  const ProjectSwatch(this.projectId, {super.key, this.size = 10});

  final String projectId;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    key: Key('swatch.$projectId'),
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: ref.watch(projectColorProvider(projectId)),
      borderRadius: BorderRadius.circular(size * .3),
    ),
  );
}
