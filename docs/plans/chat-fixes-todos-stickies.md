# Chat fixes, PR branch update, sticky access and todos — Implementation Plan
Status: Approved · Date: 2026-12-12 · Type: Feature
Task: #103 on Project 10 (one task, one PR).

## 1. Summary
Fix the requirement chat (issue can't be created, unclear question cards, no auto-scroll, stale spec,
early approval), add "Update branch" to pull requests, give sticky notes a full view and a top-bar
entry, and add per-project todos to Notes with their own top-bar entry. Bugs ship first.

## 2. Requirements
### Functional
- FR-1 Approve is enabled when the spec is complete, including when its Open section says "none" in any form.
- FR-2 Approving creates the GitHub issue even when `spec:approved` or other spec labels are missing in the repo.
- FR-3 If GitHub refuses the issue, the chat shows why. It never reports the issue as saved.
- FR-4 An approved chat stays approved after a restart. It cannot create a second issue.
- FR-5 The spec panel updates after every requirement engineer reply.
- FR-6 "Ready" and Approve appear only when no question is open.
- FR-7 Question cards can be answered and submitted from the card, including a free-text "Other".
- FR-8 New messages and the "thinking" indicator are visible without scrolling, in both chat views.
- FR-9 An outdated PR shows a banner with "Update branch" (merge by default, or rebase). "Merge pull request" is disabled, with the reason, while the branch is outdated or updating.
- FR-10 Clicking a sticky opens it in a full view with Edit, Copy and Delete.
- FR-11 A top-bar button and Ctrl+Shift+S open a sticky panel from any screen, with quick add.
- FR-12 Notes has a Todos view. **+ New task** and Edit open a dialog (multi-line task text, project, optional due date; lists show the first line; Ctrl+Enter saves). Each row has a round check that completes or reopens it, explained by a hint line above the list. Delete asks for confirmation.
- FR-13 Todos sync through Google Drive with notes and stickies.
- FR-14 A top-bar button and Ctrl+Shift+D open a todo panel from any screen: quick add and complete.

### Non-functional
- NFR-1 No data loss: the migration only adds a table; todo delete is confirmed first.
- NFR-2 All new controls have semantic labels and work from the keyboard.
- NFR-3 Tests use fakes and fake clocks; CI stays under 8 minutes (`CLAUDE.md`).

### Out of scope
Todo reminders and notifications, manual todo ordering, turning a todo into a GitHub issue, a "behind"
marker in the PR list, resolving PR conflicts in the app.

### Assumptions & open questions
- Assumption: "New agent task" means the requirement chat in the attached screenshot.
- Assumption: a single click opens a sticky; double-click-to-edit is removed (keeping both delays every click).
- Assumption: each question takes one choice.
- Open: `mergeStateStatus`/`Ref.compare` behaviour on a real outdated PR and a fork PR (no open PR to test against). (verify)

## 3. Architecture
Follows the existing ports → fakes → adapters layout; `presentation/` never imports `data/`.

### Root causes found
| Symptom | Cause |
|---|---|
| Approve stays disabled | Any non-empty line under `## Open` counts as a question, so "(none)" blocks it (`spec.dart:73,88`). |
| Issue would still not be created | A missing repo label fails the queued create (`board_mutations.dart:148-160`). The labels needed are absent in this repo. |
| …and the app would say it was saved | `_create` returns `Ok` whatever the send result was (`github_board_repo.dart:474-483`). |
| "Spec is ready" too early | Text and the Approve step depend only on a spec existing (`requirement_chat_page.dart:72-78,215-219`). |
| Spec looks stale | The panel reads the last full spec only; question replies carry none (`requirement_controller.dart:49`). |
| Odd "handoff" replies | The pipeline instruction "End with a handoff" is added to the chat prompt (`context_pack.dart:37`, `requirement_controller.dart:114`). |
| No obvious submit | Chips only toggle; the far-away Send button submits, and answers lose their question (`requirement_chat_page.dart:40-47,233-283`). |
| Must scroll for new messages | The scroll controller is never driven (`requirement_chat_page.dart:94`); the task thread has none (`chats_page.dart:331`). |

