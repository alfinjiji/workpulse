import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:meta/meta.dart';

import '../crypto/crypto_box.dart';
import '../models/agents.dart';
import '../models/notification.dart';

/// The agents relay between a desktop (which runs the agents) and phones,
/// through two kinds of files in Google Drive's hidden app folder:
///
/// - `workpulse-agents-<desktop>.json`, written by the desktop: a plain
///   header (heartbeat, how many runs need you, whether phone control is on,
///   the relay key wrapped for each approved phone) and a body sealed with
///   the relay key (runs, threads and their last messages, command results).
/// - `workpulse-commands-<phone>.json`, written by a phone: its name and
///   public key in the clear, and its commands sealed with the relay key.
///
/// The relay key is random, made by the desktop, and reaches a phone only
/// wrapped to that phone's X25519 key, once you approve the phone on the
/// desktop (matching [RelayCrypto.code] on both screens). Removing a phone
/// makes a new relay key, wrapped for the phones that remain.

/// A relay message older than this is refused.
const kCommandTtl = Duration(hours: 24);

/// Messages per thread in a snapshot.
const kRelayMessages = 50;

const kAgentsFilePrefix = 'workpulse-agents-';
const kCommandsFilePrefix = 'workpulse-commands-';

/// Crypto for the relay (X25519 key wrap, AES-256-GCM bodies).
abstract final class RelayCrypto {
  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  /// A new phone key pair: (private, public), 32 bytes each.
  static Future<(Uint8List, Uint8List)> newPhoneKey() async {
    final pair = await _x25519.newKeyPair();
    final priv = await pair.extractPrivateKeyBytes();
    final pub = await pair.extractPublicKey();
    return (Uint8List.fromList(priv), Uint8List.fromList(pub.bytes));
  }

  static Uint8List newRelayKey() => randomBytes(32);

  /// `ABCD-EFGH`: shown on the phone and the desktop to approve the right one.
  static Future<String> code(List<int> publicKey) async {
    final h = await Sha256().hash(publicKey);
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final chars = [for (final b in h.bytes.take(8)) alphabet[b % alphabet.length]].join();
    return '${chars.substring(0, 4)}-${chars.substring(4)}';
  }

  /// Short id of a relay key (in the clear, to tell stale keys apart).
  static Future<String> keyId(List<int> relayKey) async => base64Url.encode(
    (await Sha256().hash([...utf8.encode('workpulse-relay-key|'), ...relayKey])).bytes.sublist(0, 9),
  );

  static Future<SecretKey> _wrapKey(SecretKey shared, List<int> epk, List<int> phonePub) => _hkdf.deriveKey(
    secretKey: shared,
    nonce: [...epk, ...phonePub],
    info: utf8.encode('workpulse-relay-wrap|1'),
  );

  /// [relayKey] for the phone with [phonePublic]: `{epk, nonce, ct}`.
  static Future<Map<String, String>> wrap(List<int> relayKey, List<int> phonePublic) async {
    final eph = await _x25519.newKeyPair();
    final epk = (await eph.extractPublicKey()).bytes;
    final shared = await _x25519.sharedSecretKey(
      keyPair: eph,
      remotePublicKey: SimplePublicKey(phonePublic, type: KeyPairType.x25519),
    );
    final box = await _aes.encrypt(relayKey, secretKey: await _wrapKey(shared, epk, phonePublic));
    return {
      'epk': base64.encode(epk),
      'nonce': base64.encode(box.nonce),
      'ct': base64.encode([...box.cipherText, ...box.mac.bytes]),
    };
  }

