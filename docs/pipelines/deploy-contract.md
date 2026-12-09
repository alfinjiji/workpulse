# Deploy contract

Every repo that WorkPulse deploys has **one deploy entry point**, a single
command such as `make deploy ENV=<env>`. Three things can call it, and all three
run the same command:

| Trigger | Where it runs | Secrets from |
| --- | --- | --- |
| `deploy.yml` dispatched with `RUNS_ON_DEPLOY` set | a `wp-deploy` runner on a runner host | the GitHub Environment |
| `deploy.yml` dispatched with `RUNS_ON_DEPLOY` unset (rollback) | GitHub-hosted `ubuntu-24.04` | the GitHub Environment |
| `deploy.yml` dispatched while the runner agent overflows the repo (`RUNS_ON_DEPLOY` = `"ubuntu-22.04"`) | GitHub-hosted `ubuntu-22.04` | the GitHub Environment |
| WorkPulse laptop fallback | the laptop running WorkPulse | WorkPulse vault bindings |

A deploy through GitHub uses a GitHub Environment, so GitHub records it as a
Deployment. WorkPulse reads those back.

## What a repo adds

1. **A deploy script** reachable by one command, run from the repo root. It reads
   the environment name from `DEPLOY_ENV` (`staging` or `prod`) and the ref
   from `DEPLOY_REF`, and gets everything else from environment variables.
   It must not prompt, and must exit non-zero on failure.
2. **`.workpulse/deploy.yml`**: the recipe. Copy
   [`templates/workpulse-deploy.yml`](templates/workpulse-deploy.yml). Validate
   it against [`deploy-recipe.schema.json`](deploy-recipe.schema.json):
   - `version: 1`
   - `command`: the deploy command
   - `environments`: a subset of `staging`, `prod`
   - `env`: the **names** of the variables the command needs (never values)
3. **`.github/workflows/deploy.yml`**: copy
   [`templates/deploy.yml`](templates/deploy.yml). Make its Deploy step
   run the same `command`, and map each name in `env` from `secrets.<NAME>`.
4. **GitHub Environments** `staging` and `prod` (Settings → Environments), each
   holding the secrets named in `env`. Add protection rules (such as required
   reviewers on `prod`) as needed.
5. **CI jobs** use `runs-on` from a variable, as described in
   [`templates/ci-runs-on.md`](templates/ci-runs-on.md).

## Rules

- **Environments** are `staging` and `prod`. They match WorkPulse's vault
  environments (`VaultEnv` in
  `packages/workpulse_core/lib/src/models/vault.dart`). WorkPulse never deploys
  `dev`.
- **Variable names** match `^[A-Z_][A-Z0-9_]*$`. Use the same name for the
  GitHub secret, the `env` entry and the vault binding.
- **Secrets** never appear in the recipe, the workflow file or logs. On GitHub
  they come from the Environment's secrets. On the laptop, WorkPulse injects
  the vault entries bound to each name for the chosen environment.
- **One deploy at a time per environment.** The template sets
  job-level `concurrency: deploy-<environment>` and does not cancel a running
  deploy. It also has `workflow_call`, so a push-to-main job can reuse it
  (`uses: ./.github/workflows/deploy.yml`, `secrets: inherit`) instead of
  keeping a second deploy path.
- **Runner placement**: `runs-on: ${{ fromJSON(vars.RUNS_ON_DEPLOY || '"ubuntu-24.04"') }}`.
  With `RUNS_ON_DEPLOY` set to `["self-hosted","workpulse","wp-deploy"]` the
  job goes to a runner host, where `wp-deploy` runs ahead of `wp-ci` (with
  `dispatch: priority`, prod ahead of staging: keep the template's `run-name`
  and job `name`, which carry the environment; see `infra/runners/README.md`). Delete
  the variable to fall back to GitHub-hosted.
- **Private repos only** on runner hosts. Don't set the `RUNS_ON*` variables on
  a public repo.

## Dispatching

```bash
gh workflow run deploy.yml -R alfinjiji/<repo> -f environment=staging -f ref=main
gh run watch -R alfinjiji/<repo> "$(gh run list -R alfinjiji/<repo> -w deploy.yml -L1 --json databaseId -q '.[0].databaseId')"
gh api repos/alfinjiji/<repo>/deployments -q '.[0] | {environment, ref, created_at}'
```

WorkPulse dispatches the same workflow through the API
(`POST /repos/{owner}/{repo}/actions/workflows/deploy.yml/dispatches`), from
the repo's default branch with `inputs.environment` and `inputs.ref`.

**Run on GitHub-hosted** (Deploy dialog, or a run's *Re-run on GitHub-hosted*;
only when the project's overflow policy isn't *Never*) switches the runner
variable for that one run: it reads `RUNS_ON_DEPLOY` (`RUNS_ON` for CI runs),
sets it to `"ubuntu-24.04"`, dispatches (or re-runs), waits until GitHub has
created the run's jobs (their `runs-on` is fixed then; at most 90 s), and puts
the old value back. Re-runs read `vars` again, so this works for re-runs too.
Safety rules:

- no variable: the repo already deploys GitHub-hosted, nothing is changed;
- a public repo's variables are never changed;
- the old value is saved locally before the switch; it is put back only while
  the variable still holds `"ubuntu-24.04"` (a change made meanwhile wins), with
  retries; a restore that still fails is retried before the next write to that
  repo, and on the first read of the repo's runs after WorkPulse starts;
- writes to one repo wait for a switch to finish, so a host-pool deploy never
  goes hosted by accident.

**Permissions.** The OAuth sign-in's `repo` scope covers dispatching, re-running,
cancelling and repo variables; the `workflow` scope is only needed to change
workflow files, which WorkPulse doesn't do. A fine-grained token needs
*Actions: read and write* and *Variables: read and write* on the repo.

## Deploying from this machine

The Deploy dialog's **This machine** runs the recipe on the laptop running
WorkPulse (picked by default when no runner host that may take the deploy is
online). WorkPulse:

1. resolves the ref (fetching it from `origin`) and reads
   `.workpulse/deploy.yml` **at that commit**, not from the working copy;
2. checks that every name in `env` has a vault entry bound for the
   environment (Settings → Pipelines → *Deploy from this machine — secrets*)
   and that the vault is unlocked;
3. checks the commit out in a temporary `git worktree`, creates a GitHub
   deployment (`payload.source: workpulse-local`, `auto_merge: false`,
   `required_contexts: []`) and sets it `in_progress`;
4. runs `bash -c <command>` from the worktree root in a Terminal tab, with the
   bound secrets, `DEPLOY_ENV` and `DEPLOY_REF` added to its environment.
   Secret values are masked in the output and never stored;
5. sets the deployment `success` or `failure` from the exit code (Ctrl+C or
   closing the tab cancels: `failure`) and removes the worktree.

A deploy that was still running when WorkPulse quit is marked failed (on
GitHub too) the next time it starts.

## Validating a recipe

```bash
pipx run check-jsonschema --schemafile docs/pipelines/deploy-recipe.schema.json .workpulse/deploy.yml
```
