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

## Install on Ubuntu

Builds are on [Releases](https://github.com/alfinjiji/workpulse/releases)
(x86_64, Ubuntu 22.04 or newer). Pick the AppImage to get automatic updates, or
the `.deb` to install through apt. Replace `1.0.0` below with the version you
download.

The repository is private, so downloads need your GitHub login: use the
browser while signed in, or the GitHub CLI (`gh auth login` once). Plain
`wget`/`curl` get 404.

### AppImage (updates itself)

1. Install FUSE 2, which AppImages need. On Ubuntu 24.04:

   ```bash
   sudo apt install libfuse2t64
   ```

   On Ubuntu 22.04 the package is `libfuse2`.

2. Download the AppImage and `SHA256SUMS` into a folder you own (the updater
   replaces the file in place, so it must be writable):

   ```bash
   mkdir -p ~/Applications && cd ~/Applications
   gh release download v1.0.0 -R alfinjiji/workpulse -p '*.AppImage' -p SHA256SUMS
   ```

3. Check the download, make it executable, and start it once from the
   terminal:

   ```bash
   sha256sum --check --ignore-missing SHA256SUMS
   chmod +x workpulse-1.0.0-x86_64.AppImage
   ./workpulse-1.0.0-x86_64.AppImage
   ```

   That first start adds **WorkPulse** with its icon to the app menu
   (`~/.local/share/applications/dev.workpulse.workpulse.desktop`); from then
   on open it from there or pin it to the dock. If you move or rename the file,
   start it once from its new place and the menu entry follows.

   Settings → Docker & startup → *Start WorkPulse on login* starts this
   AppImage when you log in.

To remove it, turn off *Start WorkPulse on login*, delete the file, and remove
the menu entry and icons:

```bash
rm ~/.local/share/applications/dev.workpulse.workpulse.desktop
rm ~/.local/share/icons/hicolor/*/apps/dev.workpulse.workpulse.*
```

Its data lives in `~/.local/share/dev.workpulse.workpulse` (database) and
`~/.local/share/workpulse` (logs).

An AppImage never appears in Ubuntu's App Center *Installed* list (that list
only covers apt and snap packages); use the `.deb` if you want it there.

### .deb

```bash
gh release download v1.0.0 -R alfinjiji/workpulse -p '*.deb'
sudo apt install ./workpulse_1.0.0_amd64.deb
```

This installs to `/opt/workpulse`, puts `workpulse` on your `PATH`, and adds
WorkPulse with its icon to the app menu. Remove it with `sudo apt remove workpulse`.

### First run

1. Sign in to GitHub with the device code the app shows.
2. Link the repositories whose Project boards you want (*Link a repository*).
3. Settings → Accounts → connect Google for the vault and notes sync.
4. For Docker features, add yourself to the `docker` group, then log out and
   back in:

   ```bash
   sudo usermod -aG docker "$USER"
   ```

## Updates

- **Versions** are git tags `vX.Y.Z`. A tag with `-rc.N` is a release
  candidate (a GitHub pre-release) and sorts below its final version:
  `1.0.0-rc.1` < `1.0.0-rc.2` < `1.0.0` < `1.0.1`. Settings → Updates shows the
  version you run.
- **Checks** happen at startup, after you sign in, then once a day, or with
  *Check now* in Settings → Updates. Only published final releases count,
  unless you turn on *Include pre-releases*. Because the repository is
  private, the app reads releases with your GitHub sign-in; signed out, it
  says *Sign in to GitHub to check for updates*.
- **When a newer version exists**, an Update card appears in the sidebar and
  Settings gets a dot. Dismissing the card hides it until the next version.
- **AppImage, automatic (default):** a new version downloads in the
  background, is checked against `SHA256SUMS` (a mismatch deletes it and
  changes nothing) and replaces the AppImage file. The sidebar then says
  *Restart to use it*: click *Restart now*, or keep working and the new
  version runs the next time you open WorkPulse. Running containers keep
  running. Turn this off in Settings → Updates → *Install updates
  automatically* to install by hand from the Update screen instead.
- **.deb:** the app can't replace system files, so *Download .deb* opens the
  release page. Install the new file with
  `sudo apt install ./workpulse_<version>_amd64.deb`.

Crash reports are off by default (Settings → Updates → Send crash reports) and
only exist in builds made with `SENTRY_DSN`; user, host name, tokens, e-mail
addresses and the home path are stripped before sending.

Keys: Ctrl+1…9 sidebar screens · Ctrl+, Settings · Ctrl+Shift+N notifications · F5 / Ctrl+R refresh.

## Release

Setup, once: in Settings → Secrets and variables → Actions, add the variables
`WORKPULSE_GITHUB_CLIENT_ID` and `WORKPULSE_GOOGLE_CLIENT_ID`, and the secrets
`WORKPULSE_GOOGLE_CLIENT_SECRET` and (optional) `WORKPULSE_SENTRY_DSN`. They
are built into the app.

### Automatic (every merge to `main`)

When CI passes on a push to `main`, **Tag release** runs by itself, picks the
bump from the Conventional Commits since the last tag
(`packaging/auto-bump.sh`), and **publishes** the release, so installed apps
update within a day (or at their next start):

| Commits since the last tag | Release |
| --- | --- |
| `feat!:` / `fix!:` / a `BREAKING CHANGE:` footer | major (`v1.4.2` → `v2.0.0`) |
| a `feat:` | minor (`v1.4.2` → `v1.5.0`) |
| a `fix:`, `perf:` or `refactor:` | patch (`v1.4.2` → `v1.4.3`) |
| only `docs:`, `ci:`, `test:`, `chore:`, `style:`, `build:` | no release |

Put `[skip release]` in a commit message to merge without releasing. A version
never goes below an open release candidate: after `v0.1.0-rc.1`, the next
automatic release is `v0.1.0`.

### By hand

Open **Actions → Tag release → Run workflow** on `main` and choose:

| Bump | rc | Tag (after `v1.0.0`) |
| --- | --- | --- |
| patch / minor / major | off | `v1.0.1` / `v1.1.0` / `v2.0.0` |
| minor | on | `v1.1.0-rc.1`, then `v1.1.0-rc.2`, … |
| promote | off | the newest rc's final version, e.g. `v1.1.0` |

*Publish* releases straight away; otherwise a draft waits for you to review and
publish it. Installed apps only see published releases.

### What happens

The workflow works out the tag with `packaging/next-version.sh`, pushes it,
and starts **Release** on it. Release builds on ubuntu-22.04, packs the
AppImage and `.deb` (`packaging/build-appimage.sh`, `packaging/build-deb.sh`),
writes `SHA256SUMS`, and creates the GitHub release with notes from
Conventional Commits (`packaging/release-notes.sh`: `feat:` → Added, `fix:` →
Fixed, …). A final release's notes cover everything since the previous final
release.

Pushing a `vX.Y.Z` tag yourself does the same, as a draft. Running Release by
hand on a branch only builds the files as a workflow artifact.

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