  /// The relay key from [wrapped], or null when it isn't for this phone.
  static Future<Uint8List?> unwrap(Map<String, Object?> wrapped, List<int> phonePrivate) async {
    try {
      final epk = base64.decode(wrapped['epk']! as String);
      final nonce = base64.decode(wrapped['nonce']! as String);
      final ct = base64.decode(wrapped['ct']! as String);
      final pair = await _x25519.newKeyPairFromSeed(phonePrivate);
      final pub = (await pair.extractPublicKey()).bytes;
      final shared = await _x25519.sharedSecretKey(
        keyPair: pair,
        remotePublicKey: SimplePublicKey(epk, type: KeyPairType.x25519),
      );
      final key = await _aes.decrypt(
        SecretBox(ct.sublist(0, ct.length - 16), nonce: nonce, mac: Mac(ct.sublist(ct.length - 16))),
        secretKey: await _wrapKey(shared, epk, pub),
      );
      return Uint8List.fromList(key);
    } on Object {
      return null;
    }
  }

  /// [text] sealed with [relayKey], bound to [context] (file and its owner).
  static Future<Map<String, String>> seal(List<int> relayKey, String text, String context) async {
    final box = await _aes.encrypt(
      utf8.encode(text),
      secretKey: SecretKey(relayKey),
      aad: utf8.encode(context),
    );
    return {
      'nonce': base64.encode(box.nonce),
      'body': base64.encode([...box.cipherText, ...box.mac.bytes]),
    };
  }

  /// Null when the key or context is wrong, or the body was changed.
  static Future<String?> open(List<int> relayKey, Map<String, Object?> sealed, String context) async {
    try {
      final nonce = base64.decode(sealed['nonce']! as String);
      final body = base64.decode(sealed['body']! as String);
      final plain = await _aes.decrypt(
        SecretBox(body.sublist(0, body.length - 16), nonce: nonce, mac: Mac(body.sublist(body.length - 16))),
        secretKey: SecretKey(relayKey),
        aad: utf8.encode(context),
      );
      return utf8.decode(plain);
    } on Object {
      return null;
    }
  }
}

// ------------------------------------------------------------------ snapshot

@immutable
class RelayRun {
  const RelayRun({
    required this.id,
    required this.projectId,
    required this.title,
    required this.roleId,
    required this.status,
    required this.step,
    required this.version,
    this.gate,
    this.prNumber,
    this.issueNumber,
    this.blockedReason,
  });

  factory RelayRun.of(AgentRun r) => RelayRun(
    id: r.id,
    projectId: r.projectId,
    title: r.title,
    roleId: r.roleId,
    status: r.status,
    step: r.step,
    version: r.updatedAt.toUtc().toIso8601String(),
    gate: r.status == AgentRunStatus.waiting ? r.gate : null,
    prNumber: r.prNumber,
    issueNumber: r.issueNumber,
    blockedReason: r.blockedReason,
  );

  final String id;
  final String projectId;
  final String title;
  final String roleId;
  final AgentRunStatus status;
  final WorkflowStep step;

  /// When the run last changed: a command names it, so a decision taken
  /// meanwhile on the desktop wins.
  final String version;
  final Gate? gate;
  final int? prNumber;
  final int? issueNumber;
  final String? blockedReason;

  bool get needsYou => gate != null;

  Map<String, Object?> toJson() => {
    'id': id,
    'project': projectId,
    'title': title,
    'role': roleId,
    'status': status.name,
    'step': step.name,
    'version': version,
    'gate': ?gate?.name,
    'pr': ?prNumber,
    'issue': ?issueNumber,
    'blocked': ?blockedReason,
  };

  static RelayRun? fromJson(Object? j) {
    if (j is! Map) return null;
    final status = AgentRunStatus.values.asNameMap()[j['status']];
    final step = WorkflowStep.values.asNameMap()[j['step']];
    final id = j['id'], title = j['title'], version = j['version'];
    if (status == null || step == null || id is! String || title is! String || version is! String) {
      return null;
    }
    return RelayRun(
      id: id,
      projectId: j['project'] as String? ?? '',
      title: title,
      roleId: j['role'] as String? ?? '',
      status: status,
      step: step,
      version: version,
      gate: Gate.values.asNameMap()[j['gate']],
      prNumber: j['pr'] as int?,
      issueNumber: j['issue'] as int?,
      blockedReason: j['blocked'] as String?,
    );
  }
}

