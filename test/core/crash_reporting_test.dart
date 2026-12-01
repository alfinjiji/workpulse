import 'package:flutter_test/flutter_test.dart';
import 'package:sentry/sentry.dart';
import 'package:workpulse/core/logging/crash_reporting.dart';

void main() {
  test('scrubEvent drops identity and masks secrets, e-mails and the home path', () {
    final event = SentryEvent(
      user: SentryUser(id: 'u1', email: 'me@example.com', ipAddress: '10.0.0.1'),
      serverName: 'my-laptop',
      message: SentryMessage('push failed for dev@example.com with ghp_abcdefghijklmnopqrstuvwxyz0123456789'),
      exceptions: [
        SentryException(
          type: 'FileSystemException',
          value: 'Cannot open /home/alice/projects/x/.env',
          stackTrace: SentryStackTrace(
            frames: [SentryStackFrame(absPath: '/home/alice/src/workpulse/lib/a.dart')],
          ),
        ),
      ],
      breadcrumbs: [
        Breadcrumb(message: 'opened /home/alice/notes', data: {'token': 'x'}),
      ],
    );

    final out = scrubEvent(event, home: '/home/alice');
    expect(out.user, isNull);
    expect(out.serverName, isNull);
    expect(out.message!.formatted, isNot(contains('ghp_')));
    expect(out.message!.formatted, contains('<email>'));
    expect(out.exceptions!.single.value, 'Cannot open ~/projects/x/.env');
    expect(out.exceptions!.single.stackTrace!.frames.single.absPath, '~/src/workpulse/lib/a.dart');
    expect(out.breadcrumbs!.single.message, 'opened ~/notes');
    expect(out.breadcrumbs!.single.data, isNull);
  });

  test('without a DSN the reporter never turns on', () async {
    final r = CrashReporter(dsn: '', release: '1.0.0');
    await r.setEnabled(true);
    expect(r.available, isFalse);
    expect(r.enabled, isFalse);
    r.capture(StateError('x'), null); // no-op
  });
}
