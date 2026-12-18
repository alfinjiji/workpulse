# WorkPulse Android companion — Implementation Plan
Status: Approved · Date: 2026-12-13 · Type: Feature · Issue: #16
Artifact: https://claude.ai/artifact/RixD9jMXgsgjtbiZb4x9Kv
Design: https://claude.ai/artifact/6Y2uqoyfzBqcGkVTR8KGfH (source `design/android-companion.html`) · canvas https://claude.ai/artifact/GA5qtFUbCXP7X3vwBazAHd#page-android

## 1. Summary
Build an Android phone version of WorkPulse from the same code. It covers boards, PRs, servers over SSH, the vault, notes, todos, stickies, deployment runs, and watching and steering desktop agents.
Server profiles and linked repos sync from the desktop, encrypted. The phone checks GitHub in the background for notifications.
It ships as a signed APK. #16's original goal (sign in, move a card, read a secret, open a prod shell, get a PR notification) is met at the end of Phase 6.

This is well beyond the 3 weeks the original plan gave P10, and it needs a desktop release too.

## 2. Requirements

### Functional
- FR-1 The app builds and runs on an Android phone; desktop-only features are hidden.
- FR-2 Below 720 dp wide: bottom bar Board, PRs, Servers, Vault, More (Notes, Todos, Stickies, Chats, Deployments, Notifications, Settings).
- FR-3 Sign in to GitHub (device flow) and Google on the phone.
- FR-4 Board: swipe between columns, long-press to move a card, create and edit tasks; offline changes queue as on desktop.
- FR-5 PRs: list, detail, checks; merge with confirmation, update a branch that is behind, delete the branch.
- FR-6 Notes, todos and stickies: view and edit, synced with the desktop.
- FR-7 Vault: enter the passphrase once, then unlock with fingerprint or face; view, copy, add secrets; auto-lock.
- FR-8 Server profiles, linked repos and pipeline project settings sync two ways, encrypted with the vault key.
- FR-9 SSH from the phone with a vault key or password, host-key check, prod confirmation and red banner.
- FR-10 Add and edit a server on the phone without `~/.ssh`: pick a vault entry, paste a key, or pick a key file.
- FR-11 Notifications for PRs, board changes, sync issues and agent items, also when the app is closed (periodic).
- FR-12 Deployments: see GitHub Actions runs, jobs and steps; re-run and cancel.
- FR-13 Agents and chats: see runs and threads, reply, approve or reject gates. No starting new work.
- FR-14 Signed APK attached to each GitHub release; the app tells you when a newer one exists.

### Non-functional
- NFR-1 Secrets and tokens live only in Android Keystore-backed storage; no Android auto-backup of app data.
- NFR-2 Nothing synced for servers or agents is readable in Drive, apart from the small header in §4.
- NFR-3 Background check runs at most every 15 minutes, on a network only, with no visible battery impact.
- NFR-4 Phone actions on agents are applied once, and never to a run that has moved on.
- NFR-5 Touch targets ≥ 48 dp; dark theme as on desktop.
- NFR-6 Desktop behaviour and CI time (< 8 min for required checks) stay as they are.

### Out of scope
iOS · Play Store · tablet layout · instant push · starting requirements or runs from the phone · local deploys, deploy dispatch, runner host management · Docker, compose, project switcher, local shell · PR reviews · keeping SSH alive in the background.

### Assumptions
- Assumption: one user, with the same GitHub and Google accounts on every device.
- Assumption: phones only; Android 10 or newer (verify plugin minimums).
- Assumption: application id `dev.workpulse.workpulse`, the same as Linux (`linux/CMakeLists.txt:10`).
- Assumption: screens 720 dp and wider keep the desktop layout with desktop-only items hidden.

## 3. Architecture

### What exists
- `Capabilities` already returns no Docker and no PTY off Linux/macOS (`lib/core/platform/capabilities.dart:5`). Nothing reads `hasPty` yet.
- Every feature sits behind a port (`packages/workpulse_core/lib/src/ports/ports.dart`), swapped in `lib/core/providers.dart`.
- Notes, stickies and todos already merge through a Drive app-data file (`packages/workpulse_core/lib/src/sync/notes_sync.dart:151`).
- Google scopes already cover the vault sheet and app data (`lib/features/vault/data/google_auth.dart:34`).
- Server profiles are a local table with no sync (`lib/core/db/database.dart:60`); linked repos are a local setting (`lib/features/projects/data/github_project_registry.dart`).