@immutable
class RelayMessage {
  const RelayMessage({
    required this.id,
    required this.from,
    required this.text,
    required this.at,
    this.kind = 'chat',
  });

  final String id;
  final String from;
  final String text;
  final DateTime at;
  final String kind;

  Map<String, Object?> toJson() => {
    'id': id,
    'from': from,
    'text': text,
    'at': at.toUtc().toIso8601String(),
    'kind': kind,
  };

  static RelayMessage? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['text'] is! String) return null;
    return RelayMessage(
      id: j['id'] as String,
      from: j['from'] as String? ?? '',
      text: j['text'] as String,
      at: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
      kind: j['kind'] as String? ?? 'chat',
    );
  }
}

@immutable
class RelayThread {
  const RelayThread({
    required this.id,
    required this.projectId,
    required this.title,
    required this.updatedAt,
    required this.messages,
    this.runId,
    this.needsYou = false,
  });

  final String id;
  final String projectId;
  final String title;
  final String? runId;
  final bool needsYou;
  final DateTime updatedAt;
  final List<RelayMessage> messages;

  Map<String, Object?> toJson() => {
    'id': id,
    'project': projectId,
    'title': title,
    'run': ?runId,
    'needsYou': needsYou,
    'at': updatedAt.toUtc().toIso8601String(),
    'messages': [for (final m in messages) m.toJson()],
  };

  static RelayThread? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['title'] is! String) return null;
    return RelayThread(
      id: j['id'] as String,
      projectId: j['project'] as String? ?? '',
      title: j['title'] as String,
      runId: j['run'] as String?,
      needsYou: j['needsYou'] == true,
      updatedAt: DateTime.tryParse(j['at'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
      messages: [for (final m in (j['messages'] as List?) ?? const []) ?RelayMessage.fromJson(m)],
    );
  }
}

/// Builds a thread for the snapshot: its last [kRelayMessages] messages.
RelayThread relayThreadOf(AgentThread t, List<AgentMessage> messages, {bool needsYou = false}) => RelayThread(
  id: t.id,
  projectId: t.projectId,
  title: t.title,
  runId: t.runId,
  needsYou: needsYou || t.needsYou,
  updatedAt: t.updatedAt,
  messages: [
    for (final m
        in messages.length > kRelayMessages ? messages.sublist(messages.length - kRelayMessages) : messages)
      RelayMessage(id: m.id, from: m.from, text: m.text, at: m.createdAt, kind: m.kind.name),
  ],
);

/// What the desktop did with a command.
enum CommandResult {
  applied,

  /// The run moved on (decided on the desktop, or a newer version).
  alreadyDecided,
  expired,

  /// Phone control is off on the desktop.
  controlOff,

  /// The phone isn't approved yet (or was removed).
  unapproved,
  unknownRun;

  String get label => switch (this) {
    applied => 'Applied',
    alreadyDecided => 'Already decided on desktop',
    expired => 'Expired',
    controlOff => 'Phone control is off on the desktop',
    unapproved => 'This phone is not approved on the desktop',
    unknownRun => 'The run is gone',
  };
}

/// The sealed part of a desktop's file.
@immutable
class RelaySnapshot {
  const RelaySnapshot({required this.runs, required this.threads, this.results = const {}});

  final List<RelayRun> runs;
  final List<RelayThread> threads;

  /// Command id → result, for every command applied or refused lately.
  final Map<String, CommandResult> results;

  String encode() => jsonEncode({
    'runs': [for (final r in runs) r.toJson()],
    'threads': [for (final t in threads) t.toJson()],
    'results': {for (final e in results.entries) e.key: e.value.name},
  });

  static RelaySnapshot decode(String text) {
    final j = jsonDecode(text);
    if (j is! Map) throw const FormatException('Not a relay snapshot');
    return RelaySnapshot(
      runs: [for (final r in (j['runs'] as List?) ?? const []) ?RelayRun.fromJson(r)],
      threads: [for (final t in (j['threads'] as List?) ?? const []) ?RelayThread.fromJson(t)],
      results: {
        for (final e in ((j['results'] as Map?) ?? const {}).entries)
          '${e.key}': ?CommandResult.values.asNameMap()[e.value],
      },
    );
  }
}

