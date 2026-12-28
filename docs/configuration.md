# Configuration

The workspace layout, `.chirat/config`, environment variables, where state
and logs live and what git tracks, and notifications. Back to the
[README](../README.md); related: [commands](commands.md),
[prompts](prompts.md), [troubleshooting](troubleshooting.md).

## Workspace layout

chirat expects a *workspace folder*: `docs/plans/`, `docs/status/`,
`.chirat/`, and the code in `repos/<repo>/` (its own git clone).
`chirat-init` creates one. The workspace sits beside the repository rather
than inside it so the repository stays free of plans, prompts, run logs and
anything that names an AI, which matters when the repository is not yours or
will be public. A single-repo mode (plans inside the code repository) is
planned but not built. An existing project with its own layout needs only the
plugin.

A new workspace gets a `CLAUDE.md` (`CLAUDE.md.in` in the template, so it is
not loaded while you work on chirat itself), a private `docs/WORKFLOW.md` for
the planning side, an empty `repos/`, and `.claude/settings.local.json` for
headless runs. It is a private git repository with routine `docs:` commits;
in `repos/*`, Claude Code commits only at a prompt's checkpoints, on its
branch, never on `main`. Pushes, in both, are yours.

## Workspace config

Everything chirat writes for itself is under `.chirat/`; everything a human
reads stays under `docs/`. An optional `.chirat/config` has `key=value` lines,
`#` comments, no quotes, paths relative to the workspace root; unknown keys
are ignored and a line without `=` is a warning. A comment is a whole line:
text after a value is part of the value.

