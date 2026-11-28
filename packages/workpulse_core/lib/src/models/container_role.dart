import 'docker.dart';

/// What a container does, guessed from its image and service name. Picks the
/// row icon on Local projects and in the Terminal side panel.
enum ContainerRole {
  app('app'),
  web('web'),
  database('database'),
  cache('cache'),
  node('node'),
  worker('worker'),
  other('container');

  const ContainerRole(this.label);
  final String label;

  static ContainerRole of(ContainerInfo c) => classify(c.image, c.service);

  static ContainerRole classify(String image, String service) {
    final img = image.toLowerCase().split('/').last.split(':').first;
    final svc = service.toLowerCase();
    bool any(List<String> keys, String s) => keys.any(s.contains);

    // The service name wins for roles an image can't reveal (a worker runs
    // the app image).
    if (any(const ['worker', 'queue', 'horizon', 'scheduler', 'cron', 'celery', 'sidekiq'], svc)) {
      return ContainerRole.worker;
    }
    if (any(const ['mysql', 'mariadb', 'postgres', 'mongo', 'mssql', 'clickhouse'], img)) {
      return ContainerRole.database;
    }
    if (any(const ['redis', 'memcached', 'valkey', 'keydb'], img)) return ContainerRole.cache;
    if (any(const ['nginx', 'caddy', 'traefik', 'httpd', 'apache', 'haproxy'], img)) return ContainerRole.web;
    if (img.startsWith('node') || img.contains('bun') || img.contains('deno')) return ContainerRole.node;
    if (any(const ['php', 'python', 'ruby', 'golang', 'openjdk', 'dotnet', 'laravel'], img) ||
        any(const ['app', 'api', 'backend', 'web'], svc)) {
      return ContainerRole.app;
    }
    return ContainerRole.other;
  }
}