### Flow

```mermaid
flowchart LR
  D[Desktop app] <-->|config file, sealed| G[(Google Drive app data)]
  P[Phone app] <-->|config file, sealed| G
  D -->|agent snapshot, sealed| G
  P -->|commands, sealed| G
  G --> D
  G --> P
  D <--> S[(Vault sheet)]
  P <--> S
  D <--> H[GitHub]
  P <--> H
  P -->|SSH| V[Servers]
```

### Components
| Component | Where | Does |
|---|---|---|
| Phone shell | `lib/core/shell/` | Bottom bar, More screen, phone app bar; picked by width |
| Capability flags | `lib/core/platform/` | Adds flags for local shell, local agents, local deploy, window controls, self-update |
| Config sync | core `sync/` + Drive adapter | Merges servers, linked repos, pipeline projects |
| Agent relay | core + desktop publisher + phone client | Snapshot out, commands back |
| Background check | new headless entry | Polls, diffs against a saved baseline, notifies |
| Vault gate | vault feature | Biometric unlock, re-prompt for risky actions |

### Key decisions
| Decision | Options | Choice | Why |
|---|---|---|---|
| Server sync (your answer) | Encrypted two-way / plain / one-way | Encrypted two-way | A tampered host could receive a password |
| Where it is stored | Add to notes file / new file | New file | Older apps drop unknown keys when they write the notes file (`notes_sync.dart:216`) |
| What is sealed | Per record / whole body | Whole body | Records cannot be swapped or removed one by one |
| Key for agent relay | Vault key / separate relay key | Separate relay key, wrapped for each approved phone with X25519 (built 2026-12; was "shared through the vault", confirmed 2026-12-13) | The desktop vault auto-locks when you are away, which is exactly when the phone is used; a per-phone wrap also lets **Remove phone** cut one phone off by rotating the key |
| Relay writers | One merged file / one file per writer | One per writer | Drive is last-write-wins; no writer overwrites another |
| Background (your answer) | Periodic / foreground / push | Periodic (WorkManager) | No server needed |
| Unlock (your answer) | Biometric / passphrase / stay open | Biometric | Fast without leaving secrets open |
| Install (your answer) | APK / Play | Signed APK | No Play account needed |

## 4. Data / DB design

```mermaid
erDiagram
  SERVERS ||--o| CONFIG_SYNC_STATE : tracked_by
  LINKED_REPOS ||--o| CONFIG_SYNC_STATE : tracked_by
  PIPELINE_PROJECTS ||--o| CONFIG_SYNC_STATE : tracked_by
```

### Database: schema 14 → 15 (additive)
`config_sync_state`

| Column | Type | Null | Default | Notes |
|---|---|---|---|---|
| type | text | no | | `server`, `repo`, `pipeline`; PK part |
| key | text | no | | server id, repo `owner/name`, or project id; PK part |
| updatedAt | datetime | no | | last local edit |
| syncedHash | text | yes | null | content at last sync |
| deleted | bool | no | false | tombstone, kept after the row is gone |

No existing table changes. Linked repos stay in settings and gain a `position` value in the synced record so order and groups survive. Migration seeds one state row per existing item. Rollback: the new table can be ignored by the previous build (verify drift accepts a newer schema number).

### Drive app-data files
| File | Writer | Plain header | Sealed body |
|---|---|---|---|
| `workpulse-config.json` | any device | version, key fingerprint | server, repo and pipeline records with tombstones |
| `workpulse-agents-<desktop>.json` | that desktop | version, heartbeat, needs-you count, control on/off, relay key id, the key wrapped per approved phone | runs, threads, last 50 messages each, applied command results |
| `workpulse-commands-<phone>.json` | that phone | version, phone name, phone public key, relay key id | pending commands |

Local paths, stacks and secrets are never in any of them.

### Data rules
- Newest edit wins per record; no conflict copies for config.
- First sync: two servers with the same project, host, port and user count as one; the newest is kept. The other's vault entry is left alone.
- A synced delete never deletes a vault entry; only the device where you deleted does that.
- Synced profiles are applied directly, not through the save that requires a fresh host-key test; the synced fingerprint is kept.
- Commands expire after 24 hours and carry the run's version at the time you saw it.

### Passphrase change
The vault re-derives its key on change (`encrypted_vault_repo.dart:176`). The device making the change re-seals the config file at once. Other devices cannot open it until unlocked with the new passphrase, and never overwrite a file they cannot read. Exception: the key matches the vault sheet but the file does not (a failed re-seal or a vault reset); then that device republishes its records.

