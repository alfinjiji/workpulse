# CI jobs on the runner host pool: `runs-on` from a repo variable

Every CI job picks its runner from a repo variable, falling back to the
GitHub-hosted image it uses today:

```yaml
jobs:
  check:
    runs-on: ${{ fromJSON(vars.RUNS_ON || '"ubuntu-24.04"') }}
```

Replace `ubuntu-24.04` with the job's current image (for example
`ubuntu-22.04`). The fallback is a JSON string, hence the inner double quotes:
`fromJSON` turns the variable into a label array, or the fallback into a plain
string.

## Variables

| Variable | Used by | Recommended value |
| --- | --- | --- |
| `RUNS_ON` | CI jobs | `["self-hosted","workpulse","wp-ci"]` |
| `RUNS_ON_DEPLOY` | `deploy.yml` (and release/package jobs) | `["self-hosted","workpulse","wp-deploy"]` |

The `wp-ci` and `wp-deploy` class labels let the host agent run deploys ahead of
CI. Each runner registers with `self-hosted, linux, x64, workpulse, <class>`
(see `infra/runners/README.md`).

## Switch and roll back

```bash
# Move a repo onto the pool
gh variable set RUNS_ON        -R alfinjiji/<repo> -b '["self-hosted","workpulse","wp-ci"]'
gh variable set RUNS_ON_DEPLOY -R alfinjiji/<repo> -b '["self-hosted","workpulse","wp-deploy"]'

# Back to GitHub-hosted
gh variable delete RUNS_ON        -R alfinjiji/<repo>
gh variable delete RUNS_ON_DEPLOY -R alfinjiji/<repo>
```

With the variables unset the jobs behave exactly as before.

## Overflow to GitHub-hosted

With `overflow` on for the repo in a runner host's `config.json`, the host agent
itself sets `RUNS_ON` to `"ubuntu-24.04"` and `RUNS_ON_DEPLOY` to `"ubuntu-22.04"`
(JSON strings) while no host can take the repo's jobs, and puts the exact previous
values back afterwards. It records who flipped in a `WP_OVERFLOW_OWNER` variable;
don't edit that one. See *Overflow* in `infra/runners/README.md`.

## Public repositories

Never set these variables on a public repo. A pull request from a fork could
then run arbitrary code on the runner host. The host agent refuses public repos
for the same reason. Public repos have free GitHub-hosted minutes anyway.

## Hosted-image assumptions to check

Self-hosted runners use `infra/runners/runner.Dockerfile` (Ubuntu 22.04,
passwordless sudo, Docker through a per-slot `docker:dind`). Steps that rely on
something preinstalled on GitHub's images (a language toolchain, `jq`, a local
service) must install it themselves, as `apt-get install` steps already do.
`docker` commands talk to the slot's dind daemon, so published ports are on the
dind container, not `localhost`.
