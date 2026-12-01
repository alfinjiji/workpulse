import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sentry/sentry.dart';
import 'package:workpulse_core/workpulse_core.dart';

/// Sentry project for crash reports (`--dart-define=SENTRY_DSN=…`). Without
/// it the Settings toggle is disabled and nothing is ever sent.
const kSentryDsn = String.fromEnvironment('SENTRY_DSN');

/// Opt-in crash reporting. Off until the user turns on Settings → Updates →
/// Send crash reports; every event passes through [scrubEvent] first.
class CrashReporter {
  CrashReporter({this.dsn = kSentryDsn, required this.release});

  final String dsn;
  final String release;
  bool _on = false;
  static final _log = Logger('crash');

  bool get available => dsn.isNotEmpty;
  bool get enabled => _on;

  Future<void> setEnabled(bool on) async {
    if (!available || on == _on) return;
    _on = on;
    if (on) {
      await Sentry.init((o) {
        o.dsn = dsn;
        o.release = 'workpulse@$release';
        o.environment = release.contains('-') ? 'prerelease' : 'production';
        o.sendDefaultPii = false;
        o.beforeSend = (event, _) => scrubEvent(event);
        o.beforeBreadcrumb = (crumb, _) => crumb == null ? null : scrubBreadcrumb(crumb);
      });
      _log.info('Crash reports on');
    } else {
      await Sentry.close();
      _log.info('Crash reports off');
    }
  }

  /// Reports an uncaught error when the user opted in; a no-op otherwise.
  void capture(Object error, StackTrace? stack) {
    if (_on) unawaited(Sentry.captureException(error, stackTrace: stack));
  }
}

/// Strips what could identify the user or leak a secret: user, host name,
/// request, extra/context blobs; masks tokens, e-mail addresses and the home
/// directory in every message, exception, frame path and breadcrumb.
SentryEvent scrubEvent(SentryEvent event, {String? home}) {
  final h = home ?? Platform.environment['HOME'];
  String s(String v) => scrubText(v, home: h);
  event
    ..user = null
    ..serverName = null
    ..request = null
    ..modules = null;
  event.contexts.device = null; // carries the machine name
  if (event.message case final m?) {
    event.message = SentryMessage(s(m.formatted), template: m.template == null ? null : s(m.template!));
  }
  for (final e in event.exceptions ?? const <SentryException>[]) {
    if (e.value case final v?) e.value = s(v);
    for (final f in e.stackTrace?.frames ?? const <SentryStackFrame>[]) {
      if (f.absPath case final p?) f.absPath = s(p);
      if (f.fileName case final p?) f.fileName = s(p);
    }
  }
  event.breadcrumbs = event.breadcrumbs?.map((b) => scrubBreadcrumb(b, home: h)).toList();
  return event;
}

Breadcrumb scrubBreadcrumb(Breadcrumb b, {String? home}) {
  final h = home ?? Platform.environment['HOME'];
  if (b.message case final m?) b.message = scrubText(m, home: h);
  b.data = null;
  return b;
}

/// [maskSecrets], then e-mail addresses and `$HOME` → `~`.
String scrubText(String input, {String? home}) {
  var out = maskSecrets(input).replaceAll(_email, '<email>');
  if (home != null && home.length > 1) out = out.replaceAll(home, '~');
  return out;
}

final _email = RegExp(r'[\w.+-]+@[\w-]+(\.[\w-]+)+');
