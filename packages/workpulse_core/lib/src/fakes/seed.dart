import '../models/docker.dart';
import '../models/github.dart';
import '../models/notes.dart';
import '../models/notification.dart';
import '../models/project.dart';
import '../models/servers.dart';
import '../models/vault.dart';

/// Sample data matching the UI prototype. Used by the fakes.
abstract final class Seed {
  /// Sample timestamps are relative to app start so "4m ago" reads right.
  static final DateTime now = DateTime.now();

  static const nestofar = Project(
    id: 'nestofar',
    name: 'nestofar',
    repo: RepoRef('alfinjiji', 'nestofar'),
    boardTitle: 'NestOfAR roadmap',
    localPath: '~/projects/nestofar',
    composeFile: 'compose.yaml',
  );
  static const coreBe = Project(
    id: 'core-be',
    name: 'core-be',
    repo: RepoRef('alfinjiji', 'core-be'),
    boardTitle: 'Core backend',
    localPath: '~/work/lula-core-be',
    composeFile: 'docker-compose.yml',
  );
  static const expenseTracker = Project(
    id: 'expense-tracker',
    name: 'expense-tracker',
    repo: RepoRef('alfinjiji', 'expense-tracker'),
    boardTitle: 'Expense tracker',
    localPath: '~/projects/expense-tracker',
    composeFile: 'compose.yaml',
  );

  /// Found on disk but without a compose file ("needs setup").
  static const amip = Project(
    id: 'amip',
    name: 'amip',
    repo: RepoRef('alfinjiji', 'amip'),
    boardTitle: 'AMIP',
    localPath: '~/projects/amip',
  );

  static const projects = [nestofar, coreBe, expenseTracker, amip];

  static Project? projectById(String id) {
    for (final p in projects) {
      if (p.id == id) return p;
    }
    return null;
  }

  static const columns = [
    BoardColumn(id: 'todo', name: 'Todo', position: 0, color: ColumnColor.gray),
    BoardColumn(id: 'in-progress', name: 'In progress', position: 1, color: ColumnColor.blue),
    BoardColumn(id: 'in-review', name: 'In review', position: 2, color: ColumnColor.purple),
    BoardColumn(id: 'done', name: 'Done', position: 3, color: ColumnColor.green),
  ];

  static Board board(Project p) {
    BoardItem item(
      int? n,
      String title,
      String status, {
      List<String> labels = const [],
      String who = 'alfinjiji',
      LinkedPr? pr,
      BoardItemKind kind = BoardItemKind.issue,
      SyncState sync = SyncState.synced,
    }) => BoardItem(
      id: '${p.id}-${n ?? title.hashCode}',
      itemDbId: '${1000 + (n ?? 0)}',
      kind: kind,
      number: n,
      title: title,
      statusOptionId: status,
      labels: labels,
      assignees: [who],
      linkedPr: pr,
      updatedAt: now,
      syncState: sync,
    );

    final items = p.id == 'nestofar'
        ? [
            item(61, 'Guest upload size limit per tenant', 'todo', labels: ['backend']),
            item(64, 'QR code for album invite', 'todo', labels: ['frontend'], who: 'rkumar'),
            item(67, 'Fix timezone on event date', 'todo', labels: ['bug'], sync: SyncState.failed),
            item(66, 'Email digest of new photos', 'todo', labels: ['feature']),
            item(null, 'Explore Google Photos import', 'todo', kind: BoardItemKind.draft),
            item(
              58,
              'S3 multipart uploads for videos',
              'in-progress',
              labels: ['backend', 'storage'],
              pr: const LinkedPr(number: 71, status: LinkedPrStatus.checksRunning, summary: 'checks running'),
            ),
            item(59, 'Tenant custom domains', 'in-progress', labels: ['infra'], sync: SyncState.syncing),
            item(62, 'Face-grouping job queue', 'in-progress', labels: ['queues'], who: 'rkumar'),
            item(
              55,
              'Album privacy toggles',
              'in-review',
              labels: ['feature'],
              pr: const LinkedPr(number: 69, status: LinkedPrStatus.approved, summary: 'approved · 12/12 ✓'),
            ),
            item(
              57,
              'Stripe webhook retries',
              'in-review',
              labels: ['payments'],
              pr: const LinkedPr(
                number: 70,
                status: LinkedPrStatus.changesRequested,
                summary: 'changes requested',
              ),
            ),
            item(
              52,
              'Tenant onboarding wizard',
              'done',
              pr: const LinkedPr(number: 66, status: LinkedPrStatus.merged, summary: 'merged'),
            ),
            item(
              51,
              'Gallery lazy loading',
              'done',
              who: 'rkumar',
              pr: const LinkedPr(number: 65, status: LinkedPrStatus.merged, summary: 'merged'),
            ),
            for (var i = 0; i < 10; i++) item(40 + i, 'Earlier task ${40 + i}', 'done'),
          ]
        : [
            item(12, 'Set up CI for ${p.name}', 'todo', labels: ['infra']),
            item(14, 'Health endpoint', 'in-progress', labels: ['backend']),
            item(9, 'Initial schema', 'done'),
          ];
    return Board(
      projectId: p.id,
      title: p.boardTitle ?? p.name,
      repo: p.repo!,
      columns: columns,
      items: items,
      syncedAt: now,
      url: Uri.parse('https://github.com/users/${p.repo!.owner}/projects/1'),
      labelColors: const {
        'bug': 'd73a4a',
        'backend': '1d76db',
        'frontend': 'a2eeef',
        'feature': '0e8a16',
        'storage': 'fbca04',
        'infra': '5319e7',
        'queues': 'c5def5',
        'payments': 'f9d0c4',
      },
    );
  }

