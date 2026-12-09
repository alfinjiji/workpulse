# WorkPulse runner host

Self-hosted GitHub Actions runners for the private repos, run on a runner host (the home server
first), not on the laptop that runs WorkPulse. Self-hosted runner minutes are not billed.

`wp-agent` (Dart, `packages/workpulse_runner_agent`) runs in a container and keeps **ephemeral**
runner slots per repo and class alive, as many as the host can take (see *Capacity*). Each slot is
a pair:

| container | image | what it is |
|---|---|---|
| `runner-<slotId>` | `workpulse-runner:22.04` (`runner.Dockerfile`) | the official actions runner, `config.sh --ephemeral`: takes exactly one job, then exits |
| `dind-<slotId>` | `docker:dind` (privileged) | the slot's own Docker daemon; jobs' `docker` commands go here |

When the runner exits, the agent removes both containers and their volumes, fetches a new
registration token, and starts a fresh pair. `slotId` = `<repoName>-<class>-<n>`, runner name =
`<namePrefix>-<slotId>`. Runners register with the labels
`self-hosted, linux, x64, workpulse, <class>` (GitHub adds the first three itself).

Isolation rules the agent enforces:

- Only the agent container mounts `/var/run/docker.sock`. Runner and dind containers get **no host
  bind mounts**, only per-slot named volumes.
- Everything the agent creates (containers, volumes, networks) is labelled `workpulse.agent=1` and
  `workpulse.slot=<slotId>`; it never lists or removes anything without that label.
- **Public repos are refused.** Before every runner start (and every minute while runners are up)
  the agent checks `GET /repos/{owner}/{repo}`; anything that is not `private` gets no runners, is
  listed under `refusedRepos` in `status.json`, and logged as `REFUSED`. Other repos keep working.

Files on the host:

| path | written by | |
|---|---|---|
| `~/.config/workpulse-agent/config.json` | you (WorkPulse later) | repos, classes, slot counts, capacity. Schema 2 (1 still loads), see `config.example.json` |
| `~/.local/state/workpulse-agent/status.json` | the agent, atomically, every ~5 s | runners and their state, capability, load, `gate`, `capacity`, `dispatch`, `classSlots`, `queuedJobs`, `overflow`, errors / `lastError` |
| `~/.local/state/workpulse-agent/state.json` | the agent | overflow: repos it flipped (with the previous values), counted hosted minutes, flip history. Survives restarts |
| `~/.config/workpulse-agent/github.token` | WorkPulse | the runner PAT (`0600`); preferred over `.env` |
| `infra/runners/.env` | you | `WP_RUNNER_PAT`. Git-ignored, must be `0600` |

## Managed from WorkPulse

Deployments → Hosts can do all of the setup below over SSH (the server profile's key, pinned host
key); the host keeps working while the laptop is off.

- **Install / Update agent**: WorkPulse uploads this directory and the agent's sources (shipped as
  app assets, ~130 KB; base images pinned by digest) to `~/.local/share/workpulse-agent/stack`,
  writes `config.json` and runs `make up` there **detached** (log: `~/.local/state/workpulse-agent/install.log`).
  Images build on the host. A stack set up by hand (compose project `workpulse-runners`) is
  adopted: same project, so its agent is replaced, not duplicated; its `.env` is copied over.
  "Update agent" shows when `status.json` → `agentVersion` is older than the app's.
- **Runner PAT**: stored in the WorkPulse vault (the host row keeps only the entry id) and written
  over SSH stdin to `~/.config/workpulse-agent/github.token` (0600, tmp + `mv`). The agent prefers
  it over `WP_RUNNER_PAT` and rereads it when it changes (rotation without a restart).
- **Config**: WorkPulse owns `configVersion`, `repos` and `draining`, keeps everything else of an
  existing `config.json` (hostId, namePrefix, capacity, dispatch …). Public repos, and repos whose
  visibility WorkPulse doesn't know, are refused before anything is written.
- **Drain** (`"draining": true`): no new runner registers, idle ones are deregistered, busy ones
  finish and aren't replaced; `status.json` → `draining`. **Disable** = drain + WorkPulse stops
  reading the host. **Remove** runs `docker compose -p workpulse-runners down --timeout 120`
  (the agent deregisters its runners on SIGTERM), sweeps labelled leftovers, deletes
  `github.token` and the uploaded stack (config and state stay).

## Setup on the home server

Needs Docker Engine with the compose plugin, `make`, and this repo checked out. Your user must be
in the `docker` group. Run everything **on the host** (e.g. `ssh home`, then `cd
workpulse/infra/runners`).

