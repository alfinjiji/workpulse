import 'dart:convert';

import 'package:workpulse_core/workpulse_core.dart';

import '../github/github_client.dart';

/// The private `workpulse-sync` repo on the signed-in GitHub account. It holds
/// one file per kind of synced data; everything in it is sealed with the
/// vault key (the vault file holds only ciphertext rows).
class GitHubSyncRepo {
  GitHubSyncRepo(this._client);

  static const name = 'workpulse-sync';
  static const description =
      'WorkPulse sync data (encrypted with your vault key). Managed by the WorkPulse app.';

  final GitHubClient _client;
  String? _fullName;
  Future<String>? _finding;

  /// `owner/workpulse-sync`, created (private) on first use.
  Future<String> fullName() =>
      _fullName != null ? Future.value(_fullName) : _finding ??= _find().whenComplete(() => _finding = null);

  Future<String> _find() async {
    final user = _value(await _client.get('/user'));
    final login = user is Map ? user['login'] : null;
    if (login is! String) throw const AuthFailure('Sign in to GitHub to sync');
    final full = '$login/$name';
    final existing = await _client.get('/repos/$full');
    switch (existing) {
      case Ok(:final value):
        if (value is Map && value['private'] != true) {
          throw const UnknownFailure('$name on GitHub is public: make it private to sync through it');
        }
      case Err(error: NotFoundFailure()):
        final created = await _client.post('/user/repos', {
          'name': name,
          'description': description,
          'private': true,
          'auto_init': true,
          'has_issues': false,
          'has_wiki': false,
          'has_projects': false,
        });
        if (created case Err(:final error)) {
          if (!error.message.contains('already exists')) throw error;
          // It exists, yet this sign-in got "not found": it can't see it, and
          // every file in it would read as missing (a vault set up from scratch).
          final again = await _client.get('/repos/$full');
          if (again case Err(error: NotFoundFailure())) {
            throw AuthFailure(
              "This GitHub sign-in can't see $full. Sign out and sign in again in "
              'Settings → Accounts, and allow access to private repositories.',
            );
          }
          if (again case Err(:final error)) throw error;
        }
      case Err(:final error):
        throw error;
    }
    return _fullName = full;
  }

  GitHubSyncFile file(String path) => GitHubSyncFile._(this, path);

  /// The names of the files in the repo (what this sign-in can see).
  Future<Set<String>> files() async {
    final repo = await fullName();
    final r = await _client.get('/repos/$repo/contents/');
    if (r case Err(error: NotFoundFailure())) return const {};
    final j = _value(r);
    return {
      if (j is List)
        for (final f in j)
          if (f is Map && f['name'] is String) f['name'] as String,
    };
  }

  /// The file's text and blob sha; null when it doesn't exist yet.
  Future<({String text, String sha})?> _read(String path) async {
    final repo = await fullName();
    final r = await _client.get('/repos/$repo/contents/$path');
    if (r case Err(error: NotFoundFailure())) return null;
    final j = _value(r);
    if (j is! Map || j['sha'] is! String) throw const UnknownFailure('GitHub sent an unexpected sync file');
    final sha = j['sha'] as String;
    var content = j['content'];
    // Files over 1 MB come without content: fetch the blob.
    if (j['encoding'] != 'base64' || content is! String || content.isEmpty && (j['size'] as int? ?? 0) > 0) {
      final blob = _value(await _client.get('/repos/$repo/git/blobs/$sha'));
      content = blob is Map ? blob['content'] : null;
      if (content is! String) throw const UnknownFailure('GitHub sent an unexpected sync file');
    }
    final bytes = base64.decode(content.replaceAll(RegExp(r'\s'), ''));
    return (text: utf8.decode(bytes), sha: sha);
  }

  /// Writes the file; [sha] is the version it replaces (null: a new file).
  /// Throws [ConflictFailure] when another device wrote it since.
  Future<String> _write(String path, String text, String? sha) async {
    final repo = await fullName();
    final r = await _client.put('/repos/$repo/contents/$path', {
      'message': 'Sync $path',
      'content': base64.encode(utf8.encode(text)),
      'sha': ?sha,
    });
    if (r case Err(:final error) when error is! ConflictFailure && error.message.contains('422')) {
      // "sha wasn't supplied": the file appeared meanwhile.
      throw ConflictFailure('$path changed on GitHub meanwhile');
    }
    final j = _value(r);
    final next = j is Map && j['content'] is Map ? (j['content'] as Map)['sha'] : null;
    if (next is! String) throw const UnknownFailure('GitHub sent an unexpected answer');
    return next;
  }

  static T _value<T>(AppResult<T> r) => switch (r) {
    Ok(:final value) => value,
    Err(:final error) => throw error,
  };
}

/// One file in [GitHubSyncRepo]. A write replaces the version last read, and
/// fails with [ConflictFailure] when another device wrote in between.
class GitHubSyncFile {
  GitHubSyncFile._(this._repo, this.path);

  final GitHubSyncRepo _repo;
  final String path;
  String? _sha;
  String? _justWrote;

  /// Null when there is no file yet.
  Future<String?> read() async {
    // Right after a write, what we wrote (the API can lag a moment).
    if (_justWrote case final t?) {
      _justWrote = null;
      return t;
    }
    final f = await _repo._read(path);
    _sha = f?.sha;
    return f?.text;
  }

  Future<void> write(String text) async {
    _sha = await _repo._write(path, text, _sha);
    _justWrote = text;
  }
}