  static List<PullRequest> pulls() {
    const checkNames = [
      'PHPStan level 8',
      'Pint code style',
      'Pest · feature tests',
      'Docker image build',
      'Pest · unit tests',
      'Larastan',
      'Composer audit',
      'npm audit',
      'Vite build',
      'Migrations dry-run',
      'E2E smoke',
      'Coverage gate',
      'Lint',
      'Unit',
      'Integration',
      'Contract',
      'Build',
      'SAST',
      'Licence check',
      'Image scan',
      'Helm lint',
      'Schema check',
      'Perf budget',
      'Deploy preview',
    ];
    List<CheckRun> runs(int total, ChecksState state, {int passed = 0}) => [
      for (var i = 0; i < total; i++)
        CheckRun(
          name: checkNames[i % checkNames.length],
          state: switch (state) {
            ChecksState.pending => i < passed ? ChecksState.success : ChecksState.pending,
            ChecksState.failure => i == 2 ? ChecksState.failure : ChecksState.success,
            _ => state,
          },
          duration: Duration(seconds: 18 + i * 7),
        ),
    ];

    PullRequest pr(
      Project p,
      int n,
      String title,
      PrState state,
      String head,
      Duration ago, {
      String base = 'main',
      ReviewDecision review = ReviewDecision.reviewRequired,
      ChecksState checks = ChecksState.success,
      int total = 12,
      int passed = 0,
      List<int> issues = const [],
      String author = 'alfinjiji',
    }) => PullRequest(
      id: '${p.id}#$n',
      projectId: p.id,
      repo: p.repo!,
      number: n,
      title: title,
      author: author,
      state: state,
      reviewDecision: review,
      checks: checks,
      checkRuns: checks == ChecksState.none ? const [] : runs(total, checks, passed: passed),
      headRef: head,
      baseRef: base,
      linkedIssues: issues,
      additions: 40 * n % 400,
      deletions: 7 * n % 90,
      updatedAt: now.subtract(ago),
    );

    const m = Duration(minutes: 1);
    const h = Duration(hours: 1);
    const d = Duration(days: 1);
    return [
      pr(
        nestofar,
        71,
        'S3 multipart uploads for videos',
        PrState.open,
        'feat/58-multipart',
        m * 4,
        checks: ChecksState.pending,
        passed: 8,
        issues: [58],
      ),
      pr(
        coreBe,
        412,
        'Retry provider allocation on timeout',
        PrState.open,
        'fix/allocation-retry',
        m * 25,
        base: 'develop',
        total: 24,
      ),
      pr(
        nestofar,
        69,
        'Album privacy toggles',
        PrState.open,
        'feat/55-privacy',
        h,
        review: ReviewDecision.approved,
        issues: [55],
      ),
      pr(
        expenseTracker,
        23,
        'Monthly category report export',
        PrState.open,
        'feat/report-export',
        h * 2,
        checks: ChecksState.failure,
        total: 9,
      ),
      pr(
        nestofar,
        70,
        'Stripe webhook retries',
        PrState.open,
        'fix/57-webhooks',
        h * 3,
        review: ReviewDecision.changesRequested,
        checks: ChecksState.failure,
        issues: [57],
      ),
      pr(
        coreBe,
        409,
        'Escalation rules v2',
        PrState.draft,
        'feat/escalation-v2',
        d,
        base: 'develop',
        review: ReviewDecision.none,
        checks: ChecksState.none,
        author: 'rkumar',
      ),
      pr(
        amip,
        8,
        'Competitor scraping pipeline',
        PrState.draft,
        'feat/scraper',
        d * 2,
        review: ReviewDecision.none,
        checks: ChecksState.none,
      ),
      pr(
        coreBe,
        405,
        'Escalation audit log',
        PrState.merged,
        'feat/audit-log',
        d * 2,
        base: 'develop',
        review: ReviewDecision.approved,
        total: 24,
      ),
      pr(
        nestofar,
        66,
        'Tenant onboarding wizard',
        PrState.merged,
        'feat/52-onboarding',
        d * 3,
        review: ReviewDecision.approved,
        issues: [52],
      ),
      pr(
        expenseTracker,
        21,
        'Recurring expenses',
        PrState.merged,
        'feat/recurring',
        d * 5,
        review: ReviewDecision.approved,
        total: 9,
      ),
      pr(
        nestofar,
        64,
        'Old gallery carousel',
        PrState.closed,
        'feat/carousel',
        d * 6,
        review: ReviewDecision.none,
        checks: ChecksState.failure,
      ),
    ];
  }