1. **Create the PAT** (GitHub → Settings → Developer settings → Fine-grained tokens):
   - Resource owner: you. Repository access: **Only select repositories** → the private repos from
     `config.json`. Never a public repo.
   - Repository permissions: **Administration: Read and write** (runner registration tokens, list
     and delete runners), **Variables: Read and write** (overflow flips `RUNS_ON` /
     `RUNS_ON_DEPLOY` and writes `WP_OVERFLOW_OWNER`), **Actions: Read** (queued runs and jobs),
     **Metadata: Read** (added automatically).
   - Account permissions (only for overflow): **Plan: Read** (billing usage, see *Overflow*).
   - Expiry: as short as you can live with; see *PAT rotation*.
2. `make init` creates `~/.config/workpulse-agent/config.json` from `config.example.json` and
   `.env` (mode `0600`) from `.env.example`.
3. Put the PAT in `.env` (`WP_RUNNER_PAT=github_pat_...`). Use an editor, not `echo`, so it does
   not end up in your shell history.
4. Edit `config.json`:
   ```json
   {
     "version": 2,
     "configVersion": 1,
     "hostId": "home",
     "hostName": "Home server",
     "runnerImage": "workpulse-runner:22.04",
     "namePrefix": "wp-home",
     "capacity": { "slotsMode": "auto" },
     "repos": [
       { "repo": "alfinjiji/nestofar-be", "slots": { "wp-ci": 1, "wp-deploy": 1 } }
     ]
   }
   ```
   - `version` is `2` (`1` still loads: fixed slots, no gate, no limits, see *Capacity*). Bump
     `configVersion` on every edit; the agent reloads the file when it changes (no restart needed)
     and echoes the applied value as `appliedConfigVersion`.
   - Classes must match `^wp-[a-z0-9-]+$`, at most 16 slots per class and repo. Each slot is a
     privileged Docker daemon plus a runner. The `repos[].slots` numbers are the most each repo and
     class may get; `capacity` decides how many of them run at once on this host.
   - Runner names must stay ≤ 64 characters (keep `namePrefix` short).
5. `make smoke` (optional, no GitHub involved): builds the images, starts one dind + runner pair,
   runs `docker run hello-world` and a `_ping` on `/var/run/docker.sock` as the runner user, checks
   TLS on tcp/2376, sudo and the shared work dir, verifies there are no host mounts, cleans up.
6. `make up`: builds `workpulse-runner:22.04` and `workpulse-agent:local`, starts the agent.
   The first runner image build downloads a few hundred MB.

## Capacity

Protects the host from overload: it runs only as many jobs as its hardware and current load allow;
the rest wait in GitHub's queue (a job only starts when one of our runners is registered and idle).

`wp_agent --probe` (or `make probe`, which runs it in the agent image like the real agent) prints
what the agent sees as JSON: `cpus` (`/proc/cpuinfo`), `memoryMb` (`MemTotal`), `arch`, the Docker
data root and its free space, the live load, the slot count the rules give and the per-job limits.
Compare with `nproc`, `free -g` and `df -h /var/lib/docker`.

The `capacity` block of a schema 2 `config.json` (every key optional; missing keys take these
defaults, unknown keys are ignored):

| key | default | meaning |
|---|---|---|
| `slotsMode` | `fixed` | `fixed`: every configured slot (or `slots`). `auto`: from the hardware, see below |
| `slots` | none | with `fixed`: host-wide number of jobs at once (overrides the hardware) |
| `cpuPerJob` / `ramPerJobGb` | `2` / `4` | per-job budget; also the `--cpus` / `--memory` of **each** of a job's runner and dind containers |
| `reserveCpu` / `reserveRamGb` | `1` / `2` | kept for the host itself |
| `loadFactor` | `0.8` | gate closes while load avg (1 min) ≥ `loadFactor × cores` |
| `maxMemoryUsedPercent` | `85` | gate closes while used RAM (total − available) ≥ this |
| `minDiskFreeGb` | `15` | gate closes while free space on the Docker data root ≤ this |

`auto`: `slots = max(1, floor(min((cores − reserveCpu) ÷ cpuPerJob, (ramGb − reserveRamGb) ÷
ramPerJobGb)))`, GiB like `free -g`. An 8-core / 32 GB host gets 3, a 16-core / 64 GB host 7. The
slots go round-robin: the first slot of every repo and class (config order), then every second
one, and so on. Lowering the limit removes idle runners above it (deregistered); busy ones finish
their job first.

