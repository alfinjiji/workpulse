import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workpulse/core/providers.dart';
import 'package:workpulse/core/router/router.dart';
import 'package:workpulse/core/router/routes.dart';
import 'package:workpulse/core/widgets/chat_list.dart';
import 'package:workpulse/features/agents/presentation/requirement_controller.dart';
import 'package:workpulse_core/workpulse_core.dart';

import '../helpers/pump_app.dart';

void main() {
  final thread = AgentThread(
    id: 'long',
    projectId: 'nestofar',
    kind: ThreadKind.requirement,
    title: 'A long chat',
    updatedAt: DateTime(2026, 12, 12),
  );
  AgentMessage message(int i, {String from = 'req', String? text}) => AgentMessage(
    id: 'm$i',
    threadId: thread.id,
    from: from,
    text: text ?? 'Message $i',
    createdAt: DateTime(2026, 12, 12, 9, i),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
  }

  for (final view in [AppRoute.chats, AppRoute.requirement]) {
    testWidgets('${view.path} follows new messages, but not someone reading further up', (tester) async {
      final chat = FakeAgentChatRepo(threads: [thread], messages: [for (var i = 0; i < 40; i++) message(i)]);
      final c = await pumpApp(
        tester,
        size: const Size(1100, 700),
        overrides: [
          agentsEnabledProvider.overrideWithValue(true),
          agentChatRepoProvider.overrideWithValue(chat),
        ],
      );
      if (view == AppRoute.requirement) c.read(requirementThreadProvider.notifier).select(thread.id);
      c.read(routerProvider).go(view.path);
      await settle(tester);

      ScrollPosition position() => tester
          .state<ScrollableState>(
            find.descendant(of: find.byType(ChatList), matching: find.byType(Scrollable)).first,
          )
          .position;
      Future<void> post(AgentMessage m) async {
        await tester.runAsync(() => chat.post(m));
        await settle(tester);
      }

      // Opens on the newest message.
      expect(position().pixels, position().maxScrollExtent);

      await post(message(40, from: kUserAuthor, text: 'Mine'));
      expect(position().pixels, position().maxScrollExtent);

      // A reply longer than the window is shown from its start.
      await post(message(41, text: List.filled(60, 'A long reply.').join('\n\n')));
      expect(position().pixels, lessThan(position().maxScrollExtent));
      expect(find.byKey(const Key('chat.newMessage')), findsNothing);

      // Reading further up: stay there and offer the new message.
      position().jumpTo(0);
      await tester.pump();
      await post(message(42, text: 'While you were reading'));
      expect(position().pixels, 0);
      await tester.tap(find.byKey(const Key('chat.newMessage')));
      await settle(tester);
      expect(position().pixels, greaterThan(0));
      expect(find.byKey(const Key('chat.newMessage')), findsNothing);
    });
  }
}
