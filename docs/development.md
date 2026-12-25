# Development

Tests, linting, plugin validation, platforms and CI, and how reports against
the commit guard are handled. Back to the [README](../README.md); related:
[safety](safety.md), [commands](commands.md).

Planned work is in the [roadmap](roadmap.md); requests go to GitHub issues.

Run from the root of the clone:

```bash
bash tests/chirat-watch.sh && bash tests/chirat-init.sh && bash plugin/tests/run.sh
shellcheck bin/chirat-watch bin/chirat-init plugin/bin/chirat-prompt plugin/lib/notify.sh \
  plugin/hooks/guard-commit.sh tests/*.sh plugin/tests/*.sh
claude plugin validate plugin
```

CI (`.github/workflows/ci.yml`): all of the above on `ubuntu-latest` and
`macos-latest`, plus the suites under macOS's `/bin/bash` (3.2).
CI installs shellcheck 0.12.0 on both systems (a release binary, checksum
verified); a local run with another version can differ.

## Branches and releases

- `main` moves only at a release: its tip is always a tagged release, so a
  clone or a pull of the default branch gives the last release.
- Development happens on `next`. A change is a branch from `next`: push the
  branch, wait for CI on it, then merge it into `next`. Pull requests target
  `next`.
- A release: the version and CHANGELOG commit lands on `next`; with CI green
  on `next`, `main` is fast-forwarded to it
  (`git checkout main && git merge --ff-only next`), tagged `vX.Y.Z`, and
  `main` and the tag are pushed. Right after a release `main` and `next`
  point at the same commit.
- To try unreleased work: `git -C ~/code/chirat-src checkout next`. Nothing
  is promised about `next` beyond "CI was green on each merged branch".

Reports against the commit guard: a new bypass is first added to
`plugin/tests/guard-corpus.txt`. It is fixed when the fix is local to one
rule; otherwise the line is marked `known` and the shape is listed under
[Known limitations](safety.md#what-it-is-for). The hook is not extended to model more
of the shell in a patch release.
