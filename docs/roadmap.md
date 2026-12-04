# Roadmap

What chirat is working toward. These are plans, not promises: the order
may change, items may be dropped, and nothing here has a date. Shipped
changes are listed in [CHANGELOG](../CHANGELOG.md).

Ideas and requests are welcome as GitHub issues.

## Now — review of draft prompts

The reviewer that reads every finished run since 0.4.0 also reads a prompt
while it is still `draft`, before you do: against the code it names and the
plan it comes from. "go" stays yours.

## Next

- **A documented run record:** what was asked, which model ran it, what the
  review said, and which commits came out of it, in a stable format other
  tools can read.
- **Stopping through the watcher.** `stop` and `restart` ask the watcher,
  which stops its own runs; no process ids read back from files.

## Later — under consideration

- **Machine verification and a time budget per run:** an optional
  `verify=<command>` the watcher runs on the branch after a run, and an
  optional `timeout:` per prompt.
- **Single-repository mode:** plans next to the code, for people who don't
  want a separate workspace folder.
- **Other executors:** whether another coding agent's CLI can stand in for
  Claude Code (the commit guard has no equivalent there, so the safety
  story would differ).
- **A more readable `chirat-watch status`.**
- **Release automation** (conventional commits, generated changelog).

## Not planned

- Shared queues, distributed execution or team coordination: chirat runs
  on one person's machine.
- Merging, pushing or publishing on your behalf: those stay your
  decisions.
- Extending the commit guard to follow `git add` and `git commit` in one
  command. It stays a
  [known limitation](safety.md#what-it-is-for): the guard is defense in
  depth against accidents, and pushes stay denied in settings.
