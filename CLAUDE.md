# WorkPulse — notes for Claude sessions

Flutter 3.50.1 (`/opt/sdk/flutter/bin` in cloud sessions; pinned in `.fvmrc`) Linux desktop app + pure-Dart `packages/workpulse_core`.
Plan: https://claude.ai/artifact/F4LgpydFjas7okdkxRJaPT (Build plan tab = phases). Prototype: https://claude.ai/artifact/GA5qtFUbCXP7X3vwBazAHd.
Work = GitHub issues `01`–`16` on Project 10 (one PR per issue, branch `feat/<issue>-slug`, PR body `Closes #n`, stacked PRs → base `main`). 01–06 built the UI on fakes; 07–16 replace fakes with real adapters.

## Layout
- `packages/workpulse_core`: `Result`/`AppFailure`, models, `ports/ports.dart` (all ports), `fakes/` (fake per port + `Seed`), `sync/` (outbox worker, board op overlay, conflict rule, poll diff). No Flutter imports.
- Board writes: `GitHubBoardRepoImpl` = last polled board + queued `OutboxOp`s (drift `outbox` table); mutations in `board/data/board_mutations.dart`.
- `lib/core/providers.dart`: every port → provider (currently fakes). Swap an adapter here.
- `lib/core/`: router (`router.dart`, `routes.dart`), shell (title bar, sidebar), theme tokens (`AppColors`, `AppText`), `app_settings.dart`, `settings_store.dart`, `link_opener.dart`, widgets (`atoms.dart`, `markdown_view.dart`).
- `lib/features/<f>/presentation` (+ `data/` for adapters). `presentation/` must never import `data/` (test/architecture_test.dart).

## Gotchas
- Import `package:material_ui/material_ui.dart`, NOT `package:flutter/material.dart` (deprecated, separate Theme). Packages built on the old one won't see our theme.
- Riverpod 3: `AsyncValue.value` (no valueOrNull); never use `ref`/`state` in onDispose or widget `dispose` (capture in initState); guard async with `ref.mounted`.
- Widget tests: use `test/helpers/pump_app.dart` (zero latency, fakes, signed-in by default). No endless spinners on screens tests settle on. Fake ports use zero-length timers: await them via `tester.runAsync`. Dialog fade needs `pump(400ms)`. Tap after `enterText` needs a `pump()` first. Off-screen widgets: `ensureVisible`.
- Real fonts load in tests (`test/flutter_test_config.dart`).

## Checks (same as CI)
```
dart format --set-exit-if-changed lib test packages/workpulse_core
flutter analyze && (cd packages/workpulse_core && dart analyze --fatal-infos && dart test)
flutter test --timeout 30s -r compact 2>&1 | tail -3
flutter build linux --debug
```
Keep output terse (grep failures); screenshot (Xvfb + xdotool) only for new screens.