  static List<ContainerInfo> containers(Project p, {required bool running}) {
    final started = now.subtract(const Duration(hours: 2, minutes: 14));
    ContainerInfo c(
      String service,
      String image,
      double cpu,
      int mb,
      List<String> ports, {
      ContainerHealth health = ContainerHealth.healthy,
    }) => ContainerInfo(
      id: '${p.id}-$service',
      name: '${p.id}-$service-1',
      service: service,
      image: image,
      project: p.id,
      state: running ? ContainerState.running : ContainerState.exited,
      health: running ? health : ContainerHealth.none,
      cpuPercent: running ? cpu : 0,
      memoryBytes: running ? mb * 1024 * 1024 : 0,
      ports: ports,
      startedAt: running ? started : null,
    );
    return switch (p.id) {
      'nestofar' => [
        c('app', 'php:8.3-fpm', 3.1, 212, const [], health: ContainerHealth.none),
        c('nginx', 'nginx:1.27', 0.2, 14, const ['8080→80'], health: ContainerHealth.none),
        c('mysql', 'mysql:8.4', 1.4, 388, const ['3306→3306']),
        c('redis', 'redis:7', 0.3, 9, const ['6379→6379'], health: ContainerHealth.none),
      ],
      'core-be' => [
        c('api', 'node:22', 2.0, 310, const ['3000→3000']),
        c('postgres', 'postgres:17', 0.8, 220, const ['5432→5432']),
        c('redis', 'redis:7', 0.2, 11, const [], health: ContainerHealth.none),
        c('worker', 'node:22', 0.5, 140, const [], health: ContainerHealth.none),
        c('nginx', 'nginx:1.27', 0.1, 12, const ['8081→80'], health: ContainerHealth.none),
      ],
      'amip' => const [],
      _ => [
        c('app', 'python:3.13', 1.0, 150, const ['8000→8000']),
        c('db', 'postgres:17', 0.5, 120, const []),
        c('worker', 'python:3.13', 0.3, 90, const [], health: ContainerHealth.none),
      ],
    };
  }

