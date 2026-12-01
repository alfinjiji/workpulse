# WorkPulse

One Linux desktop app for a developer's working day. It shows GitHub Projects (v2) boards and PRs, runs local Docker Compose projects (one at a time), and has terminals, an encrypted credential vault, prod SSH, and notes. An Android companion follows later from the same code.

- Plan: [Implementation plan](https://claude.ai/artifact/F4LgpydFjas7okdkxRJaPT) · [UI prototype](https://claude.ai/artifact/GA5qtFUbCXP7X3vwBazAHd) · [plan.md](plan.md)
- Work is tracked as ordered issues `01`–`16` on the WorkPulse project board.

## Develop

Requires Flutter 3.50.1 (pinned in `.fvmrc`). On Linux, also install `ninja-build libgtk-3-dev libsecret-1-dev`.

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # drift
flutter run -d linux --dart-define=GITHUB_CLIENT_ID=<oauth app client id> \
  --dart-define=GOOGLE_CLIENT_ID=<desktop client id> --dart-define=GOOGLE_CLIENT_SECRET=<desktop client secret>
```

- `GITHUB_CLIENT_ID`: a GitHub OAuth App with **Enable Device Flow** ticked (Settings → Developer settings → OAuth Apps). Without it, sign in with a fine-grained personal access token (issues, pull requests and projects read/write).
- `--dart-define=WORKPULSE_DEMO=true` runs everything on sample data, with no GitHub account needed.
- `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET`: a Google Cloud OAuth client of type **Desktop app**, with the Sheets and Drive APIs enabled and the `drive.file` and `drive.appdata` scopes on the consent screen. Google treats a desktop client's secret as public. The vault keeps its encrypted Sheet there (`drive.file`), and notes sync through a hidden file in Drive's app-data folder (`drive.appdata`).

Before pushing, run the same checks as CI:

```bash
dart format --set-exit-if-changed lib test packages/workpulse_core
flutter analyze && (cd packages/workpulse_core && dart analyze && dart test)
flutter test
```

## Layout

```text
packages/workpulse_core/   pure Dart, shared by Linux and Android
  lib/src/result.dart        Result<T, E> (Ok / Err)
  lib/src/failures.dart      sealed AppFailure
  lib/src/models/            boards, PRs, Docker, vault, servers, notes, …
  lib/src/ports/             every port the features depend on
  lib/src/fakes/             an in-memory fake per port, seeded with prototype data
lib/
  core/db/                   drift database (settings, runtime_state)
  core/theme/                AppTheme tokens from the prototype
  core/logging/              rotating log file with secret masking
  core/platform/             capabilities (hasDocker, hasPty)
  core/secure_storage.dart   keyring wrapper (libsecret / Keystore)
  features/<name>/{data,domain,presentation}
```

Conventions: Conventional Commits; one branch per issue (`feat/<issue>-slug`); a squash PR closes its issue. Widgets talk to providers only. Nothing under `presentation/` imports `data/`, and `test/architecture_test.dart` checks this. Secrets live only in secure storage or the vault, never in SQLite or logs.