**Live-load gate**: checked every tick (5 s; disk every 60 s). While it is closed no new runner
registers: finished runners are not replaced, waiting slots show `stopped`, running jobs carry on.
`status.json` → `gate` has the reason (e.g. `load 7.10 >= 6.40 (0.80 x 8 cores)`), the log has one
line when it closes and one when it opens again. When disk is the problem, the agent first prunes
what finished slots left behind (containers, networks and volumes labelled `workpulse.agent=1` of
every slot without a running pair: dind data including its images, work dirs, tool caches),
measures again and only then reopens.

Opt-in: schema 1 files keep the #40 behaviour exactly (every configured slot, no gate, no container
limits). A schema 2 file applies the gate and the limits in both modes; `slotsMode` stays `fixed`
until you set `auto`.

How the numbers are measured, from inside the agent container:

- **CPU, RAM, load**: `/proc/cpuinfo`, `/proc/meminfo` and `/proc/loadavg` are not namespaced, so
  they are the host kernel's values (there is no lxcfs). Cgroup limits on the agent container do
  not show up there, which is what we want: the host is what gets overloaded.
- **Disk**: the agent can't stat host paths (it only has the Docker socket). It runs `df -Pk /` in
  a throwaway container (`docker:dind` image, already pulled for the slots; `--rm`, `--network
  none`, no mounts at all, labelled `workpulse.agent=1` / `workpulse.role=probe`). On the overlay2
  / overlayfs storage drivers a container's root filesystem reports the filesystem holding the
  data root (`docker info` → `DockerRootDir`), so this is the data root's free space without a host
  mount. `docker system df` was not used: it shows what Docker uses, not what is free. On
  btrfs / zfs / devicemapper the number is the container snapshot's; set `minDiskFreeGb` to `0`
  there if it is meaningless. If the probe fails the error is reported once and the gate ignores
  disk until it works again.

## Priority dispatch

GitHub Actions can't reorder its queue, but a job only starts when a runner with its labels is
registered in its repo. With `"dispatch": "priority"` (schema 2) the agent stops keeping every
slot alive and instead registers **one ephemeral runner per queued job**, choosing which job
across the host's repos goes next. Deploys go first and always have a slot kept for them. Inside
one repo GitHub still decides which of its queued jobs with those labels takes the runner (strict
order inside a repo is not possible).

It is opt-in per host: without `dispatch` (or with `"simple"`) and for schema 1 files the agent
behaves exactly as described above.

**Classes**, highest priority first (the default order):

| class | which jobs | runner label |
|---|---|---|
| `prod-deploy` | a `wp-deploy` job whose run title (`run-name`), job name or workflow name contains the word `prod` / `production` | `wp-deploy` |
| `staging-deploy` | every other `wp-deploy` job (an unknown environment counts as staging) | `wp-deploy` |
| `ci-main` | `push` to the default branch, or of a version tag (`v1.2.3`, `1.2`) | `wp-ci` |
| `ci-pr` | `pull_request`, `pull_request_target`, `merge_group`, `push` to any other branch | `wp-ci` |
| `other` | `schedule`, `workflow_dispatch` and everything else | `wp-ci` |

Workflows choose a runner by their `runs-on` labels: CI jobs use the `RUNS_ON` repo variable
(`["self-hosted","workpulse","wp-ci"]`), deploys `RUNS_ON_DEPLOY`
(`["self-hosted","workpulse","wp-deploy"]`), see `docs/pipelines/`. Jobs without a class label
(e.g. `[self-hosted, workpulse]`) get a `wp-ci` runner and a class by their event. The agent only
looks at queued jobs whose labels are all in `self-hosted, linux, x64, workpulse, <class label>`;
anything else (GitHub-hosted images, other self-hosted pools) is not ours.

Why the environment comes from names: the REST API has no `environment` on a job and no `inputs`
on a run (checked against GitHub's OpenAPI description: a job has `labels`, `name`, `created_at`,
...; a run `event`, `head_branch`, `display_title`, ...). The deploy template therefore sets
`run-name: Deploy ${{ inputs.environment }} (...)` and the job `name: deploy ${{
inputs.environment }}`. Keep both in your `deploy.yml`, or prod deploys are treated as staging.

**Config** (all optional, these are the defaults):

```json
{
  "dispatch": "priority",
  "queue": {
    "order": ["prod-deploy", "staging-deploy", "ci-main", "ci-pr", "other"],
    "reserved": { "staging-deploy": 1 },
    "limits": {},
    "idleTimeoutSeconds": 120
  },
  "repos": [
    { "repo": "alfinjiji/nestofar-be", "slots": { "wp-ci": 3, "wp-deploy": 1 }, "maxParallel": 2 }
  ]
}
```

