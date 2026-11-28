import 'package:test/test.dart';
import 'package:workpulse_core/workpulse_core.dart';

void main() {
  final cases = <(String, String), ContainerRole>{
    ('php:8.3-fpm', 'app'): ContainerRole.app,
    ('nginx:1.27', 'nginx'): ContainerRole.web,
    ('library/mysql:8.4', 'db'): ContainerRole.database,
    ('postgres:17-alpine', 'postgres'): ContainerRole.database,
    ('redis:7', 'cache'): ContainerRole.cache,
    ('node:22', 'api'): ContainerRole.node,
    ('node:22', 'queue-worker'): ContainerRole.worker,
    ('php:8.3-cli', 'horizon'): ContainerRole.worker,
    ('ghcr.io/acme/api:latest', 'api'): ContainerRole.app,
    ('mailhog/mailhog', 'mail'): ContainerRole.other,
  };
  cases.forEach((input, role) {
    test('${input.$1} (${input.$2}) → ${role.name}', () {
      expect(ContainerRole.classify(input.$1, input.$2), role);
    });
  });
}
