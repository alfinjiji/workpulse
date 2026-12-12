import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Lets the user choose a folder. Behind an interface for tests.
abstract interface class FolderPicker {
  /// Null when the user cancelled.
  Future<String?> pick();
}

class DialogFolderPicker implements FolderPicker {
  @override
  Future<String?> pick() => getDirectoryPath();
}

final folderPickerProvider = Provider<FolderPicker>((_) => DialogFolderPicker());

/// `/home/me/code` as `~/code`, to keep paths short.
String tildePath(String path) => path.replaceFirst(RegExp(r'^/home/[^/]+'), '~');
