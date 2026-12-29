# Prompt files

What a prompt file is: naming and order, front matter, statuses, `after:`,
checkpoints, worktrees and the recorded result commit. Back to the
[README](../README.md); related: [commands](commands.md) (`chirat-prompt`,
how the watcher picks one), [workflow](workflow.md),
[configuration](configuration.md).

## Naming and order

A prompt file is `<plans_dir>/<topic>.prompt-<N><suffix>.md`: `N` is digits,
`suffix` is empty, lowercase letters (`5b`) or a dash and `[a-z0-9-]`
(`5-fix`); nothing else is picked up. Order: `N` numerically, plain `N`
first, suffixes in byte order, then oldest file — `5`, `5-fix`, `5b`, `6` —
which is how a prompt is inserted between two existing ones.

## Front matter

A prompt is YAML front matter followed by the body, which is what Claude Code
is asked to carry out.

| Key | Values | Meaning |
|---|---|---|
| `model` | `sonnet` \| `opus` \| `fable` | model the watcher passes to `claude` (`sonnet` if absent) |
| `review_model` | a model name | optional; the model of the [automatic review](workflow.md#models-and-reviews) after `done`, chosen by the planning side per prompt the way it chooses `model:` — normally a different model, a stronger one for risky changes — with a one-line reason in the body (`Review: fable — …`). Without it: `review_model=` in the [config](configuration.md#workspace-config), else `opus` (`fable` when `model:` is `opus`). `chirat-prompt lint` warns when it equals `model:` |
| `draft_review_model` | a model name | optional; the model of a [draft review](#reviewing-a-draft) (`chirat-prompt draft-review`). Without it: `draft_review_model=` in the [config](configuration.md#workspace-config), else `opus`; `--model` on the command line wins over both |
| `review` | `off` | optional; no automatic review for this prompt (for example release bookkeeping), with the reason in the body. Any other value means on and wins over `review=off` in the config |
| `status` | `draft` \| `pending` \| `running` \| `blocked` \| `done` \| `failed` | queue state; only `pending` is picked up. `draft` is never picked up: set `pending` to queue it |
| `repo` | folder under `repos/` | required |
| `branch` | branch name | required |
| `worktree` | suffix | optional; work in `repos/<repo>-<suffix>` |
| `after` | branch name | optional; wait until that branch is merged into the [default branch](configuration.md#workspace-config) of `repos/<repo>` (see below). A dependent prompt is enqueued `pending` with `after:`, never parked as `blocked`; `/chirat:next <file>` with an unmet `after:` ends `blocked`, so an explicit path cannot bypass it |
| `after_mode` | `merged` (default) \| `done` | optional; `done` means "satisfied as soon as the prompt that built `after`'s branch is `done`" — for squash merges and prompts from before `commit:` existed; `chirat-prompt check` / `waiting` and the watcher warn that this proves no merge. Any other value: unmet |
| `commit` | full sha | written when a run ends `done`, `blocked` or `failed`: the head of `branch` in `repos/<repo>` (`/chirat:next` records it before the final status; the watcher fills or corrects it, and removes it when the branch is gone). `after:` reads it once the branch is deleted |
| `review_verdict` | `merge-ready` \| `needs-changes` \| `failed` | written by the watcher when the review of a `done` run ends: the `Verdict:` line of the review file `<status_dir>/YYYY-MM-DD-<topic>.review.md`, or `failed` when the review produced none (see [troubleshooting](troubleshooting.md)). Removed when the prompt runs again. You do not write it |

The review never changes `status`: a `done` prompt stays `done` whatever the
verdict, and `after:` still waits for the merge, not for the review.

## Statuses

Statuses go `pending` → `running` → `done` | `blocked` | `failed`. A `done`
prompt is a branch waiting for your review and merge; nothing lands on the
default branch by itself, and the next `after:` prompt waits for that merge.
`blocked`: a human decision is needed (the question tops the status file);
set `pending` to re-queue. `failed`: the run could not do the work; read the run's `.err`
(see [troubleshooting](troubleshooting.md)), fix or re-plan, then set
`pending`. `draft` is inert, for prompts under review: the planning side
writes a new prompt as `draft` and sets `pending` after your "go"
(`prompt_review: on` in the workspace `CLAUDE.md`; see the template's
`docs/WORKFLOW.md`, §4).

Change a status with `chirat-prompt set <file> status pending`, not by hand,
so the change is logged in `.chirat/status.log`.

## Checkpoints, branches and worktrees

The body can define checkpoints — points at which Claude Code commits on the
prompt's `branch` and, if the prompt says so, stops. A run commits only at
the checkpoints the prompt defines; it never pushes, never tags and does not
touch the default branch. With no `worktree`, the run works in `repos/<repo>`
itself: it creates `branch` from the repo's default branch (or checks it out),
and after the run returns the repository to that branch if the tree is clean.
If the tree was dirty, or the run failed before it could switch back, the
repository stays on the prompt's branch and the status file says so.
With `worktree: <suffix>`, the run works in `repos/<repo>-<suffix>`, created
from the repo's default branch on first use, and leaves it as is.

## `after:` and merges

While the branch exists, `git merge-base --is-ancestor` decides. Once it is
deleted, only the recorded result can: the prompt that built it (same `repo:`
and `branch:`; the last in queue order if several) carries `commit:`, and
that commit must be in the repo's default branch. Without it the dependency stays
unmet — `chirat-prompt waiting` says `branch X is gone and no result commit
is recorded; merge it or set \`after_mode: done\``. A branch that no prompt
built is a planning error (warning).

**`merged` vs. `done`, and squash merges.** Squash merges rewrite the commit,
so the ancestry check cannot see them: set `after_mode: done` on the
dependent prompt; it is then released by the `done` status alone (checked
before the branch is looked at, so it also covers a squash-merged branch that
still exists), with a warning on every check and on the run that it does not
prove a merge.

## Reviewing a draft

Before "go", a draft can be checked against the code it names:

```bash
chirat-prompt draft-review docs/plans/<topic>.prompt-N.md [--model <m>]
```

It runs in the foreground, in a terminal, and starts one `claude -p` with
the read-only agent `chirat:prompt-reviewer`. The command never writes to
the prompt file (any `status:` is accepted), takes no lock and may run
while the watcher runs a prompt of the same workspace. The watcher never
starts a draft review by itself.

The code read is `repos/<repo>` at one commit, resolved once before
`claude` starts: the prompt's `after:` branch when it exists and is not yet
merged into the default branch, otherwise the default branch. An `after:`
that names no existing branch is not refused — the default branch is read,
and the reviewer's front-matter check is where the typo shows.

The reviewer reads the draft, its plan (`<plans_dir>/<topic>.md`, when
there is one), the workspace `CLAUDE.md`, and the code **by revision only**
(`git show <sha>:<path>`, `git grep <sha>`, `git ls-tree <sha>` — never the
working tree, which a run may have left on another branch). It checks, in
this order: (a) facts — every file, function, command, flag, config key and
line the draft names exists at that commit and behaves as described;
(b) scope — one theme, out of scope stated, nothing against the plan or the
hard rules of `CLAUDE.md`; (c) done criteria that a test or a command can
check; (d) front matter (`model`, `status`, `repo`, `branch`, `after`,
`review_model`); (e) the size of one run. It writes
`<status_dir>/YYYY-MM-DD-<stem>.draft-review.md` with a findings table and
`Verdict: ready` or `Verdict: needs changes`. A second review on the same
day replaces that day's file.

The command then writes the record `.chirat/draft-reviews/<stem>` (the
hash of the prompt file taken before the review, the branch and commit
read, the verdict, the review file, the model, the time, the run) and
prints the state line, the same line as

```bash
chirat-prompt draft-review-state docs/plans/<topic>.prompt-N.md
```

`<state> <tab> <verdict> <tab> <review file> <tab> <note>`:

| State | Meaning |
|---|---|
| `none` | never reviewed (the other fields are empty) |
| `fresh` | reviewed, and the prompt file is byte for byte what was reviewed |
| `stale` | the prompt file changed after its review |
| `failed` | the last review gave no verdict (see [troubleshooting](troubleshooting.md)) |

The note `code moved` says that the branch read has moved on (or is gone)
since the review. Code that moved never makes a review `stale`: only an
edited draft does. `chirat-watch status` shows the state of every `draft`
prompt on its `drafts:` line.

A draft review's files — the review, the record and its logs under
`.chirat/draft-reviews/` — are committed with the run log of their prompt.
For a draft that is never run they stay untracked: commit them by hand or
delete them. The command itself commits nothing, since it may run beside a
run that is committing to the same repository.

## Archive

`chirat-prompt archive <ws>` moves closed prompts out of the queue, into
`<plans_dir>/archive/` under the same name. Without file names it takes
every prompt that is `done` and whose own branch is merged into the repo's
default branch — the same proof `after:` uses, with the prompt's own
`commit:` once the branch is deleted. A `done` prompt whose branch is not
merged, a `blocked`, `failed` or `draft` one moves only when you name it:
`chirat-prompt archive <ws> docs/plans/<topic>.prompt-N.md`. Refused,
named or not: a `pending` or `running` prompt, the prompt a run or its review
holds in `.chirat/lock`, a file outside `<plans_dir>` or with a name that
does not match the pattern, and a name the archive already has. Run it with
`--dry-run` first to see what would move and why the rest stays.

The archive is history: nothing in it is deleted or overwritten, and a move
is a plain `mv` of the unchanged file, logged in `.chirat/status.log`.
`after:` still finds an archived prompt as the one that built a branch (a name
in both places: the one in `<plans_dir>` counts), so archiving never
releases or blocks a dependent prompt. Do not reuse a name that is in the
archive; `chirat-prompt lint` warns about it. An archived prompt never runs,
and `chirat-prompt set` refuses it; to un-archive one, move the file back to
`<plans_dir>` by hand.