  static List<VaultEntry> vault(String projectId) {
    VaultEntry e(
      String id,
      VaultEnv env,
      String label,
      SecretKind kind,
      int daysAgo, {
      String? user,
      String? notes,
      String? hint,
    }) => VaultEntry(
      id: '$projectId-$id',
      projectId: projectId,
      env: env,
      label: label,
      kind: kind,
      username: user,
      notes: notes,
      hint: hint,
      updatedAt: now.subtract(Duration(days: daysAgo)),
    );
    if (projectId != 'nestofar') {
      return [
        e('db-dev', VaultEnv.dev, 'Postgres', SecretKind.password, 10, user: 'postgres'),
        e('api-staging', VaultEnv.staging, 'Staging API token', SecretKind.apiKey, 30),
        e('db-prod', VaultEnv.prod, 'Postgres primary', SecretKind.password, 60, user: 'app'),
      ];
    }
    return [
      e('mysql-prod', VaultEnv.prod, 'MySQL primary', SecretKind.password, 16, user: 'nest_app'),
      e(
        'ssh-prod',
        VaultEnv.prod,
        'api-1 SSH key',
        SecretKind.sshKey,
        56,
        user: 'deploy',
        hint: 'ed25519 · SHA256:k3…Q9',
      ),
      e('stripe-prod', VaultEnv.prod, 'Stripe secret key', SecretKind.apiKey, 61, hint: 'sk_live_'),
      e('server-staging', VaultEnv.staging, 'Staging server', SecretKind.password, 69, user: 'deploy'),
      e('stripe-dev', VaultEnv.dev, 'Stripe test key', SecretKind.apiKey, 87, hint: 'sk_test_'),
      e('minio-dev', VaultEnv.dev, 'S3 bucket (MinIO)', SecretKind.apiKey, 87, user: 'minio'),
      e(
        'admin-dev',
        VaultEnv.dev,
        'Admin login',
        SecretKind.url,
        90,
        user: 'admin@local',
        hint: 'localhost:8080/admin',
      ),
    ];
  }

  static List<ServerProfile> servers() => const [
    ServerProfile(
      id: 'nestofar-api-1',
      projectId: 'nestofar',
      name: 'api-1',
      env: VaultEnv.prod,
      host: 'api-1.nestofar.com',
      user: 'deploy',
      authKind: SshAuthKind.key,
      vaultRef: 'nestofar-ssh-prod',
      hostKeyFingerprint: 'SHA256:q3Vb8kM2pXr7Lw1yZt9Ue4Hn6Jc0Df5Gs2Ai8Ko3Pm',
    ),
    ServerProfile(
      id: 'nestofar-worker-1',
      projectId: 'nestofar',
      name: 'worker-1',
      env: VaultEnv.prod,
      host: 'worker-1.nestofar.com',
      user: 'deploy',
      authKind: SshAuthKind.key,
      vaultRef: 'nestofar-ssh-prod',
      hostKeyFingerprint: 'SHA256:Zx81LmQ4wNe7Rt2Yu5Io9Pa3Sd6Fg0Hj1Kl4Mn7Bv2',
    ),
    ServerProfile(
      id: 'core-be-staging',
      projectId: 'core-be',
      name: 'staging',
      env: VaultEnv.staging,
      host: 'staging.core-be.dev',
      user: 'ubuntu',
      authKind: SshAuthKind.password,
      vaultRef: 'core-be-api-staging',
    ),
  ];

