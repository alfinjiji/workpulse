import '../models/pipelines.dart';
import '../models/vault.dart';

/// `KEY=value` lines of a `.env` file, by key. Skips blank lines, comments
/// and malformed lines; strips `export `, matching quotes and inline
/// comments after unquoted values. The last value of a repeated key wins.
Map<String, String> parseDotEnv(String text) {
  final out = <String, String>{};
  final line = RegExp(r'^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$');
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    if (raw.trimLeft().startsWith('#')) continue;
    final m = line.firstMatch(raw);
    if (m == null) continue;
    var value = m.group(2)!;
    final quote = value.isNotEmpty ? value[0] : '';
    if ((quote == '"' || quote == "'") && value.length >= 2 && value.endsWith(quote)) {
      value = value.substring(1, value.length - 1);
      if (quote == '"') value = value.replaceAll(r'\n', '\n').replaceAll(r'\"', '"');
    } else {
      value = value.replaceFirst(RegExp(r'\s+#.*$'), '');
    }
    out[m.group(1)!] = value;
  }
  return out;
}

/// The vault kind a deploy variable named [envVar] most likely holds; a
/// plain setting is a note.
SecretKind guessSecretKind(String envVar) {
  final n = envVar.toUpperCase();
  bool has(String part) => n.contains(part);
  if ((has('SSH') || has('PRIVATE')) && has('KEY')) return SecretKind.sshKey;
  if (has('PASSWORD') || has('PASSWD') || has('PASS_') || n.endsWith('_PASS')) return SecretKind.password;
  if (has('SECRET') || has('TOKEN') || n.endsWith('_KEY') || has('API_KEY') || has('KEY_ID')) {
    return SecretKind.apiKey;
  }
  if (n.endsWith('_URL') || n.endsWith('_URI') || n.endsWith('ENDPOINT') || n == 'URL') return SecretKind.url;
  return SecretKind.note;
}

/// What a deploy variable is and how to get its value, for Settings →
/// Pipelines: [placeholder] goes in the empty field, [summary] in the
/// tooltip, [howTo] (Markdown) in the ⓘ dialog.
typedef DeployVariableHelp = ({String placeholder, String summary, String howTo});