- `order`: classes not listed keep their default order after the listed ones.
- `reserved`: slots kept free for a class. A reservation can also be used by every class above
  it, so the default (one `staging-deploy` slot) is one slot for any deploy: CI never takes the
  host's last free slot. Reservations never take every slot: on a host with N slots at most N − 1
  are reserved (higher classes first), so a 1-slot host has none.
- `limits`: most runners of a class at once, e.g. `{"other": 1}`.
- `repos[].slots`: which labels a repo is served with and at most how many runners of each
  (a repo without `wp-deploy` gets no deploy runners). `repos[].maxParallel`: most runners of the
  repo at once (default: no limit beyond its slots).
- The host's total is `capacity` as above (`slots` / `auto`); without a limit it is the sum of all
  `repos[].slots`. The live-load gate still applies: while it is closed nothing registers.

**Dispatch loop** (every tick, 5 s):

1. For every allowed repo (configured, private): `GET /repos/{o}/{r}/actions/runs?status=queued`
   and `?status=in_progress` (a run whose first job started is `in_progress` while its other jobs
   still queue), both with `If-None-Match`. Jobs (`GET .../runs/{id}/jobs`) are listed only for
   runs that are new or changed in a listing GitHub answered with 200, and again (conditionally)
   while a run still has queued jobs.
2. Sort the queued jobs by class, then round-robin across repos (every repo's oldest job of the
   class, then every repo's second oldest ...), then age. Every runner of ours that is not busy
   yet covers one queued job of its repo and label, so a job is never registered for twice.
3. For every other job, in that order: register one runner for its repo with its class label if
   the host has a free slot that isn't reserved for a higher class, the repo's label slots and
   `maxParallel` and the class limit allow it. A blocked job doesn't hold up lower ones that fit.
4. When the runner has done its one job it exits and is removed; it is **not** replaced. A
   runner that hasn't been busy for `idleTimeoutSeconds` (the job was cancelled, or another
   runner or host took it) is deregistered and removed (checked against GitHub once more first).

The scheduler is pure Dart in core (`planDispatch` in
`packages/workpulse_core/lib/src/pipelines/queue.dart`), so the app can preview it.

**Several hosts** serving the same repos: each starts its 5 s cycle at a host-specific offset
(from `hostId`), so they rarely register for the same job at once. When they do, GitHub gives the
job to one runner; the other sits idle and the idle timeout removes it.

**API budget.** A PAT has 5000 requests per hour; a conditional request answered with 304 Not
Modified does not count. Per allowed repo the agent makes:

| request | how often | counts |
|---|---|---|
| runs `queued` + `in_progress` | 2 per tick = 1440/h | only when the listing changed (200) |
| jobs of a run | when its run changed, or while it has queued jobs | only when the jobs changed (200) |
| `GET /repos/{o}/{r}` (visibility, default branch) | 1/min = 60/h | yes |
| runner list | every 15 s while the repo has runners = 240/h | yes |
| registration token + repo check | per registered runner | yes |

A quiet repo costs ~60 requests/h, a busy one a few hundred (two runs listings and a jobs listing
per state change of a job). On a rate-limit answer (403 with `x-ratelimit-remaining: 0`, or 429)
the agent stops calling the queue endpoints until `retry-after` / `x-ratelimit-reset`, keeps the
last known queue and reports the error.

**status.json** gets, with priority dispatch (`schemaVersion` stays `1`; every field is
optional for readers):

- `dispatch`: `"simple"` or `"priority"`.
- `classSlots[]`: per class `used` (runners registered for it), `free` (how many more it could get
  right now), `reserved`, `limit`, `queued`.
- `queuedJobs[]`: `repo`, `runId`, `jobId`, `name`, `class` (runner label), `priority` (class),
  `queuedAt`, `waitSeconds`, `dispatched` (a runner is registered / starting for it) and `reason`
  while it waits (`no free slot`, `last free slot(s) reserved for higher classes`, `gate closed`,
  `repo maxParallel 2 reached` ...).
- `runners[]`: also `priorityClass`, `job` (`id`, `runId`, `name`: the job it was registered for;
  GitHub may hand it another queued job of the same repo and label) and `startedAt`.
- `lastError`: the latest error (also in `errors`).

Everything is updated in the tick that changes it.

## Overflow to GitHub-hosted runners

When no host can take a repo's jobs, the agent can send its **new** jobs to GitHub-hosted
runners, as long as enough hosted minutes are left this month. It does this by changing the
repo's `RUNS_ON` / `RUNS_ON_DEPLOY` variables (see `docs/pipelines/`), so it works while the
laptop is off. Off for every repo unless configured (schema 2):

