# WorkPulse

One Linux desktop app for a developer's working day. It shows GitHub Projects (v2) boards and PRs, runs local Docker Compose projects (one at a time), and has terminals, an encrypted credential vault, prod SSH, and notes, sticky notes and todos. An Android companion follows later from the same code.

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
- `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET`: a Google Cloud OAuth client of type **Desktop app**, with the Sheets and Drive APIs enabled and the `drive.file` and `drive.appdata` scopes on the consent screen. Google treats a desktop client's secret as public. The vault keeps its encrypted Sheet there (`drive.file`), and notes, stickies and todos sync through a hidden file in Drive's app-data folder (`drive.appdata`).

Before pushing, run the same checks as CI:

```bash
dart format --set-exit-if-changed lib test packages/workpulse_core
flutter analyze && (cd packages/workpulse_core && dart analyze && dart test)
flutter test
```

## Android (in progress)

A phone app is being built from the same code ([plan](docs/plans/android-companion.md), #16).
So far it leaves out everything that needs this machine (Docker, local shells,
agents, deploys, runner hosts). Phone layouts, sign-in to Google and
notifications are still to come.

### Install the preview APK

Each release also has `workpulse_<version>.apk` (one APK for arm64, armv7 and
x86_64; Android 10 or newer) and its line in `SHA256SUMS`. It is a **preview**:
it uses the desktop layout, and has no Google sign-in (so no vault or notes)
and no notifications yet.

```bash
gh release download v1.0.0 -R alfinjiji/workpulse -p '*.apk' -p SHA256SUMS --clobber
sha256sum --check --ignore-missing SHA256SUMS
adb install -r workpulse_1.0.0.apk
```

Or copy the APK to the phone and open it (allow *Install unknown apps* for the
app you open it with). Installing a newer APK over it keeps your data. An APK
signed with a different key (for example a debug build) cannot update it:
uninstall first.

### Build

```
flutter build apk --debug --target-platform android-arm64
```

Needs the Android SDK with its licences accepted; Gradle fetches the NDK and CMake on the first build.
`flutter build apk --release` signs with the release key when `android/key.properties`
(git-ignored: `storeFile`, `storePassword`, `keyAlias`, `keyPassword`) or the
`WORKPULSE_KEYSTORE_*` variables are set, and with the debug key otherwise.

### Release signing

The Release workflow signs the APK with the key in these Actions secrets. Without
`WORKPULSE_ANDROID_KEYSTORE_BASE64` it skips the APK and releases the `.deb` alone.
Create the key once and **keep an offline backup**: losing it means every
phone has to uninstall and reinstall.

```bash
keytool -genkeypair -v -keystore workpulse-release.jks -alias workpulse \
  -keyalg RSA -keysize 4096 -validity 10000 -dname 'CN=WorkPulse'
```

| Secret | Value |
|---|---|
| `WORKPULSE_ANDROID_KEYSTORE_BASE64` | `base64 -w0 workpulse-release.jks` |
| `WORKPULSE_ANDROID_KEYSTORE_PASSWORD` | the keystore password |
| `WORKPULSE_ANDROID_KEY_ALIAS` | `workpulse` |
| `WORKPULSE_ANDROID_KEY_PASSWORD` | the key password (the same as the keystore password unless you set one) |

The Android Google sign-in (#16 phase 3) will need this key's SHA-1:
`keytool -list -v -keystore workpulse-release.jks -alias workpulse`.

## Install on Ubuntu

WorkPulse is a `.deb` package installed with apt (x86_64, Ubuntu 22.04 or
newer). Each [release](https://github.com/alfinjiji/workpulse/releases) has
`workpulse_<version>_amd64.deb` and a `SHA256SUMS` file (and the Android
preview APK, see [Android](#install-the-preview-apk)). Replace `1.0.0` below
with the version you install.

The repository is private, so downloads need your GitHub login: the GitHub CLI
(`sudo apt install gh`, then `gh auth login` once), or the release page in a
browser while signed in. Plain `wget`/`curl` get 404.

### Install

```bash
cd ~/Downloads
gh release download v1.0.0 -R alfinjiji/workpulse -p '*.deb' -p SHA256SUMS --clobber
sha256sum --check --ignore-missing SHA256SUMS
sudo apt install ./workpulse_1.0.0_amd64.deb
```

The `./` tells apt to install that file (and pull in its dependencies, GTK 3
and libsecret) instead of looking the name up online.

This puts the app in `/opt/workpulse`, the `workpulse` command on your `PATH`,
and **WorkPulse** with its icon in the app grid; it also appears under App
Center → Installed. Open it from the app grid and right-click → *Pin to Dash*
to keep it in the dock.

### Update

When a newer version is published, a bar appears at the top of the window:
**WorkPulse 1.1.0 is available**. WorkPulse checks at startup, after you sign
in to GitHub, and once a day (Settings → Updates → *Check now* checks
immediately).

1. Click **Update**. WorkPulse downloads `workpulse_<version>_amd64.deb` (with
   your GitHub sign-in) and checks it against `SHA256SUMS`; a mismatch stops
   here and nothing is installed.
2. Ubuntu shows its password prompt. Enter your password: WorkPulse runs
   `apt-get install` on the downloaded package (via `pkexec`).
3. The bar says **WorkPulse 1.1.0 is installed**. Click **Restart now**, or
   keep working and the new version opens the next time you start WorkPulse.

Settings, notes and the vault connection are kept; running containers keep
running. If the prompt is closed or apt fails, the bar shows why, with
*Try again*.

To update by hand instead (the Update screen, *What's new*, shows the same
commands):

```bash
cd ~/Downloads
gh release download v1.1.0 -R alfinjiji/workpulse -p '*.deb' -p SHA256SUMS --clobber
sha256sum --check --ignore-missing SHA256SUMS
sudo apt install ./workpulse_1.1.0_amd64.deb
```

To see the version you run: Settings → Updates, or `apt show workpulse`.

### Remove

```bash
sudo apt remove workpulse
```

Your data stays in `~/.local/share/dev.workpulse.workpulse` (database) and
`~/.local/share/workpulse` (logs); delete those folders too for a clean slate.

### Moving from the AppImage

Earlier builds (`0.1.0-rc.1`) shipped an AppImage. Remove it before installing
the `.deb` (your data is shared and kept):

```bash
rm -f ~/Applications/workpulse-*-x86_64.AppImage ~/Applications/SHA256SUMS
rm -f ~/.config/autostart/workpulse.desktop
rm -f ~/.local/share/applications/dev.workpulse.workpulse.desktop
rm -f ~/.local/share/icons/hicolor/*/apps/dev.workpulse.workpulse.*
```

Then follow **Install** above, and turn *Start WorkPulse on login* back on in
Settings → Docker & startup if you use it.

### First run

1. Sign in to GitHub with the device code the app shows.
2. Link the repositories whose Project boards you want (*Link a repository*).
3. Settings → Accounts → connect Google for the vault and notes sync (update every machine: a version without todos drops them from the synced file until an updated one writes them back).
4. For Docker features, add yourself to the `docker` group, then log out and
   back in:

   ```bash
   sudo usermod -aG docker "$USER"
   ```

## Sync between your machines

Server profiles, linked repos and pipeline project settings sync between the
machines signed in to the same Google account. They travel as one file in
Drive's hidden app data folder, encrypted with your vault key, so sync runs
while the vault is unlocked (Settings → Accounts & projects shows where it
stands). Local folders, pinned runner hosts and secrets stay on each machine.
Update every machine to get this: an older version neither sends nor receives.

## System page

The System page (sidebar → Resources → Details, or the CPU · battery · power
pill in the title bar) shows this machine: CPU per core and per process or
Docker project, memory, every mounted disk, battery health and the power draw,
with about 30 minutes of history kept in memory.

- **Power** comes from the battery while it is discharging, or from the CPU's
  RAPL counter otherwise; the page always says which. Linux makes RAPL
  root-only, so on a desktop it can be opened up from the Power tab (it
  explains the trade-off and asks for your password).
- **Cleanup** lists what can go, grouped as Safe (caches, Trash, unused Docker
  data), Review (build folders of idle workspace repos) and Password (apt
  cache, journal, old snaps, unused packages). Caches are deleted for good;
  files picked in the large-file finder go to the Trash. Safe items can be
  cleaned automatically once a week (Settings → System).
- System items run through `/usr/lib/workpulse/wp-system-helper` with
  `pkexec`; both come with the `.deb`. Without them those rows are hidden.

Design and safety rules: `docs/plans/system-resources.md`.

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
- **When a newer version exists**, the update bar appears at the top of the
  window and Settings gets a dot (dismissing the bar hides it until the next
  version). *Update* downloads, checks and installs it with apt, then offers
  a restart; see [Update](#update).

Crash reports are off by default (Settings → Updates → Send crash reports) and
only exist in builds made with `SENTRY_DSN`; user, host name, tokens, e-mail
addresses and the home path are stripped before sending.

Keys: Ctrl+1…9 sidebar screens · Ctrl+, Settings · Ctrl+Shift+N notifications · Ctrl+Shift+S sticky notes · Ctrl+Shift+D todos · F5 / Ctrl+R refresh.

## Release

Setup, once: in Settings → Secrets and variables → Actions, add the variables
`WORKPULSE_GITHUB_CLIENT_ID` and `WORKPULSE_GOOGLE_CLIENT_ID`, and the secrets
`WORKPULSE_GOOGLE_CLIENT_SECRET` and (optional) `WORKPULSE_SENTRY_DSN`. They
are built into the app.

### Automatic (every merge to `main`)

When CI passes on a push to `main`, **Tag release** runs by itself, picks the
bump from the Conventional Commits since the last tag
(`packaging/auto-bump.sh`), and **publishes** the release, so installed apps
show the update within a day (or at their next start):

| Commits since the last tag | Release |
| --- | --- |
| `feat!:` / `fix!:` / a `BREAKING CHANGE:` footer | major (`v1.4.2` → `v2.0.0`) |
| a `feat:` | minor (`v1.4.2` → `v1.5.0`) |
| a `fix:`, `perf:` or `refactor:` | patch (`v1.4.2` → `v1.4.3`) |
| only `docs:`, `ci:`, `test:`, `chore:`, `style:`, `build:` | no release |

Put `[skip release]` in a commit title, or on a line of its own in the
message, to merge without releasing. To pause automatic releases for a run of
merges (and release by hand at a milestone), set the repo variable
`AUTO_RELEASE` to `false` (`gh variable set AUTO_RELEASE -b false`); delete it
to resume. A version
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
`.deb` (`packaging/build-deb.sh`), writes `SHA256SUMS`, and creates the
GitHub release with notes from Conventional Commits (`packaging/release-notes.sh`: `feat:` → Added, `fix:` →
Fixed, …). A final release's notes cover everything since the previous final
release.

Pushing a `vX.Y.Z` tag yourself does the same, as a draft. Running Release by
hand on a branch only builds the files as a workflow artifact.

### Runners (GitHub-hosted or the runner host pool)

CI, Tag release and Release pick their runner from repo variables, falling back
to GitHub-hosted images when the variables are unset:

| Variable | Jobs | Unset | Pool value |
| --- | --- | --- | --- |
| `RUNS_ON` | CI `static`, `test-app`, `build`, `check`, `docker-integration`, `ssh-integration`; Tag release | `ubuntu-24.04` | `["self-hosted","workpulse","wp-ci"]` |
| `RUNS_ON_RELEASE` | Release `package` | `ubuntu-22.04` | `["self-hosted","workpulse","wp-deploy"]` |

```bash
# Switch to the runner host pool (infra/runners)
gh variable set RUNS_ON -b '["self-hosted","workpulse","wp-ci"]'
gh variable set RUNS_ON_RELEASE -b '["self-hosted","workpulse","wp-deploy"]'
# Roll back to GitHub-hosted
gh variable delete RUNS_ON
gh variable delete RUNS_ON_RELEASE
```

Pull requests from forks always run on GitHub-hosted. **This repo is public:
keep these variables unset while it is.** The runner agent refuses public repos
(see `infra/runners/README.md` and `docs/pipelines/templates/ci-runs-on.md`).

## Pipelines

CI runs and deploys of your **private** repos on your own runner hosts (e.g.
the home server), with GitHub-hosted runners as overflow and this laptop as
the last fallback. This is the runbook; the details live in
[`infra/runners/README.md`](infra/runners/README.md) (host, agent, capacity,
queue, overflow) and [`docs/pipelines/`](docs/pipelines/) (repo templates,
deploy contract). Turn it on or off with Settings → Updates → Preview features
→ *Pipelines* (`pipelinesEnabled`).

**Upgrading:** with Pipelines on, **Deployments** is sidebar item 3 (Ctrl+3);
Local & Docker and every item after it move down by one (Ctrl+4 …).

### Set up a host

1. Settings → Servers: add the machine as a server profile (SSH key, pinned
   host key). It needs Docker Engine with the compose plugin and `make`; your
   user in the `docker` group.
2. Settings → Pipelines: switch on the projects (linked private repos) whose
   CI and deploys WorkPulse should run.
3. Settings → Pipelines → Hosts → **Add host**: pick the server profile,
   *Probe* (cores, RAM, free disk, suggested slots), *Add host*.
4. On the host's row (Deployments → Hosts): **Install agent**, with a
   fine-grained runner PAT (permissions in
   [infra/runners/README.md → Setup](infra/runners/README.md#setup-on-the-home-server)).
   WorkPulse uploads the stack, writes `config.json` and runs `make up` on the
   host; the host keeps working while the laptop is off.
5. In each repo, take `runs-on` from a variable
   ([`docs/pipelines/templates/ci-runs-on.md`](docs/pipelines/templates/ci-runs-on.md),
   deploys: [`deploy.yml`](docs/pipelines/templates/deploy.yml)) and point it
   at the pool: `gh variable set RUNS_ON -b '["self-hosted","workpulse","wp-ci"]'`
   (and `RUNS_ON_DEPLOY` with `wp-deploy`).

Manual path, on the host: `cd infra/runners && make init`, put the PAT in
`.env` (`WP_RUNNER_PAT=…`, mode `0600`), edit
`~/.config/workpulse-agent/config.json`, then `make up` (`make status`,
`make logs`, `make probe` to check).

### Capacity

Settings → Pipelines → Hosts → edit a host (*Save and push* writes the host's
`config.json`; the agent reloads it, no restart):

- **Slots** (jobs at once): *Fixed* N, or *Auto* =
  `max(1, floor(min((cores − reserveCpu) ÷ cpuPerJob, (ramGb − reserveRamGb) ÷ ramPerJobGb)))`;
  8 cores / 32 GB → 3, 16 cores / 64 GB → 7.
- **Per-job budget** (`cpuPerJob` 2, `ramPerJobGb` 4): also the CPU / memory
  limit of each job's runner and dind container; raise it for heavy builds
  (fewer Auto slots).
- **Host reserve** (`reserveCpu` 1, `reserveRamGb` 2): kept for the host.
- **Thresholds** (live-load gate, no new jobs start while past any):
  load ≥ `loadFactor` (0.8) × cores, RAM used ≥ `maxMemoryUsedPercent` (85 %),
  disk free ≤ `minDiskFreeGb` (15 GB). Running jobs carry on.

### Queue

Settings → Pipelines → *Queue policy*. **Priority** dispatch registers one
runner per queued job, highest class first, across projects (**Simple** keeps
every slot's runner registered). Classes: `prod-deploy` > `staging-deploy` >
`ci-main` > `ci-pr` > `other`. *Reserved slots* (per host; default one for
`staging-deploy`, usable by every deploy) keep CI off the last free slot;
*limits* cap a class; a project's *Max parallel jobs* caps the repo. See
[Priority dispatch](infra/runners/README.md#priority-dispatch).

### Where a project runs (pinning)

Settings → Pipelines → a project's edit button → *Hosts*: **Any capable**
host, only some runner classes (**Labels**), **Pinned** to chosen hosts, or
**GitHub-hosted** only. Pushed to every host's `config.json` on *Save and push*.

### Overflow and the minutes reserve

Same dialog → *Overflow*: when **No host online** (or a job **Waited over N
min**), the agent flips the repo's `RUNS_ON` / `RUNS_ON_DEPLOY` to
GitHub-hosted images and restores the exact previous values once a host can
take jobs again. *Keep hosted minutes* (default 500) is the reserve: no flip
at or below it, and a flipped repo goes back when the minutes reach it. The
monthly budget and billing account are in *Queue policy*. The PAT needs
Variables write (and Plan read for billing). Needs at least one agent
running; see [Overflow](infra/runners/README.md#overflow-to-github-hosted-runners).
Jobs queued before a flip: Deployments → a run → *Re-run on GitHub-hosted*.

### Deploy from this machine (fallback)

Deployments → **Deploy** → *Run on* → **This machine** (the default when no
allowed host is online) runs the repo's `.workpulse/deploy.yml` recipe locally
in a Terminal tab. Bind each recipe variable to a vault entry first: Settings
→ Pipelines → *Deploy from this machine — secrets* (per project and
environment; the vault must be unlocked). See
[Deploy contract](docs/pipelines/deploy-contract.md#deploying-from-this-machine).

### Release board and deploys without Actions

Deployments → **Release board** (the first tab) lists every linked repo with
its checks, staging and prod deployments, latest release, published image or
package and store status, plus the Actions minutes left this month. Repos
without a recipe get **Prepare**, which opens a PR adding
`.workpulse/deploy.yml` (version 2, with `checks:` and `publish:`) and
`.github/workflows/deploy.yml`.

When the minutes run out, deploy with **This machine** or **Runner host
(direct)**: WorkPulse runs the recipe's checks, posts `workpulse/checks` on
the commit, and only then deploys and records the GitHub deployment, all
through the REST API (0 Actions minutes). See
[Deploy contract](docs/pipelines/deploy-contract.md#checks-before-a-deploy-recipe-version-2).

### Roll back

From least to most:

1. Repos back to GitHub-hosted: `gh variable delete RUNS_ON` and
   `gh variable delete RUNS_ON_DEPLOY` (`-R owner/repo`).
2. Stop taking jobs: the host's **Drain** (running jobs finish, no new
   runners; *Resume* undoes it), or *Disable* (drain + WorkPulse stops reading it).
3. Stop the agent: *Remove host* (or `make down` in `infra/runners`; for a
   stack WorkPulse installed: `docker compose -p workpulse-runners down --timeout 120`).
   Runners are deregistered from GitHub.
4. Hide the feature: Settings → Updates → Preview features → *Pipelines* off.

### Troubleshooting

- **Host offline / Unreachable**: check SSH to the server profile, then on the
  host `make status` / `make logs`; `sudo systemctl enable --now docker` so
  the agent comes back after a reboot. With overflow on, jobs move to
  GitHub-hosted meanwhile.
- **Gate closed** (*Not taking jobs*): `make status` → `gate` gives the reason
  (load, RAM or disk); lower the load or adjust *Thresholds*.
- **PAT expired or revoked** (`401 Bad credentials` in `make status`): host
  row → *Rotate runner PAT…* (no restart); by hand: new PAT in `.env`, then
  `make down && make up`. Revoke the old one.
- **Disk**: the agent prunes finished slots before reopening the gate;
  per-slot tool caches take 1–2 GB each, `make clean` removes them.

Releases: merges to `main` release automatically; set `AUTO_RELEASE=false` to
pause (see [Release](#release)).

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