### Key decisions
| Decision | Options considered | Choice | Why |
|---|---|---|---|
| Missing labels | create all; create none | Create app labels (`spec:approved`, `agent-ok`) if missing; keep other spec labels only if they exist | No label sprawl from model-invented names |
| Where labels are resolved | at approve; in the outbox send | Outbox send | Works for offline approval too |
| Keeping the spec current | second model call; full draft in every reply | Draft in every reply | One call; costs more output tokens per turn |
| Thinking indicator | inside the list; pinned above composer | Pinned | Visible wherever the user has scrolled |
| Behind detection | `mergeStateStatus`; compare base and head | Compare, for the selected PR only | `mergeStateStatus` may report BEHIND only under branch protection (verify) |
| Todo storage | new repo; extend `NotesRepo` | Extend `NotesRepo` | Same database and Drive sync |

## 4. Data / DB design
Schema 13 → 14 (`lib/core/db/database.dart:395`): one new table, `createTable` in `onUpgrade`.

```mermaid
erDiagram
  PROJECT ||--o{ TODO : has
  PROJECT ||--o{ STICKY : has
  PROJECT ||--o{ NOTE : has
```

`todos`
| Column | Type | Null | Default | Notes |
|---|---|---|---|---|
| id | text | no | | PK, `todo-<micros>` |
| project_id | text | yes | | null = General, as for notes |
| title | text | no | '' | trimmed, not empty; may hold several lines, lists show the first |
| done | bool | no | false | |
| done_at | datetime | yes | | set on complete, cleared on reopen |
| due | datetime | yes | | date only |
| created_at | datetime | no | | ordering |
| updated_at | datetime | no | | sync merge |
| deleted | bool | no | false | tombstone |
| synced_hash | text | yes | | as `notes` |

No extra index (personal-sized lists). Rollback: an older app ignores the table.

Sync file: add `"todos": [...]` beside `notes` and `stickies`; a file without it decodes as empty.
Newest edit wins, no conflict copies. An older app drops the key when it writes; the next sync from an
updated app puts the todos back (`notes_sync.dart:98-160`), but a todo deleted meanwhile could reappear.

No schema change for FR-4: `agent_threads` already has `run_id` and `issue_number`.

## 5. API / interfaces
- `SpecDraft.parse`: ignore placeholder lines under `## Open` (none, (none), n/a, —, the echoed template hint).
- `splitReply(text) → (chat, specMarkdown?)`: the spec starts at the `# ` title before `## Story`. Questions are parsed from `chat` only, so numbered criteria are never read as questions.
- `NewTask.optionalLabels`: used if present in the repo, dropped otherwise.
- `BoardRepo.createIssue`: returns `Err` when GitHub refuses (not for offline); the requirement chat then discards the queued op so a second Approve can't duplicate it.
- `AgentChatRepo.link(threadId, {runId, issueNumber})`.
- `PullRepo.branchStatus(pr) → AppResult<BranchStatus{behindBy}>`: GraphQL `Ref.compare(headRef:)`.
- `PullRepo.updateBranch(pr, MERGE|REBASE)`: GraphQL `updatePullRequestBranch(pullRequestId, expectedHeadOid, updateMethod)`; add `headRefOid`, `viewerCanUpdateBranch` to `pullsQuery`. The existing `repo` scope is expected to suffice (verify).
- `NotesRepo.watchTodos / upsertTodo / deleteTodo`; `NotesSyncLocal.todos()`.

Requirement engineer prompt (own prefix, without the handoff line): ask at most 3 questions with
options; after them always send the current draft spec with each unanswered item under `## Open`;
leave `## Open` empty only when nothing is left; approval happens only through the button.

## 6. UI design
Clickable prototype: `design/chat-fixes-todos-stickies.html` · Canvas: https://claude.ai/artifact/KTdSkAEFtciFXciv6eB7S4

