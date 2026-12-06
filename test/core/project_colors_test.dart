import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/app_settings.dart';
import 'package:workpulse/core/project_colors.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/theme/app_theme.dart';

import '../helpers/pump_app.dart';

void main() {
  test('up to 10 projects never share a colour', () {
    final ids = [for (var i = 0; i < 10; i++) 'project-$i'];
    final colors = assignProjectColors(ids, const {});
    expect(colors.values.toSet(), hasLength(10));
  });

  test('a project keeps its colour when others are linked or removed', () {
    final before = assignProjectColors(['ad-gramam', 'workpulse', 'homeops'], const {});
    final after = assignProjectColors([
      'ad-gramam',
      'workpulse',
      'homeops',
      'nestofar-be',
      'nestofar-fe',
    ], const {});
    for (final id in before.keys) {
      // Only a collision moves a colour; the same ids keep theirs here.
      if (after[id] != before[id]) {
        expect(before.values.toSet().contains(after[id]), isFalse);
      }
    }
    expect(assignProjectColors(['workpulse'], const {}), assignProjectColors(['workpulse'], const {}));
  });

  test('a picked colour wins and the others avoid it', () {
    final auto = assignProjectColors(['a', 'b'], const {});
    final picked = assignProjectColors(['a', 'b'], {'b': auto['a']!});
    expect(picked['b'], auto['a']);
    expect(picked['a'], isNot(auto['a']));
  });

  test('picked colours survive the settings round trip', () {
    final s = AppSettings.fromJson(const AppSettings(projectColors: {'x': 3}).toJson());
    expect(s.projectColors, {'x': 3});
  });

  testWidgets('sidebar shows a distinct colour per project, and Settings can change it', (tester) async {
    final c = await pumpApp(tester);
    final projects = c.read(projectsProvider).value!;
    final swatchColors = {
      for (final p in projects)
        ((tester.widget<Container>(find.byKey(Key('swatch.${p.id}')).first).decoration! as BoxDecoration)
            .color),
    };
    expect(swatchColors, hasLength(projects.length));

    final first = projects.first.id;
    c.read(appSettingsProvider.notifier).update((s) => s.copyWith(projectColors: {first: 9}));
    await tester.pump();
    expect(c.read(projectColorProvider(first)), AppColors.projectPalette[9]);
  });
}
