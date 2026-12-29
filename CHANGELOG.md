# Changelog

All notable changes are listed here, in the
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format.

## [Unreleased]

## [0.6.0] — 2026-12-29

### Added

- `chirat`: one command in front of the other three — `chirat prompt`,
  `chirat watcher`, `chirat init`, plus `chirat status`, `chirat doctor` and
  `chirat install`. `chirat-prompt`, `chirat-watch` and `chirat-init` keep
  working unchanged. `chirat-watch install` links it as a fourth command.
- `chirat-watch doctor` checks `chirat` on `PATH` (a warning when it is
  missing or another copy).
- A `chirat: started` notification when a run starts (`<stem> started
  (<model>) on <branch>`), before the ones sent when the run and its review
  end; with `terminal-notifier` the later ones replace it.
- `notify=all | end` in `.chirat/config`: `end` sends only the last
  notification of a run. `chirat-watch status` shows the value in effect on
  its `notify:` line, `chirat-watch doctor <ws>` checks it.
- `chirat-prompt draft-review <file> [--model <m>]`: a read-only
  `prompt-reviewer` agent checks a draft prompt against the code it names
  (at the commit it will build on) and writes
  `<status_dir>/YYYY-MM-DD-<stem>.draft-review.md` with a `ready` /
  `needs changes` verdict; the command keeps a record in
  `.chirat/draft-reviews/` and sends a `chirat: draft review` notification.
  It says on stderr when the review starts (model, branch and commit read,
  log file); stdout is the state line alone. Started by hand only; the
  prompt file is never written to.
- `chirat-prompt draft-review-state <file>`: `none`, `fresh`, `stale` or
  `failed`, with a `code moved` note. `chirat-watch status` shows it for
  every `draft` prompt on a `drafts:` line.
- `draft_review_model:` in a prompt and `draft_review_model=` in
  `.chirat/config`.

### Changed

- `chirat-watch status` now says "nothing lands on the default branch by
  itself" instead of naming `main`, which was wrong with another
  `default_branch`.
- `main` now holds released versions only and development moved to `next`,
  so `git pull` brings releases, not work in progress.
- The upgrade guide now describes the plugin update correctly for both
  install paths (marketplace added from the local clone or from GitHub).

## [0.5.0] — 2026-12-22

### Added

- `chirat-prompt archive <ws> [--dry-run] [<file>…]` moves closed prompts to
  `<plans_dir>/archive/`: without files every `done` prompt whose own branch
  is merged, named files whatever their status except `pending`/`running`.
  It never overwrites a file in the archive, refuses the prompt the lock
  holds, commits nothing, and logs each move in `.chirat/status.log` as
  `archived`.
- `chirat-watch status` shows `archive: N closed prompts (chirat-prompt
  archive <ws>)` after the `queue:` line when there is something to archive.
- `chirat-prompt lint` warns on stderr about a prompt whose name also exists
  in the archive.

### Changed

- `after:` on a deleted branch, and `after_mode: done`, find the prompt that
  built the branch in `<plans_dir>/archive/` too; a name in both places: the
  one in `<plans_dir>` counts.
- `chirat-prompt set` and `unset` refuse a file in `<plans_dir>/archive/`.

### Fixed

- `chirat-watch doctor` could report an installed plugin as missing, or miss
  a `FAIL` line in its exit status, when a pipe closed early (`grep -q` in a
  pipeline under `pipefail`).

## [0.4.0] — 2026-12-04

### Added

- Automatic review after `done`: once a run ends `done` on an existing
  branch, the watcher runs the plugin's read-only `reviewer` agent on it in a
  second headless session (`claude -p … --agent chirat:reviewer --model …`,
  same permission mode), inside the run's lock, and sends a second
  notification with the verdict. The review never changes `status`, writes no
  prompt and gates nothing. Its output goes to
  `.chirat/runs/<stem>.<stamp>.review.json` / `.review.err`.