### Requirement chat
```
┌ Header: ①Describe ─ ②Clarify ─ 3 Approve ─ 4 Issue ──┬ Spec v3 · 1 open ──────┐
│ Requirement engineer                                  │ Title                  │
│ ┌ 1 Who approves? ──────────────────────────────┐     │ Story          Updated │
│ │ (● Owner) ( Approver list ) ( Other… )        │     │ Acceptance criteria    │
│ └───────────────────────────────────────────────┘     │ ⚠ Open (1)             │
│ ┌ 2 How is the channel linked? ─────────────────┐     │                        │
│ │ ( Auto-detect ) (● Other… )                    │     │                        │
│ │ [ type your answer______________ ]            │     │                        │
│ └───────────────────────────────────────────────┘     │                        │
│ 2 of 2 answered                   [ Send answers ]    │ Answer 1 question      │
│ ● Requirement engineer is thinking…   (pinned)        │ to enable approval     │
│ [ Or type a reply…                        ] [Send]    │ [ Approve ] (disabled) │
└───────────────────────────────────────────────────────┴────────────────────────┘
```
- Only the latest question set is active; earlier ones are locked and show the answer.
- "Other…" and questions without options show a text field.
- Submit is enabled from one answer; the label says "Send 1 of 2" when partial. Sent as `1. question → answer`.
- A "next step" line always says what to do: answer N questions / review and approve / created #N.
- Failure: red message with **Retry**. GitHub refusal: reason under the Approve button.

### Both chat views
Your own message scrolls to the bottom. A new reply scrolls to where it starts. If you have scrolled up,
a "↓ New message" pill appears instead of jumping.