/// A desktop's file: [header] in the clear, the snapshot sealed.
@immutable
class AgentsFile {
  const AgentsFile({
    required this.desktopId,
    required this.desktopName,
    required this.heartbeat,
    required this.needsYou,
    required this.control,
    required this.keyId,
    required this.wrapped,
    required this.sealed,
  });

  static const version = 1;
  static String fileName(String desktopId) => '$kAgentsFilePrefix$desktopId.json';
  static String context(String desktopId) => 'workpulse-agents|$version|$desktopId';

  final String desktopId;
  final String desktopName;
  final DateTime heartbeat;

  /// Runs waiting at a gate: what the phone's background check notifies
  /// about, without the relay key.
  final int needsYou;
  final bool control;
  final String keyId;

  /// Phone id → the relay key wrapped for it (approved phones only).
  final Map<String, Map<String, String>> wrapped;
  final Map<String, String> sealed;

  String encode() => jsonEncode({
    'v': version,
    'desktop': desktopId,
    'name': desktopName,
    'heartbeat': heartbeat.toUtc().toIso8601String(),
    'needsYou': needsYou,
    'control': control,
    'key': keyId,
    'phones': wrapped,
    ...sealed,
  });

  /// Null for a newer format or anything that isn't this file.
  static AgentsFile? decode(String text) {
    try {
      final j = jsonDecode(text);
      if (j is! Map || j['v'] != version) return null;
      return AgentsFile(
        desktopId: j['desktop'] as String,
        desktopName: j['name'] as String? ?? 'Desktop',
        heartbeat: DateTime.parse(j['heartbeat'] as String),
        needsYou: j['needsYou'] as int? ?? 0,
        control: j['control'] == true,
        keyId: j['key'] as String? ?? '',
        wrapped: {
          for (final e in ((j['phones'] as Map?) ?? const {}).entries)
            '${e.key}': (e.value as Map).map((k, v) => MapEntry('$k', '$v')),
        },
        sealed: {'nonce': j['nonce'] as String, 'body': j['body'] as String},
      );
    } on Object {
      return null;
    }
  }
}

// ------------------------------------------------------------------ commands

enum RelayCommandKind { reply, approve, reject }

@immutable
class RelayCommand {
  const RelayCommand({
    required this.id,
    required this.kind,
    required this.createdAt,
    this.runId,
    this.runVersion,
    this.gate,
    this.threadId,
    this.text = '',
  });

  final String id;
  final RelayCommandKind kind;
  final DateTime createdAt;
  final String? runId;

  /// [RelayRun.version] when the phone saw it.
  final String? runVersion;
  final Gate? gate;
  final String? threadId;

  /// A reply, or the reason for a reject.
  final String text;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'at': createdAt.toUtc().toIso8601String(),
    'run': ?runId,
    'version': ?runVersion,
    'gate': ?gate?.name,
    'thread': ?threadId,
    'text': text,
  };

  static RelayCommand? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    final kind = RelayCommandKind.values.asNameMap()[j['kind']];
    final at = DateTime.tryParse(j['at'] as String? ?? '');
    if (kind == null || at == null) return null;
    return RelayCommand(
      id: j['id'] as String,
      kind: kind,
      createdAt: at,
      runId: j['run'] as String?,
      runVersion: j['version'] as String?,
      gate: Gate.values.asNameMap()[j['gate']],
      threadId: j['thread'] as String?,
      text: j['text'] as String? ?? '',
    );
  }
}

/// A phone's file: name and public key in the clear, commands sealed.
@immutable
class CommandsFile {
  const CommandsFile({
    required this.phoneId,
    required this.phoneName,
    required this.publicKey,
    this.keyId,
    this.sealed,
  });