- Prompt keys `review:` (`off` skips the review), `review_model:` (the
  reviewer's model, chosen per prompt) and `review_verdict:` (written by the
  watcher: `merge-ready`, `needs-changes` or `failed`).
- Config keys `review` (`off` for the workspace) and `review_model`; without
  either the reviewer runs on `opus`, or `fable` for an `opus` prompt.
- `chirat-watch status` names the verdict and the review file on the `next:
  review …` line; `doctor <ws>` prints the effective review setting;
  `--dry-run` prints the review command.
- `chirat-prompt lint` warns when a prompt's `review_model:` equals its
  `model:`.

### Changed

- The `reviewer` agent writes `<status_dir>/YYYY-MM-DD-<topic>.review.md`
  (was `YYYY-MM-DD-review-<topic>.md`) and no longer pins `opus`.
- The workspace lock is held through the review: the workspace gets no new
  prompt and its run counts toward `--max-parallel` until the review ends.
- A status file is never a review file: `status` and the notification no
  longer name a newer review file of either shape as the status file.
- The run log commit also holds the review file.

## [0.3.3] — 2026-11-27

### Added

- `chirat-watch install` also links `chirat-init`.
- `doctor <name>` accepts a registered workspace by bare name, like `status`.
- `chirat-watch stop [--force]`: stops the watcher with the same check as
  `restart` (refused while a run is live, every run named), says what it
  stopped and prints the command that starts it again with the same flags;
  `--force` stops the watcher's runs, a run whose watcher is gone is named and
  left alone, and the exit status says whether anything is still running.
  Also stops a watcher started in the foreground, without tmux.
- `chirat-watch start [--interval N] [--max-parallel N] [--permission-mode M]`:
  the tmux start as a subcommand; refused while a watcher runs, and fails when
  `tmux new-session` fails or the watcher does not come up. `--tmux` keeps
  working as before, except that a failed `new-session` is no longer reported
  as running.
- `restart` takes `--interval`, `--max-parallel` and `--permission-mode`: a
  flag given replaces the kept one of that name, the others stay; bad values
  are reported before anything is stopped.

### Changed

- First-screen output: `chirat-init` says which parent folder it defaulted to,
  shows how to start a repository when there is none, and prints the plugin
  step as terminal commands (without the `install` line when `chirat-watch` is
  already on `PATH`); `chirat-watch install` ends with the next command to run.
- `doctor` warns when `chirat-init` is not on `PATH`.

### Fixed

- A workspace listed twice in `workspaces` is read once. Its run counted twice
  against `--max-parallel` (so another workspace could be held with a slot
  free), `tail` refused with "several runs in progress", and `status`,
  `doctor`, `restart` and `--dry-run` showed it twice.
- `install` no longer writes through a symlink that points to a directory: the
  link itself is replaced.
- An exported `CDPATH` no longer changes how the commands resolve paths.

## [0.3.2] — 2026-11-24

### Fixed

- A run that ended at the same moment as another could be logged as
  `recovered` (file `-`) right after its own line, and `status` could flash
  `STALE` and exit 1 for an instant. A lock that is being released is no
  longer taken for a stale one; a stale lock is recovered as before.

## [0.3.1] — 2026-11-24

### Added

- `default_branch.<repo>` in `.chirat/config`: the default branch of the clone
  `repos/<repo>`, else `default_branch`, else `main`. Clones of one workspace
  no longer have to share a branch name; a workspace without the new key
  behaves as before.
- `chirat-prompt default-branch <ws> <repo>` prints the resolved branch.
- `chirat-init --repo` without `--branch` writes `default_branch.<repo>` for
  each clone that is not on `main` (left uncommitted, one note per line).

### Changed

- `doctor <ws>` checks each clone against its own default branch and skips
  linked worktrees. Its hint is now the per-repo key (the workspace key when
  there is only one clone), the `ok` line lists the clones whose branch
  differs, and a key without a clone is a `warn`.