### Pull request detail
```
┌ #12 · Open ─────────────────────────────┐
│ ⚠ This branch is out of date            │
│   4 commits behind main                 │
│   [ ⟳ Update branch │ ▾ ]               │
│        └ ✓ Update with merge commit     │
│            Update with rebase           │
│ CHECKS …                                │
```
A split button with its own menu (no bare dropdown). Merge pull request is disabled while the banner shows. States: checking (no banner yet), behind, updating,
updated (toast, list refreshes), error (GitHub's message), conflicts (link to GitHub, no button), no
permission (banner without button). Rebase asks to confirm because it rewrites the branch.

### Sticky full view (dialog, ~640 px)
```
┌ ■ workpulse · Due 14/12                 ✕ ┐
│  full sticky text, selectable, scrolls     │
│ ‹ 2 of 7 ›          Copy  Delete  [ Edit ] │
└────────────────────────────────────────────┘
```

### Top bar panel
```
 WorkPulse          [🗒 4] [⟳ Sync] [■ workpulse ▾] 🔔
                    ┌ Sticky notes   This project | All ┐
                    │ [ New sticky… ⏎ ]                 │
                    │ ▌Ship the parser fix      14/12   │
                    │ ▌Ask about the channel            │
                    │               Open sticky board → │
                    └───────────────────────────────────┘
```
Empty: "No stickies yet". Row click opens the full view. Esc or outside click closes.

### Notes → Todos
```
Notes   [ Notes | Todos | Sticky board ]   [ Projects ▾ ]  [ + New task ]
Click the circle to complete or reopen a task
OVERDUE (1)
 ○ Rotate the deploy key     ■ homeops    10/12   ✎  🗑
OPEN (3)
 ○ Write release notes       ■ workpulse  15/12   ✎  🗑
▾ COMPLETED (1)
 ● ~~Update screenshots~~    ■ workpulse  11/12   ✎  🗑
```
```
┌ New task / Edit task ───────────── ✕ ┐   ┌ Delete this task? ──────── ✕ ┐
│ Task      ┌──────────────────────┐   │
│           │ multi-line text area │   │
│           └──────────────────────┘   │   │ Write release notes          │
│ Project [■ workpulse ▾]  Due [📅]    │   │ This can't be undone.        │
│                  [Cancel] [Add task] │   │      [Cancel] [Delete task]  │
└──────────────────────────────────────┘   └──────────────────────────────┘
```
The primary button is off until the task has a title. A new task's project defaults to the filtered or
selected one. Empty state: "Nothing to do" with a + New task button.

### Top bar todo panel
Same shape as the sticky panel: All / This project, quick add (Enter), a hint "Click the circle to complete", open tasks with a round check and project colour,
overdue in red, "Open todos →". The button shows the open count.

### Spacing rules (from review)
Cards 16 px padding and 14 px inner gap; action rows 12 px between buttons and 8 px above; dialogs 24 px
padding; buttons 34 px high; row actions (edit, delete) 26 px, borderless; one solid primary button per screen.

## 7. Implementation plan
One issue (#103) and one PR for everything; one commit per row below.

### Phase 1 — Requirement chat fixes (bugs)
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 1 | Open-section parsing | core `agents/spec.dart` + tests | | FR-1: each placeholder form is complete; a real question still blocks | S |
| 2 | Labels and honest create result | `board_mutations.dart`, `github_board_repo.dart`, models, fakes | | FR-2, FR-3 with a repo lacking labels, offline and refused | M |
| 3 | Remember the created issue | `AgentChatRepo`, `db_agent_chat_repo.dart`, `requirement_controller.dart` | 2 | FR-4: reopen after restart shows "Issue #N" | S |
| 4 | Live draft spec and approval gate | `roles.dart`, `spec.dart`, controller, spec panel, fakes | 1 | FR-5, FR-6: panel version rises each reply; spec text not shown as questions | M |
| 5 | Question cards and next-step line | `requirement_chat_page.dart` | 4 | FR-7: submit from card; Other text is sent; old cards locked | M |
| 6 | Chat auto-scroll and pinned indicator | new `core/widgets` chat list, both chat pages | | FR-8 in widget tests with a long thread | M |

### Phase 2 — Update branch
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 7 | Branch status and update in the port | `ports.dart`, `github.dart`, `github_pull_repo.dart`, fake, Seed | | Adapter tests for behind, up to date, fork, error | M |
| 8 | Banner in PR detail | `pulls_page.dart`, `pulls_controller.dart` | 7 | FR-9: all states above; merge disabled while behind or updating; rebase confirms | S |

### Phase 3 — Sticky access
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 9 | Full view | new view dialog, `notes_page.dart`, `sticky_dialog.dart` | | FR-10, arrows step through stickies, Esc closes | S |
| 10 | Top-bar panel and shortcut | `title_bar.dart`, `app_shell.dart`, `/notes?view=` | 9 | FR-11 on every screen; title bar fits the minimum width | M |

### Phase 4 — Todos
| # | Task | Files/areas | Depends on | Acceptance criteria | Size |
|---|---|---|---|---|---|
| 11 | Model, port, fake | core models, `ports.dart`, fakes, Seed | | Unit tests for add, complete, reopen, delete | S |
| 12 | Table and adapter | `database.dart` (v14), `drift_notes_repo.dart` | 11 | 13→14 migration test keeps existing rows | M |
| 13 | Drive sync | `notes_sync.dart`, sync trigger (verify) | 12 | FR-13: merge tests, including an old file without `todos` | S |
| 14 | Todos view and dialogs | `notes_page.dart` → new `todos_view.dart`, `todo_dialog.dart` | 11 | FR-12 widget tests: add, edit, complete, reopen, confirm delete, empty, overdue | M |
| 15 | Todo top-bar panel | `title_bar.dart`, `app_shell.dart` | 10, 11 | FR-14 on every screen; Ctrl+Shift+D does not clash with terminal keys; title bar fits the minimum width | S |

## 8. Testing strategy
- Core: placeholder variants, `splitReply` with numbered criteria, label resolution, todo merge.
- Adapter: fake GraphQL responses for create refusal and branch compare/update.
- Widget (`test/helpers/pump_app.dart`): question submit, approval gate, scroll position, banner states, sticky and todo panels, todo dialogs.
- Manual: one real requirement chat end to end; one real outdated PR (needed to close the open question).

## 9. Security, performance & ops
- Creating a label is a write to the repo, limited to the two app labels.
- Update branch acts on GitHub; it runs only on an explicit click, with `expectedHeadOid` so a newer push is never overwritten.
- Branch compare runs only for the selected PR, to protect the rate limit.
- A draft spec in every reply raises tokens per turn; watch the token ledger.
- No feature flags: the chat is already behind Agents (beta).

## 10. Risks
| Risk | Impact | Likelihood | Mitigation |
|---|---|---|---|
| Model ignores the reply format | Spec not updated or questions lost | Medium | Tolerant parser; keep last good draft; fall back to plain text |
| Compare differs for fork PRs | No banner | Medium | Test with a fork PR; hide banner on error |
| Older app versions drop `todos` in Drive | Todos missing on another machine | Low | Release note: update all machines |
| Top bar gets crowded | Overflow on narrow windows | Low | Icon-only button with count |

## 11. Out of scope / suggestions
- The local log has repeated "Cannot modify an unmodifiable list" errors from the RAM and storage page (`usage_page.dart:51`) and "Ref after dispose" errors from the release check. Worth separate issues.
