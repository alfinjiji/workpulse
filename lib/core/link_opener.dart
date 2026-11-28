import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens URLs in the browser and copies text. Behind an interface for tests.
abstract interface class LinkOpener {
  Future<bool> open(Uri url);
  Future<void> copy(String text);
}

class SystemLinkOpener implements LinkOpener {
  @override
  Future<bool> open(Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);

  @override
  Future<void> copy(String text) => Clipboard.setData(ClipboardData(text: text));
}

class RecordingLinkOpener implements LinkOpener {
  final opened = <Uri>[];
  final copied = <String>[];

  @override
  Future<bool> open(Uri url) async {
    opened.add(url);
    return true;
  }

  @override
  Future<void> copy(String text) async => copied.add(text);
}

final linkOpenerProvider = Provider<LinkOpener>((_) => SystemLinkOpener());