| Key | Default | Meaning |
|---|---|---|
| `plans_dir` | `docs/plans` | where prompt files live |
| `status_dir` | `docs/status` | where status files are written and looked up |
| `default_branch` | `main` | what a run branches from, and what `after:` and the review/merge hints compare against; `chirat-init --branch` sets it |
| `default_branch.<repo>` | `default_branch` | the same for the clone `repos/<repo>`; `chirat-init --repo` sets it for a clone that is not on `main` |
| `notify_open` | empty | URL or path opened when the notification is clicked (needs `terminal-notifier` 3.x): `claude://claude.ai/project/<uuid>` opens a Project, `claude://claude.ai/chat/<uuid>` a conversation (see [support.claude.com/en/articles/14729294](https://support.claude.com/en/articles/14729294)); a value containing `'` is refused; `chirat-init --project` sets the Project form |
| `notify` | `all` | which notifications are sent: `all`, or `end` for only the last one of a run (see [Notifications](#notifications)); any other value means `all` |
| `review` | on | `off` turns the [automatic review](workflow.md#models-and-reviews) after `done` off for every prompt that has no `review:` key of its own; any other value means on |
| `review_model` | empty | the reviewer's model for prompts without `review_model:`; empty means `opus`, or `fable` for a prompt whose `model:` is `opus` |
| `draft_review_model` | empty | the model of a [draft review](prompts.md#reviewing-a-draft) for prompts without `draft_review_model:`; empty means `opus`; `--model` wins. The watcher does not read it |

The config is read per run; no restart is needed. The
[archive](prompts.md#archive) of closed prompts is always
`<plans_dir>/archive/`; there is no key for it.

Whether a `done` run is reviewed: the prompt's `review:`, else `review=`
here, else on; only `off` turns it off. The reviewer's model: the prompt's
`review_model:` (the normal case, chosen per prompt by the planning side),
else `review_model=` here, else `opus`, or `fable` when the prompt's own
`model:` is `opus`. The name is passed through as `model:` is.

A repository's default branch is `default_branch.<repo>`, else
`default_branch`, else `main`. `<repo>` is the folder name under `repos/`, the
same string as a prompt's `repo:` (dots included; with `worktree:` still the
repository's, not the worktree folder's). `chirat-prompt default-branch <ws>
<repo>` prints the result. An empty value is ignored. Here `backend` is on
`master` and every other clone on `main`:

```
default_branch=main
default_branch.backend=master
```

## Several GitHub accounts

An ssh agent offers its keys in order, so without more a push can go out as the
wrong GitHub account. `chirat-init --ssh-key <path>` writes this into the
workspace `.gitconfig`:

```
[core]
    sshCommand = ssh -i '/Users/you/.ssh/id_work' -o IdentitiesOnly=yes
```

`IdentitiesOnly=yes` makes ssh offer that key and no other. It reaches git only
through the includeIf in `~/.gitconfig` (`chirat-watch doctor <ws>` checks it),
so add that before the first push. `chirat-watch doctor <ws>` shows whether
the workspace key is in effect: `identity` fails when `core.sshCommand` comes
from anywhere but `<ws>/.gitconfig`.

## Permissions in a new workspace

`.claude/settings.local.json` starts from a minimal allow list: git,
`node --version`, `npm --version`, `npm ci`, `npm install`, `npm test`,
`npm run`, `bash repos/*` and `chirat-prompt`, plus the deny rules. Add your
repository's build and test commands to `permissions.allow`; under the
`acceptEdits` fallback anything not listed is denied.

## Environment variables

| Variable | Effect |
|---|---|
| `CHIRAT_PERMISSION_MODE` | `claude` permission mode for the watcher (default `auto`); `--permission-mode` wins |
| `CHIRAT_STOP_GRACE` | seconds the watcher waits for `claude`'s process group after TERM before KILL (default 15) |
| `CHIRAT_NOTIFY` | `0` turns notifications off, whatever `notify=` says |
| `CHIRAT_NOTIFY_OPEN` | `1`: a click on the notification opens the status file (and `notify_open`, if set) |
| `CHIRAT_NOTIFY_ACTIVATE` | bundle id activated on click when nothing else applies (default Claude Desktop); empty means no click action |
| `XDG_CONFIG_HOME` | the watcher's workspace list is `$XDG_CONFIG_HOME/chirat/workspaces` instead of `~/.config/chirat/workspaces` |
| `XDG_STATE_HOME` | the watcher's log is under `$XDG_STATE_HOME/chirat/` instead of `~/.local/state/chirat/` |

## State and logs

| Path | In the workspace repo | Content |
|---|---|---|
| `.chirat/config` | committed | the keys above |
| `.chirat/runs/` | committed | `.json` result and `.err` per run; `.review.json` and `.review.err` per review |
| `.chirat/LATEST` | committed | one line per finished run |
| `<plans_dir>/<topic>.prompt-N.md` | committed | the prompt; its `status` flip, `commit:` and `review_verdict:` are part of the run log commit |
| `<status_dir>/YYYY-MM-DD-<topic>.review.md` | committed | the review of a `done` run, committed with the run log |
| `.chirat/status.log` | committed | every `status` change made by `chirat-prompt set` |
| `.chirat/draft-reviews/` | committed | written by `chirat-prompt draft-review`, never by the watcher: the record `<stem>` of a prompt's last draft review, and `<stem>.<YYYYMMDD-HHMMSS>.json` / `.err` per review. Committed with that prompt's run log, file by file, never as a whole directory |
| `<status_dir>/YYYY-MM-DD-<stem>.draft-review.md` | committed | a [draft review](prompts.md#reviewing-a-draft), committed with the prompt's run log; never taken for its status file |
| `.chirat/lock/` | ignored | the lock of the run in progress, held through its review: `watcher.pid`, `runner.pid` (the run's own process), `claude.pid` (the review's session while it runs), `prompt`, `run`, `started` |
| `.chirat/review/` | ignored | diffs the planning chat renders for review |
| `repos/`, `.claude/`, `.DS_Store` | ignored | clones, local settings |

Outside the workspace: the list of workspaces to watch is
`~/.config/chirat/workspaces`, and `~/.local/state/chirat/` holds `watch.log`
(one line per run, plus `waiting`, `held` and `misnamed` lines; the formats
are in the header of `bin/chirat-watch`) and the watcher's own bookkeeping:
`watcher.pid` and `watcher.flags` while it runs, and `waiting.seen`,
`held.seen`, `misnamed.seen`, `legacy.seen` (when each of those lines was last
logged, so a restart does not repeat them).

**`.chirat/runs/`.** `<topic>.prompt-N.<YYYYMMDD-HHMMSS>.json` holds the
result and metadata (not a transcript); the matching `.err` holds stderr.
A reviewed run adds `.review.json` and `.review.err` with the same stamp (the
reason of a `failed` review is the last line of the `.review.err`). The
watcher commits them as `docs: run log <stem>`.

**`.chirat/LATEST`.** Each finished run appends a tab-separated line — time,
stem, final status, branch, short commit of that branch in `repos/<repo>`,
exit code or `interrupted`, seconds — committed with the run log. The chat
reads it on "check" or right after enqueueing a prompt; for the away case,
`/chirat:poll` gives it an adaptive fingerprint check instead of a fixed
timer (see the template's `docs/WORKFLOW.md`, §6).

## Status files and landing steps

Every status file ends with `## Next for the human`; for `done` it lists
review, merge, the landing steps and the prompts the merge releases. Landing
steps come from a `## Landing` section in the workspace `CLAUDE.md`, one
`- <glob or path prefix> → <command>` bullet each, printed when any touched
path matches:

```
## Landing
- plugin/ → claude plugin update chirat@chirat
- bin/chirat-watch → chirat-watch restart
```

## Notifications

The watcher posts a desktop notification when a run starts and when it ends,
so no chat has to poll. The first, `chirat: started`, says
`<stem> started (<model>) on <branch>` once `claude` is running. When the run
ends, one titled `chirat: done`, `chirat: blocked` or `chirat: failed` says
what to do next. A `done` run whose review is on gets three in all:
`chirat: started`; `chirat: done` when the run ends (`<stem> done → review
started (<model>), <status file>`); and, titled `chirat: review`, one when the
review ends (`<stem> review: <verdict> → <review file>, merge <branch>`; a
`failed` review names its `.review.err` instead). With `terminal-notifier`
each one replaces the one before, so `chirat: started` gives way to the later
ones. macOS only; `CHIRAT_NOTIFY=0` turns them all off. On Linux nothing is
sent; use `.chirat/LATEST`, `chirat-watch status`, or `/chirat:poll` in the
chat.

`notify=end` in `.chirat/config` keeps only the last notification of a run:
no `chirat: started`, and no `chirat: done` when a review starts — the
`chirat: review` one follows. A `done` with no review (review off, or no
branch head), `blocked` and `failed` are sent as before. `notify=all` (the
default; any other value counts as `all`) sends everything.

`chirat-prompt draft-review` sends one more when it ends, titled
`chirat: draft review`: `<stem> draft review: <verdict> → <draft review
file>`, or for `failed` the review's `.chirat/draft-reviews/<stem>.<stamp>.err`.
It has its own group, `chirat:<ws name>:draft`, so it never replaces the
notification of a run in the same workspace, and it is sent with
`notify=end` too (it is the last step of its command). `CHIRAT_NOTIFY=0`
turns it off; with `CHIRAT_NOTIFY_OPEN=1` a click opens the draft review;
what `terminal-notifier` prints goes to that review's `.err`.

A stop during the review sends no `chirat: review`. Two gaps, known: a run
that is interrupted (a stop, a signal) sends nothing after `chirat: started`;
and with `notify=end` a review stopped by a signal sends nothing at all, since
its `chirat: done` was held back for the review that did not finish.

`terminal-notifier` 3.x (`brew install terminal-notifier`) is preferred: one
notification per workspace, and it needs its own notification permission,
granted once by launching the bundle and clicking Allow (until then every
notification is dropped; `chirat-watch doctor --online` checks):
`open "$(brew --prefix)/Cellar/terminal-notifier/VERSION/terminal-notifier.app"`.

A click does one of three things: with `CHIRAT_NOTIFY_OPEN=1` it opens the
status file — the review file for `chirat: review` — (and `notify_open`, if
set); else it opens what `notify_open`
names; else it activates Claude Desktop (`CHIRAT_NOTIFY_ACTIVATE` overrides
the bundle id; empty means no click action). Anything `terminal-notifier`
prints or a non-zero exit goes to the run's `.err`. The `osascript` fallback
shows as "Script Editor" and ignores clicks (`CHIRAT_NOTIFY_OPEN=1` opens the
status file at once); with neither, nothing is sent. If something does not
show or click, see [troubleshooting](troubleshooting.md#notifications).