```json
{
  "overflow": { "monthlyMinutes": 2000, "billingAccount": "alfinjiji" },
  "repos": [
    {
      "repo": "alfinjiji/nestofar-be",
      "slots": { "wp-ci": 1, "wp-deploy": 1 },
      "overflow": {
        "mode": "no-host-online",
        "waitMinutes": 10,
        "minutesReserve": 500,
        "image": "ubuntu-24.04",
        "deployImage": "ubuntu-22.04"
      }
    }
  ]
}
```

| key | default | meaning |
|---|---|---|
| `repos[].overflow.mode` | `off` | `off`; `no-host-online`: this host hasn't been able to take the repo's jobs for `waitMinutes` and no other host's runner is online for it; `wait` (wait-over-N-min): the oldest queued job a WorkPulse runner could take has waited `waitMinutes` (also when the hosts are just busy) |
| `repos[].overflow.waitMinutes` | `10` | the N above |
| `repos[].overflow.minutesReserve` | `500` | never flip while this many hosted minutes or fewer are left; a flipped repo is restored when the minutes drop to it |
| `repos[].overflow.image` / `deployImage` | `ubuntu-24.04` / `ubuntu-22.04` | what `RUNS_ON` / `RUNS_ON_DEPLOY` are set to (release jobs build on 22.04) |
| `overflow.monthlyMinutes` | `2000` | hosted minutes per month: the plan's included minutes (Free 2000, Pro 3000) or a lower budget of your own |
| `overflow.billingAccount` | repo owner | the user whose usage is read |

"Can't take the repo's jobs" (offline) means: the live-load gate is closed, Docker is not
reachable, the repo is refused, or every slot of the repo is failing. A busy host is online; use
`wait` for that.

