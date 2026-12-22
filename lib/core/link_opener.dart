import 'dart:io';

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

/// Whether [url] may be handed to the system. Links come from GitHub data
/// (release, deployment and status URLs anyone with write access can set)
/// and from synced settings, so only web links and mail open. A `file:` URL
/// opens only for an existing local folder (Storage → reveal); a file could
/// be a launcher or script the desktop would run.
bool isSafeExternalLink(Uri url, {bool Function(String path)? isDirectory}) {
  switch (url.scheme.toLowerCase()) {
    case 'http' || 'https':
      return url.host.isNotEmpty;
    case 'mailto':
      return true;
    case 'file':
      if (url.host.isNotEmpty) return false;
      final String path;
      try {
        path = url.toFilePath();
      } on UnsupportedError {
        return false;
      }
      return (isDirectory ?? (p) => FileSystemEntity.isDirectorySync(p))(path);
    default:
      return false;
  }
}

class SystemLinkOpener implements LinkOpener {
  @override
  Future<bool> open(Uri url) async {
    if (!isSafeExternalLink(url)) return false;
    return launchUrl(url, mode: LaunchMode.externalApplication);
  }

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