## 5. Interfaces (ports)

| Port or method | Purpose | Errors |
|---|---|---|
| `VaultRepo.sealBlob` / `openBlob` | Encrypt or decrypt bytes with the vault key, bound to file type and version | locked, wrong key |
| `VaultRepo.keyFingerprint` | Tell whether a file was sealed with the current key | locked |
| `ConfigSync.sync` | Read, merge, write, apply; one at a time | locked, no Google, stale key, network |
| `ConfigSyncRemote.read` / `write` | Drive adapter | auth, network |
| `AgentRelayHost` (desktop) | Publish snapshot; fetch, check and apply commands | stale, expired, unknown phone |
| `AgentRelayClient` (phone) | Read snapshot; send command; track its state | desktop offline, key missing |
| `DeviceAuth.confirm` | Biometric prompt for unlock and risky actions | cancelled, not available |
| `BackgroundCheck.run` | One poll, diff and notify pass | auth, network |

Each gets a fake in `workpulse_core`, as the existing ports do.

### Agent command rules
1. Desktop has **Share agent chats** and **Allow phone control** off by default (Settings → Agents → Phones).
2. A new phone shows a code (from its public key); the desktop lists it with the same code and you approve it there. Until then it gets no key and its commands change nothing.
3. A command applies only if the run is still at the gate and version it names; otherwise the phone shows "Already decided on desktop".
4. Applied ids are recorded, so a command never runs twice.
5. Merge and budget gates (`packages/workpulse_core/lib/src/models/agents.dart:53`) need a fresh biometric on the phone.
6. **Remove phone** rotates the relay key.

## 6. UI design

Dark theme and colours as on desktop. The bottom bar stays on every signed-in screen, detail screens included, with the parent tab highlighted; only sign-in and the terminal go without it. Hi-fi screens and states: `design/android-companion.html` (clickable) and the prototype canvas, Android phone page.

### Navigation
```
[App bar: project ▾ · sync state · refresh]
[screen]
[ Board | PRs | Servers | Vault | More ]
More → Notes · Todos · Stickies · Chats · Deployments · Notifications · Settings
```

| Screen | Main content and actions | States to design |
|---|---|---|
| Sign in | GitHub code + open browser; then Google; then vault passphrase | waiting, failed, offline, skip Google |
| Board | Column chips, swipe, card list, + button; long-press → Move to sheet | loading, empty column, offline with queued count, failed change |
| Task | Title, body, labels, assignees, status; edit, convert draft | saving, error |
| PRs | Filter chips, list; detail with checks; Merge, Update branch | empty, checks running, conflicts → open GitHub, merge failed |
| Servers | Grouped by project; env badge; connect; + add | locked, never synced, empty, sync pending |
| Add server | Name, env, host, port, user, key source, test, fingerprint, save | testing, host key changed |
| Terminal | Full screen; extra keys (Esc, Tab, Ctrl, arrows, `|`, `/`, `~`); red prod banner | connecting, dropped → reconnect |
| Prod confirm | Server, user@host, biometric | cancelled |
| Vault | Project and env filter, list, reveal, copy (clipboard clears), add | locked, biometric unavailable, no vault yet |
| Notes / Todos / Stickies | List, editor; todo checkboxes; sticky grid | empty, Google not connected, sync error |
| Chats | Threads, needs-you first; messages; gate card with Approve / Reject | desktop last seen, control off, sending, sent, applied, already decided |
| Deployments | Runs per project; run → jobs and steps; re-run, cancel | empty, not set up, in progress |
| Notifications | List; tap opens the item | empty |
| Settings | Accounts, linked repos, vault (biometric, auto-lock), background checks, updates, logs | permission denied, battery restricted |

```
Board                       Chat gate
┌──────────────────────┐    ┌──────────────────────┐
│ nestofar ▾        ⟳  │    │ ← #58 Uploads        │
│ Todo 4 [Doing 3] Rev │    │ Desktop seen 1m ago  │
│ ┌──────────────────┐ │    │ reviewer: ready      │
│ │ #58 S3 uploads   │ │    │ ┌──────────────────┐ │
│ │ PR #71 · running │ │    │ │ Merge PR #71?    │ │
│ └──────────────────┘ │    │ │ [Reject][Approve]│ │
│                  (+) │    │ └──────────────────┘ │
│ Board PRs Srv Vlt ⋯  │    │ [ Reply…          ➤] │
└──────────────────────┘    └──────────────────────┘
```