  static const version = 1;
  static String fileName(String phoneId) => '$kCommandsFilePrefix$phoneId.json';
  static String context(String phoneId) => 'workpulse-commands|$version|$phoneId';

  final String phoneId;
  final String phoneName;
  final List<int> publicKey;

  /// The relay key the commands are sealed with; null before approval.
  final String? keyId;
  final Map<String, String>? sealed;

  String encode() => jsonEncode({
    'v': version,
    'phone': phoneId,
    'name': phoneName,
    'pub': base64.encode(publicKey),
    'key': ?keyId,
    ...?sealed,
  });

  static CommandsFile? decode(String text) {
    try {
      final j = jsonDecode(text);
      if (j is! Map || j['v'] != version) return null;
      final nonce = j['nonce'], body = j['body'];
      return CommandsFile(
        phoneId: j['phone'] as String,
        phoneName: j['name'] as String? ?? 'Phone',
        publicKey: base64.decode(j['pub'] as String),
        keyId: j['key'] as String?,
        sealed: nonce is String && body is String ? {'nonce': nonce, 'body': body} : null,
      );
    } on Object {
      return null;
    }
  }

  static String encodeCommands(List<RelayCommand> commands) => jsonEncode({
    'commands': [for (final c in commands) c.toJson()],
  });

  static List<RelayCommand> decodeCommands(String text) {
    final j = jsonDecode(text);
    if (j is! Map) return const [];
    return [for (final c in (j['commands'] as List?) ?? const []) ?RelayCommand.fromJson(c)];
  }
}

/// Whether the desktop may apply [cmd] (rules 1–4 of the plan):
/// control on, phone approved, not expired, and the run still at the gate and
/// version the phone saw. Duplicates are the caller's (it keeps results by id).
CommandResult checkCommand(
  RelayCommand cmd, {
  required DateTime now,
  required bool controlOn,
  required bool phoneApproved,
  AgentRun? run,
}) {
  if (!controlOn) return CommandResult.controlOff;
  if (!phoneApproved) return CommandResult.unapproved;
  if (now.difference(cmd.createdAt) > kCommandTtl) return CommandResult.expired;
  if (cmd.kind == RelayCommandKind.reply) return CommandResult.applied;
  if (run == null) return CommandResult.unknownRun;
  final atGate = run.status == AgentRunStatus.waiting && run.gate == cmd.gate;
  if (!atGate || RelayRun.of(run).version != cmd.runVersion) return CommandResult.alreadyDecided;
  return CommandResult.applied;
}

/// Gates that need a fresh fingerprint on the phone before deciding.
bool gateNeedsDeviceCheck(Gate g) => g == Gate.merge || g == Gate.budget;

/// Drive's hidden app folder as the relay sees it (files by name).
abstract interface class RelayDrive {
  /// Names of the files starting with [prefix].
  Future<List<String>> list(String prefix);

  /// Null when there is no such file.
  Future<String?> read(String name);
  Future<void> write(String name, String text);
}

/// [RelayDrive] in memory (tests, demo).
class MemoryRelayDrive implements RelayDrive {
  final files = <String, String>{};

  @override
  Future<List<String>> list(String prefix) async => [
    for (final n in files.keys)
      if (n.startsWith(prefix)) n,
  ];

  @override
  Future<String?> read(String name) async => files[name];

  @override
  Future<void> write(String name, String text) async => files[name] = text;
}

/// A phone the desktop has seen in Drive.
@immutable
class RelayPhone {
  const RelayPhone({
    required this.id,
    required this.name,
    required this.publicKey,
    required this.code,
    this.approved = false,
  });

  final String id;
  final String name;
  final String publicKey; // base64
  final String code;
  final bool approved;