## [0.3.0] — 2026-11-23

### Added

- `chirat-watch --max-parallel N`: up to N runs at the same time, still at
  most one per workspace; every live run counts, also one a previous watcher
  started; whole number ≥ 1, default 1; recorded in
  `watcher.flags`, so `restart` keeps it. `status` reports it on the watcher
  line (`parallel: 1`).
- A workspace with a ready prompt that the cap holds back is `held`: a
  `held` line in `watch.log` and stdout (once per wait, at most every 10
  minutes, and again when the set of running workspaces changes; state in
  `held.seen`), and `next: wait (1 pending; limit 1, running: <ws>)` in
  `status`.

### Changed

- One queue per workspace. The watcher no longer blocks on a run: each run
  is a child process (its pid in the lock as `runner.pid`, the sixth file),
  and the pass goes on to the next workspace. A pass begins where the
  previous one stopped (round-robin), so under the default cap two
  workspaces with ready prompts take turns instead of the first in the
  config always winning.
- A finished run wakes the watcher, so the next pass starts at once instead
  of after the rest of the `--interval` sleep.
- A lock with `runner.pid` is live while its runner or its `claude` is
  alive; the watcher's pid no longer keeps it alive (a lock from 0.2.x is
  read as before). A stop (SIGINT/SIGTERM/SIGHUP) is forwarded to every
  live run; the watcher exits 130 once all of them have stopped.
- `restart` is refused while any run is live and names each; `--force`
  puts every run back to `pending`. When it has to KILL a watcher, it stops
  the surviving runners (TERM, so their prompts end `pending`) instead of
  `claude`'s groups directly.
- `tail` without a workspace, with several runs live, lists one
  `chirat-watch tail <name>` per line.
- `--once` waits for every run it started; a workspace the cap holds back
  waits for a free slot inside the pass, so under the default cap it behaves
  as before.

## [0.2.3] — 2026-11-10

### Changed

- Docs: the plugin is installed from the terminal (`claude plugin …`), the
  slash commands are the alternative; getting started shows how to begin
  with a repository that does not exist yet; the roadmap moves 0.3.0 to Now
  and names the commit guard's same-call gap as the next fix.

### Fixed

- `/next` verifies that an existing worktree is listed by `git worktree list`
  for the repository, and its branch, before working in it.
- The merge command in the status report switches to the default branch first.

## [0.2.2] — 2026-11-05

### Added

- `chirat-watch doctor <ws>` verifies one workspace's setup: includeIf, the
  identity git really uses, registration with the watcher, clones,
  `default_branch`, `notify_open`; a `FAIL` prints the command that fixes it.
  `doctor` without an argument adds one line per registered workspace.
- `chirat-init --repo` (repeatable), `--branch`, `--project`: clone the code
  repositories, set `default_branch` and `notify_open`. A clone with its own
  `AGENTS.md` or `CLAUDE.md` gets a pointer in the workspace `CLAUDE.md`.
- `chirat-init --no-commit`, and `-h` prints the whole header.

### Changed

- `chirat-init --git-name` / `--git-email` are the documented flags; `--name` /
  `--email` keep working.
- `chirat-init --ssh-key` adds `-o IdentitiesOnly=yes`, so a push cannot go out
  with another key the agent offers first.
- `chirat-init` makes the first commit itself (`docs: workspace bootstrap`).
- `chirat-init` prints Next steps that work when pasted: no `<…>` placeholders,
  quoted paths, the `includeIf` command, `mkdir -p` before registering, only
  the steps still to do, `doctor` last. The workspace path it prints is the
  physical one, the only one includeIf matches.
- Leaner template: a minimal allow list without chirat's own commands, no
  chirat example under `## Landing`, `docs/scope/` marked optional. The
  settings file is plain schema-only JSON; the hint to add your build and
  test commands lives in the workspace `CLAUDE.md` and the docs.