## 7. Implementation plan

The phases are tracked as a checklist on #16. Sizes: S ≤ half day, M ≤ 1 day.

### Phase 1 — Android shell and risk spikes
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 1.1 | Add the Android project; fix plugins that break the build or start-up (check `window_manager`, `flutter_pty`, `file_selector`) | `android/`, `pubspec.yaml`, `main.dart` | — | Demo mode starts on a phone | M |
| 1.2 | Spike: Android OAuth client in the same Google Cloud project sees the desktop vault sheet and app data; token obtainable in background | throwaway | 1.1 | Written go/no-go; fallback chosen | M |
| 1.3 | Spike: SSH terminal typing, biometric-bound key, background task with secure storage and database | throwaway | 1.1 | Written go/no-go for each | M |
| 1.4 | Replace `HOME`-based paths; Android secure storage; no-op window controls; self-update → release page | `providers.dart`, `core/logging/`, `secure_storage.dart`, `features/update/` | 1.1 | Sign-in token survives restart; logs written | M |
| 1.5 | Add capability flags; hide local shell, Local & Docker, usage, agent runners, local deploys, runner hosts | `core/platform/`, `router/`, settings, deployments | 1.1 | Widget test: none of these reachable on Android | M |
| 1.6 | CI job building a debug APK, outside the required gate | `ci.yml` | 1.1 | Job green; required checks unchanged | S |

### Phase 2 — Config sync (desktop first; testable between two desktops)
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 2.1 | Seal, open and fingerprint on the vault | core `crypto/`, ports, fakes | — | Round-trip and wrong-key tests | M |
| 2.2 | Schema 15 and change tracking for servers, repos, pipeline projects | `core/db/`, their repos | — | Migration test; edits and deletes recorded | M |
| 2.3 | Config merge: newest wins, tombstones, first-sync duplicate rule | core `sync/` | 2.1, 2.2 | Two-device unit tests | M |
| 2.4 | Drive file adapter and scheduler (on unlock, on change, periodic) | adapter, `providers.dart` | 2.3 | A server added on A appears on B | M |
| 2.5 | Passphrase change re-seals; stale-key and locked behaviour | vault + sync | 2.4 | Unreadable file is never overwritten | S |
| 2.6 | Settings status: last synced, "N changes waiting: unlock vault", errors | settings | 2.4 | Widget tests for each state | S |

### Phase 3 — Phone layout: sign-in, Board, PRs, Notes
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 3.1 | Phone shell: app bar, bottom bar, More, back behaviour | `core/shell/`, router | 1.5 | Widget tests at 390×844 | M |
| 3.2 | GitHub sign-in and linked-repo screens at phone width | auth, settings | 3.1 | Sign in and link a repo on device | M |
| 3.3 | Android Google sign-in behind the existing auth interface | vault `data/` | 1.2 | Vault sheet found, not recreated | M |
| 3.4 | Board: columns, swipe, long-press Move to | board | 3.1 | Move works online and offline | M |
| 3.5 | Task view, create, edit | board | 3.4 | Matches desktop behaviour | M |
| 3.6 | PR list, detail, merge, update, delete branch | pulls | 3.1 | Merge needs confirmation | M |
| 3.7 | Notes, todos, stickies | notes | 3.3 | Edit on phone appears on desktop | M |

### Phase 4 — Vault, servers, SSH
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 4.1 | Biometric unlock, auto-lock on background, screenshot block, sensitive clipboard | vault | 3.3 | Fails closed to passphrase | M |
| 4.2 | Vault screens at phone width | vault | 4.1 | View, copy, add on device | M |
| 4.3 | Config sync on phone with status | sync, settings | 2.6, 4.1 | Desktop servers and repos appear | S |
| 4.4 | Servers tab and phone add/edit with vault, paste or file key | servers | 4.3 | Server added on phone works on desktop | M |
| 4.5 | Phone terminal: extra keys, prod confirm with biometric, banner, reconnect | terminal | 4.4 | Prod shell on a real device | M |

