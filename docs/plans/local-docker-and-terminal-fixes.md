# Local & Docker redesign and terminal fixes — Implementation Plan
Status: Approved · Date: 2026-12-12 · Type: Feature

## 1. Summary
Fix five problems reported with screenshots and redesign Local & Docker around projects, not single repos.
Delivery: one issue on Project 10, one PR to `main`, only after plan and UI design are approved.

## 2. Requirements
- FR-1 Add a folder to Local: attach it to a linked repo, or keep it local-only (Start/Stop and terminal, no board or PRs).
- FR-2 Remove = hide from Local only, restorable from a "Hidden" list. No files, containers or volumes are deleted.
- FR-3 One full-width card per project group, its repos/folders as rows, one "Start all".
- FR-4 A repo with several compose folders starts all ticked folders ("run with project").
- FR-5 Compose folders nested in a repo (`<repo>/infra`, `workpulse/infra/runners`) are matched to that repo.
- FR-6 A terminal for a linked project opens in the repo root, even with no compose file there. With no known folder, offer "Set folder…" instead of silently opening `~`.
- FR-7 "Link repo" on a folder row knows which folder was clicked; a board is not required to attach a folder to an already linked repo.
- FR-8 Claude Code output in the terminal shows no false underline/faint.
- NFR: existing containers and volumes stay in use; no Flutter imports in core; `presentation/` never imports `data/`; CI stays under 8 minutes.

## 3. Confirmed root causes
| Problem | Cause |
|---|---|
| Broken terminal | Probe with xterm 4.0.0: `ESC[>4;2m` sets faint+underline (flags=10), `ESC[>4m` and `ESC[?4m` set underline (8). 4.0.0 is the latest release. |
| "no GitHub remote" on nested folders | `workspace_scanner.dart` `originOf` needs `.git` in the compose folder itself. |
| Terminal opens `~` | `localPath` is set only from a compose folder (`local_project_registry.dart` `merge`); `openHost` uses it. |
| Link repo not working | `local_projects_page.dart` opens `LinkRepoDialog` without the folder; `merge` attaches by origin only. |
| shop split in two | `local_projects_page.dart` renders one `_ProjectCard` per repo; the switcher already starts the group. |

## 4. Design
- **Terminal:** a streaming filter in `TerminalTab._attach` drops `CSI [<=>?] … m` before `terminal.write`, holding back a sequence split across chunks.
- **Scanner:** resolve each folder's git toplevel and read origin there; also record git roots without a compose file.
- **Model:** `Project` gets `repoPath` (terminal, deploy recipe) and `stacks: List<ComposeStack>` (folder, compose file, compose name, enabled), replacing the single `localPath`/`composeFile`. Switcher, compose runner, containers providers, title bar, board, usage, terminal and switch dialog iterate stacks.
- **Local scope list:** one list (linked repos with folders plus local-only projects) feeds the Local page, the terminal new-session menu and the switcher (including relaunch recovery and autostart). `projectsProvider` stays linked-only, so sidebar, Board, PRs and Vault never see a project without a repo. A local-only project's id comes from its folder path (`local:<path>`), so it cannot collide with a repo name. Switcher test: a local-only project is still active after relaunch.
- **Consumers of the old fields:** `local_deployer.dart` and `file_deploy_recipe_source.dart` move to `repoPath`; title bar, usage, terminal, board, switch warning dialog, compose runner and fakes iterate `stacks`.
- **Persisted overrides** (settings store): attached folders, local-only projects, hidden folders, unticked stacks, resolved compose names.
- **Compose name (data safety):** a nested `<repo>/infra` folder keeps its data in `infra_*` volumes, so `-p <repo>` would start empty. Resolve once per folder and persist: (1) label of existing containers whose working dir is the folder, (2) repo-id name if volumes already exist under it, (3) `name:` / `COMPOSE_PROJECT_NAME`, (4) folder name. Warn when two folders resolve to the same name; a new stack then gets `<repo>-<folder>`.

## 5. UI
```
Local                                   [Rescan] [Workspace roots] [+ Add project]
shop            2 repos                               [Start all] [⋯]
  [x] shop-be   ~/projects/shop/shop-be   stopped   [>_]
  [x] shop-fe   ~/projects/shop/shop-fe   stopped   [>_]
app                 1 stack                               [Start]     [⋯]
  [x] infra         ~/projects/app/infra              stopped   [>_]
Other compose folders:  shop-qa  [Add to shop] [Link…] [Hide]
Hidden (1) ▸
```
A running project expands with its containers, grouped by stack. ⋯ = Add folder, Remove, Rename.
Clickable prototype (private canvas): https://claude.ai/artifact/GyzWA8wYJhpv1Wp1EtFGBQ

## 6. Tasks (one issue)
1. Terminal filter + unit tests (split chunks included).
2. Scanner git toplevel and roots + tests.
3. Core model, compose name resolution, switcher over stacks + tests.
4. Persisted add/attach/hide/tick overrides + tests.
5. Local page redesign, Add dialog, "Set folder…"; update `test/features/local_projects_test.dart` and `terminal_test.dart`.
6. CLAUDE.md checks, screenshot of the new page, PR.

## 7. Risks
- Wrong compose name hides existing data: covered by the resolution order and tests; verify against a real nested folder before the PR.
- Model change touches many files: keep it in core first and let the analyzer find callers.

## 8. Out of scope
Board/PRs for local-only projects; an "always on" stack exempt from one-project-at-a-time.
