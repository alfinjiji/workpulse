import '../models/agents.dart';
import '../models/deploy_board.dart';
import '../models/docker.dart';
import '../models/github.dart';
import '../models/notes.dart';
import '../models/notification.dart';
import '../models/pipelines.dart';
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

  /// Found on disk but without a compose file ("needs setup"). Public, so
  /// it can't use self-hosted runners.
  static const amip = Project(
    id: 'amip',
    name: 'amip',
    repo: RepoRef('alfinjiji', 'amip'),
    isPrivate: false,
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
      headRefId: 'ref:${p.id}#$n',
      headRefOid: 'oid-$n',
      viewerCanUpdateBranch: true,
      mergeable: Mergeable.mergeable,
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

  /// One overdue, two open and one completed, dated around today.
  static List<Todo> todos() {
    final today = DateTime(now.year, now.month, now.day);
    Todo todo(String id, String title, String? project, {int? due, bool done = false}) => Todo(
      id: id,
      title: title,
      projectId: project,
      due: due == null ? null : DateTime(today.year, today.month, today.day + due),
      done: done,
      doneAt: done ? now.subtract(const Duration(days: 1)) : null,
      createdAt: now.subtract(const Duration(days: 3)),
      updatedAt: now,
    );
    return [
      todo('t1', 'Rotate the deploy key', 'nestofar', due: -2),
      todo('t2', 'Write release notes\nMention the new upload limits.', 'nestofar', due: 3),
      todo('t3', 'Bump the PHP image', 'core-be'),
      todo('t4', 'Update screenshots', 'nestofar', done: true),
    ];
  }

  // --- Pipelines ----------------------------------------------------------------

  static const pipelineProjects = [
    PipelineProject(
      projectId: 'nestofar',
      repo: RepoRef('alfinjiji', 'nestofar'),
      enabled: true,
      maxParallel: 2,
    ),
    PipelineProject(
      projectId: 'core-be',
      repo: RepoRef('alfinjiji', 'core-be'),
      enabled: true,
      hostMode: HostMode.pinned,
      pinnedHostIds: ['home'],
      overflow: OverflowPolicy.afterWait(Duration(minutes: 10)),
    ),
    PipelineProject(
      projectId: 'expense-tracker',
      repo: RepoRef('alfinjiji', 'expense-tracker'),
      enabled: true,
      hostMode: HostMode.hostedOnly,
      hostLabels: [],
      overflow: OverflowPolicy.always(),
    ),
  ];

  /// Each project's `.workpulse/deploy.yml`, as text.
  static const deployRecipes = {
    'nestofar': '''
version: 2
checks:
  - name: Lint
    run: make lint
  - name: Test
    run: make test
command: make deploy ENV=\$DEPLOY_ENV
environments: [staging, prod]
env: [DATABASE_URL, STRIPE_SECRET_KEY, SSH_DEPLOY_KEY]
publish:
  - kind: github-release
  - kind: docker
    image: ghcr.io/alfinjiji/nestofar
''',
    'expense-tracker': '''
version: 2
checks:
  - name: Install
    run: flutter pub get
  - name: Test
    run: flutter test
command: ./scripts/deploy.sh \$DEPLOY_ENV
environments: [staging, prod]
env: [FIREBASE_TOKEN]
publish:
  - kind: github-release
  - kind: play
    package: com.alfinjiji.expense
    track: production
    secret: PLAY_SERVICE_ACCOUNT_JSON
  - kind: appstore
    bundleId: com.alfinjiji.expense
    secret: APP_STORE_CONNECT_KEY
''',
  };

  /// Local deploy secret bindings (vault entry ids from [vault]).
  static const deploySecretBindings = [
    DeploySecretBinding(
      projectId: 'nestofar',
      environment: VaultEnv.prod,
      envVar: 'DATABASE_URL',
      vaultEntryId: 'nestofar-mysql-prod',
    ),
    DeploySecretBinding(
      projectId: 'nestofar',
      environment: VaultEnv.prod,
      envVar: 'STRIPE_SECRET_KEY',
      vaultEntryId: 'nestofar-stripe-prod',
    ),
  ];

  /// Recent runs of [projectId]'s repo, newest first. Together (nestofar
  /// alone) they cover every [RunStatus] and the common conclusions.
  static List<WorkflowRun> runs(String projectId) {
    final repo = pipelineProjects.where((p) => p.projectId == projectId).firstOrNull?.repo;
    if (repo == null) return const [];
    var n = 0;
    WorkflowRun run(
      String name,
      RunStatus status, {
      RunConclusion? conclusion,
      required Duration ago,
      String branch = 'main',
      String event = 'push',
      String? title,
      String? host,
    }) {
      final number = 140 - n++;
      final id = 9000000 + projectId.length * 1000 + number;
      return WorkflowRun(
        id: id,
        name: name,
        runNumber: number,
        headBranch: branch,
        headSha: ((id * 2654435761) & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0').padRight(40, 'a'),
        event: event,
        actor: 'alfinjiji',
        status: status,
        conclusion: conclusion,
        createdAt: now.subtract(ago),
        updatedAt: now.subtract(ago * 0.5),
        htmlUrl: Uri.parse('https://github.com/${repo.fullName}/actions/runs/$id'),
        displayTitle: title ?? name,
        hostName: host,
      );
    }

    return switch (projectId) {
      'nestofar' => [
        run('CI', RunStatus.queued, ago: const Duration(minutes: 1), branch: 'feat/58-multipart'),
        run('CI', RunStatus.inProgress, ago: const Duration(minutes: 3), host: 'home'),
        run('Deploy', RunStatus.waiting, ago: const Duration(minutes: 6), event: 'workflow_dispatch'),
        run('CI', RunStatus.pending, ago: const Duration(minutes: 8), event: 'pull_request'),
        run('CI', RunStatus.requested, ago: const Duration(minutes: 9), event: 'pull_request'),
        run(
          'CI',
          RunStatus.completed,
          conclusion: RunConclusion.success,
          ago: const Duration(minutes: 25),
          host: 'home',
        ),
        run(
          'CI',
          RunStatus.completed,
          conclusion: RunConclusion.failure,
          ago: const Duration(hours: 1),
          branch: 'fix/61-upload-retry',
          host: 'home',
        ),
        run(
          'Deploy',
          RunStatus.completed,
          conclusion: RunConclusion.success,
          ago: const Duration(hours: 3),
          event: 'workflow_dispatch',
          host: 'home',
        ),
        run(
          'Deploy',
          RunStatus.completed,
          conclusion: RunConclusion.failure,
          ago: const Duration(hours: 4),
          event: 'workflow_dispatch',
          title: 'Deploy prod (main)',
        ),
        run('CI', RunStatus.completed, conclusion: RunConclusion.cancelled, ago: const Duration(hours: 5)),
        run('CI', RunStatus.completed, conclusion: RunConclusion.timedOut, ago: const Duration(days: 1)),
        run('Lint', RunStatus.completed, conclusion: RunConclusion.skipped, ago: const Duration(days: 1)),
      ],
      'core-be' => [
        run('Tests', RunStatus.inProgress, ago: const Duration(minutes: 2), host: 'home'),
        run(
          'Tests',
          RunStatus.completed,
          conclusion: RunConclusion.success,
          ago: const Duration(hours: 2),
          host: 'home',
        ),
      ],
      _ => [
        run('Build', RunStatus.completed, conclusion: RunConclusion.success, ago: const Duration(days: 2)),
      ],
    };
  }

  /// The jobs of [run]: a self-hosted build and test.
  static List<WorkflowJob> jobs(WorkflowRun run) {
    final started = run.status == RunStatus.inProgress || run.status == RunStatus.completed;
    WorkflowJob job(int i, String name, String runnerClass) => WorkflowJob(
      id: run.id * 10 + i,
      runId: run.id,
      name: name,
      status: run.status,
      conclusion: run.conclusion,
      startedAt: started ? run.createdAt.add(const Duration(seconds: 20)) : null,
      completedAt: run.status == RunStatus.completed ? run.updatedAt : null,
      runnerName: run.hostName == null ? null : 'wp-${run.hostName}-${run.name.toLowerCase()}-$i',
      labels: ['self-hosted', 'linux', 'x64', 'workpulse', runnerClass],
      steps: [
        JobStep(number: 1, name: 'Set up job', status: run.status, conclusion: run.conclusion),
        JobStep(number: 2, name: 'Run checks', status: run.status, conclusion: run.conclusion),
      ],
      htmlUrl: Uri.parse('${run.htmlUrl}/job/${run.id * 10 + i}'),
    );
    return run.name == 'Deploy' ? [job(1, 'deploy', 'wp-deploy')] : [job(1, 'check', 'wp-ci')];
  }

  static List<Deployment> deployments(String projectId) => switch (projectId) {
    'nestofar' => [
      Deployment(
        id: 501,
        sha: 'c4da9561e2f0a7b3d8e94c1f5a6b2d7e8f9a0b1c',
        ref: 'main',
        environment: 'staging',
        creator: 'alfinjiji',
        state: DeploymentState.inProgress,
        source: DeploySource.runner,
        createdAt: now.subtract(const Duration(minutes: 6)),
        updatedAt: now.subtract(const Duration(minutes: 5)),
      ),
      Deployment(
        id: 498,
        sha: '2aac8a2b7c1d3e4f5a6b7c8d9e0f1a2b3c4d5e6f',
        ref: 'main',
        environment: 'production',
        creator: 'alfinjiji',
        state: DeploymentState.success,
        source: DeploySource.runner,
        createdAt: now.subtract(const Duration(hours: 3)),
        updatedAt: now.subtract(const Duration(hours: 3)),
        environmentUrl: Uri.parse('https://nestofar.app'),
      ),
      Deployment(
        id: 470,
        sha: '9946deea1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e',
        ref: 'main',
        environment: 'staging',
        creator: 'alfinjiji',
        state: DeploymentState.failure,
        source: DeploySource.local,
        createdAt: now.subtract(const Duration(days: 1)),
        updatedAt: now.subtract(const Duration(days: 1)),
        description: 'exit code 1',
      ),
    ],
    'core-be' => [
      Deployment(
        id: 77,
        sha: '8709c36a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e',
        ref: 'release/2.4',
        environment: 'production',
        creator: 'alfinjiji',
        state: DeploymentState.success,
        source: DeploySource.hosted,
        createdAt: now.subtract(const Duration(days: 2)),
        updatedAt: now.subtract(const Duration(days: 2)),
      ),
    ],
    _ => const [],
  };

  /// What probing a server finds: no agent yet, 8 cores, 32 GB.
  static const hostProbe = RunnerHostProbe(
    source: ProbeSource.system,
    cpus: 8,
    memoryMb: 31890,
    arch: 'x86_64',
    os: 'linux',
    diskTotalGb: 468,
    diskFreeGb: 182.4,
    diskPath: '/var/lib/docker',
    load1: 0.42,
    suggestedSlots: 3,
  );

  /// Two hosts: `home` (this machine) healthy with a queue, `office` offline for 2 hours.
  static List<RunnerHost> runnerHosts() {
    const capability = HostCapability(
      cpus: 8,
      memoryMb: 31890,
      arch: 'x64',
      os: 'linux',
      classes: ['wp-ci', 'wp-deploy'],
      diskTotalGb: 468,
    );
    HostRunner runner(String repo, String cls, int n, RunnerState state, {String host = 'home'}) =>
        HostRunner(
          name: 'wp-$host-$repo-$cls-$n',
          slotId: '$repo-$cls-$n',
          repo: 'alfinjiji/$repo',
          runnerClass: cls,
          state: state,
          since: now.subtract(Duration(minutes: n * 3)),
          jobsCompleted: 3 * n,
        );
    return [
      RunnerHost(
        id: 'home',
        name: 'Home server',
        status: HostStatus(
          hostId: 'home',
          hostName: 'Home server',
          agentVersion: '0.1.0',
          appliedConfigVersion: 3,
          updatedAt: now,
          startedAt: now.subtract(const Duration(hours: 6)),
          capability: capability,
          load: const HostLoad(load1: 2.4, cpuPercent: 38, memoryUsedPercent: 61.5, diskFreeGb: 182),
          slots: const {'wp-ci': 2, 'wp-deploy': 1},
          runners: [
            runner('nestofar', 'wp-ci', 1, RunnerState.busy),
            runner('core-be', 'wp-ci', 1, RunnerState.busy),
            runner('nestofar', 'wp-deploy', 1, RunnerState.idle),
          ],
          queuedJobs: [
            QueuedJob(
              repo: 'alfinjiji/nestofar',
              runId: 9008140,
              jobId: 90081401,
              name: 'check',
              runnerClass: 'wp-ci',
              queuedAt: now.subtract(const Duration(minutes: 1)),
            ),
            QueuedJob(
              repo: 'alfinjiji/core-be',
              runId: 9007140,
              jobId: 90071402,
              name: 'check',
              runnerClass: 'wp-ci',
              queuedAt: now.subtract(const Duration(seconds: 30)),
            ),
          ],
          refusedRepos: const [
            RefusedRepo(
              repo: 'alfinjiji/workpulse',
              reason: 'public repository: self-hosted runners are only allowed on private repos',
            ),
          ],
        ),
      ),
      RunnerHost(
        id: 'office',
        name: 'Office desktop',
        serverId: 'srv-office',
        status: HostStatus(
          hostId: 'office',
          hostName: 'Office desktop',
          agentVersion: '0.1.0',
          appliedConfigVersion: 1,
          updatedAt: now.subtract(const Duration(hours: 2)),
          startedAt: now.subtract(const Duration(days: 3)),
          capability: const HostCapability(
            cpus: 4,
            memoryMb: 15890,
            arch: 'x64',
            os: 'linux',
            classes: ['wp-ci'],
          ),
          load: const HostLoad(load1: 0.3, memoryUsedPercent: 22),
          slots: const {'wp-ci': 1},
          runners: [runner('core-be', 'wp-ci', 1, RunnerState.idle, host: 'office')],
          errors: [
            HostError(at: now.subtract(const Duration(hours: 2)), message: 'docker: connection refused'),
          ],
        ),
        readError: 'ssh: connect to host office.lan port 22: No route to host',
      ),
    ];
  }

  // --- Agents (#92) -----------------------------------------------------------

  /// Auto-pick is on for nestofar only, so both board flows show.
  static ProjectAgentSettings agentSettings(String projectId) =>
      ProjectAgentSettings(autoPick: projectId == 'nestofar');

  /// The live output of the coding run (#62); empty for the others.
  static List<RunLogLine> agentRunLog(String runId) {
    if (runId != 'run-62') return const [];
    DateTime at(int min) => now.subtract(Duration(minutes: min));
    return [
      RunLogLine(
        kind: RunLogKind.info,
        body: 'Started on sonnet in agent/62-face-grouping-job-queue',
        at: at(6),
      ),
      RunLogLine(kind: RunLogKind.tool, body: 'Read · face_queue.ts', at: at(5)),
      RunLogLine(kind: RunLogKind.tool, body: 'Grep · enqueueThumbnail', at: at(5)),
      RunLogLine(
        kind: RunLogKind.text,
        body: 'Reusing the thumbnail queue: same retry and back-off.',
        at: at(4),
      ),
      RunLogLine(kind: RunLogKind.tool, body: 'Edit · face_queue.ts', at: at(2)),
    ];
  }

  static List<AgentRun> agentRuns() {
    AgentRun run(
      String id,
      int issue,
      String title,
      String role,
      WorkflowStep step,
      AgentRunStatus status, {
      Duration ago = const Duration(minutes: 12),
      Gate? gate,
      TaskSize size = TaskSize.m,
      bool isUi = false,
      int input = 40000,
      int output = 9000,
      int cacheRead = 180000,
      int attempts = 0,
      bool escalated = false,
      int? prNumber,
      String? blockedReason,
      List<String> failures = const [],
      Map<HandoffKind, String> handoffs = const {},
    }) => AgentRun(
      id: id,
      projectId: 'nestofar',
      repo: nestofar.repo,
      itemId: 'nestofar-$issue',
      issueNumber: issue,
      title: title,
      roleId: role,
      step: step,
      status: status,
      gate: gate,
      size: size,
      isUi: isUi,
      withArchitect: size.isLarge,
      sessionId: 'sess-$id',
      attempts: attempts,
      escalated: escalated,
      usage: TokenUsage(input: input, output: output, cacheRead: cacheRead),
      branch: 'agent/$issue-${title.toLowerCase().split(' ').take(3).join('-')}',
      prNumber: prNumber,
      blockedReason: blockedReason,
      failures: failures,
      handoffs: handoffs,
      createdAt: now.subtract(ago * 3),
      updatedAt: now.subtract(ago),
    );

    return [
      run(
        'run-62',
        62,
        'Face-grouping job queue',
        'dev',
        WorkflowStep.code,
        AgentRunStatus.running,
        ago: const Duration(minutes: 2),
        handoffs: {HandoffKind.plan: _plan62},
      ),
      run(
        'run-59',
        59,
        'Tenant custom domains',
        'ops',
        WorkflowStep.code,
        AgentRunStatus.blocked,
        ago: const Duration(minutes: 40),
        attempts: 1,
        escalated: true,
        input: 120000,
        output: 31000,
        cacheRead: 520000,
        blockedReason: 'Checks still fail: 1 test failing',
        failures: const ["test/domains/caddy_test.dart:41: Expected: 200  Actual: 502"],
      ),
      run(
        'run-64',
        64,
        'QR code for album invite',
        'uiux',
        WorkflowStep.plan,
        AgentRunStatus.waiting,
        gate: Gate.plan,
        size: TaskSize.l,
        isUi: true,
        ago: const Duration(minutes: 6),
        input: 22000,
        output: 6000,
        cacheRead: 60000,
        handoffs: {HandoffKind.plan: _plan64},
      ),
      run(
        'run-55',
        55,
        'Album privacy toggles',
        'dev',
        WorkflowStep.prOpen,
        AgentRunStatus.waiting,
        gate: Gate.merge,
        size: TaskSize.s,
        prNumber: 69,
        ago: const Duration(hours: 1),
        input: 61000,
        output: 14000,
        cacheRead: 240000,
      ),
    ];
  }

  static const _plan62 =
      'Files: jobs/face_grouping.ts (new), jobs/queue.ts, db/migrations/0042_face_groups.sql.\n'
      'Steps: 1. enqueue a job per uploaded photo; 2. batch 50 photos per worker run; '
      '3. retry with backoff, dead-letter after 5 tries.\nTests: queue unit tests, one end-to-end job test.';

  static const _plan64 =
      'Files: web/album/invite_qr.tsx (new), web/album/invite_dialog.tsx, api/routes/invites.ts.\n'
      'Design: QR in the invite dialog, download as PNG, regenerate with the link.\n'
      'Steps: 1. render the invite link as a QR; 2. PNG download; 3. invalidate on link reset.\n'
      'Risks: QR library size; load it lazily with the dialog.';

  static List<Lesson> lessons() => [
    Lesson(
      id: 'lesson-1',
      projectId: 'nestofar',
      roleId: 'dev',
      tags: const ['drift', 'migration'],
      rule: 'Bump the drift schemaVersion and add a migration step whenever a table changes.',
      source: LessonSource.failedChecks,
      evidence: 'PR #71 checks',
      hits: 3,
      hitProjects: const {'nestofar'},
      createdAt: now.subtract(const Duration(days: 20)),
      lastUsedAt: now.subtract(const Duration(days: 1)),
    ),
    Lesson(
      id: 'lesson-2',
      projectId: 'nestofar',
      tags: const ['theme', 'colors'],
      rule: 'Use AppColors tokens; never hard-code hex colours in widgets.',
      source: LessonSource.principalReview,
      evidence: 'PR #77 review',
      hits: 2,
      hitProjects: const {'nestofar'},
      createdAt: now.subtract(const Duration(days: 12)),
      lastUsedAt: now.subtract(const Duration(days: 2)),
      status: LessonStatus.pinned,
    ),
    Lesson(
      id: 'lesson-3',
      roleId: 'dev',
      tags: const ['tests', 'timers'],
      rule: 'No real sleeps in tests; use a fake clock.',
      source: LessonSource.prComment,
      evidence: 'core-be PR #12 comment',
      hits: 4,
      hitProjects: const {'nestofar', 'core-be'},
      createdAt: now.subtract(const Duration(days: 30)),
      lastUsedAt: now.subtract(const Duration(days: 3)),
    ),
    Lesson(
      id: 'lesson-4',
      projectId: 'core-be',
      roleId: 'qa',
      tags: const ['api', 'auth'],
      rule: 'Every new endpoint needs a 401 test without a token.',
      source: LessonSource.userRejection,
      evidence: 'Plan for #33 rejected',
      createdAt: now.subtract(const Duration(days: 5)),
    ),
  ];

  static List<AgentThread> agentThreads() => [
    AgentThread(
      id: 'thread-req-1',
      projectId: 'nestofar',
      kind: ThreadKind.requirement,
      title: 'Bulk download of an album',
      participants: const ['req'],
      needsYou: true,
      updatedAt: now.subtract(const Duration(minutes: 3)),
    ),
    AgentThread(
      id: 'thread-64',
      projectId: 'nestofar',
      kind: ThreadKind.task,
      title: 'QR code for album invite',
      runId: 'run-64',
      issueNumber: 64,
      participants: const ['principal', 'arch', 'uiux'],
      needsYou: true,
      updatedAt: now.subtract(const Duration(minutes: 6)),
    ),
    AgentThread(
      id: 'thread-62',
      projectId: 'nestofar',
      kind: ThreadKind.task,
      title: 'Face-grouping job queue',
      runId: 'run-62',
      issueNumber: 62,
      participants: const ['principal', 'dev'],
      updatedAt: now.subtract(const Duration(minutes: 2)),
    ),
  ];

  /// The requirement chat's spec, in the format [SpecDraft.parse] reads.
  static const kSeedSpec =
      '# Bulk download of an album\n'
      '## Story\nAs a guest, I can download every photo of an album as one zip.\n'
      '## Acceptance criteria\n- Originals, zipped on the server\n- Host setting "Allow guest downloads"\n'
      '- Download link valid for 24 h\n'
      '## Out of scope\n- Video transcoding\n'
      '## Open\n- Zip name: album title or date?\n'
      '## Details\nSize: M\nLabels: backend, feature';

  static List<AgentMessage> agentMessages() {
    var i = 0;
    AgentMessage m(
      String thread,
      String from,
      String text, {
      String? to,
      MessageKind kind = MessageKind.text,
      HandoffKind? handoff,
      required int minutesAgo,
    }) => AgentMessage(
      id: 'msg-${++i}',
      threadId: thread,
      from: from,
      to: to,
      text: text,
      kind: kind,
      handoff: handoff,
      createdAt: now.subtract(Duration(minutes: minutesAgo)),
    );

    return [
      m(
        'thread-req-1',
        kUserAuthor,
        'Guests should be able to download a whole album at once.',
        minutesAgo: 9,
      ),
      m(
        'thread-req-1',
        'req',
        'Got it. Two questions:\n1. Original files or resized?\n2. Who can do it: hosts only, or guests too?',
        minutesAgo: 8,
      ),
      m('thread-req-1', kUserAuthor, 'Originals, and guests too if the host allows it.', minutesAgo: 5),
      m(
        'thread-req-1',
        'req',
        kSeedSpec,
        kind: MessageKind.handoff,
        handoff: HandoffKind.spec,
        minutesAgo: 3,
      ),
      m(
        'thread-64',
        'principal',
        'Size L and UI: bringing in the architect for the plan.',
        to: 'arch',
        minutesAgo: 14,
      ),
      m('thread-64', 'arch', _plan64, kind: MessageKind.handoff, handoff: HandoffKind.plan, minutesAgo: 8),
      m('thread-64', 'system', 'Plan waiting for your approval', kind: MessageKind.event, minutesAgo: 6),
      m(
        'thread-62',
        'principal',
        _plan62,
        kind: MessageKind.handoff,
        handoff: HandoffKind.plan,
        minutesAgo: 20,
      ),
      m(
        'thread-62',
        'dev',
        'Starting on the queue; reusing the thumbnail worker.',
        to: 'principal',
        minutesAgo: 4,
      ),
    ];
  }
  // --- Release board -------------------------------------------------------------

  /// Each repo's newest GitHub release.
  static final releases = <String, ReleaseInfo>{
    'nestofar': ReleaseInfo(
      tag: 'v2.8.0',
      publishedAt: now.subtract(const Duration(hours: 1)),
      url: Uri.parse('https://github.com/alfinjiji/nestofar/releases/tag/v2.8.0'),
    ),
    'core-be': ReleaseInfo(tag: 'v2.4.1', publishedAt: now.subtract(const Duration(days: 2))),
    'expense-tracker': ReleaseInfo(tag: 'v3.4.0', publishedAt: now.subtract(const Duration(days: 1))),
  };

  /// Commit → tag, so deployed commits show as versions.
  static const tagsBySha = {
    'c4da9561e2f0a7b3d8e94c1f5a6b2d7e8f9a0b1c': 'v2.8.0',
    '2aac8a2b7c1d3e4f5a6b7c8d9e0f1a2b3c4d5e6f': 'v2.7.3',
    '8709c36a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e': 'v2.4.1',
  };

  /// The default branch's head commit per repo.
  static const boardHeads = {
    'nestofar': 'c4da9561e2f0a7b3d8e94c1f5a6b2d7e8f9a0b1c',
    'core-be': '8709c36a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e',
    'expense-tracker': '5be1d0c2a3b4c5d6e7f8a9b0c1d2e3f4a5b6c7d8',
  };

  /// The default branch's checks per repo.
  static const boardChecks = {
    'nestofar': BoardChecks(state: CiState.passed, byWorkPulse: true),
    'core-be': BoardChecks(state: CiState.failed, failing: 'Test'),
    'expense-tracker': BoardChecks(state: CiState.running),
  };

  /// A sample status for [target].
  static PublishStatus publishStatus(PublishTarget target, ReleaseInfo? release) => switch (target.kind) {
    PublishKind.githubRelease => PublishStatus(
      target: target,
      state: release == null ? PublishState.missing : PublishState.ok,
      version: release?.tag,
      url: release?.url,
    ),
    PublishKind.docker => PublishStatus(target: target, state: PublishState.ok, version: '2.8.0'),
    PublishKind.play => PublishStatus(
      target: target,
      state: PublishState.rollingOut,
      version: '340 (3.4.0)',
      detail: '20% rollout',
    ),
    PublishKind.appstore => PublishStatus(
      target: target,
      state: PublishState.inReview,
      version: '3.4.0',
      detail: 'In review',
    ),
    _ => PublishStatus(target: target, state: PublishState.ok, version: release?.tag.replaceFirst('v', '')),
  };
}
