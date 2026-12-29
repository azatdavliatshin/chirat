# Upgrading

Routine updates, the plugin cache, the move from the earlier name *relay*,
and stopping and restarting the watcher safely. Back to the
[README](../README.md); related: [commands](commands.md),
[troubleshooting](troubleshooting.md).

## Routine update

Pull the clone (`git -C ~/code/chirat-src pull`); on `main`, the default
branch, it brings the latest release. The installed commands are
symlinks into the clone, so they update with it; restart a running watcher
with `chirat-watch restart` (see below). **The plugin** depends on how the
marketplace was added:

- from the local clone path
  (`claude plugin marketplace add ~/code/chirat-src`, the README's way): the
  plugin is read from the clone in place, so the pull updates it too. A new
  Claude Code session picks it up; `claude plugin update` has nothing to do.
- from GitHub (`claude plugin marketplace add azatdavliatshin/chirat`): the
  plugin is a cached copy; run `claude plugin update chirat@chirat` when the
  version changed.

Coming from 0.3.2 or earlier, run `chirat-watch install` once more to get
`chirat-init` on `PATH`.

## Stopping and restarting the watcher

`chirat-watch stop` stops the watcher and kills its tmux session, then
prints the flags it ran with and the command that starts it again
(`start again with: chirat-watch start --max-parallel 3`). It is refused while
any run is live, and names every one; `--force` stops the watcher anyway,
with its runs, and puts each prompt back to `pending` where the run could be
stopped. A run whose watcher is already gone is not stopped: it is named, and
the forced stop exits 1 — end it yourself
([safety](safety.md#stopping-the-watcher)). A run that does not stop, or a
lock left for the next start's recovery, gets its own line. Prefer waiting
for the runs to end. With no live watcher recorded, the process in the first
pane of the tmux session `chirat` is taken for the watcher. `stop` also stops
a watcher started in the foreground; without tmux on `PATH` the command it
prints is the foreground one (`run again with: chirat-watch …`).

`chirat-watch restart` stops the watcher the same way and starts it again
with the same flags; refused the same way, and with `--force` a run whose
watcher is already gone is left running for the new watcher. A flag given to
it replaces the kept one of that name: `chirat-watch restart --max-parallel 3`
keeps the other flags and changes the cap. A bad value is reported before
anything is stopped.

Stopping by `tmux kill-session` or Ctrl-C has none of these checks: it
interrupts a live run without saying so. It triggers the same interruption
handling for each run: TERM to `claude`'s whole process group, a wait of up to `CHIRAT_STOP_GRACE` seconds (default 15), KILL, and
another wait; only when nothing of the group is left does the prompt go back
to `pending`, the lock get released and `interrupted` get logged. If anything
survives, or the group cannot be inspected, that prompt and lock stay as they
are and the log says `interrupted-alive`; the next start waits for that
group. Run `chirat-watch status` to see the state.

## From 0.5.0

One more notification per run: `chirat: started`, sent when `claude` starts,
before the ones that come when the run and its review end. With
`terminal-notifier` the later ones replace it. For one notification per run,
set `notify=end` in `.chirat/config`
([configuration](configuration.md#notifications)). Restart the watcher
(`chirat-watch restart`) to pick it up.

Draft reviews need nothing: a draft is reviewed only when you run
`chirat-prompt draft-review` ([prompts](prompts.md#reviewing-a-draft)).

Run `chirat-watch install` once more to get the new `chirat` command on
`PATH` ([commands](commands.md#one-command)); `chirat-watch doctor` warns
until you do.

## From 0.4.x

Nothing to do. `chirat-watch status` may show an `archive: N closed prompts`
line right after the upgrade: those are `done` prompts whose branch is
merged. Archiving them with `chirat-prompt archive <ws>` is optional; a
workspace that never does behaves as before ([prompts](prompts.md#archive)).

## From 0.3.x

0.4.0 reviews every `done` run automatically, existing workspaces included:
right after the run, still inside its lock, the watcher starts the plugin's
read-only `reviewer` agent on another model, writes `review_verdict:` into the
prompt and sends a second notification
([workflow](workflow.md#models-and-reviews)). Update the plugin
(the pull does it if it is read from the clone, otherwise
`claude plugin update chirat@chirat`) and restart the watcher
(`chirat-watch restart`), so the agent and the runner match.

- **Cost.** Each `done` run is followed by a second session (by default
  `opus`, or `fable` for an `opus` prompt) on the same subscription. Turn it
  off per workspace with `review=off` in `.chirat/config`, per prompt with
  `review: off`; pick the model with `review_model:` / `review_model=`
  ([configuration](configuration.md#workspace-config)).
- **The workspace is busy until the review ends.** The lock is held through
  the review, so the next prompt of that workspace waits for it, and the run
  counts toward `--max-parallel` meanwhile.
- **Review files have a new name:** `<status_dir>/YYYY-MM-DD-<topic>.review.md`
  (was `YYYY-MM-DD-review-<topic>.md`). Older files are kept; neither shape is
  ever taken for a status file any more.
- **The agent no longer pins `opus`.** Asked by hand, the `reviewer` agent
  runs on the session's model.

With `review=off` the watcher writes exactly what 0.3.3 wrote.

## From 0.2.x

In 0.3.0 each workspace has its own queue. Restart the watcher after updating
(`chirat-watch restart`) so the new code runs. The default `--max-parallel 1`
still runs one prompt at a time, but two workspaces with ready prompts now
take turns instead of the first in the config always going first, and a run
that finishes starts the next pass at once. A workspace held back by the cap
says so in `status` (`next: wait (1 pending; limit 1, running: …)`) and in the
log (`held`). To run several workspaces at once:
`chirat-watch restart --max-parallel 2`; later restarts keep it. Parallel runs share the subscription's rate limits, which is why
the default is 1. A lock left by a 0.2.x watcher (no `runner.pid`) is still
read and recovered.

## From relay

The earlier name; nothing is migrated automatically — `chirat-watch status`
and `doctor` print each command until it is done, and the watcher skips a
workspace that still has `.relay/`.

1. Stop the old watcher: `relay-watch status` must show no live run, then
   `tmux kill-session -t relay`.
2. Merge or pull this version into your clone.
3. Remove the old symlinks (`rm ~/.local/bin/relay-watch
   ~/.local/bin/relay-prompt`) and run `bin/chirat-watch install`.
4. Move the config: `mv ~/.config/relay ~/.config/chirat`; optionally the
   state too: `mv ~/.local/state/relay ~/.local/state/chirat` (with
   `$XDG_CONFIG_HOME` / `$XDG_STATE_HOME` instead of `~/.config` /
   `~/.local/state` if you set them). Rename any `RELAY_*` variable to
   `CHIRAT_*`; the old names are ignored.
5. Per workspace: `git mv .relay .chirat && sed -i.bak
   's#^\.relay/#.chirat/#' .gitignore && rm .gitignore.bak`, and in
   `.claude/settings.local.json` change `Bash(relay-prompt *)` to
   `Bash(chirat-prompt *)`. If `.relay/lock/` exists, a run from the old
   watcher may still be live: check it first, do not move.
6. Plugin, in Claude Code: `/plugin uninstall relay@relay`,
   `/plugin marketplace remove relay`, add the marketplace again (see
   [getting started](getting-started.md#4-install-the-plugin-terminal)),
   `/plugin install chirat@chirat`.
7. The GitHub repository was renamed too; old URLs redirect, but update
   existing clones: `git remote set-url origin
   https://github.com/azatdavliatshin/chirat` (or the ssh form), and if the
   marketplace was added by GitHub name rather than a local path:
   `claude plugin marketplace remove chirat && claude plugin marketplace
   add azatdavliatshin/chirat`.
8. `chirat-watch doctor --online`, then start the watcher:
   `chirat-watch start`.

## From 0.x

The run log moved from `docs/status/` to `.chirat/`. Per workspace,
`git mv docs/status/runs .chirat/runs && git mv docs/status/LATEST .chirat/LATEST`
(what exists; `status` and `doctor` warn until then), then
`chirat-watch restart`.