  static List<AppNotification> notifications() => [
    AppNotification(
      id: 'n1',
      category: NotificationCategory.containers,
      title: 'nestofar-cache-1 restarted 3 times',
      body: 'Redis exited with code 137 (out of memory).',
      at: now.subtract(const Duration(minutes: 4)),
      projectId: 'nestofar',
      actions: const [
        NotificationAction(id: 'logs', label: 'Logs'),
        NotificationAction(id: 'restart', label: 'Restart'),
      ],
    ),
    AppNotification(
      id: 'n2',
      category: NotificationCategory.pullRequests,
      title: 'Checks failed on PR #70',
      body: 'Stripe webhook retries · test failed after 2m 14s',
      at: now.subtract(const Duration(minutes: 18)),
      projectId: 'nestofar',
      actions: const [NotificationAction(id: 'open-pr', label: 'Open PR')],
    ),
    AppNotification(
      id: 'n3',
      category: NotificationCategory.pullRequests,
      title: 'PR #69 approved by rkumar',
      body: 'Album privacy toggles is ready to merge.',
      at: now.subtract(const Duration(minutes: 42)),
      projectId: 'nestofar',
      actions: const [NotificationAction(id: 'open-pr', label: 'Open PR')],
    ),
    AppNotification(
      id: 'n4',
      category: NotificationCategory.board,
      title: 'rkumar moved #62 to In progress',
      body: 'Face-grouping job queue',
      at: now.subtract(const Duration(hours: 1)),
      projectId: 'nestofar',
    ),
    AppNotification(
      id: 'n5',
      category: NotificationCategory.syncVault,
      title: "Move of #67 didn't sync",
      body: 'GitHub returned 502. WorkPulse will retry in 2 minutes.',
      at: now.subtract(const Duration(hours: 2)),
      projectId: 'nestofar',
      actions: const [NotificationAction(id: 'retry', label: 'Retry now')],
    ),
    AppNotification(
      id: 'n6',
      category: NotificationCategory.board,
      title: 'New issue #66 on core-be board',
      at: now.subtract(const Duration(days: 1)),
      projectId: 'core-be',
      read: true,
    ),
  ];

  static List<Note> notes() => [
    Note(
      id: 'note-1',
      projectId: 'nestofar',
      title: 'S3 multipart rollout',
      body: '# S3 multipart rollout\n\nLinked to #58.\n\n- [x] Presigned part URLs\n- [ ] Abort stale uploads after 24h\n- [ ] Load test with 2 GB file\n\n```\naws s3api list-multipart-uploads --bucket nestofar-media\n```',
      pinned: true,
      updatedAt: now.subtract(const Duration(minutes: 20)),
    ),
    Note(
      id: 'note-2',
      title: 'Standup',
      body: 'Yesterday: webhook retries (#57).\nToday: review #69, start #61.',
      updatedAt: now.subtract(const Duration(hours: 3)),
    ),
    Note(
      id: 'note-3',
      projectId: 'core-be',
      title: 'Postgres upgrade notes',
      body: 'pg_upgrade from 15 to 17 needs the old binaries mounted.',
      updatedAt: now.subtract(const Duration(days: 2)),
    ),
  ];

  static List<Sticky> stickies() => [
    Sticky(
      id: 's1',
      text: 'Renew SSL on api-1 before Fri',
      color: StickyColor.pink,
      projectId: 'nestofar',
      due: DateTime.utc(2026, 12, 4),
      position: 0,
      updatedAt: now,
    ),
    Sticky(
      id: 's2',
      text: 'Ask Rahul about face-grouping limits',
      projectId: 'nestofar',
      position: 1,
      updatedAt: now,
    ),
    Sticky(
      id: 's3',
      text: 'Abort stale multipart uploads',
      color: StickyColor.blue,
      projectId: 'nestofar',
      noteId: 'note-1',
      position: 2,
      updatedAt: now,
    ),
    Sticky(
      id: 's4',
      text: 'core-be: bump Laravel',
      color: StickyColor.green,
      projectId: 'core-be',
      position: 3,
      updatedAt: now,
    ),
    Sticky(id: 's5', text: 'Book dentist', color: StickyColor.purple, position: 4, updatedAt: now),
  ];
}