### Phase 5 — Background notifications
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 5.1 | Saved baseline and stable notification keys (today the first poll is silent and ids include the time, `notification_rules.dart:23`) | core `notify/` | — | No repeat and no missed event across restarts | M |
| 5.2 | Headless PR and board check every 15 minutes, database safe across isolates | new entry, providers | 5.1, 1.3 | Notification arrives with app closed | M |
| 5.3 | Android channels, permission prompt, battery hint, tap to open | notifications | 5.2 | Works on Android 13+ | M |
| 5.4 | Sync-issue notifications and phone notifications screen | notifications | 5.3 | Failed queued change notifies once | S |

### Phase 6 — APK release (#16's goal is met here)
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 6.1 | Signed APK in the release workflow; key in Actions secrets | `release.yml`, `android/` | 1.6 | Release has `.deb` and `.apk` | M |
| 6.2 | New-version notice linking to the release | update | 6.1 | Shown when behind | S |
| 6.3 | Docs: install, Google setup, device checklist | `README.md`, `docs/` | 6.1 | Fresh phone set up from docs | S |
| 6.4 | Device check of the #16 goal flow | — | 1–5 | You confirm all five steps | S |

### Phase 7 — Deployments on the phone
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 7.1 | Runs list from synced pipeline projects | deployments | 4.3 | Same runs as desktop | M |
| 7.2 | Run detail, re-run, cancel with confirmation | deployments | 7.1 | State updates after action | M |

### Phase 8 — Agents and chats (desktop first)
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 8.1 | Relay models, command checks, relay key in vault | core `agents/`, `sync/` | 2.1 | Stale, expired, duplicate tests | M |
| 8.2 | Desktop publishes snapshot | agents `data/` | 8.1 | File updates as runs move | M |
| 8.3 | Desktop applies commands; allow-control switch; approve and remove phones | agents, settings | 8.2 | Unapproved phone changes nothing | M |
| 8.4 | Phone threads and run status | agents | 8.2, 3.1 | Desktop-offline state shown | M |
| 8.5 | Phone reply and gate approve or reject | agents | 8.3, 8.4 | Each command state visible | M |
| 8.6 | "Agent needs you" in the background check, from the plain header only | notify | 8.2, 5.2 | Notifies with no content | S |

## 8. Testing strategy
- Core unit tests: merge (edit/edit, edit/delete, duplicates, tombstone expiry), sealing, command checks, notification diff. Fake clocks, no real timers.
- Widget tests with `Capabilities.android` at 390×844 for every phone screen (`test/helpers/pump_app.dart` already takes both).
- Desktop widget tests stay green unchanged.
- Device checklist per phase: biometrics, background delivery, SSH keyboard, offline, rotation, process death.
- Two-desktop manual check of config sync before the phone depends on it.

## 9. Security, performance and ops
- Biometric-bound: vault key. Not biometric-bound, so background work can run: GitHub token, Google token, relay key.
- Lost phone: revoke GitHub and Google access, change the vault passphrase, remove the phone on desktop.
- SSH session logs stay off on the phone.
- Drive polling: about every 30 s while something is waiting, otherwise every 2–5 minutes.
- Agents relay and phone control each have an off switch; rollback is turning them off or installing the previous release.
- Signing key: keep an offline backup. Losing it means reinstalling the app.

### Things only you can do
1. Create the Android OAuth client in the existing Google Cloud project, with the debug and release certificate fingerprints.
2. Create the signing key and add it to the repository's Actions secrets.
3. Run the device checks on your phone.

## 10. Risks
| Risk | Impact | Likelihood | Mitigation |
|---|---|---|---|
| Phone cannot see the desktop's Drive files | Sync design fails | Medium | Spike 1.2 first |
| No Google token in the background | No agent alerts when closed | Medium | GitHub alerts only; agent alerts when open |
| Android delays or kills background work | Late notifications | High | Battery hint; show "last checked" |
| Phone approves something outdated | Wrong merge | Low | Version check, expiry, biometric |
| Two devices write the config file at once and an edit is silently undone (notes sync has the same pattern today) | Lost edit or host-key re-pin | Low | In 2.4, use a conditional Drive update if the API allows it; otherwise re-read after writing and merge again |
| Sync bug removes servers | Lost profiles | Low | Desktop-first rollout, tombstones, keep a local copy before first sync |
| SSH drops when you switch apps | Lost session | High | Reconnect button; server-side `tmux` via startup command |
| Scope grows | Long delivery | High | Release at Phase 6; 7 and 8 are separable |

## 11. Out of scope / suggestions
- Later: Play internal testing, instant push, starting runs from the phone, keeping SSH alive in the background, tablet layout.
- Desktop users may also want server sync between their own machines; Phase 2 delivers it.
