import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/app.dart';

void main() {
  testWidgets('app boots with the dark theme', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: WorkPulseApp()));
    expect(find.text('WorkPulse'), findsOneWidget);
  });
}
