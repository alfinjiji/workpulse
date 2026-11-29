import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens URLs in the browser and copies text. Behind an interface for tests.
abstract interface class LinkOpener {
  Future<bool> open(Uri url);
  Future<void> copy(String text);

  /// Empties the clipboard if it still holds [text] (used to expire secrets).
  Future<void> clearIfStill(String text);
}

class SystemLinkOpener implements LinkOpener {
  @override
  Future<bool> open(Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);

  @override
  Future<void> copy(String text) => Clipboard.setData(ClipboardData(text: text));

  @override
  Future<void> clearIfStill(String text) async {
    final now = await Clipboard.getData(Clipboard.kTextPlain);
    if (now?.text == text) await Clipboard.setData(const ClipboardData(text: ''));
  }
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

  final cleared = <String>[];

  @override
  Future<void> clearIfStill(String text) async {
    if (copied.isNotEmpty && copied.last == text) cleared.add(text);
  }
}

final linkOpenerProvider = Provider<LinkOpener>((_) => SystemLinkOpener());