- `chirat-watch doctor` without an argument exits 1 when a registered
  workspace's summary line has a `FAIL`, like `doctor <ws>`; `warn` still
  does not count.
- `chirat-watch doctor <ws>`: the machine part lists only that workspace, and
  the `terminal-notifier` line no longer shows one workspace's `notify_open`.

### Fixed

- `doctor` identity check compared values, so a global `user.email` equal to
  the workspace's gave a false `ok` while the workspace `.gitconfig` (and its
  `core.sshCommand`) was not applied. It now checks where `user.email`,
  `user.name` and `core.sshCommand` come from.
- `doctor` without an argument: a registered path that is not a workspace, or
  no longer exists, is a `FAIL` and exits 1.

### Documentation

- README is a short introduction; the guide and reference moved to `docs/`.
- Public roadmap: `docs/roadmap.md`.

## [0.2.1] — 2026-11-02

### Fixed

- Commit guard: commands are read with a real shell-word lexer, so a quoted
  path with spaces (or `&`, `;`) is one word and `git -C "code with spaces"
  commit` is checked like a commit from inside the repo; `--git-dir` /
  `--work-tree` (also `GIT_DIR` / `GIT_WORK_TREE`), `cd` / `pushd` /
  `env -C`, `bash -c` and `eval` bodies, `$(…)`, backticks and here-documents
  are followed, including substitutions nested in quotes
  (`"${x:-"$(git push)"}"`), `-c` bodies with the caller's repository context
  (`GIT_DIR=… bash -c 'git commit'`, `env -C … sh -c`), and `cd` under
  pipelines or control flow (the directory is a set of candidates; a commit is
  checked against every one), background jobs, loops and functions: a `cd`
  behind `&` or in `coproc` changes nothing outside, a `cd` in a loop body,
  in a function, in `source`, in a `trap` or in an unresolved `eval` makes
  the directory unknown. The rule is a whitelist — only a top-level `cd`, the
  same `&&` chain and `if`/`case` branches move the set to a known place.
  The guard now fails closed: a commit whose repository it cannot tell (a
  variable or glob in the path, `cd` to an unresolved dir, a literal path
  that is not a repository, unbalanced quotes) is refused with the reason
  instead of let through. The shell state is tracked apart from the
  directory: after `source`, an unresolved `eval`, a function the hook could
  not follow or a `GIT_*` variable it could not carry, every later `git` /
  `npm` command in that shell is refused, `-C` or not; an exported git
  environment (`export GIT_DIR=…`) is followed like a prefix assignment;
  shells fed from pipes or heredocs (`… | sh`, `bash <<EOF`, `bash -s`) are
  refused, a shell given a script file is not; redirections are lexed with
  their quotes, so `git -C '>dir' commit` is a commit. A differential test
  (`plugin/tests/guard-corpus.sh`) runs every corpus line through the guard
  and through a real bash with `git` shimmed, and fails if anything the real
  run would commit in a dirty repository got past the guard.
- `chirat-watch --dry-run` writes nothing, as the README promised: it no
  longer recovers a stale lock for real (it prints `would set … pending` /
  `would remove lock …` and what would run next), it creates no `runs/`,
  lock, `LATEST`, `watch.log` or `*.seen` line, state dir or
  `watcher.pid` / `watcher.flags`, and it previews the same prompt a real
  pass would run: the prompts a recovery would re-queue compete with the
  pending ones in queue order (`chirat-prompt next --as-pending <file>…`,
  no writes) instead of being shown only when nothing else is pending.
- Stopping the watcher (signal, `restart --force`) waits for `claude`'s whole
  process group, not just `claude`: a child that outlives `claude` is sent
  KILL after the grace period, and only when nothing of the group is left is
  the prompt set back to `pending` and the lock released; otherwise, or when
  the group cannot be inspected, both are kept (`interrupted-alive`). A lock
  whose `claude` is dead but whose children run is live, not stale.
