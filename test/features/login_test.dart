import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workpulse/core/link_opener.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

/// Lets the test decide when GitHub "approves" the device code.
class ControlledAuth extends FakeGitHubAuth {
  final approval = Completer<void>();

  @override
  Future<AppResult<GitHubAccount>> completeDeviceFlow(DeviceCode code) async {
    await approval.future;
    return super.completeDeviceFlow(code);
  }
}

void main() {
  testWidgets('signed out users land on Sign in with GitHub', (tester) async {
    final c = await pumpApp(tester, signedIn: false);
    expect(c.read(routerProvider).state.uri.path, AppRoute.login.path);
    expect(find.text('Sign in to WorkPulse'), findsOneWidget);
    expect(find.text('Projects: read and update your boards'), findsOneWidget);
  });

  testWidgets('device flow: code, copy, open GitHub, approve → board', (tester) async {
    final auth = ControlledAuth();
    final links = RecordingLinkOpener();
    final c = await pumpApp(tester, auth: auth, links: links);

    await tester.tap(find.text('Sign in with GitHub'));
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    expect(find.byKey(const Key('login.userCode')), findsOneWidget);
    expect(find.text('WDJB-MJHT'), findsOneWidget);
    expect(find.textContaining('code expires in'), findsOneWidget);

    await tester.tap(find.text('Copy code'));
    await tester.pump();
    expect(links.copied, ['WDJB-MJHT']);
    expect(find.text('Copied'), findsOneWidget);

    await tester.tap(find.text('Open GitHub ↗'));
    expect(links.opened.single.toString(), 'https://github.com/login/device');

    auth.approval.complete();
    await tester.pumpAndSettle();
    expect(c.read(routerProvider).state.uri.path, AppRoute.board.path);
  });

  testWidgets('Start over returns to the first step', (tester) async {
    final auth = ControlledAuth();
    await pumpApp(tester, auth: auth);
    await tester.tap(find.text('Sign in with GitHub'));
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    await tester.tap(find.text('Start over'));
    await tester.pump();
    expect(find.text('Sign in with GitHub'), findsOneWidget);
    // Approving the abandoned code must not sign in.
    auth.approval.complete();
    await tester.pumpAndSettle();
    expect(find.text('Sign in to WorkPulse'), findsOneWidget);
  });

  testWidgets('personal access token fallback validates and signs in', (tester) async {
    final c = await pumpApp(tester, signedIn: false);
    await tester.tap(find.text('Use a personal access token instead'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('login.token')), 'short');
    await tester.tap(find.text('Sign in with token'));
    await tester.pumpAndSettle();
    expect(find.text('That token looks too short'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('login.token')), 'github_pat_11AAAAAAAAAAAAAAAAAAAAAAAAAA');
    await tester.tap(find.text('Sign in with token'));
    await tester.pumpAndSettle();
    expect(c.read(routerProvider).state.uri.path, AppRoute.board.path);
  });
}
