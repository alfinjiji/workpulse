import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// Saves text to a file the user picks. Behind an interface for tests.
abstract interface class FileSaver {
  /// False when the user cancelled.
  Future<bool> saveText(String suggestedName, String contents);
}

class DialogFileSaver implements FileSaver {
  @override
  Future<bool> saveText(String suggestedName, String contents) async {
    final location = await getSaveLocation(suggestedName: suggestedName);
    if (location == null) return false;
    final f = File(location.path);
    await f.writeAsString(contents, flush: true);
    // Only the owner may read a recovery key.
    if (Platform.isLinux || Platform.isMacOS) await Process.run('chmod', ['600', f.path]);
    return true;
  }
}

/// Android's "create document" screen (MainActivity.kt); `file_selector` has no
/// save dialog there.
class AndroidFileSaver implements FileSaver {
  static const channel = MethodChannel('workpulse/files');

  @override
  Future<bool> saveText(String suggestedName, String contents) async {
    try {
      final saved = await channel.invokeMethod<bool>('saveText', {
        'name': suggestedName,
        'contents': contents,
      });
      return saved ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// Records saves instead of writing files.
class RecordingFileSaver implements FileSaver {
  final saved = <String, String>{};
  bool cancel = false;

  @override
  Future<bool> saveText(String suggestedName, String contents) async {
    if (cancel) return false;
    saved[suggestedName] = contents;
    return true;
  }
}

final fileSaverProvider = Provider<FileSaver>(
  (ref) => ref.watch(capabilitiesProvider).hasWindowControls ? DialogFileSaver() : AndroidFileSaver(),
);