/// [DeployVariableHelp] for [name], guessed from the name like
/// [ServerSecretField.guess] and [guessSecretKind].
DeployVariableHelp deployVariableHelp(String name) {
  switch (ServerSecretField.guess(name)) {
    case ServerSecretField.host:
      return (
        placeholder: 'Server IP or name, e.g. 203.0.113.10',
        summary: 'The server to deploy to: the host you `ssh` to.',
        howTo: '''
The address of the server, the part after `@` in `ssh user@host`. Either an
IP address (`203.0.113.10`) or a DNS name (`app.example.com`), without
`ssh://`, a user or a port.

Where to find it:
- your hosting dashboard (the droplet, instance or VPS public IP);
- `~/.ssh/config` on a machine that already connects: the `HostName` line;
- on the server itself: `curl -s ifconfig.me`.

If the server is in **Servers** already, **Bind a server profile** fills this
for you.''',
      );
    case ServerSecretField.user:
      return (
        placeholder: 'Login user on the server, e.g. ubuntu',
        summary: 'The Linux user the deploy logs in as: the part before @ in ssh user@host.',
        howTo: '''
The account the deploy logs in as, the part before `@` in `ssh user@host`:
often `ubuntu` (Ubuntu clouds), `root`, `debian`, `ec2-user` (Amazon Linux)
or a `deploy` user you made.

It must be able to run the deploy: own the app folder, use `git`, and run
`docker` (be in the `docker` group). On the server, `whoami` prints it and
`groups` shows `docker`.''',
      );
    case ServerSecretField.port:
      return (
        placeholder: 'SSH port, usually 22',
        summary: 'The SSH port of the server; 22 unless it was changed.',
        howTo: '''
The port SSH listens on. Leave the default **22** unless the server was set up
with another one: it's the `Port` line in `/etc/ssh/sshd_config` on the
server, or `Port` in your `~/.ssh/config` entry for it.''',
      );
    case ServerSecretField.key:
      return (
        placeholder: 'Private key: -----BEGIN OPENSSH PRIVATE KEY----- …',
        summary: 'The private SSH key that logs in as the user on the host (never the .pub file).',
        howTo: '''
The **private** half of an SSH key whose public half is in the server's
`~/.ssh/authorized_keys` for that user. Paste the whole file, from
`-----BEGIN … PRIVATE KEY-----` to `-----END … PRIVATE KEY-----`. Never the
`.pub` file.

**Use the key you already connect with.** If `ssh user@host` works from this
machine without a password, its key is usually `~/.ssh/id_ed25519` (or
`~/.ssh/id_rsa`):

```
cat ~/.ssh/id_ed25519
```

**Or make a key just for deploys** (recommended: you can revoke it alone):

```
ssh-keygen -t ed25519 -f ~/.ssh/workpulse_deploy -N "" -C workpulse-deploy
ssh-copy-id -i ~/.ssh/workpulse_deploy.pub user@host
ssh -i ~/.ssh/workpulse_deploy user@host true   # checks it works
cat ~/.ssh/workpulse_deploy
```

No `ssh-copy-id`? Append the `.pub` file's line to `~/.ssh/authorized_keys`
on the server instead.

A key saved as a GitHub Actions secret can't be read back from GitHub. Use the
same file from where it was made, or make a new one as above (and update the
GitHub secret to it too).

The value is kept encrypted in the vault and only given to the deploy.''',
      );
    case null:
  }
  return switch (guessSecretKind(name)) {
    SecretKind.url => (
      placeholder: 'URL, e.g. https://…',
      summary: 'A URL the deploy uses.',
      howTo:
          '''
A URL the deploy command reads as `\$$name`. Check the repo's
`.workpulse/deploy.yml` command (or the script it runs) for what it's used
for.''',
    ),
    SecretKind.password => (
      placeholder: 'Password',
      summary: 'A password the deploy uses.',
      howTo:
          '''
A password the deploy command reads as `\$$name`. Get it from whoever runs that
service, or from the place it was set (a dashboard, the server's `.env`).

Settings the app needs at runtime usually stay on the server (its `.env`) and
don't belong here: only add what the deploy command itself uses.''',
    ),
    SecretKind.apiKey => (
      placeholder: 'Token or API key',
      summary: 'A token or API key the deploy uses.',
      howTo:
          '''
A token or key the deploy command reads as `\$$name`, from the service that
issues it (its dashboard's API keys or tokens page). Prefer a key limited to
what the deploy needs.

Settings the app needs at runtime usually stay on the server (its `.env`) and
don't belong here: only add what the deploy command itself uses.''',
    ),
    _ => (
      placeholder: 'Value',
      summary: 'A value the deploy command reads as \$$name.',
      howTo:
          '''
The deploy command reads this as `\$$name`. Check the repo's
`.workpulse/deploy.yml` command (or the script it runs) for what it's used
for.

Settings the app needs at runtime usually stay on the server (its `.env`) and
don't belong here: only add what the deploy command itself uses.''',
    ),
  };
}

/// Why [value] can't be what a server variable named [name] needs (host,
/// user, port or SSH key, guessed like [ServerSecretField.guess]); null
/// when it looks right or the name says nothing. Never quotes the value.
String? checkDeployValue(String name, String value) {
  final v = value.trim();
  final field = ServerSecretField.guess(name);
  if (field == null) return null;
  final privateKey = v.contains('PRIVATE KEY-----');
  const fix =
      'Fix it in Settings → Pipelines → Deploy from this machine — secrets: unbind it, then use Bind a '
      'server profile, or pick or type the right value';
  switch (field) {
    case ServerSecretField.host || ServerSecretField.user || ServerSecretField.port:
      final what = switch (field) {
        ServerSecretField.host => 'a host name or IP address',
        ServerSecretField.user => 'a user name',
        _ => 'a port number',
      };
      if (privateKey) return '$name is bound to an SSH private key, not $what. $fix';
      if (v.isEmpty) return '$name is empty: it needs $what. $fix';
      if (v.contains('\n')) return '$name holds ${v.split('\n').length} lines, not $what. $fix';
      if (field == ServerSecretField.port && int.tryParse(v) == null) return '$name is not $what. $fix';
      if (field == ServerSecretField.host && (v.contains(' ') || v.contains('://') || v.contains('@'))) {
        return '$name should be only $what (no user@, ssh:// or spaces). $fix';
      }
      return null;
    case ServerSecretField.key:
      if (v.startsWith('ssh-') || v.startsWith('ecdsa-')) {
        return '$name holds a public key (.pub): it needs the private key. $fix';
      }
      if (!privateKey) return "$name doesn't look like a private key (-----BEGIN … PRIVATE KEY-----). $fix";
      return null;
  }
}