**Flip.** All conditions held: the agent claims the repo (below), reads `RUNS_ON` and
`RUNS_ON_DEPLOY`, stores their self-hosted values (in `WP_OVERFLOW_OWNER` and `state.json`),
then sets them to `"ubuntu-24.04"` / `"ubuntu-22.04"` (`PATCH
/repos/{o}/{r}/actions/variables/{name}`). Only variables that hold self-hosted labels are
changed: if `RUNS_ON` is unset the repo already runs GitHub-hosted (or isn't onboarded) and
nothing happens (`reason` says so; checked again after 15 min). Public repos never flip.
Jobs that were queued before the flip keep their self-hosted labels and stay queued (GitHub
resolves `runs-on` when a run starts); WorkPulse's "Re-run on GitHub-hosted" (#48) is for those.

**Restore.** Once this host is online with a free slot and no job of the repo is queued for
WorkPulse runners, for 2 minutes in a row (no flapping), it puts back exactly the values it
stored and deletes `WP_OVERFLOW_OWNER`. Also when the minutes reach the reserve, when overflow
is turned off for the repo, or the repo is removed from the config. A variable somebody changed
in the meantime is left alone (logged, noted in the flip record). `make down` while a repo is
flipped leaves it on GitHub-hosted (jobs keep running there); the next start reads the lease
and `state.json` and restores it when the conditions hold.

**Minutes.** `GET /users/{account}/settings/billing/usage?year=&month=` (GitHub's enhanced
billing platform; the PAT needs the account permission **Plan: Read**), at most every 15
minutes and only while some repo has overflow on. Used = the `quantity` of every `actions`
item measured in minutes, all repos of the account, every OS counted 1:1 (on the safe side for
Linux-only use). Remaining = `monthlyMinutes` − used. When the endpoint is unavailable (no
permission, an account on the old billing platform, an error) the agent counts instead: every
finished GitHub-hosted job of the overflow repos, each rounded up to the minute like GitHub
does, per calendar month (UTC), kept in `state.json`. Unknown minutes never flip.

**Several hosts.** Hosts don't talk to each other; they coordinate through the repo variable
`WP_OVERFLOW_OWNER` = `{"host", "at", "state", "prev", "set"}`:

1. Before flipping, a host reads it. A fresh lease of another host: it only observes (`state:
   observing`, re-read every 5 min). Free, expired, or a fresh *claim* of a host with a higher
   id: it writes its own claim.
2. It waits 20 s (longer than a tick, so a racing host has written by then) and reads the
   variable again. Only if it still holds its own claim does it flip. A lower host id may
   overwrite a higher one's claim, so of racing hosts the lowest id wins.
3. The owner renews `at` every 10 min while flipped. A flipped lease older than 30 min (the owner
   died) is taken over by the next host that sees GitHub-hosted jobs in the repo or wants to
   flip itself; that host restores `prev` when its own conditions say so.

Limitation: overflow needs **at least one agent running**. If every host is off, nobody flips;
the laptop-side fallback is WorkPulse's "Re-run on GitHub-hosted" (#48). With `dispatch:
priority`, an idle healthy host has no registered runners, so another host in `no-host-online`
can't see it; use `wait` there, or `no-host-online` on one host only.

**API budget.** Variables are only read or written when a decision changes: one lease read per
repo at start, ~5 calls per flip, ~5 per restore, plus a renewal (read + write) every 10 min
while flipped and a lease read every 5 min while another host owns the repo. Billing: 4/h. In
`simple` dispatch the queue of overflow repos is polled like priority dispatch does (ETags,
unchanged = free), and while the host is offline the runner list once a minute (other hosts).

**status.json** → `overflow` (null when no repo has overflow on):

- `monthlyMinutes`, `countedMinutes`, `hostedMinutes[]`: per account `used`, `remaining`,
  `source` (`billing` / `counted`), `checkedAt`, `error`.
- `repos[]`: `repo`, the settings, `state` (`self-hosted`, `claiming`, `hosted`, `observing`),
  `since`, `reason` (e.g. `no host online for 4m; overflow after 10m`, `no host online for
  31m, but only 400 hosted minutes left (reserve 500)`), `owner`, `minutesRemaining`, and while
  hosted `previous` / `hostedValues`.
- `flips[]` (last 20; `state.json` keeps 50): `at`, `repo`, `host`, `action` (`flip`, `restore`,
  `adopt`), `reason`, `variables` (`from` / `to` per variable).

The decision is pure Dart in core (`decideOverflow`, lease rules in
`packages/workpulse_core/lib/src/pipelines/overflow.dart`), so the app can preview it.

## Make targets

| target | does |
|---|---|
| `make init` | create `config.json` and `.env` from the examples if missing |
| `make up` | check `.env` (exists, `0600`, has a PAT) and `config.json`, build both images, `docker compose up -d` |
| `make status` | pretty-print `status.json` (`jq` if installed, else `cat`) |
| `make logs` | follow the agent's log |
| `make smoke` | the local wiring test above, plus the default per-job `--cpus` / `--memory` on both containers |
| `make probe` | print the capability probe and capacity numbers as JSON (see *Capacity*) |
| `make down` | stop the agent. On SIGTERM it removes every runner + dind and **deregisters the runners from GitHub** (`stop_grace_period: 2m`), then a sweep removes any labelled leftovers. Tool caches are kept |
| `make clean` | `make down` plus remove all `workpulse.agent=1` volumes, including the tool caches |

## Verifying the acceptance criteria on the host

1. `make up`, wait ~30 s, then `make status`: every runner `idle`. On GitHub → repo → Settings →
   Actions → Runners they show as **Idle** with `self-hosted, Linux, X64, workpulse, wp-ci`.
2. Test job via dind: in a test branch of a configured repo add
   ```yaml
   on: workflow_dispatch
   jobs:
     hello:
       runs-on: [self-hosted, workpulse, wp-ci]
       steps:
         - run: docker run --rm hello-world
         - run: curl -fsS --unix-socket /var/run/docker.sock http://localhost/_ping
   ```
   and run it. Afterwards `make logs` shows `runner exited after its job; recycling` and a new
   `started runner-...`; `docker ps --filter label=workpulse.agent=1` shows fresh containers;
   the runner is Idle again on GitHub; `jobsCompleted` went up in `make status`.
3. Public repo: add a public repo to `config.json` (bump `configVersion`). `make logs` shows
   `REFUSED owner/repo: public repository: ...`, `make status` lists it under `refusedRepos`, no
   containers start for it, the other runners keep working. Remove it again afterwards.
4. No host mounts:
   ```sh
   for c in $(docker ps --filter label=workpulse.agent=1 --format '{{.Names}}'); do
     echo "$c $(docker inspect --format '{{json .Mounts}}' "$c")"
   done
   ```
   Every entry is `"Type":"volume"`; there is no `"Type":"bind"`.
5. `make down`: the runners disappear from GitHub's runner list, `docker ps -a --filter
   label=workpulse.agent=1` is empty, `make status` shows every runner `stopped`.
6. Existing CI is unaffected: no workflow uses these labels yet.
7. Capacity (schema 2 config with `"capacity": {"slotsMode": "auto"}`):
   - `make probe`: `cpus`, `memoryGb` and `disk.freeGb` match `nproc`, `free -g` and
     `df -h /var/lib/docker`; `capacity.slotLimit` is the formula's result.
   - `make status`: at most `capacity.slotLimit` runners are not `stopped`.
   - Limits: `docker inspect --format '{{.Name}} {{.HostConfig.NanoCpus}} {{.HostConfig.Memory}}'
     $(docker ps -q --filter label=workpulse.agent=1)` shows `2000000000 4294967296` (2 CPUs,
     4 GiB) for every runner and dind container.
   - Gate: load the host (`stress-ng --cpu $(nproc) --timeout 5m`, or `for i in $(seq $(nproc));
     do timeout 300 sh -c 'while :; do :; done' & done`). Within a minute `make status` shows
     `gate: "load ... >= ..."` and `make logs` `gate closed`. Run a job: when it finishes, no new
     runner registers (the slot shows `stopped`, the runner disappears from GitHub's list). Stop
     the load: about a minute later `gate open again` and a fresh runner registers.

8. Priority dispatch: a host with 3 slots (`"capacity": {"slotsMode": "fixed", "slots": 3}`),
   `"dispatch": "priority"`, two private repos with `RUNS_ON` / `RUNS_ON_DEPLOY` set, both with
   `"slots": {"wp-ci": 3, "wp-deploy": 1}`, and the deploy template with its `run-name`.
   - `make status`: `dispatch: "priority"`, no runners up, `classSlots` shows `staging-deploy`
     with `reserved: 1`, `ci-pr` with `free: 2`.
   - Start 3 PR builds (open three PRs, or push three feature branches). Within ~10 s two get
     runners (`make logs`: `dispatch: ... for ci-pr job ...`), the third waits: `make status` →
     `queuedJobs[]` has it with `reason: "last free slot(s) reserved for higher classes"`.
   - `gh workflow run deploy.yml -R <repo> -f environment=staging`: the deploy starts on the
     third slot right away (`for staging-deploy job`), ahead of the waiting PR build that was
     queued before it. The PR build starts when one of the first two finishes.
   - Cancel a queued job while its runner is still starting: about 2 minutes later `make logs`
     shows `idle for 120s without a job; removing it` and the runner is gone from GitHub's list.
   - `gh api rate_limit -q .resources.core` before and after a quiet hour: the agent uses about
     60 requests/h per repo plus 240/h per repo while runners are up.

9. Overflow: one repo with `RUNS_ON` / `RUNS_ON_DEPLOY` set and `"overflow": {"mode":
   "no-host-online", "waitMinutes": 5}`, PAT with Variables write (and Plan read).
   - `make status`: `overflow.hostedMinutes[0].source` is `billing` with `used` close to
     GitHub → Settings → Billing → Usage (Actions minutes this month). `counted` plus an
     `error` means the PAT lacks Plan: Read or the account isn't on enhanced billing.
   - Take the host offline for the agent: close the gate (e.g. `"loadFactor": 0.01` in
     `capacity`, bump `configVersion`). Stopping the agent won't do: then nobody flips.
     About 5 min later `make logs` shows `overflow: claimed ...` and 20 s later
     `... -> GitHub-hosted`; `gh variable list -R <repo>` shows `RUNS_ON "ubuntu-24.04"`,
     `RUNS_ON_DEPLOY "ubuntu-22.04"` and `WP_OVERFLOW_OWNER`. Push a commit: the run starts on a
     GitHub-hosted runner.
   - Undo the gate change: once the queue is empty for 2 minutes, `make logs` shows `-> self-hosted
     again` and `gh variable list` the exact previous values, no `WP_OVERFLOW_OWNER`.
     `make status` → `overflow.flips` has both.
   - Reserve: set `minutesReserve` above what's left: no flip, `overflow.repos[0].reason` ends
     with `only N hosted minutes left (reserve M)`.

## Start on boot

`compose.yml` uses `restart: unless-stopped`, so the agent comes back after a reboot as long as the
Docker service starts on boot:

```sh
sudo systemctl enable --now docker
```

(`make down` stops it for good until the next `make up`.) On start the agent removes leftover
runner/dind containers of the previous run and deregisters their names before starting fresh
ones. If you prefer systemd to own it, a unit like this works too (adjust the path and user):

```ini
# /etc/systemd/system/workpulse-runners.service
[Unit]
Description=WorkPulse runner host (wp-agent)
Requires=docker.service
After=docker.service network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=alfin
WorkingDirectory=/home/alfin/workpulse/infra/runners
ExecStart=/usr/bin/make up
ExecStop=/usr/bin/make down
TimeoutStopSec=180

[Install]
WantedBy=multi-user.target
```

## Cleanup

- `make down` — stop everything, deregister runners, keep the tool caches.
- `make clean` — also delete the tool-cache volumes.
- Remove the images: `docker rmi workpulse-runner:22.04 workpulse-agent:local`.
- If the agent was killed hard (no deregistration), leftover offline runners can be removed in
  GitHub → Settings → Actions → Runners; the next `make up` also deletes runners with the
  configured names, and `--replace` takes over a stale name anyway.

## PAT rotation

1. Create the new fine-grained PAT (same repos and permissions).
2. Put it in `.env`, then `make down && make up` (compose only reads `.env` on start).
3. Revoke the old PAT on GitHub.

Running jobs are unaffected by the PAT (they use their own job token), but `make down` cancels jobs
in progress; rotate when the runners are idle. A revoked or expired PAT shows as
`401 Bad credentials` errors in `make status`; the slots retry with backoff (5 s doubling to 5 min).

## Hosted-image differences

The runner image aims at parity with GitHub's `ubuntu-22.04` image for what our workflows use, but
it is not the same image:

- **sudo / apt work**: the job runs as `runner` (uid 1001) with passwordless sudo, so steps like
  `sudo apt-get install -y openssh-server` work. Preinstalled: git, curl, jq, unzip/zip/xz, python3,
  build-essential, clang, cmake, ninja, pkg-config, GTK 3 / libsecret / X11 / Xi headers, docker
  CLI + buildx + compose, gh, openssh-client. Anything else, install in the workflow.
- **Docker is a per-slot dind**: `/var/run/docker.sock` in the runner is the slot's own dind daemon
  (via a socket in a named volume), so both the `docker` CLI and clients hard-wired to that socket
  work. The daemon is also reachable over TLS at `tcp://$WP_DIND_HOST:2376` with the client certs
  in `/certs/client`. Its images and containers are wiped with the slot after every job (no image
  cache between jobs).
- **Published ports live on the dind container, not on localhost.** `docker run -p 8080:80` makes
  the port reachable at `$WP_DIND_HOST:8080` (hostname `dind-<slotId>`), not at `localhost:8080`
  inside the runner. Tests that connect to `localhost:<published port>` need to use
  `${WP_DIND_HOST:-localhost}` instead.
- **Bind mounts from jobs**: only `/home/runner/_work` (the checkout) is shared with dind at the
  same path, so `docker run -v "$PWD:/src" ...` works from the workspace. Other runner paths
  (e.g. `/tmp`) do not exist inside dind. Job-level `container:` and service containers are not
  supported yet (the runner's externals are not shared with dind).
- **Tool cache per slot**: `RUNNER_TOOL_CACHE=/opt/hostedtoolcache` is a named volume per slot
  (`wp-toolcache-<slotId>`, labelled `workpulse.kind=cache`) that survives recycling and `make
  down`, so e.g. the Flutter SDK is downloaded once per slot, not per job. It starts empty (no
  preinstalled toolchains) and costs ~1–2 GB of disk per slot; `make clean` removes it. Jobs of
  the same slot (same repo) share it.
- **Runner version** is pinned in `runner.Dockerfile` (`RUNNER_VERSION` + sha256) and started with
  `--disableupdate`. GitHub rejects runners that fall too far behind, so bump it and `make up`
  every few months (or when registration starts failing with a version error).
- **Load numbers** in `status.json` come from `/proc/loadavg` and `/proc/meminfo` as seen from
  the agent container. Those files are not namespaced, so they are the host's values; `cpus` is
  the host's logical CPUs from `/proc/cpuinfo` (see *Capacity*).
- **CPU and memory limits** (schema 2): every runner and dind container is capped at the per-job
  budget (default 2 CPUs and 4 GiB each). A job that needs more (e.g. a big Flutter build) is
  slower or OOM-killed; raise `cpuPerJob` / `ramPerJobGb`, which also lowers `auto` slots.

## Security notes

- Never add a public repo. The agent refuses them, but the PAT should not even have access to one:
  a fork PR on a public repo could run arbitrary code on this host.
- dind runs `--privileged`: a job can effectively become root on the host. That is acceptable
  only because every repo is private and its contributors are trusted.
- The PAT stays in `.env` (`0600`) and the agent's environment; the agent masks it and every
  registration token in its log. Registration tokens reach the runner container through its
  environment, not the command line, and are single-use and short-lived.
- The agent itself has the Docker socket, i.e. root on the host. It only touches resources
  labelled `workpulse.agent=1`.
