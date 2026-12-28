# Safety

What a chirat run can and cannot do on your machine, which guards exist and
what they do not see. Back to the [README](../README.md); related:
[commands](commands.md) (the watcher and its flags),
[configuration](configuration.md), [troubleshooting](troubleshooting.md).

## What a run can do

- The watcher runs `claude -p` on **your** machine, with **your** `claude`
  login and your git credentials. The default `--permission-mode auto` means
  a classifier, not you, approves each action; with `--permission-prompts
  none` whatever it would ask about is denied and the run ends `blocked`.
- Refused in every mode, by a plugin hook: `git push` and `npm`/`pnpm`/`yarn`
  `publish`, however the command is wrapped (`git -C`, chains, `$(…)`,
  `bash -c`, `env`, …); and commits that include workspace planning files or
  `.claude/` ([Commit guard](#commit-guard)). The hook reads the **text** of
  each Bash command; it is not a sandbox. What it is for and what it does
  not see: [What it is for](#what-it-is-for).
- Not sandboxed: anything else a run decides to do, in the workspace and
  beyond — installing packages, network access, deleting files. For
  repositories you do not fully trust, or on a machine with sensitive data,
  run with `--permission-mode acceptEdits` and an explicit allow list in
  `.claude/settings.local.json` ([Permissions](#permissions)).
- Never use `--dangerously-skip-permissions`.
- You are responsible for what is merged and pushed: review the diff and the
  status file, then merge and push yourself.
- The watcher needs no server of its own, but Claude Code still talks to its
  service with your login.

## The automatic review

After a run ends `done`, the watcher starts a second headless session: the
plugin's `reviewer` agent (`claude -p … --agent chirat:reviewer --model …`),
from the workspace root, with the same permission mode, `--permission-prompts
none`, the same `claude` login and git credentials, and the plugin's hook.
The agent's own limits stay in force in that session: tools `Read`, `Grep`,
`Glob`, `Bash`, `Write` only (`Edit` and `NotebookEdit` disallowed); its
instructions allow Bash for `git -C <tree> diff / log / status` only and one
written file, the review in the status directory. Those Bash limits are
instructions to the model, not a sandbox; the permission mode and the hook
apply as in any run. It never changes a prompt's `status`, never writes or
queues a prompt and gates nothing; the merge is still yours.

Cost: every `done` run whose review is on is followed by a second session,
on another model (by default `opus`, or `fable` for an `opus` prompt), on the
same subscription and its rate limits. The workspace stays locked until the
review ends, so it gets no new prompt meanwhile and its run counts toward
`--max-parallel`. Turn it off per prompt with `review: off`, per workspace
with `review=off` in `.chirat/config` ([configuration](configuration.md#workspace-config)).

**Known limitations.** The review has no time limit: a review that hangs
holds the workspace's lock until you stop it (`chirat-watch stop --force`).
A stop during the review leaves the prompt `done` with no `review_verdict:`.
A stop that lands between the first notification and the start of the
review releases the lock and writes no line to `.chirat/LATEST` for that run:
the prompt is `done` and nothing is lost, only the line is missing. A review
whose process group cannot be stopped is handled like a run in the same
state: it ends `interrupted-alive` and the lock is kept.

## The draft review

`chirat-prompt draft-review <file>` starts one headless session of the
plugin's `prompt-reviewer` agent (`claude -p "Review draft <file> at <sha>"
--agent chirat:prompt-reviewer --model …`), from the workspace root, with
the permission mode of `CHIRAT_PERMISSION_MODE` (default `auto`),
`--permission-prompts none`, the same `claude` login and the plugin's hook.
Its tools are `Read`, `Grep`, `Glob`, `Bash`, `Write` (`Edit` and
`NotebookEdit` disallowed). Its instructions allow Bash only for
`git -C repos/<repo>` with `show`, `grep`, `ls-tree`, `rev-parse`, `log`,
`diff` or `status`, reading the code at the commit it is given and never the
working tree; no checkout, tests, build, network or redirection; one written
file, the draft review in the status directory, never inside `repos/` and
never the prompt. As with the branch reviewer, those limits are instructions
to the model, not a sandbox. The command itself never writes to the prompt
file; it writes the record and the session's `.json` / `.err` under
`.chirat/draft-reviews/`, and nothing to `.chirat/LATEST`, `status.log` or
`watch.log`.

The command takes no lock: it runs in the foreground of your terminal and
may run while the watcher runs a prompt of the same workspace. It shares
with that run the subscription and its rate limits, the workspace's status
directory (each writes its own file names) and the clone `repos/<repo>`,
which the draft review only reads by revision, so a run switching branches
does not change what it reads. A run's log commit takes along only that
prompt's own draft-review files. Ctrl-C ends `claude` and the command; no
record is written then.

**Known limitation.** `chirat-watch tail` follows the newest transcript of
the workspace; while a draft review runs beside a run, it may show the
review instead of the run.

## Permissions

The default is `auto`, because `acceptEdits` prefix rules cannot match
compound commands (`a && b`, `… | tail`) and deny them.
`--permission-prompts none` stays in every mode, so an unwatched run ends
`blocked` or `failed` instead of hanging. To fall back, pass
`--permission-mode acceptEdits` (or set `CHIRAT_PERMISSION_MODE`; the flag
wins) and allow every command a run needs in the workspace's
`.claude/settings.local.json`; the template allows `git`, `npm test` and a
few more ([the list](configuration.md#permissions-in-a-new-workspace)), and
denies `git push` and `npm publish`.

## Stopping the watcher

`stop` and `restart`, with or without `--force`, find the watcher by the id
in `watcher.pid`, or, when no live watcher is recorded, by the process in the
first pane of the tmux session `chirat`, and send it TERM, then KILL. With
`--force`, if the watcher had to be killed, the runs it left are stopped by
the ids in their locks (`runner.pid`, `claude.pid`). None of these ids is
checked against the process that now has it. After a watcher died without
cleaning up (kill -9, a crash, a reboot) a recorded id can belong to another
program; and whatever runs in a session named `chirat` is taken for the
watcher.

In that situation, look first: `chirat-watch status`, and `ps -p <pid>` for
the ids it shows. `chirat-watch recover` clears locks whose processes are
gone; it skips a lock whose recorded id is alive, even when that id now
belongs to something else, so it is not a remedy for a recycled id. Remove
`<workspace>/.chirat/lock` (or `watcher.pid`) by hand once you have looked.

- `stop` and `restart` without `--force` check for live runs and then stop
  the watcher; a run that starts in that instant is interrupted and its
  prompt goes back to `pending`.
- `stop --force` stops the runs of the watcher it stops. A run whose watcher
  is already gone is named, not stopped; end it yourself.

The roadmap plans to move stopping into the watcher itself, which removes
all of these ([roadmap](roadmap.md#next)).

## Commit guard

A `PreToolUse` hook on every Bash call. It also refuses push and publish:
the human is the only one who pushes.

### What it is for

The guard catches the ordinary ways an agent's Bash command commits in a
repository it did not mean to, or pushes or publishes — the command shapes
runs actually produce — and refuses what it cannot read. It is defense in
depth, not a sandbox: it does not stand up to a command written to get past
it.

What holds regardless of the hook: `git push` and `npm publish` are denied in
the workspace's `.claude/settings.local.json` ([Permissions](#permissions);
the deny rules are listed below), and the human merges every
branch.

**Known limitations.** The hook reads the text of each Bash command, so it
does not see:

- the contents of script files and programs it runs — `bash run.sh`, a
  Python or Node program, an `npm` script, a Makefile target can do
  anything, including push (a shell fed from a pipe, heredoc or stdin is
  refused instead, because its code is not in the command text);
- git plumbing such as `git send-pack`, `gh` commands that push (`gh pr
  create`, `gh repo sync`), and user-defined git aliases;
- a function that commits, called through another function under a
  different git environment (`f() { git commit …; }; g() { f; }; GIT_DIR=… g`);
- a function run as a `trap` handler after the environment changed
  (`trap f EXIT; export GIT_DIR=…`);
- a `git add` (or `commit -a`, or a pathspec on the commit) in the *same*
  Bash call as the commit: the hook inspects the index when the call starts,
  so a file added and committed in one command is not seen; the two-call
  form is.

`plugin/tests/guard-corpus.sh` runs every line of its corpus against a real
shell and fails when the guard allows something harmful; documented gaps are
the lines marked `known`.

It reads every simple command in the call with a small shell-word lexer:
`"…"`, `'…'`, `\x`, `$'…'`, comments and here-documents are understood, so a
quoted path with spaces or `&`/`;` is one word and `git commit -m "a; git
push"` is a commit, not a push; redirections (`>`, `2>&1`, `<<<`, `<<`) are
recognized only unquoted, so `git -C '>dir' commit` is a commit in `>dir`.
Commands are split on `&&`, `||`, `;`, `|`, `&` and newlines, including the
insides of `$( … )`, backticks, `${x:-$(…)}`, subshells, `bash -c '…'` /
`eval` bodies and unquoted heredoc bodies — after stripping `VAR=value` and
wrappers such as `env`, `command`, `sudo`, `nohup` and `time` — and git's
global options (`-C`, `-c`, `--git-dir`, `--work-tree`, `--no-pager`, …) are
walked to find the subcommand. Nothing is expanded or executed: a variable,
substitution, glob or `~user` leaves a word *unresolved*.

**Fail closed.** When the guard cannot tell which repository a commit targets
— an unresolved `-C` / `--git-dir` / `--work-tree` value, a `cd` to an
unresolved dir (or `cd -`), a literal path that is not a git repository — or
cannot tell what a git command does (`git $SUB`), or cannot parse the command
(unbalanced quotes, unterminated `$(`), it refuses with a one-line reason
(`chirat: cannot tell which repository this commits to; run git from the
repository directory`). A false refusal costs a retry; a false pass would
break the promise. The same holds for any `cd` the hook cannot follow — in a
loop, a function, a `trap` — the commit's target is unknown and the command
is refused.

**Two things are tracked, not one.** `-C` resolves an unknown *directory*:
after a `cd` the hook lost, `git -C <repo> commit` is checked against
`<repo>` and passes if it is clean. It does not resolve an unknown *shell*:
after code the hook could not read has run in the same shell — `source` /
`.`, `eval` of a variable, a function it could not follow, `shopt -s
expand_aliases`, an `export` / `unset` of a `GIT_*` variable it could not
carry — functions, aliases and the environment may all have changed, and
**every** later `git`, `npm`, `pnpm` or `yarn` command in that shell is
refused, with or without `-C`. Start a fresh command. A subshell, a pipeline
member, a background job or a `bash -c` body keeps its unknown state to
itself. `export GIT_DIR=<repo>/.git` (or `GIT_WORK_TREE`) with a literal
value is carried like `GIT_DIR=… git commit`, so the commit is checked where
it really goes. Every other `GIT_*` variable is not supported by the commit
check: as a prefix (`GIT_INDEX_FILE=x git commit`, also `GIT_AUTHOR_DATE=…`)
it refuses that commit — the reason says so and points at git's own option
(`--date`, `-m`) — and exported it makes the shell unknown. Some of these
move git's layout or the very index the guard inspects; others are
harmless, and a small allow-list of verified-harmless names may come later
(an allow-list, not a deny-list). A function whose body commits, called
directly under any git environment its body was read without — exported, a
prefix (`GIT_DIR=… f`), an `env` argument, resolved or not — is refused too.
A function is judged by all of its properties together — it moves, it
commits, it changes the shell, it runs a bare shell — and by the call's
environment; none of them hides another.

- **Push and publish, in any form:** `git push`, `git -C repos/x push`,
  `cd repos/x && git push`, `git status; git push`, `echo $(git push)`,
  `git -c k=v push --force`, `/usr/bin/git push`, and `npm publish`,
  `pnpm publish`, `yarn publish`, `yarn npm publish`. `git stash push`,
  `git log --grep push`, `echo git push` and `npm run publish-docs` pass.
- **Every `git commit`** in the call is checked against the repo it would
  commit to — the dir from `git -C`, `--git-dir` / `--work-tree` (also
  `GIT_DIR` / `GIT_WORK_TREE`, as a prefix or exported), an earlier `cd` /
  `pushd` / `env -C` in the chain, or the session's cwd.
- **Shells fed from a pipe, heredoc or stdin** are refused: `… | sh`,
  `… | bash -`, `bash -s`, `bash <<EOF`, `sh <<<"$X"`, `bash < file`, also
  behind `sudo`, `env`, `timeout`, `xargs` or inside `bash -c`. They run code
  the hook cannot see. A shell given a script file (`bash tests/run.sh`) is
  allowed, and the file is not read — see [Safety](#safety).
- **Without `jq` or `python3`** the command cannot be read: the commit check
  is skipped, but any text that looks like `git … push` or `npm … publish`
  is refused (false positives are possible, and the message says so).

The workspace template's deny rules (`Bash(git push)`, `Bash(git push *)`,
`Bash(git -C * push*)`, `Bash(npm publish*)` in
`.claude/settings.local.json`) are a second layer behind the hook. Workspaces
created before this version should add the first and third rules by hand.

A commit is refused while these workspace files are staged:

| Staged path | Code repository | Workspace repository (`HEAD` has `docs/WORKFLOW.md`) |
|---|---|---|
| `.claude/`, `.planning/`, `*.local.md`, `settings.local.json`, `.DS_Store`, `.chirat/lock/` | refused | refused |
| rest of `.chirat/` | refused | allowed (the run log) |
| `docs/**/*.prompt-*.md`, `docs/WORKFLOW.md`, `docs/PARKED.md`, `docs/scope/BASELINE_*.md` | refused (other `docs/` files are fine) | allowed |
