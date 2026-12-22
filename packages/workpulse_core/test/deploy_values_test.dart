import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  test('parses a .env file', () {
    const text = '''
# comment
APP_NAME=NestOfAR
export DB_HOST=127.0.0.1
DB_PASSWORD="p@ss # not a comment"
MAIL_FROM_NAME='Nest Of AR'
LOG_LEVEL=debug # inline comment
EMPTY=
MULTI="line1\\nline2"
not a line
APP_NAME=override
''';
    expect(parseDotEnv(text), {
      'APP_NAME': 'override',
      'DB_HOST': '127.0.0.1',
      'DB_PASSWORD': 'p@ss # not a comment',
      'MAIL_FROM_NAME': 'Nest Of AR',
      'LOG_LEVEL': 'debug',
      'EMPTY': '',
      'MULTI': 'line1\nline2',
    });
  });

  test('guesses the vault kind from the variable name', () {
    expect(guessSecretKind('SSH_PRIVATE_KEY'), SecretKind.sshKey);
    expect(guessSecretKind('DEPLOY_SSH_KEY'), SecretKind.sshKey);
    expect(guessSecretKind('DB_PASSWORD'), SecretKind.password);
    expect(guessSecretKind('REVERB_APP_SECRET'), SecretKind.apiKey);
    expect(guessSecretKind('APP_KEY'), SecretKind.apiKey);
    expect(guessSecretKind('AWS_ACCESS_KEY_ID'), SecretKind.apiKey);
    expect(guessSecretKind('CLOUDFLARE_R2_PUBLIC_URL'), SecretKind.url);
    expect(guessSecretKind('APP_NAME'), SecretKind.note);
    expect(guessSecretKind('SSH_HOST'), SecretKind.note);
  });

  test('finds the repo script a recipe command starts with', () {
    expect(recipeCommandFile('./scripts/deploy.sh "\$DEPLOY_ENV"'), 'scripts/deploy.sh');
    expect(recipeCommandFile('bash ./deploy.sh prod'), 'deploy.sh');
    expect(recipeCommandFile('make deploy'), isNull);
    expect(recipeCommandFile('/usr/bin/deploy'), isNull);
    expect(recipeCommandFile('echo hi; exec ./step.sh'), isNull, reason: 'only the first command');
    expect(recipeCommandFile('./../outside.sh'), isNull);
  });

  test('deployVariableHelp says what each server variable is and how to get it', () {
    expect(deployVariableHelp('DEPLOY_HOST').placeholder, contains('203.0.113.10'));
    expect(deployVariableHelp('SSH_USER').summary, contains('before @'));
    expect(deployVariableHelp('SSH_PORT').placeholder, contains('22'));
    final key = deployVariableHelp('DEPLOY_SSH_KEY');
    expect(key.placeholder, contains('PRIVATE KEY'));
    expect(key.howTo, contains('ssh-keygen -t ed25519'));
    expect(key.howTo, contains('ssh-copy-id'));
    expect(key.howTo, contains('Never the\n`.pub` file'));
    expect(deployVariableHelp('SSH_PRIVATE_KEY').howTo, key.howTo);
    expect(deployVariableHelp('SENTRY_AUTH_TOKEN').placeholder, 'Token or API key');
    expect(deployVariableHelp('FOO').howTo, contains(r'`$FOO`'));
  });
}
