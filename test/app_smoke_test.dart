import 'package:flutter_test/flutter_test.dart';

import 'helpers/pump_app.dart';

void main() {
  testWidgets('app boots into the shell on the board route', (tester) async {
    await pumpApp(tester);
    expect(find.text('WorkPulse'), findsWidgets);
    expect(find.text('Board'), findsWidgets);
  });
}
