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
  what is bound to each name for the chosen environment (Settings → Pipelines →
  Deploy from this machine — secrets): a vault entry, or a field of a server
  profile. **Bind a server profile** fills host, SSH user, port and SSH key
  variables (e.g. `DEPLOY_HOST`, `DEPLOY_USER`, `DEPLOY_SSH_KEY`) from a server
  in Servers; the key is read from the profile's vault entry at deploy time, so
  editing the server updates the deploy. A profile that signs in with a
  password can't supply a key. **Set missing values** lists the variables with
  nothing bound: type each value or **Paste .env**, then **Save to vault and
  bind** stores each as a vault entry labelled with the variable name and binds
  it. The Deploy dialog's **Set values** opens this list. List only what the
  deploy command itself needs: settings the server already has (its `.env`)
  don't belong in `env`.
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

A hand-written `deploy.yml` that doesn't declare those inputs still works:
WorkPulse reads the workflow first and sends only the inputs it declares
(`planDeployDispatch` in `packages/workpulse_core/lib/src/pipelines/deploy_dispatch.dart`).
Without a `ref` input the workflow runs from the chosen branch or tag (not a
bare commit). Without an `environment` input it may only deploy to the
environment its jobs name (`environment: production` → prod); any other is
refused before anything is sent.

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

1. fetches the ref from `origin` and reads `.workpulse/deploy.yml` **at that
   commit**, not from the working copy. The clone's checked-out branch and
   local changes never matter, so there's no need to pull first. A branch or
   tag that can't be fetched is refused (offline, no access, or not pushed)
   rather than deploying a local copy that may be behind; only an exact
   commit SHA may come from the clone then;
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

## Checks before a deploy (recipe version 2)

With `checks:` in the recipe, a deploy from WorkPulse (this machine or a
runner host) first runs each check's `run` with `bash -c` from the commit's
root, in order, **without** the deploy secrets (`CI=true` is set). WorkPulse
posts the result to the commit as the `workpulse/checks` status (`pending`,
then `success` or `failure`) through the REST API, so it costs no Actions
minutes and shows next to GitHub CI. The GitHub deployment is created only
once every check passed; a failing check stops there.

Checks are skipped only when every GitHub check and status of the exact
commit was read and ended in `success`, `neutral` or `skipped` (the Deploy
dialog says so). Any other conclusion counts as failed, and so does
a workflow run that ended without any job. Deploys started by hand
(`workflow_dispatch` of `deploy.yml`) don't count: they say how a deploy
went, not whether the commit is good. A `deploy.yml` that runs on push can
block when it fails, but never counts as a pass.

For **prod**, the Deploy dialog and Sync prod follow the same gate, without
an override:

| GitHub's checks | This machine / Runner host (direct) | Through GitHub Actions |
| --- | --- | --- |
| passed | deploys | deploys |
| failed, running, or not all readable | blocked | blocked |
| none ran (billing, no CI) | the recipe's checks run first; blocked without any | allowed, with a note |

A prod deploy through GitHub Actions sends the checked commit's full SHA as
the `ref` input, so a job that waits for a runner still deploys that commit.
A workflow without a `ref` input runs from the branch or tag as it is when
the deploy is dispatched.

Re-running a deploy run would skip this gate, and a run dispatched with a
branch name would check out that branch as it is today. So WorkPulse doesn't
re-run a run that may deploy prod (anything that isn't clearly staging): on
the desktop, **Deploy again…** opens the Deploy dialog at the ref the run
names (a branch: at its commit now); on a phone, deploy it again from the desktop. A stuck one is
cancelled first, then deployed again on GitHub-hosted from the dialog. A CI
run with a deploy job that isn't clearly staging, a preview or the docs is
refused too, unless that job was skipped or not listed yet (then the
workflow's own `needs` decides, as on a push). Only names are read: a
workflow whose name and file say neither "deploy" nor "prod" isn't noticed,
nor is a CI job that deploys prod without "deploy" in its name.

When Sync prod hands over to the Deploy dialog with checks still to run, they
run even if GitHub's have passed since, so only a direct deploy is offered.

Sync prod runs them when GitHub refused to start the jobs (Actions billing).
A matrix job that GitHub cancelled because a refused job is in its matrix
counts as refused too. Any other cancelled job blocks, and so do checks that
couldn't all be read from GitHub. A recipe with `checks: []` can't be synced
to prod while GitHub refuses the jobs, because nothing can verify the commit.

## Deploying on a runner host (direct)

The Deploy dialog's **Runner host (direct)** runs the same recipe on a
runner host over SSH, without GitHub Actions. It needs a private repo, an
online host with a server profile (a pinned host when the project is pinned)
and the project's local clone. WorkPulse:

1. packs the commit with `git archive` from the local clone;
2. creates the GitHub deployment (`payload.source: workpulse-host`) and sets
   it `in_progress`;
3. streams the bound secrets and the archive over the SSH session's **stdin**
   (never on a command line), unpacks them under
   `~/.cache/workpulse-deploy/<id>` and runs the checks and the command in a
   throwaway `workpulse-runner:22.04` container (`--user` the SSH user,
   label `workpulse.deploy=1`); the secrets file is deleted once read and the
   directory is removed on exit;
4. replays the output in a Terminal tab (secrets masked) and sets the
   deployment and the `workpulse/checks` status from the result.

## Release board

Deployments → **Release board** shows every linked repo, whether or not
Pipelines is on for it: checks on the default branch (GitHub CI or
`workpulse/checks`), the latest staging and prod deployment (behind the latest
release?), the latest GitHub release, and each `publish:` target's version
(GHCR / Docker Hub, npm, pub.dev, PyPI, Google Play, App Store Connect). It
reads with REST only and refreshes every 5 minutes. With the Actions minutes
for the month used up (Settings → Pipelines → *Queue policy* budget), it
shows a banner and the Deploy dialog defaults to this machine, then to a
runner host.

Store credentials are deploy-secret bindings of the **prod** environment, named
by the target's `secret`: the Play service-account JSON, or
`issuerId:keyId:` followed by the App Store Connect `.p8` key. They are only
used to read the release status.

A repo without `.workpulse/deploy.yml` shows **Prepare**: WorkPulse reads its
Makefile, package.json, pubspec.yaml, pyproject.toml, go.mod, Cargo.toml,
Dockerfile, .env.example and every file in `.github/workflows`, proposes a
version 2 recipe (editable) and the `deploy.yml` workflow, and opens one PR
from `workpulse/prepare-deploy`. When the sign-in can't change workflows, the
workflow's text is in the PR description to add by hand.

- `.env.example` names are the app's own settings, which the server keeps in
  its `.env`. They are not copied into `env`; the PR only notes how many
  there are.
- A workflow that deploys over SSH (`appleboy/ssh-action` with its host, user
  and key from secrets) gives `env` those secret names, `environments:
  [prod]`, and a `scripts/deploy.sh` that runs the same server steps over SSH
  (**Bind a server profile** fills the values). If that workflow is
  `deploy.yml`, it is kept as it is.
- With no deploy target at all, `scripts/deploy.sh` is a stub that fails
  with a message until you write the steps. The recipe never runs a script
  the repo doesn't have, and a deploy from this machine refuses one that is
  missing at the deployed commit.

## Validating a recipe

```bash
pipx run check-jsonschema --schemafile docs/pipelines/deploy-recipe.schema.json .workpulse/deploy.yml
```
