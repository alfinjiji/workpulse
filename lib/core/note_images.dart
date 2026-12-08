import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Reads an image from the system clipboard (Flutter's Clipboard is
/// text-only). Behind an interface for tests.
abstract interface class ClipboardImageReader {
  /// The clipboard's image as PNG bytes, or null when it holds none.
  Future<Uint8List?> readPng();
}

/// The `workpulse/clipboard` channel of the Linux runner (GTK clipboard).
class GtkClipboardImageReader implements ClipboardImageReader {
  static const _channel = MethodChannel('workpulse/clipboard');

  @override
  Future<Uint8List?> readPng() async {
    try {
      return await _channel.invokeMethod<Uint8List>('readImage');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

final clipboardImageProvider = Provider<ClipboardImageReader>((_) => GtkClipboardImageReader());

/// Images pasted into notes live in this device's app data folder, in
/// `note-images/`, and a note refers to one as `note-images/<name>.png`.
/// They are not synced with the note.
const noteImagesFolder = 'note-images';

/// The app data folder that holds [noteImagesFolder] (tests use a temp dir).
final noteImagesRootProvider = FutureProvider<Directory>((_) => getApplicationSupportDirectory());

/// Saves [png] under [root] and returns its Markdown path (`note-images/…png`).
Future<String> saveNoteImage(Directory root, Uint8List png) async {
  final dir = Directory(p.join(root.path, noteImagesFolder));
  await dir.create(recursive: true);
  final name = 'img-${DateTime.now().microsecondsSinceEpoch}.png';
  await File(p.join(dir.path, name)).writeAsBytes(png, flush: true);
  return '$noteImagesFolder/$name';
}

/// The file behind a saved path, or null for any other path (only plain
/// file names inside the folder).
File? resolveNoteImage(Directory root, String src) {
  if (!src.startsWith('$noteImagesFolder/')) return null;
  final name = src.substring(noteImagesFolder.length + 1);
  if (name.isEmpty || name.contains('/') || name.contains(r'\') || name.contains('..')) return null;
  return File(p.join(root.path, noteImagesFolder, name));
}

/// `![alt](src)` references in Markdown, in order.
final noteImageRef = RegExp(r'!\[([^\]]*)\]\(([^)\s]+)\)');
