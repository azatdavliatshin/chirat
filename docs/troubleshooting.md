# Troubleshooting

Symptom, first check, recovery. Back to the [README](../README.md); related:
[commands](commands.md), [configuration](configuration.md),
[upgrading](upgrading.md).

## The run itself

**A prompt stays `pending`.** Three reasons, each visible in `chirat-watch
status`:

- *It waits for a branch.* Its `after:` is unmet: the queue line says
  `waiting after=<branch>`, `chirat-prompt waiting <ws>` says why, and the
  log has a `waiting` line (at most every 10 minutes). Merge the branch. If
  the reason is `branch main not found in repos/<repo>`, that clone has another
  default branch: set `default_branch.<repo>=<branch>` in `.chirat/config`
  ([configuration](configuration.md#workspace-config)).
- *It is held by the cap.* Another workspace is running and `--max-parallel`
  (default 1) is reached: the `next:` line says `wait (1 pending; limit 1,
  running: <workspace>)` and the log has a `held` line for this wait. Every
  live run counts, also one a previous watcher started. It starts when a
  slot frees. To run several workspaces at once:
  `chirat-watch restart --max-parallel 2`; later restarts keep it.
- *No watcher is running.* `watcher: not running` (or `STALE`); start it
  with `chirat-watch start`.

Also: the workspace is not in `~/.config/chirat/workspaces` (`chirat-watch
doctor <ws>`), or the file name does not match the pattern (`chirat-prompt
lint <ws>`, or `misnamed` in the log). See [prompts](prompts.md) for the
naming rules and `after:`.

**A run ends `failed` within seconds.** The plugin is not installed for this
user, or the `claude` login expired: `chirat-watch doctor --online`; the `.err`
names which. If `claude` or `chirat-watch` is not found, check `PATH`
(`chirat-watch doctor` reports it; `chirat-watch install` hints at it).

**A run ends `blocked` on a permission.** `--permission-prompts none` denied
something the classifier would have asked about; the top of the status file
says what. Re-plan the prompt to avoid it, or (less safe) allow it in
`.claude/settings.local.json` and run with `acceptEdits`
([safety](safety.md#permissions)).

**`chirat-watch status` says `STALE`.** Run `chirat-watch recover --dry-run`
first, then `chirat-watch recover`; the rules are in the header of
`bin/chirat-watch`. A `running` prompt without a lock, as an interactive
`/chirat:next` leaves, is only `warn:`.

**`review_verdict: failed`.** The automatic review after `done` produced no
verdict: the reviewer session exited non-zero, wrote no review file, or wrote
one without a `Verdict: merge-ready` / `Verdict: needs changes` line. The
reason is the last line of `.chirat/runs/<stem>.<stamp>.review.err` (the
session's own stderr is above it, its result in the `.review.json`). The run's
`done` stands; review the branch yourself, or ask the `reviewer` agent in a
session of your own. A prompt that is `done` with no `review_verdict:` at all
had its review off, ran on a branch that does not exist, or was stopped during
the review.

**A draft review ends `failed`.** `chirat-prompt draft-review` exits 1 and
its state line says `failed`: the
session exited non-zero, wrote no `<status_dir>/*-<stem>.draft-review.md`
after it started, or wrote one without a `Verdict: ready` / `Verdict: needs
changes` line. The reason is the last line of
`.chirat/draft-reviews/<stem>.<stamp>.err` (the session's own stderr is
above it, its result in the `.json`; the notification names that `.err`).
The record says `verdict=failed` until the next review. A refusal (exit 1,
one line on stderr, no `claude` started) names its reason instead: the file
is not a prompt in `<plans_dir>`, `repo:` is missing, `repos/<repo>` is not
a clone or has no commit, the branch to read does not exist, or `claude` is
not on `PATH`.

**`draft-review: missing …/lib/notify.sh`.** `chirat-prompt` looks for the
shared notification file at `lib/notify.sh` beside its own `bin/`, after
resolving the symlink `chirat-watch install` made. A copy of
`chirat-prompt` taken out of `plugin/` cannot find it: run the one in the
clone (`chirat-watch install` links it) or the plugin's. Only
`draft-review` needs the file; every other command works without it.

**A workspace takes no new prompt right after a `done` run.** Its review is
running and holds the lock; `chirat-watch status` shows `lock: claude <pid>
alive` on the finished prompt. It ends with the second notification. A
review that hangs keeps the lock until `chirat-watch stop --force`.

**`chirat-prompt set` says a prompt is archived.** The file is in
`<plans_dir>/archive/`, which `set` and `unset` never change. Move it back to
`<plans_dir>` first (`mv docs/plans/archive/<name> docs/plans/`); then it is
an ordinary prompt again ([prompts](prompts.md#archive)).

**A repository is still on the prompt's branch after a run.** A failed or
dirty run does not switch back to the default branch. Look at
`git -C repos/<repo> status`, then check out the default branch yourself once
the tree is clean.

## Notifications

**No notification, nothing in `.err`, `doctor` says `ok terminal-notifier`.**
terminal-notifier has no notification permission yet. macOS lists a
command-line tool under System Settings → Notifications only after its app
bundle has been launched once; by hand the error is `Could not request
notification permission: Notifications are not allowed for this application`.
Launch the bundle, click **Allow**, then check:
`open "$(dirname "$(dirname "$(dirname "$(readlink -f "$(command -v terminal-notifier)")")")")"`
(or `open "$(brew --prefix)/Cellar/terminal-notifier/VERSION/terminal-notifier.app"`),
then `chirat-watch doctor --online` → `ok … permission granted`. `doctor` derives
the bundle path the same way and prints it when the permission is missing.

**`[!] -sender is no longer supported` in `.err`.** terminal-notifier 3.x
dropped `-sender`; chirat no longer sends it, so upgrade chirat if you see this.
Conversely `-open` is unknown to 2.x: `brew upgrade terminal-notifier`.

**The notification shows but the click does nothing.** With `notify_open`
unset the click only activates Claude Desktop. Set
`notify_open=claude://claude.ai/project/<uuid>` in `.chirat/config` (read per
run, no restart). Test a URL by hand with `open "claude://…"`; a wrong chat id
shows "That session is no longer available" in Claude Desktop. A `'` in the
value is refused (`warn:` in `.err`).

**Notifications come from "Script Editor".** The watcher did not find
terminal-notifier, often because `brew install` ran after the tmux session
started and its `PATH` is old: `chirat-watch restart`. `chirat-watch doctor`
says which notifier it sees.

**Nothing at all and `.err` is quiet.** Focus / Do Not Disturb, or the style
for terminal-notifier is "None": System Settings → Notifications →
terminal-notifier → Banners or Alerts. `CHIRAT_NOTIFY=0` in the watcher's
environment silences everything too; `chirat-watch status` prints a `notify:`
line per workspace with `CHIRAT_NOTIFY`, `CHIRAT_NOTIFY_OPEN` and `notify_open`
as seen by the shell you ran it in, so run it from the watcher's environment.

## Linux

No desktop notifications; the loop still works through `.chirat/LATEST`,
`chirat-watch status`, or `/chirat:poll` in the chat.