- `after:` no longer treats a deleted branch as merged: a run now records the
  branch head as `commit:` in its prompt (`/chirat:next` and the watcher),
  and once the branch is gone that commit must be in the default branch;
  the "a done prompt names the branch" and "a commit message mentions it"
  heuristics are removed. `after_mode: done` opts out for squash merges and
  older prompts, with a warning on every check and on the run.
  `chirat-prompt unset` removes a key.
- The `reviewer` agent and `/chirat:poll` read `plans_dir`, `status_dir` and
  `default_branch` from `.chirat/config` instead of assuming `docs/plans`,
  `docs/status` and `main`.

### Known limitations

- Commit guard: a function that commits, called through another function
  under a different git environment (`g() { f; }; GIT_DIR=… g`), is allowed.
- Commit guard: a function run as a `trap` handler after the environment
  changed (`trap f EXIT; export GIT_DIR=…`) is allowed.

Both are marked `known` in the guard corpus; the full list is in
[docs/safety.md](docs/safety.md#what-it-is-for).

## [0.2.0] — 2026-10-29

First public release. chirat was called *relay* before; the 0.1.x versions
were internal.

### Added

- Prompt files `<topic>.prompt-N.md` with front matter (`model`, `status`,
  `repo`, `branch`, `worktree`, `after`) and a queue that runs the next
  `pending` one; `after:` waits until a branch is merged; suffixed numbers
  (`5-fix`, `5b`) insert a prompt between two others; `chirat-prompt lint`
  and the watcher log misnamed files.
- `chirat-prompt` for reading and writing front matter, listing waiting
  prompts and checking `after:`; every `status` change is logged.
- `chirat-watch`, a self-hosted watcher that runs `claude -p` with the
  prompt's model on your own `claude` login, with `--once`, `--dry-run`,
  `--tmux`, locks, stale-lock recovery and clean interruption.
- Operations commands: `status`, `recover`, `logs`, `tail`, `doctor [--online]`,
  `restart` and `install`.
- Desktop notifications on macOS when a run ends (terminal-notifier 3.x or
  `osascript`), with a click action and the `notify_open` config key.
- `.chirat/` workspace state: `config` (`plans_dir`, `status_dir`,
  `default_branch`, `notify_open`), per-run logs, `LATEST` and `status.log`.
- Status files that end with `## Next for the human`: review, merge, landing
  steps from the workspace `CLAUDE.md`, and the prompts the merge releases.
- `chirat-init` and a workspace template (`CLAUDE.md`, `docs/WORKFLOW.md`,
  local settings that deny push and publish).
- Claude Code plugin: `/chirat:next`, `/chirat:handover`, `/chirat:poll`, a
  read-only `reviewer` agent pinned to `opus`, and a Bash hook that refuses
  push, publish (`npm`, `pnpm`, `yarn`) and commits containing workspace
  files.
- CI on macOS and Ubuntu, including macOS's Bash 3.2.
- README sections on Safety and Troubleshooting; `LICENSE` (MIT).

### Changed

- Renamed from *relay* to *chirat*: commands, `.chirat/` directory, plugin,
  `CHIRAT_*` variables and repository. Nothing is migrated automatically;
  `chirat-watch status` and `doctor` print each step, and the README has the
  upgrade path from relay.
- The default permission mode is `auto` instead of `acceptEdits`.

[Unreleased]: https://github.com/azatdavliatshin/chirat/compare/v0.6.0...HEAD
[0.6.0]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.6.0
[0.5.0]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.5.0
[0.4.0]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.4.0
[0.3.3]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.3.3
[0.3.2]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.3.2
[0.3.1]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.3.1
[0.3.0]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.3.0
[0.2.3]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.2.3
[0.2.2]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.2.2
[0.2.1]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.2.1
[0.2.0]: https://github.com/azatdavliatshin/chirat/releases/tag/v0.2.0
