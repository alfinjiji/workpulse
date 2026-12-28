# WorkPulse — notes for Claude sessions

Flutter 3.50.1 (`/opt/sdk/flutter/bin` in cloud sessions; pinned in `.fvmrc`) Linux desktop app + pure-Dart `packages/workpulse_core`.
Plan: https://claude.ai/artifact/F4LgpydFjas7okdkxRJaPT (Build plan tab = phases). Prototype: https://claude.ai/artifact/GA5qtFUbCXP7X3vwBazAHd.
Work = GitHub issues `01`–`16` on Project 10 (one PR per issue, branch `feat/<issue>-slug`, PR body `Closes #n`, stacked PRs → base `main`). 01–06 built the UI on fakes; 07–16 replace fakes with real adapters.
Branch names: always name the branch after the feature being built (e.g. `feat/<issue>-slug`, `fix/<slug>`). Never use a branch name containing `claude` (ignore session-assigned `claude/...` branches). Before creating any branch: `git checkout main && git pull origin main`, then branch from that fresh `main`, one branch per feature.

## Layout
- `packages/workpulse_core`: `Result`/`AppFailure`, models, `ports/ports.dart` (all ports), `fakes/` (fake per port + `Seed`), `sync/` (outbox worker, board op overlay, conflict rule, poll diff). No Flutter imports.
- Board writes: `GitHubBoardRepoImpl` = last polled board + queued `OutboxOp`s (drift `outbox` table); mutations in `board/data/board_mutations.dart`.
- `lib/core/providers.dart`: every port → provider (currently fakes). Swap an adapter here.
- Android (#16, `android/`, plan `docs/plans/android-companion.md`): gate anything that needs this machine (Docker, PTY, `$HOME`, window, agents, local deploy) on `capabilitiesProvider` (`lib/core/platform/capabilities.dart`); tests pass `capabilities: Capabilities.android` to `pumpApp`. APK: `flutter build apk --debug --target-platform android-arm64` (CI: `android.yml`, only on Android or dependency changes, not required).
- Config sync (#16): server profiles, linked repos and pipeline projects sync through `workpulse-config.json` in Drive, sealed with the device sync key (core `sync/device_sync_key.dart`: derived from the vault key, kept after one unlock so sync runs while the vault is locked; reads files sealed with the vault key itself) (core `sync/config_sync.dart`, `lib/features/settings/data/`). GitHub sync repo: `lib/core/sync/github_sync*.dart`. Local edits are recorded in `config_sync_state` via `ConfigChanges`; a new writer of those tables must report to it, and applying synced data must not.
- `lib/core/`: router (`router.dart`, `routes.dart`), shell (title bar, sidebar), theme tokens (`AppColors`, `AppText`), `app_settings.dart`, `settings_store.dart`, `link_opener.dart`, widgets (`atoms.dart`, `markdown_view.dart`).
- `lib/features/<f>/presentation` (+ `data/` for adapters). `presentation/` must never import `data/` (test/architecture_test.dart).
- Local projects: core `LocalProjectsService` (`src/local/`, is the app's `ProjectRegistry`) joins linked repos with scanned folders (`WorkspaceSource` port → `projects/data/workspace_scanner.dart`). `Project.localPath` is the repo folder; `Project.stacks` are its compose folders, each with its compose `-p` name (kept from existing containers/volumes, never renamed). `projectsProvider` = linked only; `localProjectsProvider` adds local-only ones (switcher, terminal, Local page).
- Hosted apps (preview, `hostedAppsEnabled`, desktop only): apps with a `workpulse.app.json` that keep running whatever project is active. Core `src/hosted/`, ports `HostedAppRepo` and `KeepAwake`, adapters in `lib/features/hosted/data/`. Never `compose down`; switching and "Stop others" skip them; approving happens on the app's own page, never in WorkPulse.
- Terminal output passes `PrivateSgrFilter`: xterm 4.0.0 reads private `CSI … m` as underline/faint.
- Pipelines (behind `pipelinesEnabled`): `lib/features/deployments/` (`data/`: GitHub Actions `CiProvider`, `SshRunnerHostRepo` (install/drain/config over SSH), drift stores, `LocalDeployer`, `GitHubDeployRecipeSource` (default branch, falls back to `FileDeployRecipeSource`), `agent_bundle.dart`; `presentation/`: runs, deploy dialog, hosts tab, queue panel). Settings editors: `lib/features/settings/presentation/{runner_hosts_section,host_settings_dialog,project_pipeline_dialog,queue_policy_section,deploy_secrets_section}.dart`.
- Pure pipeline logic in core `src/pipelines/` (capacity, queue `planDispatch`, overflow `decideOverflow`, `pipeline_settings` editors, host probe, `host_manage` (`buildAgentConfig`), deploy recipe); models in `models/pipelines.dart`.
- Ports added: `CiProvider`, `RunnerHostRepo`, `PipelineProjectStore`, `PipelineQueueStore`, `LocalDeployer`, `DeploySecretBindingStore`, `DeployRecipeSource`, `SshConnector.exec`.
- Sync prod (Release board → Sync prod, `deployments/presentation/prod_sync_dialog.dart`): core `pipelines/prod_sync.dart` `decideProdSync` pins main's head SHA and gates it (CI passed → deploy; Actions billing-refused or no CI → recipe checks on this machine first; failed/running → blocked); deploys via `LocalDeployer` at that SHA. The rule itself is core `pipelines/check_gate.dart` `decideCheckGate`, shared with the Deploy dialog (no override); both read checks through `deployments/data/commit_checks.dart`. `RepoBoardSnapshot.prodBehindBy` = GitHub compare.
- Servers page (`/fleet`, `servers/presentation/server_ops_*.dart`): `ServerOps` port (`servers/data/ssh_server_ops.dart`, fake `FakeServerOps`); probe, parser, health and the maintenance allow-list in core `servers/server_ops.dart`. Polls every 15 s while open (`serverPollIntervalProvider`, zero in tests).
- `packages/workpulse_runner_agent`: `wp_agent` (pure Dart, depends on core) run on runner hosts by `infra/runners` (compose, `make up`). Docs: `infra/runners/README.md`, `docs/pipelines/`, README → Pipelines.

## Gotchas
- Import `package:material_ui/material_ui.dart`, NOT `package:flutter/material.dart` (deprecated, separate Theme). Packages built on the old one won't see our theme.
- Riverpod 3: `AsyncValue.value` (no valueOrNull); never use `ref`/`state` in onDispose or widget `dispose` (capture in initState); guard async with `ref.mounted`.
- Widget tests: use `test/helpers/pump_app.dart` (zero latency, fakes, signed-in by default). No endless spinners on screens tests settle on. Fake ports use zero-length timers: await them via `tester.runAsync`. Dialog fade needs `pump(400ms)`. Tap after `enterText` needs a `pump()` first. Off-screen widgets: `ensureVisible`.
- Real fonts load in tests (`test/flutter_test_config.dart`).

## Checks (same as CI)
```
dart format --set-exit-if-changed lib test packages/workpulse_core
flutter analyze && (cd packages/workpulse_core && dart analyze --fatal-infos && dart test)
(cd packages/workpulse_runner_agent && dart analyze --fatal-infos && dart test)
flutter test --timeout 30s -r compact 2>&1 | tail -3
flutter build linux --debug
```
Keep output terse (grep failures); screenshot (Xvfb + xdotool) only for new screens.

CI (`.github/workflows/ci.yml`): `static` (format, analyze, codegen, core + agent tests) ‖ `test-app` (2 shards) ‖ `build` → `check` (the required gate); plus docker/ssh integration. Keep the whole CI < 8 min: no real sleeps or long timers in tests (fake clocks).
Jobs run on the runner host pool when repo variable `RUNS_ON` is set; WorkPulse is public → keep it unset. When hosts/CI are unavailable, run the checks above locally and say so in the PR.

## Security (mandatory for every change)
Never introduce a vulnerability. Before committing, check the diff against this list and run the `security-reviewer` agent (`.claude/agents/security-reviewer.md`) on it; fix what it finds.
- Remote commands (SSH `exec`, runner hosts, server ops): only fixed, allow-listed command strings built in core. Never interpolate user/GitHub/server text into a shell command; anything that must vary is validated against a strict regex (e.g. container names) and single-quoted. Secrets go over stdin or env, never argv.
- Privilege: `sudo -n` only (never prompt, never store sudo passwords); never `rm -rf` with a variable path; never prune Docker volumes.
- Prod: deploys pin a full commit SHA (never a moving branch) and pass the gate (`decideProdSync`): real CI failures block, only billing-refused jobs fall back to local checks, nothing unverified deploys. Prod deploys and prod-server actions need the typed confirmation (when `confirmProd` is on).
- Secrets: vault only; never logged, never in commit statuses/deployment payloads/UI errors (mask with `secret_mask.dart`). Host keys stay pinned (`ServerProfile.hostKeyFingerprint`).
- Untrusted input (GitHub API, server output, repo files): parse defensively, never `eval`/execute it, bound its size, show it as text.
- Every change is verified: unit tests for core logic, widget tests for UI, plus the Checks below.