  RelayPhone copyWith({bool? approved}) =>
      RelayPhone(id: id, name: name, publicKey: publicKey, code: code, approved: approved ?? this.approved);

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'pub': publicKey,
    'code': code,
    'approved': approved,
  };

  static RelayPhone? fromJson(Object? j) => j is Map && j['id'] is String && j['pub'] is String
      ? RelayPhone(
          id: j['id'] as String,
          name: j['name'] as String? ?? 'Phone',
          publicKey: j['pub'] as String,
          code: j['code'] as String? ?? '',
          approved: j['approved'] == true,
        )
      : null;
}

/// The desktop's relay settings (Settings → Agents → Phones).
@immutable
class RelayHostConfig {
  const RelayHostConfig({
    this.desktopId = '',
    this.share = false,
    this.control = false,
    this.phones = const [],
    this.results = const {},
  });

  final String desktopId;

  /// Publish runs and chats for approved phones.
  final bool share;

  /// Apply approvals, rejections and replies sent from phones. Off by default.
  final bool control;
  final List<RelayPhone> phones;

  /// Command id → result, with when it was decided (kept 48 hours).
  final Map<String, (CommandResult, DateTime)> results;

  RelayHostConfig copyWith({
    String? desktopId,
    bool? share,
    bool? control,
    List<RelayPhone>? phones,
    Map<String, (CommandResult, DateTime)>? results,
  }) => RelayHostConfig(
    desktopId: desktopId ?? this.desktopId,
    share: share ?? this.share,
    control: control ?? this.control,
    phones: phones ?? this.phones,
    results: results ?? this.results,
  );

  Map<String, Object?> toJson() => {
    'desktop': desktopId,
    'share': share,
    'control': control,
    'phones': [for (final p in phones) p.toJson()],
    'results': {
      for (final e in results.entries) e.key: [e.value.$1.name, e.value.$2.toUtc().toIso8601String()],
    },
  };

  static RelayHostConfig fromJson(Object? j) {
    if (j is! Map) return const RelayHostConfig();
    return RelayHostConfig(
      desktopId: j['desktop'] as String? ?? '',
      share: j['share'] == true,
      control: j['control'] == true,
      phones: [for (final p in (j['phones'] as List?) ?? const []) ?RelayPhone.fromJson(p)],
      results: {
        for (final e in ((j['results'] as Map?) ?? const {}).entries)
          if (e.value case [final String r, final String at]
              when CommandResult.values.asNameMap()[r] != null && DateTime.tryParse(at) != null)
            '${e.key}': (CommandResult.values.asNameMap()[r]!, DateTime.parse(at)),
      },
    );
  }
}

/// What the phone shows of the relay.
@immutable
class RelayView {
  const RelayView({
    required this.code,
    this.desktopName,
    this.heartbeat,
    this.control = false,
    this.approved = false,
    this.needsYou = 0,
    this.snapshot,
    this.pending = const [],
  });

  /// This phone's approval code.
  final String code;

  /// Null: no desktop shares its agents yet.
  final String? desktopName;
  final DateTime? heartbeat;
  final bool control;

  /// The desktop wrapped the relay key for this phone.
  final bool approved;
  final int needsYou;
  final RelaySnapshot? snapshot;

  /// Sent, not yet answered by the desktop.
  final List<RelayCommand> pending;

  CommandResult? resultOf(String commandId) => snapshot?.results[commandId];
}

/// The phone's "agents need you" notification from a desktop's plain header
/// (no key needed): posted when more runs wait than at the last check.
/// Returns the notification (or null) and the count to remember.
(AppNotification?, int) agentsNeedYouNotification(AgentsFile? header, int lastCount, DateTime now) {
  final count = header == null || now.difference(header.heartbeat) > kCommandTtl ? 0 : header.needsYou;
  if (header == null || count <= lastCount) return (null, count);
  return (
    AppNotification(
      id: 'agents-needyou:${header.desktopId}:${header.heartbeat.microsecondsSinceEpoch}',
      category: NotificationCategory.system,
      title: count == 1 ? 'An agent needs you' : '$count agents need you',
      body: 'On ${header.desktopName}. Open Chats to answer.',
      at: now,
      subject: '/chats',
    ),
    count,
  );
}
