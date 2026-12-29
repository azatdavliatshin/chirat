#!/usr/bin/env bash
# Tests for bin/chirat-prompt and hooks/guard-commit.sh in a throwaway workspace.
# Usage: plugin/tests/run.sh

set -uo pipefail
unset CDPATH

here=$(cd "$(dirname "$0")" && pwd)
plugin=$(dirname "$here")
rp=$plugin/bin/chirat-prompt
guard=$plugin/hooks/guard-commit.sh

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

ok() { pass=$((pass + 1)); echo "ok   $1"; }
ko() { fail=$((fail + 1)); echo "FAIL $1"; [ $# -gt 1 ] && echo "     $2"; }

eq() { # eq <name> <expected> <actual>
  if [ "$2" = "$3" ]; then ok "$1"; else ko "$1" "expected [$2], got [$3]"; fi
}

# --- workspace layout ----------------------------------------------------

ws=$tmp/ws
mkdir -p "$ws"/docs/{plans,status} "$ws"/repos
echo "# WORKFLOW" >"$ws/docs/WORKFLOW.md"

prompt() { # prompt <name> <status> <mtime YYYYMMDDhhmm>
  cat >"$ws/docs/plans/$1" <<EOF
---
model: sonnet
status: $2        # pending | running | blocked | done | failed
repo: demo
branch: feat/x
---
# Body of $1

status: not front matter
EOF
  touch -t "$3" "$ws/docs/plans/$1"
}

prompt demo.prompt-1.md "done" 202601010000
prompt demo.prompt-2.md pending 202601030000
prompt other.prompt-2.md pending 202601020000
prompt demo.prompt-3.md failed 202601040000
prompt other.prompt-4.md blocked 202601050000
prompt other.prompt-5.md pending 202601060000
echo "notes, not a prompt" >"$ws/docs/plans/demo.md"

# --- chirat-prompt get ----------------------------------------------------

eq "get status strips comment" pending "$("$rp" get "$ws/docs/plans/demo.prompt-2.md" status)"
eq "get branch" feat/x "$("$rp" get "$ws/docs/plans/demo.prompt-2.md" branch)"
if "$rp" get "$ws/docs/plans/demo.prompt-2.md" worktree >/dev/null 2>&1; then
  ko "get missing key exits non-zero"
else
  ok "get missing key exits non-zero"
fi
if "$rp" get "$ws/docs/plans/demo.md" status >/dev/null 2>&1; then
  ko "get without front matter exits non-zero"
else
  ok "get without front matter exits non-zero"
fi

# --- chirat-prompt next ---------------------------------------------------

eq "next: lowest number, then oldest mtime" \
  "$ws/docs/plans/other.prompt-2.md" "$("$rp" next "$ws")"

# --- chirat-prompt set ----------------------------------------------------

f=$ws/docs/plans/other.prompt-2.md
before_body=$(sed -n '/^# Body/,$p' "$f")
"$rp" set "$f" status running
eq "set existing key" running "$("$rp" get "$f" status)"
eq "set keeps trailing comment" \
  "status: running        # pending | running | blocked | done | failed" "$(grep '^status:' "$f" | head -n 1)"
eq "set leaves body untouched" "$before_body" "$(sed -n '/^# Body/,$p' "$f")"
eq "set touches only front matter" "status: not front matter" "$(grep '^status: not' "$f")"

"$rp" set "$f" worktree plugin
eq "set adds missing key" plugin "$("$rp" get "$f" worktree)"
eq "added key stays inside front matter" 2 "$(grep -c '^---$' "$f")"

eq "next skips running" "$ws/docs/plans/demo.prompt-2.md" "$("$rp" next "$ws")"

"$rp" set "$ws/docs/plans/demo.prompt-2.md" status "done"
eq "next skips done, failed and blocked" "$ws/docs/plans/other.prompt-5.md" "$("$rp" next "$ws")"

"$rp" set "$ws/docs/plans/other.prompt-5.md" status blocked
if out=$("$rp" next "$ws"); then
  ko "next exits 1 when nothing is pending" "printed $out"
else
  eq "next exits 1 when nothing is pending" "" "$out"
fi

# --- chirat-prompt set keeps the file mode (GNU/BSD stat) ---------------------

mf=$ws/docs/plans/mode.prompt-1.md
prompt mode.prompt-1.md pending 202601070000
chmod 0640 "$mf"
"$rp" set "$mf" status running
mode=$(stat -c %a "$mf" 2>/dev/null || stat -f %Lp "$mf")
eq "set keeps file mode 0640" 640 "$mode"
eq "set leaves a single front matter" 2 "$(grep -c '^---$' "$mf")"
eq "set writes no stat output" 0 "$(grep -c -i -e 'File:' -e 'Device' "$mf")"
eq "set status after mode test" running "$("$rp" get "$mf" status)"

# --- chirat-prompt next --as-pending --------------------------------------
# The named files count as pending for one call, nothing is written, and the
# usual ordering decides between them and the really pending ones.

nws=$tmp/np
mkdir -p "$nws/docs/plans" "$nws/repos"
nprompt() { # nprompt <name> <status> <mtime YYYYMMDDhhmm>
  printf -- '---\nstatus: %s\nrepo: demo\nbranch: feat/x\n---\n# %s\n' "$2" "$1" >"$nws/docs/plans/$1"
  touch -t "$3" "$nws/docs/plans/$1"
}
nprompt a.prompt-1.md running 202601010000
nprompt a.prompt-2.md pending 202601010000
nprompt a.prompt-3.md running 202601010000
nprompt b.prompt-2.md running 202601010000
nprompt notes.md running 202601010000
nsnap() { # names, mtimes and contents of the plans dir
  local f
  for f in "$nws"/docs/plans/*; do printf '%s %s %s\n' "$f" "$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f")" "$(cksum <"$f")"; done
}
nbefore=$(nsnap)
eq "as-pending: without it, the pending one" "$nws/docs/plans/a.prompt-2.md" "$("$rp" next "$nws")"
eq "as-pending: a relative path counts as pending" "$nws/docs/plans/a.prompt-1.md" "$("$rp" next "$nws" --as-pending docs/plans/a.prompt-1.md)"
eq "as-pending: an absolute path too" "$nws/docs/plans/a.prompt-1.md" "$("$rp" next "$nws" --as-pending "$nws/docs/plans/a.prompt-1.md")"
eq "as-pending: ./ is dropped" "$nws/docs/plans/a.prompt-1.md" "$("$rp" next "$nws" --as-pending ./docs/plans/a.prompt-1.md)"
eq "as-pending: a really pending lower number wins" "$nws/docs/plans/a.prompt-2.md" "$("$rp" next "$nws" --as-pending docs/plans/a.prompt-3.md)"
eq "as-pending: several files, the lowest wins" "$nws/docs/plans/a.prompt-1.md" "$("$rp" next "$nws" --as-pending docs/plans/a.prompt-3.md docs/plans/a.prompt-1.md)"
eq "as-pending: same number — counts as rewritten now, the older pending one wins" "$nws/docs/plans/a.prompt-2.md" "$("$rp" next "$nws" --as-pending docs/plans/b.prompt-2.md)"
eq "as-pending: a file outside the name pattern is ignored" "$nws/docs/plans/a.prompt-2.md" "$("$rp" next "$nws" --as-pending docs/plans/notes.md)"
eq "as-pending: status on disk untouched" running "$("$rp" get "$nws/docs/plans/a.prompt-1.md" status)"
eq "as-pending: nothing written (names, mtimes, contents)" "$nbefore" "$(nsnap)"
"$rp" set "$nws/docs/plans/a.prompt-1.md" after dep
eq "as-pending: an unmet after: still holds it back" "$nws/docs/plans/a.prompt-2.md" "$("$rp" next "$nws" --as-pending docs/plans/a.prompt-1.md 2>/dev/null)"
"$rp" set "$nws/docs/plans/a.prompt-2.md" status "done"
if out=$("$rp" next "$nws" --as-pending docs/plans/a.prompt-1.md 2>/dev/null); then ko "as-pending: only held-back candidates → exit 1" "picked $out"; else ok "as-pending: only held-back candidates → exit 1"; fi
"$rp" next "$nws" --bogus >/dev/null 2>&1
eq "as-pending: an unknown flag is a usage error" 64 $?

# --- guard-commit.sh -----------------------------------------------------

repo=$ws/repos/demo
git init -q -b main "$repo"

hook() { # hook <cwd> <command>; prints exit code
  local json
  json=$(printf '{"hook_event_name":"PreToolUse","tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s"}}' "$1" "$2")
  "$guard" <<<"$json" 2>"$tmp/stderr" >/dev/null
  echo $?
}

echo "code" >"$repo/main.sh"
git -C "$repo" add main.sh
eq "guard allows a normal file" 0 "$(hook "$repo" "git commit -m test")"

mkdir -p "$repo/.claude"
echo "{}" >"$repo/.claude/settings.local.json"
git -C "$repo" add -f .claude/settings.local.json
eq "guard refuses settings.local.json" 2 "$(hook "$repo" "git commit -m test")"
if grep -q "settings.local.json" "$tmp/stderr"; then
  ok "guard names the offending path"
else
  ko "guard names the offending path" "$(cat "$tmp/stderr")"
fi
eq "guard handles cd <repo> && git commit" 2 "$(hook "$ws" "cd repos/demo && git commit -m test")"
eq "guard ignores non-commit commands" 0 "$(hook "$repo" "git status")"
git -C "$repo" rm -q --cached .claude/settings.local.json

git -C "$repo" -c user.name=t -c user.email=t@t commit -q -m init
mkdir -p "$repo/docs/scope" "$repo/docs/plans"
echo "x" >"$repo/docs/README.md"
git -C "$repo" add docs/README.md
eq "guard allows a plain docs/README.md" 0 "$(hook "$repo" "git commit -m test")"

echo "x" >"$repo/docs/plans/demo.prompt-1.md"
git -C "$repo" add docs/plans/demo.prompt-1.md
eq "guard refuses docs/**/*.prompt-*.md" 2 "$(hook "$repo" "git commit -m test")"
if grep -q "docs/plans/demo.prompt-1.md" "$tmp/stderr" && ! grep -q "docs/README.md" "$tmp/stderr"; then
  ok "guard reports only the prompt path"
else
  ko "guard reports only the prompt path" "$(cat "$tmp/stderr")"
fi
git -C "$repo" rm -q --cached docs/plans/demo.prompt-1.md

for wsfile in docs/WORKFLOW.md docs/PARKED.md docs/scope/BASELINE_2026-01-01.md; do
  echo "x" >"$repo/$wsfile"
  git -C "$repo" add "$wsfile"
  eq "guard refuses $wsfile" 2 "$(hook "$repo" "git commit -m test")"
  git -C "$repo" rm -q --cached "$wsfile"
done
eq "guard allows docs/README.md alone again" 0 "$(hook "$repo" "git commit -m test")"
git -C "$repo" rm -q --cached docs/README.md

plain=$tmp/plain
git init -q -b main "$plain"
mkdir -p "$plain/docs"
echo "x" >"$plain/docs/guide.md"
git -C "$plain" add docs/guide.md
eq "guard allows docs/ outside a workspace" 0 "$(hook "$plain" "git commit -m test")"
echo "x" >"$plain/docs/x.prompt-2.md"
git -C "$plain" add docs/x.prompt-2.md
eq "guard refuses prompt files outside a workspace too" 2 "$(hook "$plain" "git commit -m test")"
git -C "$plain" rm -q --cached docs/x.prompt-2.md

echo "x" >"$plain/notes.local.md"
git -C "$plain" add -f notes.local.md
eq "guard refuses *.local.md anywhere" 2 "$(hook "$plain" "git commit -m test")"

# A workspace repo (top level has docs/WORKFLOW.md) may commit its own docs.
wsrepo=$tmp/wsrepo
git init -q -b main "$wsrepo"
mkdir -p "$wsrepo/docs/plans"
echo "x" >"$wsrepo/docs/WORKFLOW.md"
echo "x" >"$wsrepo/docs/plans/x.prompt-1.md"
echo "x" >"$wsrepo/docs/PARKED.md"
git -C "$wsrepo" add docs
git -C "$wsrepo" -c user.name=t -c user.email=t@t commit -q -m init
echo "y" >>"$wsrepo/docs/WORKFLOW.md"
echo "y" >"$wsrepo/docs/plans/x.prompt-2.md"
git -C "$wsrepo" add docs
eq "guard lets a workspace repo commit docs/ planning files" 0 "$(hook "$wsrepo" "git commit -m test")"
mkdir -p "$wsrepo/.claude"
echo "{}" >"$wsrepo/.claude/settings.local.json"
echo "x" >"$wsrepo/.DS_Store"
git -C "$wsrepo" add -f .claude/settings.local.json .DS_Store
eq "guard still refuses .claude and .DS_Store in a workspace repo" 2 "$(hook "$wsrepo" "git commit -m test")"
if grep -q "settings.local.json" "$tmp/stderr" && grep -q ".DS_Store" "$tmp/stderr" && ! grep -q "docs/" "$tmp/stderr"; then
  ok "guard reports only the non-docs paths in a workspace repo"
else
  ko "guard reports only the non-docs paths in a workspace repo" "$(cat "$tmp/stderr")"
fi

# --- after: ----------------------------------------------------------------

aws=$tmp/aws
mkdir -p "$aws"/docs/plans "$aws"/repos
ar=$aws/repos/demo
git init -q -b main "$ar"
git -C "$ar" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$ar" branch merged-b
git -C "$ar" checkout -q -b open-b
git -C "$ar" -c user.name=t -c user.email=t@t commit -q --allow-empty -m open
git -C "$ar" checkout -q main
aprompt() { # aprompt <name> <after>
  printf -- '---\nmodel: sonnet\nstatus: pending\nrepo: demo\nbranch: feat/y\nafter: %s\n---\n# %s\n' "$2" "$1" >"$aws/docs/plans/$1"
}
ap=$aws/docs/plans/a.prompt-1.md
aprompt a.prompt-1.md open-b
if out=$("$rp" next "$aws" 2>/dev/null); then ko "after: unmerged branch is skipped" "picked $out"; else ok "after: unmerged branch is skipped"; fi
eq "waiting lists the unmerged branch" "$ap	after=open-b	branch open-b is not merged into main" "$("$rp" waiting "$aws")"
eq "check exits 1 on an unmerged branch" 1 "$("$rp" check "$aws" "$ap" >/dev/null; echo $?)"
aprompt a.prompt-1.md merged-b
eq "after: merged branch is picked" "$ap" "$("$rp" next "$aws")"
eq "waiting is empty when satisfied" "" "$("$rp" waiting "$aws")"
eq "check exits 0 when merged" 0 "$("$rp" check "$aws" "$ap" >/dev/null; echo $?)"
git -C "$ar" branch -q -D merged-b
init_sha=$(git -C "$ar" rev-parse main)
open_sha=$(git -C "$ar" rev-parse open-b)
bp=$aws/docs/plans/b.prompt-0.md
no_commit_reason="branch merged-b is gone and no result commit is recorded; merge it or set \`after_mode: done\`"
check_reason() { "$rp" check "$aws" "$ap" 2>/dev/null; }
printf -- '---\nmodel: sonnet\nstatus: done\nrepo: demo\nbranch: merged-b\n---\n' >"$bp"
if out=$("$rp" next "$aws" 2>/dev/null); then ko "after: deleted branch without a recorded commit is unmet" "picked $out"; else ok "after: deleted branch without a recorded commit is unmet"; fi
eq "after: waiting gives the reason" "$ap	after=merged-b	$no_commit_reason" "$("$rp" waiting "$aws" 2>/dev/null)"
"$rp" set "$bp" commit "$init_sha"
eq "after: deleted branch whose recorded commit is in main is met" "$ap" "$("$rp" next "$aws")"
eq "check exits 0 on a recorded, merged commit" 0 "$("$rp" check "$aws" "$ap" >/dev/null; echo $?)"
"$rp" set "$bp" commit "$open_sha"
eq "after: recorded commit not in main is unmet" "branch merged-b is gone and its result commit ${open_sha:0:7} is not merged into main" "$(check_reason)"
"$rp" set "$bp" commit 0123456789abcdef0123456789abcdef01234567
eq "after: recorded commit unknown to the repo is unmet" "branch merged-b is gone and its result commit 0123456789abcdef0123456789abcdef01234567 is not in repos/demo" "$(check_reason)"
"$rp" unset "$bp" commit
eq "unset removes the key" 1 "$("$rp" get "$bp" commit >/dev/null 2>&1; echo $?)"
eq "unset keeps the front matter intact" "---
model: sonnet
status: done
repo: demo
branch: merged-b
---" "$(cat "$bp")"
eq "after: after unset the reason is back" "$no_commit_reason" "$(check_reason)"
# A done prompt of another repository is never the result, even with the same branch name.
git init -q -b main "$aws/repos/other"
git -C "$aws/repos/other" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
printf -- '---\nmodel: sonnet\nstatus: done\nrepo: other\nbranch: merged-b\ncommit: %s\n---\n' "$(git -C "$aws/repos/other" rev-parse main)" >"$aws/docs/plans/o.prompt-0.md"
eq "after: a done prompt of another repo is not the result" "$no_commit_reason" "$(check_reason)"
rm -f "$aws/docs/plans/o.prompt-0.md"
# Several results on one branch: the last in queue order decides.
"$rp" set "$bp" commit "$init_sha"
printf -- '---\nmodel: sonnet\nstatus: done\nrepo: demo\nbranch: merged-b\ncommit: %s\n---\n' "$open_sha" >"$aws/docs/plans/b.prompt-7.md"
eq "after: with several results the last in queue order decides" "branch merged-b is gone and its result commit ${open_sha:0:7} is not merged into main" "$(check_reason)"
rm -f "$aws/docs/plans/b.prompt-7.md"
# after_mode: done — satisfied by a done prompt, with a warning; never silent.
amprompt() { # amprompt <after> <after_mode>
  printf -- '---\nmodel: sonnet\nstatus: pending\nrepo: demo\nbranch: feat/y\nafter: %s\nafter_mode: %s\n---\n' "$1" "$2" >"$ap"
}
"$rp" unset "$bp" commit
amprompt merged-b "done"
eq "after_mode: done — deleted branch with a done prompt is met" "$ap" "$("$rp" next "$aws" 2>"$tmp/stderr")"
if grep -q "after_mode: done — merged-b counts as satisfied because docs/plans/b.prompt-0.md is done; this does not prove a merge into main" "$tmp/stderr"; then ok "after_mode: done — next warns"; else ko "after_mode: done — next warns" "$(cat "$tmp/stderr")"; fi
eq "after_mode: done — check exits 0" 0 "$("$rp" check "$aws" "$ap" 2>"$tmp/stderr" >/dev/null; echo $?)"
if grep -q "does not prove a merge" "$tmp/stderr"; then ok "after_mode: done — check warns"; else ko "after_mode: done — check warns" "$(cat "$tmp/stderr")"; fi
eq "after_mode: done — waiting lists nothing" "" "$("$rp" waiting "$aws" 2>"$tmp/stderr")"
if grep -q "does not prove a merge" "$tmp/stderr"; then ok "after_mode: done — waiting warns"; else ko "after_mode: done — waiting warns" "$(cat "$tmp/stderr")"; fi
printf -- '---\nmodel: sonnet\nstatus: done\nrepo: demo\nbranch: open-b\n---\n' >"$aws/docs/plans/d.prompt-0.md"
amprompt open-b "done"
eq "after_mode: done — an existing, unmerged branch (squash merge) is met" "$ap" "$("$rp" next "$aws" 2>/dev/null)"
amprompt open-b merged
eq "after_mode: merged — the same branch stays unmet" "branch open-b is not merged into main" "$(check_reason)"
"$rp" set "$aws/docs/plans/d.prompt-0.md" status failed
amprompt open-b "done"
eq "after_mode: done — a failed prompt does not satisfy it" "branch open-b: no done prompt with repo: demo and branch: open-b (after_mode: done)" "$(check_reason)"
rm -f "$aws/docs/plans/d.prompt-0.md"
amprompt merged-b squashed
eq "after_mode: unknown value is unmet" "after_mode: unknown value 'squashed' (merged | done)" "$(check_reason)"
if out=$("$rp" next "$aws" 2>/dev/null); then ko "after_mode: unknown value is never picked" "picked $out"; else ok "after_mode: unknown value is never picked"; fi
aprompt a.prompt-1.md never-b
if out=$("$rp" next "$aws" 2>"$tmp/stderr"); then ko "after: never-existing branch is skipped" "picked $out"; else ok "after: never-existing branch is skipped"; fi
if grep -q "never-b does not exist" "$tmp/stderr"; then ok "after: never-existing branch warns"; else ko "after: never-existing branch warns" "$(cat "$tmp/stderr")"; fi
eq "after: never-existing branch gives the result-commit reason" "branch never-b is gone and no result commit is recorded; merge it or set \`after_mode: done\`" "$(check_reason)"
printf -- '---\nmodel: sonnet\nstatus: pending\nrepo: demo\nbranch: feat/z\n---\n' >"$aws/docs/plans/c.prompt-2.md"
eq "next skips a waiting prompt for a later free one" "$aws/docs/plans/c.prompt-2.md" "$("$rp" next "$aws" 2>/dev/null)"

# --- suffixed prompt numbers, lint -----------------------------------------

sws=$tmp/sws
mkdir -p "$sws/docs/plans"
sprompt() { # sprompt <name> <status>
  printf -- '---\nmodel: sonnet\nstatus: %s\nrepo: demo\nbranch: feat/x\n---\n' "$2" >"$sws/docs/plans/$1"
}
eq "lint exits 0 on a clean workspace" 0 "$("$rp" lint "$sws" >/dev/null; echo $?)"
sprompt s.prompt-6.md pending
sprompt s.prompt-5b.md pending
sprompt s.prompt-5-fix.md pending
sprompt s.prompt-5.md pending
echo "just notes" >"$sws/docs/plans/s.md"
order=""
for _ in 1 2 3 4; do
  f=$("$rp" next "$sws") || break
  order="$order ${f##*.prompt-}"
  "$rp" set "$f" status "done"
done
eq "next order: N, plain N, suffixes in byte order" " 5.md 5-fix.md 5b.md 6.md" "$order"
eq "lint ignores files without front matter and valid names" 0 "$("$rp" lint "$sws" >/dev/null; echo $?)"
sprompt s.prompt-x.md pending
sprompt "s.prompt-5 draft.md" pending
sprompt s.prompt-7.md "done"
eq "next never returns misnamed files" 1 "$("$rp" next "$sws" >/dev/null; echo $?)"
lint_out=$("$rp" lint "$sws"); lint_rc=$?
eq "lint exits 1 when files are misnamed" 1 "$lint_rc"
eq "lint lists exactly the misnamed pending files" \
  "$(printf '%s\n' "$sws/docs/plans/s.prompt-5 draft.md" "$sws/docs/plans/s.prompt-x.md")" \
  "$(printf '%s\n' "$lint_out" | cut -f1)"
eq "lint line carries the reason" "name does not match <topic>.prompt-<N><suffix>.md" "$(printf '%s\n' "$lint_out" | head -n 1 | cut -f2)"
sprompt s.prompt-05b.md pending
eq "leading zero with suffix is valid" "$sws/docs/plans/s.prompt-05b.md" "$("$rp" next "$sws")"

# --- chirat-prompt set: status.log ---------------------------------------

slog=$ws/.chirat/status.log
rm -f "$slog"
prompt log.prompt-1.md pending 202601010000
lf=$ws/docs/plans/log.prompt-1.md
"$rp" set "$lf" status running
eq "status.log: one line after a status change" 1 "$(wc -l <"$slog" | tr -d ' ')"
IFS=$'\t' read -r l_ts l_file l_old l_new l_pid l_ppid l_parent <"$slog"
case $l_ts in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]*) ok "status.log: iso time" ;; *) ko "status.log: iso time" "$l_ts" ;; esac
eq "status.log: file relative to the workspace" docs/plans/log.prompt-1.md "$l_file"
eq "status.log: old and new" "pending running" "$l_old $l_new"
case $l_pid$l_ppid in *[!0-9]* | '') ko "status.log: pid and ppid are numbers" "$l_pid $l_ppid" ;; *) ok "status.log: pid and ppid are numbers" ;; esac
# The parent's name comes from `ps -o comm= -p <ppid>`; a sandbox that denies
# looking at other processes leaves it empty — skipped there, not failed.
if ps -o comm= -p "$$" >/dev/null 2>&1; then
  case $l_parent in '' | -) ko "status.log: parent command named" "$l_parent" ;; *) ok "status.log: parent command named" ;; esac
else
  echo "skip status.log: parent command named (ps -o comm= -p is denied in this sandbox)"
fi
"$rp" set "$lf" status running
eq "status.log: same value twice adds nothing" 1 "$(wc -l <"$slog" | tr -d ' ')"
"$rp" set "$lf" worktree plugin
eq "status.log: other keys add nothing" 1 "$(wc -l <"$slog" | tr -d ' ')"
mkdir -p "$tmp/loose"
cp "$lf" "$tmp/loose/p.md"
"$rp" set "$tmp/loose/p.md" status "done" 2>"$tmp/err"
eq "set outside docs/plans succeeds" "done" "$("$rp" get "$tmp/loose/p.md" status)"
if grep -q "not logged" "$tmp/err"; then ok "set outside docs/plans warns"; else ko "set outside docs/plans warns" "$(cat "$tmp/err")"; fi
eq "status.log: untouched by the loose file" 1 "$(wc -l <"$slog" | tr -d ' ')"
# a relative path under an exported CDPATH that leads to another docs/plans
mkdir -p "$tmp/decoy/docs/plans"
prompt cd.prompt-1.md pending 202601010000
lines_before=$(wc -l <"$slog" | tr -d ' ')
(cd "$ws" && CDPATH=$tmp/decoy "$rp" set docs/plans/cd.prompt-1.md status running >"$tmp/cd.out" 2>"$tmp/cd.err")
eq "CDPATH: relative set exits 0" 0 $?
eq "CDPATH: relative set changes the status" running "$("$rp" get "$ws/docs/plans/cd.prompt-1.md" status)"
eq "CDPATH: status.log gained one line" $((lines_before + 1)) "$(wc -l <"$slog" | tr -d ' ')"
eq "CDPATH: the line is for that file, pending to running" \
  "docs/plans/cd.prompt-1.md pending running" "$(tail -n 1 "$slog" | cut -f2-4 | tr '\t' ' ')"
if grep -q "not logged" "$tmp/cd.err" "$tmp/cd.out"; then ko "CDPATH: no 'not logged' warning" "$(cat "$tmp/cd.err")"; else ok "CDPATH: no 'not logged' warning"; fi
eq "CDPATH: nothing appeared under the decoy" "" "$(find "$tmp/decoy/docs/plans" "$tmp/decoy/.chirat" -type f 2>/dev/null)"

# --- .chirat/config in chirat-prompt; guard and .chirat/ -----------------------

cws=$tmp/cws
mkdir -p "$cws"/work/queue "$cws"/.chirat "$cws"/repos
printf '%s\n' 'plans_dir=work/queue' 'default_branch=trunk' >"$cws/.chirat/config"
cr=$cws/repos/demo
git init -q -b trunk "$cr"
git -C "$cr" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$cr" checkout -q -b open-t
git -C "$cr" -c user.name=t -c user.email=t@t commit -q --allow-empty -m open
git -C "$cr" checkout -q trunk
cprompt() { # cprompt <name> <status> [after]
  {
    printf '%s\n' '---' 'model: sonnet' "status: $2" 'repo: demo' 'branch: feat/z'
    [ -z "${3:-}" ] || printf 'after: %s\n' "$3"
    printf '%s\n' '---' "# $1"
  } >"$cws/work/queue/$1"
}
cprompt c.prompt-1.md pending
eq "plans_dir: next reads the configured directory" "$cws/work/queue/c.prompt-1.md" "$("$rp" next "$cws")"
cprompt c.prompt-1.md pending open-t
if "$rp" next "$cws" >/dev/null 2>&1; then ko "default_branch: unmerged branch is skipped" "picked one"; else ok "default_branch: unmerged branch is skipped"; fi
eq "default_branch: waiting names trunk" "$cws/work/queue/c.prompt-1.md	after=open-t	branch open-t is not merged into trunk" "$("$rp" waiting "$cws")"
git -C "$cr" merge -q --no-edit open-t
eq "default_branch: merged into trunk is picked" "$cws/work/queue/c.prompt-1.md" "$("$rp" next "$cws")"
"$rp" set "$cws/work/queue/c.prompt-1.md" status running
eq "status.log lands in .chirat/" "work/queue/c.prompt-1.md	pending	running" "$(cut -f2-4 "$cws/.chirat/status.log")"
absent_log=$cws/work/queue/status.log
if [ -e "$absent_log" ] || [ -e "$cws/docs" ]; then ko "status.log: nothing under docs/ or the plans dir"; else ok "status.log: nothing under docs/ or the plans dir"; fi

# --- default_branch.<repo> ---------------------------------------------------

# P1: the resolver
pws=$tmp/pws
mkdir -p "$pws/docs/plans" "$pws/repos"
eq "P1: no config" main "$("$rp" default-branch "$pws" app)"
mkdir -p "$pws/.chirat"
pcfg() { printf '%s\n' "$@" >"$pws/.chirat/config"; }
pcfg default_branch=trunk
eq "P1: workspace key" trunk "$("$rp" default-branch "$pws" app)"
pcfg default_branch.app=dev default_branch=trunk
eq "P1: the repo's key wins" dev "$("$rp" default-branch "$pws" app)"
eq "P1: another repo keeps the workspace key" trunk "$("$rp" default-branch "$pws" lib)"
pcfg default_branch=trunk default_branch.app=
eq "P1: an empty value falls back" trunk "$("$rp" default-branch "$pws" app)"
pcfg default_branch.app=dev
eq "P1: no workspace key" main "$("$rp" default-branch "$pws" lib)"
pcfg default_branch=trunk default_branch.my-app.v2=dev
eq "P1: a dotted name" dev "$("$rp" default-branch "$pws" my-app.v2)"
eq "P1: a dotted name is not its prefix" trunk "$("$rp" default-branch "$pws" my-app)"
pcfg 'bogus line' default_branch.app=dev
eq "P1: a malformed line warns once" 1 "$("$rp" default-branch "$pws" app 2>&1 >/dev/null | grep -c 'not key=value')"
if "$rp" default-branch "$pws" >/dev/null 2>&1; then ko "P1: no repo is a usage error"; else ok "P1: no repo is a usage error"; fi

# P2: after: in a workspace with two clones on different branches
pgit() { git -C "$pws/repos/$1" -c user.name=t -c user.email=t@t "${@:2}"; }
pprompt() { # pprompt <n> <status> <repo> <branch> [key: value]…
  local f=$pws/docs/plans/p.prompt-$1.md
  {
    printf '%s\n' '---' 'model: sonnet' "status: $2" "repo: $3" "branch: $4"
    [ $# -le 4 ] || printf '%s\n' "${@:5}"
    printf '%s\n' '---' "# p.prompt-$1"
  } >"$f"
}
pclone() { # pclone <repo> <branch>: one commit on it, and feat/<repo> one ahead
  git init -q -b "$2" "$pws/repos/$1"
  pgit "$1" commit -q --allow-empty -m init
  pgit "$1" checkout -q -b "feat/$1"
  pgit "$1" commit -q --allow-empty -m work
  pgit "$1" checkout -q "$2"
}
pclone app dev
pclone lib main
pcfg default_branch.app=dev
p1=$pws/docs/plans/p.prompt-1.md p2=$pws/docs/plans/p.prompt-2.md
pprompt 1 pending app feat/next "after: feat/app"
pprompt 2 pending lib feat/next "after: feat/lib"
eq "P2: waiting names each repo's branch" "$p1	after=feat/app	branch feat/app is not merged into dev
$p2	after=feat/lib	branch feat/lib is not merged into main" "$("$rp" waiting "$pws")"
if "$rp" next "$pws" >/dev/null 2>&1; then ko "P2: both unmerged, nothing is picked"; else ok "P2: both unmerged, nothing is picked"; fi
pgit lib merge -q --no-edit feat/lib
eq "P2: lib merged into main is picked" "$p2" "$("$rp" next "$pws")"
eq "P2: app still waits for dev" "$p1	after=feat/app	branch feat/app is not merged into dev" "$("$rp" waiting "$pws")"
pgit app merge -q --no-edit feat/app
eq "P2: app merged into dev is picked" "$p1" "$("$rp" next "$pws")"
eq "P2: nothing waits" "" "$("$rp" waiting "$pws")"
pprompt 1 pending app feat/next "worktree: fix" "after: feat/app"
eq "P2: with worktree: the key is still the repo's" "" "$("$rp" waiting "$pws")"

# P3: the branch is gone, its recorded commit decides
rm -f "$p1" "$p2"
pprompt 3 "done" app feat/app "commit: $(pgit app rev-parse feat/app)"
pgit app branch -q -D feat/app
pprompt 4 pending app feat/next "after: feat/app"
p4=$pws/docs/plans/p.prompt-4.md
eq "P3: the commit is in dev: picked" "$p4" "$("$rp" next "$pws")"
pgit app checkout -q -b feat/side
pgit app commit -q --allow-empty -m side
sha=$(pgit app rev-parse HEAD)
pgit app branch -q main # in main, the fallback, but not in dev
pgit app checkout -q dev
pgit app branch -q -D feat/side
pprompt 3 "done" app feat/app "commit: $sha"
if "$rp" next "$pws" >/dev/null 2>&1; then ko "P3: the commit is not in dev: not picked"; else ok "P3: the commit is not in dev: not picked"; fi
eq "P3: waiting names dev" "$p4	after=feat/app	branch feat/app is gone and its result commit ${sha:0:7} is not merged into dev" "$("$rp" waiting "$pws")"

# .chirat/ in a code repo is refused; in a workspace repo only the lock is.
mkdir -p "$repo/.chirat/runs"
echo "{}" >"$repo/.chirat/runs/x.json"
git -C "$repo" add -f .chirat/runs/x.json
eq "guard refuses .chirat/runs/x.json in a code repo" 2 "$(hook "$repo" "git commit -m test")"
git -C "$repo" rm -q --cached .chirat/runs/x.json
mkdir -p "$wsrepo/.chirat/lock"
echo 1 >"$wsrepo/.chirat/lock/pid"
git -C "$wsrepo" reset -q
git -C "$wsrepo" add -f .chirat/lock/pid
eq "guard refuses .chirat/lock/pid in a workspace repo" 2 "$(hook "$wsrepo" "git commit -m test")"
git -C "$wsrepo" reset -q
echo "t" >"$wsrepo/.chirat/LATEST"
git -C "$wsrepo" add .chirat/LATEST
eq "guard allows .chirat/LATEST in a workspace repo" 0 "$(hook "$wsrepo" "git commit -m test")"

# --- chirat-prompt archive ---------------------------------------------------

xws=$tmp/xws
xpd=$xws/docs/plans
mkdir -p "$xpd" "$xws"/repos
xr=$xws/repos/demo
git init -q -b main "$xr"
git -C "$xr" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
x_init=$(git -C "$xr" rev-parse main)
git -C "$xr" branch m1
git -C "$xr" checkout -q -b u1
git -C "$xr" -c user.name=t -c user.email=t@t commit -q --allow-empty -m open
x_open=$(git -C "$xr" rev-parse u1)
git -C "$xr" checkout -q main
xp() { # xp <name> <status> <branch> [<commit>]
  printf -- '---\nmodel: sonnet\nstatus: %s\nrepo: demo\nbranch: %s\n%s---\n# %s\n' \
    "$2" "$3" "${4:+commit: $4
}" "$1" >"$xpd/$1"
}
xp d.prompt-1.md "done" m1
xp d.prompt-2.md "done" u1
xp d.prompt-3.md "done" gone-in "$x_init"
xp d.prompt-4.md "done" gone-none
xp d.prompt-5.md "done" gone-out "$x_open"
xp p.prompt-6.md pending m1
xp b.prompt-7.md blocked m1
echo "notes" >"$xpd/notes.md"
cp "$xpd/d.prompt-1.md" "$tmp/d1.copy"
cp "$xpd/d.prompt-3.md" "$tmp/d3.copy"
xlog=$xws/.chirat/status.log
xls() { (cd "$xpd" && find . | LC_ALL=C sort); }

# A3: --dry-run changes nothing, lists exactly the eligible files, reasons on stderr.
ls_before=$(xls)
out=$("$rp" archive "$xws" --dry-run 2>"$tmp/x.err"); rc=$?
eq "A3 dry-run: exit 0" 0 "$rc"
eq "A3 dry-run: stdout is exactly the eligible files" "$xpd/d.prompt-1.md
$xpd/d.prompt-3.md" "$out"
eq "A3 dry-run: the plans directory is unchanged" "$ls_before" "$(xls)"
if [ -e "$xpd/archive" ]; then ko "A3 dry-run: no archive/ appears"; else ok "A3 dry-run: no archive/ appears"; fi
eq "A3 dry-run: a reason on stderr for every prompt that stays and is not pending or running" \
  "$xpd/b.prompt-7.md	status blocked, not done
$xpd/d.prompt-2.md	branch u1 is not merged into main
$xpd/d.prompt-4.md	branch gone-none is gone and no commit: is recorded
$xpd/d.prompt-5.md	branch gone-out is gone and its result commit ${x_open:0:7} is not merged into main" "$(cat "$tmp/x.err")"
eq "A3 dry-run: no status.log" "" "$(cat "$xlog" 2>/dev/null)"
eq "A3 dry-run with files: lists the named file, moves nothing" "$xpd/b.prompt-7.md" "$("$rp" archive "$xws" --dry-run docs/plans/b.prompt-7.md 2>/dev/null)"
eq "A3 dry-run with files: the plans directory is unchanged" "$ls_before" "$(xls)"

# A1: eligible prompts move, the others stay; a second run moves nothing.
out=$("$rp" archive "$xws" 2>"$tmp/x.err"); rc=$?
eq "A1 archive: exit 0" 0 "$rc"
eq "A1 archive: stdout names the moved files by their old path" "$xpd/d.prompt-1.md
$xpd/d.prompt-3.md" "$out"
eq "A1 archive: without --dry-run, nothing on stderr" "" "$(cat "$tmp/x.err")"
eq "A1 archive: done + merged and branch gone + commit in main moved" "./d.prompt-1.md ./d.prompt-3.md" \
  "$(cd "$xpd/archive" && find . -type f | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
for f in d.prompt-2.md d.prompt-4.md d.prompt-5.md p.prompt-6.md b.prompt-7.md notes.md; do
  if [ -f "$xpd/$f" ]; then ok "A1 archive: $f stays"; else ko "A1 archive: $f stays"; fi
done
if cmp -s "$tmp/d1.copy" "$xpd/archive/d.prompt-1.md" && cmp -s "$tmp/d3.copy" "$xpd/archive/d.prompt-3.md"; then
  ok "A1 archive: moved files are byte for byte the same"
else
  ko "A1 archive: moved files are byte for byte the same"
fi
out=$("$rp" archive "$xws" 2>/dev/null); rc=$?
eq "A1 archive: a second run moves nothing" "" "$out"
eq "A1 archive: a second run exits 0" 0 "$rc"

# A5: one seven-column line per move.
eq "A5 log: one line per move" 2 "$(wc -l <"$xlog" | tr -d ' ')"
eq "A5 log: seven columns" "7 7" "$(awk -F'\t' '{ printf "%s%s", sep, NF; sep = " " }' "$xlog")"
eq "A5 log: path, old status, archived" "docs/plans/d.prompt-1.md done archived
docs/plans/d.prompt-3.md done archived" "$(cut -f2-4 "$xlog" | tr '\t' ' ')"

# A2: named prompts move whatever their status; pending, running and bad paths are refused.
xp f.prompt-8.md failed m1
xp r.prompt-9.md draft m1
out=$("$rp" archive "$xws" docs/plans/d.prompt-2.md "$xpd/b.prompt-7.md" ./docs/plans/f.prompt-8.md docs/plans/r.prompt-9.md 2>"$tmp/x.err"); rc=$?
eq "A2 by name: exit 0" 0 "$rc"
eq "A2 by name: done unmerged, blocked, failed and draft move" "$xpd/d.prompt-2.md
$xpd/b.prompt-7.md
$xpd/f.prompt-8.md
$xpd/r.prompt-9.md" "$out"
eq "A2 by name: nothing on stderr" "" "$(cat "$tmp/x.err")"
for f in d.prompt-2.md b.prompt-7.md f.prompt-8.md r.prompt-9.md; do
  if [ -f "$xpd/archive/$f" ] && [ ! -e "$xpd/$f" ]; then ok "A2 by name: $f is in the archive"; else ko "A2 by name: $f is in the archive"; fi
done
eq "A2 by name: logged with the old status" "docs/plans/r.prompt-9.md draft archived" "$(tail -n 1 "$xlog" | cut -f2-4 | tr '\t' ' ')"
xp q.prompt-10.md running m1
mkdir -p "$tmp/xloose"
xp x.prompt-1.md "done" m1
mv "$xpd/x.prompt-1.md" "$tmp/xloose/"
lines_before=$(wc -l <"$xlog" | tr -d ' ')
out=$("$rp" archive "$xws" docs/plans/p.prompt-6.md docs/plans/q.prompt-10.md "$tmp/xloose/x.prompt-1.md" docs/plans/notes.md docs/plans/archive/d.prompt-1.md docs/plans/none.prompt-1.md 2>"$tmp/x.err"); rc=$?
eq "A2 refused: exit 1" 1 "$rc"
eq "A2 refused: nothing on stdout" "" "$out"
eq "A2 refused: one reason per file on stderr" "$xws/docs/plans/p.prompt-6.md	status pending, never archived
$xws/docs/plans/q.prompt-10.md	status running, never archived
$tmp/xloose/x.prompt-1.md	not directly in docs/plans
$xws/docs/plans/notes.md	name does not match <topic>.prompt-<N><suffix>.md
$xws/docs/plans/archive/d.prompt-1.md	not directly in docs/plans
$xws/docs/plans/none.prompt-1.md	no such file" "$(cat "$tmp/x.err")"
if [ -f "$xpd/p.prompt-6.md" ] && [ -f "$xpd/q.prompt-10.md" ] && [ -f "$tmp/xloose/x.prompt-1.md" ] && [ -f "$xpd/notes.md" ] && [ -f "$xpd/archive/d.prompt-1.md" ]; then
  ok "A2 refused: every file stays where it was"
else
  ko "A2 refused: every file stays where it was"
fi
eq "A2 refused: no log line" "$lines_before" "$(wc -l <"$xlog" | tr -d ' ')"
eq "A2 refused: --dry-run refuses the same way" 1 "$("$rp" archive "$xws" --dry-run docs/plans/p.prompt-6.md >/dev/null 2>&1; echo $?)"
eq "A2 usage: an unknown flag" 64 "$("$rp" archive "$xws" --force >/dev/null 2>&1; echo $?)"
eq "A2 usage: no workspace" 64 "$("$rp" archive >/dev/null 2>&1; echo $?)"

# A4: nothing in the archive is ever overwritten.
xp c.prompt-11.md "done" m1
xp d.prompt-12.md "done" m1
printf 'older d.prompt-12\n' >"$xpd/archive/d.prompt-12.md"
cp "$xpd/d.prompt-12.md" "$tmp/d12.copy"
out=$("$rp" archive "$xws" 2>"$tmp/x.err"); rc=$?
eq "A4 no overwrite: exit 1" 1 "$rc"
eq "A4 no overwrite: the other eligible prompt still moves" "$xpd/c.prompt-11.md" "$out"
eq "A4 no overwrite: the reason" "$xpd/d.prompt-12.md	docs/plans/archive/d.prompt-12.md already exists; nothing in the archive is overwritten" "$(cat "$tmp/x.err")"
if cmp -s "$tmp/d12.copy" "$xpd/d.prompt-12.md" && [ "$(cat "$xpd/archive/d.prompt-12.md")" = "older d.prompt-12" ]; then
  ok "A4 no overwrite: both files unchanged"
else
  ko "A4 no overwrite: both files unchanged"
fi
eq "A4 no overwrite: by name too" 1 "$("$rp" archive "$xws" docs/plans/d.prompt-12.md >/dev/null 2>&1; echo $?)"
eq "A4 no overwrite: the dry run says so too" 1 "$("$rp" archive "$xws" --dry-run >/dev/null 2>&1; echo $?)"
rm -f "$xpd/d.prompt-12.md" "$xpd/archive/d.prompt-12.md"

# A5: a move that fails leaves no line.
fws=$tmp/fws
mkdir -p "$fws/docs/plans"
git clone -q "$xr" "$fws/repos/demo"
git -C "$fws/repos/demo" branch -q m1 origin/m1
printf 'a file, not a directory\n' >"$fws/docs/plans/archive"
printf -- '---\nstatus: done\nrepo: demo\nbranch: m1\n---\n' >"$fws/docs/plans/e.prompt-1.md"
out=$("$rp" archive "$fws" 2>"$tmp/x.err"); rc=$?
eq "A5 failed move: exit 1" 1 "$rc"
eq "A5 failed move: nothing on stdout" "" "$out"
if grep -q "e.prompt-1.md	move to docs/plans/archive/ failed" "$tmp/x.err"; then ok "A5 failed move: the reason"; else ko "A5 failed move: the reason" "$(cat "$tmp/x.err")"; fi
if [ -f "$fws/docs/plans/e.prompt-1.md" ]; then ok "A5 failed move: the file stays"; else ko "A5 failed move: the file stays"; fi
if [ -e "$fws/.chirat/status.log" ]; then ko "A5 failed move: no log line" "$(cat "$fws/.chirat/status.log")"; else ok "A5 failed move: no log line"; fi

# A6: after: finds the prompt that built a branch in the archive.
printf -- '---\nstatus: pending\nrepo: demo\nbranch: feat/n\nafter: gone-in\n---\n' >"$xpd/n.prompt-1.md"
eq "A6 after: a deleted branch whose prompt is archived" "$xpd/n.prompt-1.md" "$("$rp" next "$xws" 2>/dev/null)"
printf -- '---\nstatus: pending\nrepo: demo\nbranch: feat/n\nafter: u1\nafter_mode: done\n---\n' >"$xpd/n.prompt-1.md"
eq "A6 after_mode: done — satisfied by an archived done prompt" 0 "$("$rp" check "$xws" "$xpd/n.prompt-1.md" >/dev/null 2>&1; echo $?)"
printf -- '---\nstatus: pending\nrepo: demo\nbranch: feat/n\nafter: gone-in\n---\n' >"$xpd/n.prompt-1.md"
xp d.prompt-3.md "done" gone-in "$x_open"
eq "A6 one name in both places: the file in docs/plans decides (unmerged)" \
  "branch gone-in is gone and its result commit ${x_open:0:7} is not merged into main" "$("$rp" check "$xws" "$xpd/n.prompt-1.md" 2>/dev/null)"
"$rp" set "$xpd/archive/d.prompt-3.md" commit "$x_open" 2>/dev/null
"$rp" set "$xpd/d.prompt-3.md" commit "$x_init"
eq "A6 archived copy is untouched by the refused set" "$(cat "$tmp/d3.copy")" "$(cat "$xpd/archive/d.prompt-3.md")"
printf -- '---\nstatus: done\nrepo: demo\nbranch: gone-in\ncommit: %s\n---\n' "$x_open" >"$xpd/archive/d.prompt-3.md"
eq "A6 one name in both places: the file in docs/plans decides (merged)" 0 "$("$rp" check "$xws" "$xpd/n.prompt-1.md" >/dev/null 2>&1; echo $?)"

# A7: lint warns on stderr for a name in both places; stdout and exit unchanged.
out=$("$rp" lint "$xws" 2>"$tmp/x.err"); rc=$?
eq "A7 lint: exit 0" 0 "$rc"
eq "A7 lint: stdout empty" "" "$out"
eq "A7 lint: the warning" "chirat-prompt: warning: docs/plans/d.prompt-3.md: the name also exists in docs/plans/archive/ — do not reuse an archived name" "$(cat "$tmp/x.err")"
rm -f "$xpd/d.prompt-3.md" "$xpd/n.prompt-1.md"
eq "A7 lint: no warning once the name is in one place only" "" "$("$rp" lint "$xws" 2>&1 >/dev/null)"

# A8: set and unset refuse an archived file; get reads it.
af=$xpd/archive/d.prompt-1.md
cp "$af" "$tmp/a8.copy"
eq "A8 set on an archived file: refused" 1 "$("$rp" set "$af" status pending >/dev/null 2>"$tmp/x.err"; echo $?)"
eq "A8 set: the reason" "chirat-prompt: $af is archived; move it back to docs/plans to change it" "$(cat "$tmp/x.err")"
eq "A8 unset on an archived file: refused" 1 "$("$rp" unset "$af" branch >/dev/null 2>&1; echo $?)"
if cmp -s "$tmp/a8.copy" "$af"; then ok "A8 the archived file is unchanged"; else ko "A8 the archived file is unchanged"; fi
eq "A8 get reads an archived file" m1 "$("$rp" get "$af" branch)"
mkdir -p "$tmp/archive"
cp "$af" "$tmp/archive/p.md"
"$rp" set "$tmp/archive/p.md" status pending 2>/dev/null
eq "A8 a folder named archive outside a workspace is not the archive" pending "$("$rp" get "$tmp/archive/p.md" status)"

# A9: the prompt the lock names is refused, named or not; a released lock does not count.
xp l.prompt-13.md "done" m1
mkdir -p "$xws/.chirat/lock"
printf 'docs/plans/l.prompt-13.md\n' >"$xws/.chirat/lock/prompt"
out=$("$rp" archive "$xws" 2>"$tmp/x.err"); rc=$?
eq "A9 lock: refused without files" "1 " "$rc $out"
eq "A9 lock: the reason" "$xpd/l.prompt-13.md	held by .chirat/lock (a run or its review is using it)" "$(cat "$tmp/x.err")"
eq "A9 lock: refused by name" 1 "$("$rp" archive "$xws" docs/plans/l.prompt-13.md >/dev/null 2>&1; echo $?)"
if [ -f "$xpd/l.prompt-13.md" ]; then ok "A9 lock: the file stays"; else ko "A9 lock: the file stays"; fi
chmod +t "$xws/.chirat/lock"
eq "A9 released lock (sticky bit): the prompt moves" "$xpd/l.prompt-13.md" "$("$rp" archive "$xws" 2>/dev/null)"
chmod -t "$xws/.chirat/lock"
rm -rf "$xws/.chirat/lock"

# --- draft-review, draft-review-state (DR1–DR16) -----------------------------
# A fake claude (argv and $PWD to $FAKE_DR_ARGV, one line per call to
# $FAKE_DR_CALLS) writes <status_dir>/<today>-<stem>.draft-review.md with the
# verdict of the prompt body's `fake-draft:` line — `ready` (also without the
# line), `needs changes`, `none` (no file), `junk` (a file without a Verdict:
# line), `exit N` (no file, exit N). Fake osascript and terminal-notifier
# record their arguments; no real claude and no real notifier is reached.

drbin=$tmp/drbin
mkdir -p "$drbin" "$tmp/drtn"
cat >"$drbin/claude" <<'EOF'
#!/usr/bin/env bash
set -u
{ printf '%s\n' "$@"; echo "PWD=$PWD"; } >"$FAKE_DR_ARGV"
echo call >>"$FAKE_DR_CALLS"
rel=""
while [ $# -gt 0 ]; do
  case $1 in
    -p) rel=${2#Review draft }; rel=${rel% at *}; shift 2 ;;
    *) shift ;;
  esac
done
echo '{"result":"draft review"}'
echo "fake draft stderr" >&2
sd=$(sed -n 's/^status_dir=//p' .chirat/config 2>/dev/null | tail -n 1)
stem=${rel##*/}
stem=${stem%.md}
out=${sd:-docs/status}/$(date +%Y-%m-%d)-$stem.draft-review.md
fr=$(sed -n 's/^fake-draft: //p' "$rel" 2>/dev/null | tail -n 1)
case $fr in
  none) exit 0 ;;
  exit\ *) exit "${fr#exit }" ;;
  junk) printf '# Draft review\n\nno verdict here\n' >"$out"; exit 0 ;;
  '') fr=ready ;;
esac
printf '# Draft review %s\n\n| id | severity | where | what | why |\n|---|---|---|---|---|\n\nVerdict: %s\n' "$stem" "$fr" >"$out"
EOF
cat >"$drbin/osascript" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$FAKE_DR_OSA"
EOF
cat >"$tmp/drtn/terminal-notifier" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$FAKE_DR_TN"
EOF
chmod +x "$drbin/claude" "$drbin/osascript" "$tmp/drtn/terminal-notifier"
# PATH without this machine's claude and terminal-notifier: a directory that
# holds either is replaced, in its place, by a shadow directory of symlinks to
# its other executables, so bash, git and the rest resolve to the same files
# as in the rest of the suite (Homebrew keeps them all in one directory).
dr_path=""
_n=0
IFS=: read -ra _pd <<<"$PATH"
for _d in "${_pd[@]}"; do
  if [ -x "$_d/claude" ] || [ -x "$_d/terminal-notifier" ]; then
    _n=$((_n + 1))
    _s=$tmp/drshadow/$_n
    mkdir -p "$_s"
    for _f in "$_d"/*; do
      case ${_f##*/} in claude | terminal-notifier) continue ;; esac
      if [ -f "$_f" ] && [ -x "$_f" ]; then ln -s "$_f" "$_s/${_f##*/}"; fi
    done
    _d=$_s
  fi
  dr_path="${dr_path:+$dr_path:}$_d"
done
export FAKE_DR_ARGV=$tmp/dr.argv FAKE_DR_CALLS=$tmp/dr.calls FAKE_DR_OSA=$tmp/dr.osa FAKE_DR_TN=$tmp/dr.tn
today=$(date +%Y-%m-%d)

dws=$tmp/dr
mkdir -p "$dws"/docs/{plans,status} "$dws/repos"
dgit() { git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "${@:2}"; }
git init -q -b main "$dws/repos/demo"
dgit "$dws/repos/demo" commit -q --allow-empty -m init
git init -q "$dws"
dws_p=$(cd "$dws" && pwd -P) # the workspace as chirat-prompt finds it (symlinks resolved)
dprompt() { # dprompt <name> [key: value | fake-draft: …]…: a draft in $dws
  local f=$dws/docs/plans/$1 l
  shift
  {
    printf '%s\n' '---' 'model: opus' 'status: draft' 'repo: demo' 'branch: feat/dr'
    for l in "$@"; do case $l in fake-draft:*) ;; *) printf '%s\n' "$l" ;; esac; done
    printf '%s\n' '---' '# a draft'
    for l in "$@"; do case $l in fake-draft:*) printf '%s\n' "$l" ;; esac; done
  } >"$f"
}
# dr <args…>: chirat-prompt with the fakes on PATH; stdout in $tmp/dr.out,
# stderr in $tmp/dr.err, exit status in $dr_rc
dr() {
  dr_rc=0
  PATH=$drbin:$dr_path CHIRAT_NOTIFY_ACTIVATE='' "$rp" "$@" >"$tmp/dr.out" 2>"$tmp/dr.err" || dr_rc=$?
}
dcalls() { if [ -f "$FAKE_DR_CALLS" ]; then wc -l <"$FAKE_DR_CALLS" | tr -d ' '; else echo 0; fi; }
drec() { sed -n "s/^$2=//p" "$dws/.chirat/draft-reviews/$1" 2>/dev/null; }
absent_f() { if [ -e "$2" ]; then ko "$1" "$2 exists"; else ok "$1"; fi; }
dmain=$(git -C "$dws/repos/demo" rev-parse main)
t=$'\t'

# DR1 the happy path
dprompt dr.prompt-1.md
df=$dws/docs/plans/dr.prompt-1.md
touch -t 202601010000 "$df"
dsum=$(cksum <"$df")
dmt=$(stat -c %Y "$df" 2>/dev/null || stat -f %m "$df")
dhash=$(git hash-object --no-filters "$df")
rm -f "${FAKE_DR_TN:?}" "${FAKE_DR_OSA:?}" "${FAKE_DR_CALLS:?}"
PATH=$tmp/drtn:$drbin:$dr_path CHIRAT_NOTIFY_ACTIVATE='' "$rp" draft-review "$df" >"$tmp/dr.out" 2>"$tmp/dr.err"
eq "DR1 exit 0" 0 $?
dfile=docs/status/$today-dr.prompt-1.draft-review.md
eq "DR1 stdout: the state line and nothing else" "fresh${t}ready${t}$dfile$t" "$(cat "$tmp/dr.out")"
eq "DR1 stderr is the start line and nothing else" "chirat-prompt: draft review of docs/plans/dr.prompt-1.md started (opus, main @ ${dmain:0:7}) — takes a few minutes; log: .chirat/draft-reviews/$(drec dr.prompt-1 run).err" "$(cat "$tmp/dr.err")"
eq "DR1 claude called once" 1 "$(dcalls)"
eq "DR1 claude's arguments and working directory" "-p
Review draft docs/plans/dr.prompt-1.md at $dmain
--agent
chirat:prompt-reviewer
--model
opus
--permission-mode
auto
--permission-prompts
none
--output-format
json
PWD=$dws_p" "$(cat "$FAKE_DR_ARGV")"
eq "DR1 the record's keys, in order" "prompt_sha rev code_sha verdict file model time run" "$(sed 's/=.*//' "$dws/.chirat/draft-reviews/dr.prompt-1" | tr '\n' ' ' | sed 's/ $//')"
eq "DR1 prompt_sha" "$dhash" "$(drec dr.prompt-1 prompt_sha)"
eq "DR1 rev" main "$(drec dr.prompt-1 rev)"
eq "DR1 code_sha" "$dmain" "$(drec dr.prompt-1 code_sha)"
eq "DR1 verdict" ready "$(drec dr.prompt-1 verdict)"
eq "DR1 file" "$dfile" "$(drec dr.prompt-1 file)"
eq "DR1 model" opus "$(drec dr.prompt-1 model)"
if [[ $(drec dr.prompt-1 time) =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{4}$ ]]; then ok "DR1 time is ISO"; else ko "DR1 time is ISO" "$(drec dr.prompt-1 time)"; fi
drun=$(drec dr.prompt-1 run)
if [[ $drun =~ ^dr\.prompt-1\.[0-9]{8}-[0-9]{6}$ ]]; then ok "DR1 run is <stem>.<stamp>"; else ko "DR1 run is <stem>.<stamp>" "$drun"; fi
eq "DR1 the .json holds claude's stdout" '{"result":"draft review"}' "$(cat "$dws/.chirat/draft-reviews/$drun.json")"
eq "DR1 the .err holds claude's stderr" "fake draft stderr" "$(cat "$dws/.chirat/draft-reviews/$drun.err")"
eq "DR1 nothing under .chirat/ but draft-reviews/" "draft-reviews" "$(ls "$dws/.chirat")"
eq "DR1 one notification" 1 "$(grep -c '^-title$' "$FAKE_DR_TN")"
eq "DR1 its title" "chirat: draft review" "$(sed -n '/^-title$/{n;p;}' "$FAKE_DR_TN")"
eq "DR1 its text" "dr.prompt-1 draft review: ready → $dfile" "$(sed -n '/^-message$/{n;p;}' "$FAKE_DR_TN")"
eq "DR1 its group" "chirat:dr:draft" "$(sed -n '/^-group$/{n;p;}' "$FAKE_DR_TN")"
absent_f "DR1 osascript not used beside terminal-notifier" "$FAKE_DR_OSA"

# DR2 the prompt file is not written to
eq "DR2 the prompt is byte for byte the same" "$dsum" "$(cksum <"$df")"
eq "DR2 its mtime is unchanged" "$dmt" "$(stat -c %Y "$df" 2>/dev/null || stat -f %m "$df")"
eq "DR2 status stays draft" draft "$("$rp" get "$df" status)"

# DR3 needs changes
dprompt dr.prompt-1.md 'fake-draft: needs changes'
dr draft-review "$df"
eq "DR3 needs changes: exit 0" 0 "$dr_rc"
eq "DR3 the record" needs-changes "$(drec dr.prompt-1 verdict)"
eq "DR3 the line" "fresh${t}needs-changes${t}$dfile$t" "$(cat "$tmp/dr.out")"
eq "DR3 osascript text" "display notification \"dr.prompt-1 draft review: needs-changes → $dfile\" with title \"chirat: draft review\" subtitle \"dr\"" "$(sed -n 2p "$FAKE_DR_OSA")"
CHIRAT_PERMISSION_MODE=acceptEdits dr draft-review "$df"
eq "DR3 CHIRAT_PERMISSION_MODE is passed on" acceptEdits "$(sed -n '/^--permission-mode$/{n;p;}' "$FAKE_DR_ARGV")"

# DR4 failed: no file, a file without a verdict, a non-zero exit
for dcase in none junk 'exit 3'; do
  find "$dws/docs/status" -name '*.draft-review.md' -exec rm -f {} +
  dprompt dr.prompt-1.md "fake-draft: $dcase"
  dr draft-review "$df"
  eq "DR4 $dcase: exit 1" 1 "$dr_rc"
  eq "DR4 $dcase: verdict=failed in the record" failed "$(drec dr.prompt-1 verdict)"
  drun=$(drec dr.prompt-1 run)
  case $dcase in
    none) dreason="chirat-prompt draft-review: failed: no docs/status/*-dr.prompt-1.draft-review.md written since the review started"; dwant="" ;;
    junk) dreason="chirat-prompt draft-review: failed: no 'Verdict: ready | needs changes' line in $dfile"; dwant=$dfile ;;
    *) dreason="chirat-prompt draft-review: failed: claude exited 3"; dwant="" ;;
  esac
  eq "DR4 $dcase: the reason in the .err" "$dreason" "$(tail -n 1 "$dws/.chirat/draft-reviews/$drun.err")"
  eq "DR4 $dcase: the line" "failed${t}failed${t}$dwant$t" "$(cat "$tmp/dr.out")"
  eq "DR4 $dcase: the notification names the .err" "display notification \"dr.prompt-1 draft review: failed → .chirat/draft-reviews/$drun.err\" with title \"chirat: draft review\" subtitle \"dr\"" "$(tail -n 1 "$FAKE_DR_OSA")"
done
dr draft-review-state "$df"
eq "DR4 state after a failed review" "failed${t}failed${t}$t" "$(cat "$tmp/dr.out")"
# A review file from before the start does not count.
dprompt dr.prompt-1.md 'fake-draft: none'
printf 'Verdict: ready\n' >"$dws/$dfile"
touch -t 202001010000 "$dws/$dfile"
dr draft-review "$df"
eq "DR4 an older review file does not count" "1 failed" "$dr_rc $(drec dr.prompt-1 verdict)"
rm -f "${dws:?}/${dfile:?}"

# DR5 model: --model > the prompt's key > the config key > opus
dprompt dr.prompt-1.md
dr draft-review "$df"
eq "DR5 default opus" opus "$(sed -n '/^--model$/{n;p;}' "$FAKE_DR_ARGV")"
mkdir -p "$dws/.chirat"
printf 'draft_review_model=sonnet\n' >"$dws/.chirat/config"
dr draft-review "$df"
eq "DR5 the config key" sonnet "$(sed -n '/^--model$/{n;p;}' "$FAKE_DR_ARGV")"
dprompt dr.prompt-1.md 'draft_review_model: fable'
dr draft-review "$df"
eq "DR5 the prompt's key over the config's" fable "$(sed -n '/^--model$/{n;p;}' "$FAKE_DR_ARGV")"
dr draft-review "$df" --model haiku
eq "DR5 --model over the prompt's key" haiku "$(sed -n '/^--model$/{n;p;}' "$FAKE_DR_ARGV")"
eq "DR5 ... and recorded" haiku "$(drec dr.prompt-1 model)"
dr draft-review --model sonnet "$df"
eq "DR5 --model before the file" sonnet "$(sed -n '/^--model$/{n;p;}' "$FAKE_DR_ARGV")"
dr draft-review "$df" --model
eq "DR5 --model without a value is a usage error" 64 "$dr_rc"
rm -f "${dws:?}/.chirat/config"

# DR6 the revision
dgit "$dws/repos/demo" branch feat/base
dgit "$dws/repos/demo" checkout -q feat/base
dgit "$dws/repos/demo" commit -q --allow-empty -m base
dgit "$dws/repos/demo" checkout -q main
dbase=$(git -C "$dws/repos/demo" rev-parse feat/base)
dprompt dr.prompt-1.md 'after: feat/base'
dr draft-review "$df"
eq "DR6 an unmerged after: branch is read" "feat/base $dbase" "$(drec dr.prompt-1 rev) $(drec dr.prompt-1 code_sha)"
eq "DR6 ... and passed on" "Review draft docs/plans/dr.prompt-1.md at $dbase" "$(sed -n '/^-p$/{n;p;}' "$FAKE_DR_ARGV")"
eq "DR6 ... and named in the start line" "chirat-prompt: draft review of docs/plans/dr.prompt-1.md started (opus, feat/base @ ${dbase:0:7}) — takes a few minutes; log: .chirat/draft-reviews/$(drec dr.prompt-1 run).err" "$(cat "$tmp/dr.err")"
dgit "$dws/repos/demo" branch feat/merged main
dprompt dr.prompt-1.md 'after: feat/merged'
dr draft-review "$df"
eq "DR6 a merged after: branch → the default branch" "main $dmain" "$(drec dr.prompt-1 rev) $(drec dr.prompt-1 code_sha)"
dprompt dr.prompt-1.md 'after: feat/nowhere'
dr draft-review "$df"
eq "DR6 an after: branch that does not exist → the default branch, no refusal" "0 main $dmain" "$dr_rc $(drec dr.prompt-1 rev) $(drec dr.prompt-1 code_sha)"
printf 'default_branch.demo=feat/base\n' >"$dws/.chirat/config"
dprompt dr.prompt-1.md
dr draft-review "$df"
eq "DR6 the default branch resolved for the repo" "feat/base $dbase" "$(drec dr.prompt-1 rev) $(drec dr.prompt-1 code_sha)"
rm -f "${dws:?}/.chirat/config"

# DR7 refusals, before claude starts: one line on stderr, exit 1, no call
drefuse() { # drefuse <name> <expected stderr> <args…>
  local n=$1 want=$2 before
  shift 2
  before=$(dcalls)
  dr "$@"
  eq "DR7 $n: exit 1" 1 "$dr_rc"
  eq "DR7 $n: the reason" "$want" "$(cat "$tmp/dr.err")"
  eq "DR7 $n: claude not called" "$before" "$(dcalls)"
}
drefuse "no such file" "chirat-prompt: no such file: $dws/docs/plans/nope.prompt-1.md" draft-review "$dws/docs/plans/nope.prompt-1.md"
cp "$df" "$tmp/out.prompt-1.md"
drefuse "outside a workspace" "chirat-prompt: $tmp/out.prompt-1.md is not directly in a workspace's <plans_dir>" draft-review "$tmp/out.prompt-1.md"
mkdir -p "$dws/docs/plans/archive"
cp "$df" "$dws/docs/plans/archive/old.prompt-1.md"
drefuse "archived" "chirat-prompt: $dws/docs/plans/archive/old.prompt-1.md is archived; move it back to docs/plans to review it" draft-review "$dws/docs/plans/archive/old.prompt-1.md"
rm -f "${dws:?}/docs/plans/archive/old.prompt-1.md"
rmdir "$dws/docs/plans/archive"
cp "$df" "$dws/docs/plans/notes.md"
drefuse "a name that is not a prompt's" "chirat-prompt: $dws/docs/plans/notes.md: name does not match <topic>.prompt-<N><suffix>.md" draft-review "$dws/docs/plans/notes.md"
rm -f "${dws:?}/docs/plans/notes.md"
printf '%s\n' '---' 'status: draft' 'branch: feat/dr' '---' >"$dws/docs/plans/dr.prompt-2.md"
drefuse "no repo:" "chirat-prompt: docs/plans/dr.prompt-2.md: no repo:" draft-review "$dws/docs/plans/dr.prompt-2.md"
mkdir -p "$dws/repos/plain"
printf '%s\n' '---' 'status: draft' 'repo: plain' '---' >"$dws/docs/plans/dr.prompt-2.md"
drefuse "a plain folder inside a git workspace" "chirat-prompt: repos/plain is not a git repository" draft-review "$dws/docs/plans/dr.prompt-2.md"
printf '%s\n' '---' 'status: draft' 'repo: missing' '---' >"$dws/docs/plans/dr.prompt-2.md"
drefuse "no clone" "chirat-prompt: repos/missing is not a git repository" draft-review "$dws/docs/plans/dr.prompt-2.md"
git init -q -b main "$dws/repos/empty"
printf '%s\n' '---' 'status: draft' 'repo: empty' '---' >"$dws/docs/plans/dr.prompt-2.md"
drefuse "no commit" "chirat-prompt: repos/empty has no commit" draft-review "$dws/docs/plans/dr.prompt-2.md"
rm -f "${dws:?}/docs/plans/dr.prompt-2.md"
printf 'default_branch=trunk\n' >"$dws/.chirat/config"
drefuse "the revision does not exist" "chirat-prompt: branch trunk not found in repos/demo" draft-review "$df"
rm -f "${dws:?}/.chirat/config"
before=$(dcalls)
dr_rc=0
PATH=$dr_path "$rp" draft-review "$df" >"$tmp/dr.out" 2>"$tmp/dr.err" || dr_rc=$?
eq "DR7 claude not on PATH: exit 1" 1 "$dr_rc"
eq "DR7 claude not on PATH: the reason" "chirat-prompt: claude not found on PATH" "$(cat "$tmp/dr.err")"
eq "DR7 claude not on PATH: nothing called" "$before" "$(dcalls)"
dr draft-review
eq "DR7 no file is a usage error" 64 "$dr_rc"
dr draft-review "$df" "$df"
eq "DR7 two files is a usage error" 64 "$dr_rc"

# DR8 a workspace that is not a git repository
gws=$tmp/drng
mkdir -p "$gws"/docs/{plans,status} "$gws/repos"
git init -q -b main "$gws/repos/demo"
dgit "$gws/repos/demo" commit -q --allow-empty -m init
cp "$df" "$gws/docs/plans/dr.prompt-1.md"
dr draft-review "$gws/docs/plans/dr.prompt-1.md"
eq "DR8 not a git workspace: exit 0" 0 "$dr_rc"
eq "DR8 not a git workspace: the line" "fresh${t}ready${t}docs/status/$today-dr.prompt-1.draft-review.md$t" "$(cat "$tmp/dr.out")"
eq "DR8 not a git workspace: prompt_sha" "$(git hash-object --no-filters "$gws/docs/plans/dr.prompt-1.md")" "$(sed -n 's/^prompt_sha=//p' "$gws/.chirat/draft-reviews/dr.prompt-1")"

# DR9 the state line
dstate() { dr draft-review-state "$1"; printf '%s %s' "$dr_rc" "$(cat "$tmp/dr.out")"; }
dprompt dr.prompt-3.md
d3=$dws/docs/plans/dr.prompt-3.md
eq "DR9 none" "0 none$t$t$t" "$(dstate "$d3")"
dr draft-review "$d3"
d3file=docs/status/$today-dr.prompt-3.draft-review.md
eq "DR9 fresh" "0 fresh${t}ready${t}$d3file$t" "$(dstate "$d3")"
printf 'an edit\n' >>"$d3"
eq "DR9 an edited prompt is stale" "0 stale${t}ready${t}$d3file$t" "$(dstate "$d3")"
dprompt dr.prompt-3.md
eq "DR9 the same bytes again are fresh" "0 fresh${t}ready${t}$d3file$t" "$(dstate "$d3")"
dgit "$dws/repos/demo" commit -q --allow-empty -m moved
eq "DR9 a new commit on the branch: fresh, code moved" "0 fresh${t}ready${t}$d3file${t}code moved" "$(dstate "$d3")"
printf 'an edit\n' >>"$d3"
eq "DR9 stale and code moved" "0 stale${t}ready${t}$d3file${t}code moved" "$(dstate "$d3")"
dprompt dr.prompt-3.md 'after: feat/gone'
dgit "$dws/repos/demo" branch feat/gone main
dgit "$dws/repos/demo" checkout -q feat/gone
dgit "$dws/repos/demo" commit -q --allow-empty -m gone
dgit "$dws/repos/demo" checkout -q main
dr draft-review "$d3"
eq "DR9 reviewed on the after: branch" "feat/gone fresh" "$(drec dr.prompt-3 rev) $(cut -f1 "$tmp/dr.out")"
dgit "$dws/repos/demo" branch -q -D feat/gone
eq "DR9 the branch deleted: code moved" "0 fresh${t}ready${t}$d3file${t}code moved" "$(dstate "$d3")"
dr draft-review-state "$tmp/out.prompt-1.md"
eq "DR9 state outside a workspace: refusal 1" "1 chirat-prompt: $tmp/out.prompt-1.md is not directly in a workspace's <plans_dir>" "$dr_rc $(cat "$tmp/dr.err")"
dsnap() { find "$dws" -path "$dws/.git" -prune -o -print | LC_ALL=C sort; find "$dws/.chirat" -type f -exec cksum {} + | LC_ALL=C sort; }
dbefore=$(dsnap)
PATH=$dr_path "$rp" draft-review-state "$d3" >/dev/null 2>&1
eq "DR9 state needs no claude" 0 $?
eq "DR9 state writes nothing" "$dbefore" "$(dsnap)"

# DR10 without lib/notify.sh: every other command as before, draft-review says what is missing
cws=$tmp/drcopy
mkdir -p "$cws"
cp -R "$plugin" "$cws/plugin"
mv "$cws/plugin/lib/notify.sh" "$cws/notify.sh.away"
crp=$cws/plugin/bin/chirat-prompt
eq "DR10 no lib: draft-review-state" "fresh${t}ready${t}$d3file${t}code moved" "$(PATH=$dr_path "$crp" draft-review-state "$d3" 2>&1)"
eq "DR10 no lib: get" draft "$("$crp" get "$d3" status 2>&1)"
"$crp" lint "$dws" >/dev/null 2>&1
eq "DR10 no lib: lint" 0 $?
eq "DR10 no lib: default-branch" main "$("$crp" default-branch "$dws" demo 2>&1)"
before=$(dcalls)
dr_rc=0
PATH=$drbin:$dr_path "$crp" draft-review "$d3" >"$tmp/dr.out" 2>"$tmp/dr.err" || dr_rc=$?
eq "DR10 no lib: draft-review fails" 1 "$dr_rc"
eq "DR10 no lib: says what is missing and where" "chirat-prompt: draft-review: missing $(cd "$cws" && pwd -P)/plugin/lib/notify.sh (looked for lib/notify.sh beside the bin/ that holds chirat-prompt)" "$(cat "$tmp/dr.err")"
eq "DR10 no lib: claude not called" "$before" "$(dcalls)"

# DR11 plugin/ alone in an empty directory, and through symlinks
sws=$tmp/drsolo
mkdir -p "$sws" "$tmp/drlinks/sub"
cp -R "$plugin" "$sws/plugin"
dprompt dr.prompt-4.md
d4=$dws/docs/plans/dr.prompt-4.md
dr_rc=0
PATH=$drbin:$dr_path "$sws/plugin/bin/chirat-prompt" draft-review "$d4" >"$tmp/dr.out" 2>"$tmp/dr.err" || dr_rc=$?
eq "DR11 a copy of plugin/ alone: draft-review works" "0 fresh" "$dr_rc $(cut -f1 "$tmp/dr.out")"
ln -s "$sws/plugin/bin/chirat-prompt" "$tmp/drlinks/chirat-prompt"
dr_rc=0
PATH=$drbin:$dr_path "$tmp/drlinks/chirat-prompt" draft-review "$d4" >"$tmp/dr.out" 2>"$tmp/dr.err" || dr_rc=$?
eq "DR11 through an absolute symlink from another directory" "0 fresh" "$dr_rc $(cut -f1 "$tmp/dr.out")"
ln -s ../chirat-prompt "$tmp/drlinks/sub/chirat-prompt"
dr_rc=0
PATH=$tmp/drlinks/sub:$drbin:$dr_path chirat-prompt draft-review "$d4" >"$tmp/dr.out" 2>"$tmp/dr.err" || dr_rc=$?
eq "DR11 through a relative symlink to a symlink, found on PATH" "0 fresh" "$dr_rc $(cut -f1 "$tmp/dr.out")"
eq "DR11 ... and its stderr is the start line only" "1 chirat-prompt: draft review of docs/plans/dr.prompt-4.md started (" "$(wc -l <"$tmp/dr.err" | tr -d ' ') $(sed 's/(.*/(/' "$tmp/dr.err")"

# DR12 CHIRAT_NOTIFY=0 sends nothing; notify=end still sends it
rm -f "${FAKE_DR_OSA:?}"
CHIRAT_NOTIFY=0 dr draft-review "$d4"
eq "DR12 CHIRAT_NOTIFY=0: the review ran" 0 "$dr_rc"
absent_f "DR12 CHIRAT_NOTIFY=0 sends nothing" "$FAKE_DR_OSA"
printf 'notify=end\n' >"$dws/.chirat/config"
dr draft-review "$d4"
eq "DR12 notify=end sends it" 1 "$(grep -c 'with title "chirat: draft review"' "$FAKE_DR_OSA")"
rm -f "${dws:?}/.chirat/config"

# DR13 CHIRAT_NOTIFY_OPEN=1 opens the review file; the notifier's output goes to the draft review's .err
cat >"$drbin/open" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$FAKE_DR_OPEN"
EOF
chmod +x "$drbin/open"
export FAKE_DR_OPEN=$tmp/dr.open
CHIRAT_NOTIFY_OPEN=1 dr draft-review "$d4"
eq "DR13 CHIRAT_NOTIFY_OPEN=1 opens the draft review" "$dws_p/docs/status/$today-dr.prompt-4.draft-review.md" "$(cat "$FAKE_DR_OPEN")"
cat >"$tmp/drtn/terminal-notifier" <<'EOF'
#!/usr/bin/env bash
echo "tn complains" >&2
exit 2
EOF
dr_rc=0
PATH=$tmp/drtn:$drbin:$dr_path "$rp" draft-review "$d4" >"$tmp/dr.out" 2>"$tmp/dr.err" || dr_rc=$?
drun=$(drec dr.prompt-4 run)
eq "DR13 the notifier's stderr goes to the draft review's .err" "notify: terminal-notifier said:
tn complains
notify: terminal-notifier exit 2" "$(tail -n 3 "$dws/.chirat/draft-reviews/$drun.err")"
absent_f "DR13 nothing under .chirat/runs/" "$dws/.chirat/runs"
eq "DR13 a notifier failure does not change the exit" 0 "$dr_rc"

# DR14 a second review on the same day replaces the file; the record is replaced whole
eq "DR14 one review file per day" 1 "$(find "$dws/docs/status" -name "*-dr.prompt-4.draft-review.md" | wc -l | tr -d ' ')"
eq "DR14 no temporary record left" "" "$(find "$dws/.chirat/draft-reviews" -name '.*' -type f)"
eq "DR14 one record per prompt" 8 "$(wc -l <"$dws/.chirat/draft-reviews/dr.prompt-4" | tr -d ' ')"
absent_f "DR14 nothing written to LATEST" "$dws/.chirat/LATEST"
absent_f "DR14 nothing written to status.log" "$dws/.chirat/status.log"

# DR15 the usage text ends with the last command of the header
dlast=$(awk 'NR >= 4 && $0 == "#" { exit } NR >= 4 { l = $0 } END { print l }' "$rp" | sed 's/^# \{0,1\}//')
eq "DR15 usage ends with the last command" "$dlast" "$("$rp" 2>&1 | tail -n 1)"
case $dlast in *"chirat-prompt draft-review-state"*) ok "DR15 the last command is draft-review-state" ;; *) ko "DR15 the last command is draft-review-state" "$dlast" ;; esac
eq "DR15 usage exits 64" 64 "$("$rp" >/dev/null 2>&1; echo $?)"

# DR16 the DR PATH drops claude and terminal-notifier and nothing else
dr_file() { # dr_file <path>: the file it names, symlinks followed
  local p=$1 l
  while [ -L "$p" ]; do
    l=$(readlink "$p")
    case $l in /*) p=$l ;; *) p=$(dirname "$p")/$l ;; esac
  done
  printf '%s/%s\n' "$(cd -P "$(dirname "$p")" && pwd -P)" "${p##*/}"
}
for _c in bash git; do
  _out=$(command -v "$_c")
  _in=$(PATH=$drbin:$dr_path; command -v "$_c")
  eq "DR16 $_c resolves to the same file on the DR PATH" "$(dr_file "$_out")" "$(dr_file "$_in")"
done
eq "DR16 no claude on the DR PATH" "" "$(PATH=$dr_path; command -v claude)"
eq "DR16 no terminal-notifier on the DR PATH" "" "$(PATH=$dr_path; command -v terminal-notifier)"

# --- guard: push, publish, every commit in the chain -------------------------

jhook() { # jhook <cwd> <command>; like hook, but JSON-escapes the command
  local c=$2 json
  c=${c//\\/\\\\}
  c=${c//\"/\\\"}
  c=${c//$'\n'/\\n}
  json=$(printf '{"hook_event_name":"PreToolUse","tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s"}}' "$1" "$c")
  "${guard_shell[@]}" "$guard" <<<"$json" 2>"$tmp/stderr" >/dev/null
  echo $?
}
guard_shell=(bash)

gp="git push"
blocked=(
  "$gp" "$gp origin main" "$gp --help" "git -C repos/x push" "git -C a -C b push"
  "cd repos/x && $gp" "git status; $gp" "true || $gp" "echo \$($gp)" "echo \`$gp\`"
  "FOO=1 $gp" "env A=1 $gp" "command $gp" "/usr/bin/$gp" "git -c http.x=y push --force"
  "git --no-pager push" "(cd x; $gp)" "bash -c '$gp'" "sudo -u me $gp" "nice -n 5 $gp"
  "timeout 5 $gp" "git status
$gp"
  "npm publish" "pnpm publish" "yarn publish" "yarn npm publish" "npm --tag next publish"
)
allowed=(
  "git stash push" "git log --grep push" "echo $gp" "grep -r \"$gp\" docs/"
  "git remote -v" "git -C repos/x status" "npm run publish-docs" "npx publish"
  "git status 2>&1 | head" "bash repos/x/tests/run.sh"
)
for c in "${blocked[@]}"; do eq "guard blocks: $c" 2 "$(jhook "$ws" "$c")"; done
eq "guard push message" "chirat: git push is the human's step — commit on the branch and stop; the human reviews, merges and pushes." \
  "$(jhook "$ws" "git -C repos/x push" >/dev/null; cat "$tmp/stderr")"
if jhook "$ws" "npm publish" >/dev/null && grep -q "publish" "$tmp/stderr"; then
  ok "guard publish message names publishing"
else
  ko "guard publish message names publishing" "$(cat "$tmp/stderr")"
fi
for c in "${allowed[@]}"; do eq "guard allows: $c" 0 "$(jhook "$ws" "$c")"; done

# Commits seen through -C, a cd anywhere in the chain, and later in a chain.
git -C "$repo" reset -q
echo "code" >"$repo/ok.sh"
git -C "$repo" add ok.sh
eq "guard allows: git commit -m \"push later\"" 0 "$(jhook "$repo" "git commit -m \"push later\"")"
eq "guard allows: git -C <repo> commit, clean" 0 "$(jhook "$ws" "git -C repos/demo commit -m x")"
mkdir -p "$repo/.claude"
echo "{}" >"$repo/.claude/settings.local.json"
git -C "$repo" add -f .claude/settings.local.json
eq "guard checks git -C <repo> commit" 2 "$(jhook "$ws" "git -C repos/demo commit -m x")"
eq "guard checks git -C <abs repo> commit" 2 "$(jhook "$tmp" "git -C $repo commit -m x")"
eq "guard checks a commit second in a chain" 2 "$(jhook "$ws" "git status && git -C repos/demo commit -m x")"
eq "guard checks cd later in the chain" 2 "$(jhook "$ws" "git status; cd repos && git -C demo commit -m x")"
eq "guard checks a commit after cd ... ; " 2 "$(jhook "$ws" "cd repos/demo; git add -A; git commit -m x")"
eq "guard checks every commit, not just the first" 2 "$(jhook "$ws" "git -C $plain commit -m a; git -C repos/demo commit -m b")"
if grep -q "settings.local.json" "$tmp/stderr"; then
  ok "guard names the path from the second commit"
else
  ko "guard names the path from the second commit" "$(cat "$tmp/stderr")"
fi
eq "guard ignores a commit in another, clean repo" 0 "$(jhook "$ws" "git -C $tmp/aws/repos/demo commit -m x")"
git -C "$repo" rm -q --cached .claude/settings.local.json

# Without jq and python3: push/publish fail closed, the commit check fails open.
nobin=$tmp/nobin
mkdir -p "$nobin"
for t in bash cat git grep; do ln -s "$(command -v "$t")" "$nobin/$t"; done
guard_shell=(env PATH="$nobin" "$(command -v bash)")
eq "no parser: git -C x push is blocked" 2 "$(jhook "$ws" "git -C x push")"
if grep -q "false positive" "$tmp/stderr"; then ok "no parser: message admits false positives"; else ko "no parser: message admits false positives" "$(cat "$tmp/stderr")"; fi
eq "no parser: npm publish is blocked" 2 "$(jhook "$ws" "npm publish")"
eq "no parser: git commit is allowed" 0 "$(jhook "$repo" "git commit -m x")"
eq "no parser: npm run publish-docs is allowed" 0 "$(jhook "$ws" "npm run publish-docs")"
guard_shell=(bash)

# --- guard: shell words, quoted paths, fail closed ---------------------------

reason() { # reason <name> <fixed string>: the last refusal's stderr holds it
  if grep -qF -- "$2" "$tmp/stderr"; then ok "$1"; else ko "$1" "$(cat "$tmp/stderr")"; fi
}
unres_msg="chirat: cannot tell which repository this commits to; run git from the repository directory"

sp="$tmp/code with spaces"
git init -q -b main "$sp"
echo "code" >"$sp/main.sh"
git -C "$sp" add main.sh
git -C "$sp" -c user.name=t -c user.email=t@t commit -q -m init
echo "more" >>"$sp/main.sh"
git -C "$sp" add main.sh
eq "spaces: clean repo, double-quoted -C is allowed" 0 "$(jhook "$tmp" "git -C \"$sp\" commit -m x")"
eq "spaces: clean repo, cd \"dir with spaces\" is allowed" 0 "$(jhook "$tmp" "cd \"code with spaces\" && git commit -m x")"
mkdir -p "$sp/.claude"
echo "{}" >"$sp/.claude/settings.local.json"
git -C "$sp" add -f .claude/settings.local.json
eq "spaces: from inside the dir" 2 "$(jhook "$sp" "git commit -m x")"
eq "spaces: double-quoted -C is checked" 2 "$(jhook "$tmp" "git -C \"$sp\" commit -m x")"
reason "spaces: the refusal names the leaked file" "settings.local.json"
eq "spaces: single-quoted -C is checked" 2 "$(jhook "$tmp" "git -C '$sp' commit -m x")"
eq "spaces: backslash-escaped -C is checked" 2 "$(jhook "$tmp" "git -C ${sp// /\\ } commit -m x")"
eq "spaces: -C attached to its value is checked" 2 "$(jhook "$tmp" "git -C\"$sp\" commit -m x")"
eq "spaces: -C relative, quoted" 2 "$(jhook "$tmp" "git -C 'code with spaces' commit -m x")"
eq "spaces: cd \"dir with spaces\" && git commit is checked" 2 "$(jhook "$tmp" "cd \"code with spaces\" && git commit -m x")"
eq "spaces: cd dir\\ with\\ spaces; git commit is checked" 2 "$(jhook "$tmp" "cd code\\ with\\ spaces; git commit -m x")"
eq "spaces: -C with spaces, second in a chain" 2 "$(jhook "$tmp" "git status && git -C \"$sp\" commit -m x")"
eq "spaces: partly quoted word" 2 "$(jhook "$tmp" "git -C \"$tmp\"/code\\ with\\ spaces commit -m x")"
eq "spaces: \$'…' quoting" 2 "$(jhook "$tmp" "git -C \$'$sp' commit -m x")"
eq "spaces: bash -c with a quoted -C inside" 2 "$(jhook "$tmp" "bash -c 'git -C \"$sp\" commit -m x'")"
eq "spaces: eval with a quoted -C inside" 2 "$(jhook "$tmp" "eval \"git -C '$sp' commit -m x\"")"
eq "spaces: env -C <dir> git commit" 2 "$(jhook "$tmp" "env -C \"$sp\" git commit -m x")"
eq "spaces: pushd then commit" 2 "$(jhook "$tmp" "pushd 'code with spaces' && git commit -m x")"

# Quotes are parsed: a separator inside a string is text.
eq "quotes: git commit -m \"a; $gp\" is a commit, not a push" 2 "$(jhook "$sp" "git commit -m \"a; $gp\"")"
reason "quotes: …and is refused for the leaked file, not as a push" "settings.local.json"
eq "quotes: echo '$gp' is allowed" 0 "$(jhook "$ws" "echo '$gp; cd x && git -C y push'")"
eq "quotes: push inside \$(…) in a string is still seen" 2 "$(jhook "$ws" "echo \"today: \$($gp)\"")"
eq "quotes: push inside backticks in a string is still seen" 2 "$(jhook "$ws" "echo \"today: \`$gp\`\"")"
eq "quotes: push inside \${x:-\$(…)} is still seen" 2 "$(jhook "$ws" "echo \${x:-\$($gp)}")"
eq "quotes: commit message from a quoted heredoc" 2 "$(jhook "$sp" "git commit -m \"\$(cat <<'EOF'
Subject line

Body with 'quotes' and \"double quotes\" and a ) paren.
EOF
)\"")"
reason "quotes: heredoc commit is checked for the leaked file" "settings.local.json"
eq "quotes: heredoc body with an unquoted delimiter is scanned" 2 "$(jhook "$ws" "cat <<EOF
line \$($gp)
EOF")"
eq "quotes: heredoc body with a quoted delimiter is text" 0 "$(jhook "$ws" "cat <<'EOF'
it's \$($gp) and \"unbalanced
EOF
echo done")"
eq "quotes: heredoc with <<- and tabs" 0 "$(jhook "$ws" "cat <<-EOF
	don't
	EOF
echo ok")"
eq "quotes: here-string is not a heredoc" 0 "$(jhook "$ws" "grep x <<<\"it's\"")"
eq "quotes: comment with an apostrophe" 0 "$(jhook "$ws" "ls # don't")"

# Fail closed: when the repository cannot be told, refuse with the reason.
eq "unresolved: git -C \"\$X\" commit is refused" 2 "$(jhook "$tmp" "git -C \"\$X\" commit -m x")"
reason "unresolved: the reason is given" "$unres_msg"
eq "unresolved: git -C \$X commit is refused" 2 "$(jhook "$tmp" "git -C \$X commit -m x")"
eq "unresolved: git -C \$(pwd) commit is refused" 2 "$(jhook "$tmp" "git -C \$(pwd) commit -m x")"
eq "unresolved: git -C ~user commit is refused" 2 "$(jhook "$tmp" "git -C ~nobody/x commit -m x")"
eq "unresolved: a glob in -C is refused" 2 "$(jhook "$tmp" "git -C $tmp/code* commit -m x")"
eq "unresolved: cd \"\$D\" && git commit is refused" 2 "$(jhook "$tmp" "cd \"\$D\" && git commit -m x")"
reason "unresolved: cd reason" "$unres_msg"
eq "unresolved: cd - && git commit is refused" 2 "$(jhook "$tmp" "cd - && git commit -m x")"
eq "unresolved: \$'…' with a variable is literal (no expansion in \$'…')" 2 "$(jhook "$tmp" "git -C \$'$tmp/\$X' commit -m x")"
reason "unresolved: literal \$X dir does not exist" "$unres_msg"
eq "unresolved: cd \"\$D\" && ls is allowed (no commit)" 0 "$(jhook "$tmp" "cd \"\$D\" && ls")"
eq "unresolved: git \$SUB is refused" 2 "$(jhook "$tmp" "git \$SUB")"
eq "unresolved: git log \$REF is allowed" 0 "$(jhook "$tmp" "git log \$REF")"
eq "unresolved: bash -c \"\$CMD\" is allowed (nothing visible)" 0 "$(jhook "$tmp" "bash -c \"\$CMD\"")"
eq "unresolved: bash -c 'git -C \"\$X\" commit' is refused" 2 "$(jhook "$tmp" "bash -c 'git -C \"\$X\" commit -m x'")"
eq "literal nonexistent repo path is refused" 2 "$(jhook "$tmp" "git -C /nonexistent/repo commit -m x")"
reason "literal nonexistent repo path: reason" "$unres_msg"
eq "literal non-repo dir is refused" 2 "$(jhook "$tmp" "cd $tmp/nobin && git commit -m x")"
eq "malformed: unbalanced double quote is refused" 2 "$(jhook "$tmp" "git commit -m \"unterminated")"
reason "malformed: says what is wrong" "unbalanced double quote"
eq "malformed: unbalanced single quote is refused" 2 "$(jhook "$tmp" "echo 'oops")"
eq "malformed: unterminated \$( is refused" 2 "$(jhook "$tmp" "echo \$(git status")"
eq "malformed: unbalanced backquote is refused" 2 "$(jhook "$tmp" "echo \`git status")"
eq "malformed: unbalanced \${ is refused" 2 "$(jhook "$tmp" "echo \${x")"

# Quoted metacharacters are text, not separators.
mc="$tmp/a&b;c|d"
git init -q -b main "$mc"
mkdir -p "$mc/.claude"
echo "{}" >"$mc/.claude/settings.local.json"
git -C "$mc" add -f .claude/settings.local.json
eq "metachar: double-quoted path with & ; | is checked" 2 "$(jhook "$tmp" "git -C \"$mc\" commit -m x")"
reason "metachar: names the leaked file" "settings.local.json"
eq "metachar: single-quoted path is checked" 2 "$(jhook "$tmp" "git -C '$mc' commit -m x")"
eq "metachar: cd 'a&b;c|d' && git commit is checked" 2 "$(jhook "$tmp" "cd 'a&b;c|d' && git commit -m x")"
eq "metachar: escaped path is checked" 2 "$(jhook "$tmp" "git -C $tmp/a\\&b\\;c\\|d commit -m x")"
git -C "$mc" rm -q --cached .claude/settings.local.json
echo "x" >"$mc/f"
git -C "$mc" add f
eq "metachar: clean repo with such a path is allowed" 0 "$(jhook "$tmp" "git -C \"$mc\" commit -m x")"
eq "metachar: push inside a quoted path is not a push" 0 "$(jhook "$tmp" "ls \"$tmp/$gp\"")"

# --git-dir / --work-tree, also as GIT_DIR / GIT_WORK_TREE.
eq "git-dir: --git-dir=… --work-tree=… commit is checked" 2 "$(jhook "$tmp" "git --git-dir=\"$sp/.git\" --work-tree=\"$sp\" commit -m x")"
eq "git-dir: --git-dir … (separate) commit is checked" 2 "$(jhook "$tmp" "git --git-dir \"$sp/.git\" commit -m x")"
eq "git-dir: --work-tree=… alone commit is checked" 2 "$(jhook "$tmp" "git --work-tree=\"$sp\" commit -m x")"
eq "git-dir: GIT_DIR=… git commit is checked" 2 "$(jhook "$tmp" "GIT_DIR=\"$sp/.git\" git commit -m x")"
eq "git-dir: env GIT_WORK_TREE=… git commit is checked" 2 "$(jhook "$tmp" "env GIT_WORK_TREE=\"$sp\" git commit -m x")"
eq "git-dir: relative to a preceding -C" 2 "$(jhook "$ws" "git -C $tmp --git-dir='code with spaces/.git' commit -m x")"
eq "git-dir: --git-dir=\$G commit is refused" 2 "$(jhook "$tmp" "git --git-dir=\$G commit -m x")"
reason "git-dir: unresolved reason" "$unres_msg"
eq "git-dir: --work-tree \"\$W\" commit is refused" 2 "$(jhook "$tmp" "git --work-tree \"\$W\" commit -m x")"
eq "git-dir: nonexistent --git-dir is refused" 2 "$(jhook "$tmp" "git --git-dir=/nonexistent/.git commit -m x")"
eq "git-dir: clean repo through --git-dir is allowed" 0 "$(jhook "$tmp" "git --git-dir=\"$mc/.git\" --work-tree=\"$mc\" commit -m x")"
git -C "$sp" rm -q --cached .claude/settings.local.json
eq "spaces: clean again → allowed" 0 "$(jhook "$tmp" "git -C \"$sp\" commit -m x")"

# --- guard: substitutions in quotes, -c bodies, cd under control flow ---------

# Two plain-path repos: `cl` is clean, `dr` has a workspace file staged.
cl=$tmp/clean
dr=$tmp/dirty
for d in "$cl" "$dr"; do
  git init -q -b main "$d"
  echo "code" >"$d/main.sh"
  git -C "$d" add main.sh
  git -C "$d" -c user.name=t -c user.email=t@t commit -q -m init
  echo "more" >>"$d/main.sh"
  git -C "$d" add main.sh
done
mkdir -p "$dr/.claude"
echo "{}" >"$dr/.claude/settings.local.json"
git -C "$dr" add -f .claude/settings.local.json
gc="git commit -m t"
push_msg="chirat: git push is the human's step — commit on the branch and stop; the human reviews, merges and pushes."

# 1. A double-quoted region inside ${…} is scanned like any other.
eq "quotes in \${…}: \"\${x:-\"\$(git push)\"}\" is a push" 2 "$(jhook "$cl" "echo \"\${x:-\"\$($gp)\"}\"")"
reason "quotes in \${…}: refused as a push" "$push_msg"
eq "quotes in \${…}: \"\${x:-\"\$(git commit)\"}\" is a commit" 2 "$(jhook "$dr" "echo \"\${x:-\"\$($gc)\"}\"")"
reason "quotes in \${…}: the commit is checked for the leaked file" "settings.local.json"
eq "quotes in \${…}: the single-quoted twin is text" 0 "$(jhook "$cl" "echo '\${x:-\"\$($gp)\"}'")"
eq "quotes in \${…}: two levels of \"\$(…)\"" 2 "$(jhook "$cl" "echo \"\${x:-\$(echo \"\$($gp)\")}\"")"
eq "quotes in \${…}: \"\${x:-\"literal; git push\"}\" is text" 0 "$(jhook "$cl" "echo \"\${x:-\"literal; $gp\"}\"")"
eq "quotes in \${…}: inside an unquoted heredoc body" 2 "$(jhook "$cl" "cat <<EOF
\${x:-\"\$($gp)\"}
EOF")"
eq "quotes in \${…}: inside a bash -c body" 2 "$(jhook "$cl" "bash -c 'echo \"\${x:-\"\$($gp)\"}\"'")"
eq "quotes in \${…}: \${x:+\"\`git push\`\"} backticks" 2 "$(jhook "$cl" "echo \"\${x:+\"\`$gp\`\"}\"")"
eq "quotes in \${…}: nested \${y:-\"\$(git push)\"} inside \${x:-…}" 2 "$(jhook "$cl" "echo \"\${x:-\${y:-\"\$($gp)\"}}\"")"
eq "quotes in \${…}: an unbalanced quote inside is a parse error" 2 "$(jhook "$cl" "echo \"\${x:-\"abc}\"")"
reason "quotes in \${…}: parse error reason" "cannot parse this command"

# 2. A -c body / eval inherits the caller's repository context.
eq "context: GIT_DIR=dirty bash -c 'git commit' from clean" 2 "$(jhook "$cl" "GIT_DIR=\"$dr/.git\" bash -c '$gc'")"
reason "context: the dirty repo is the one checked" "settings.local.json"
eq "context: env -C dirty bash -c 'git commit' from clean" 2 "$(jhook "$cl" "env -C $dr bash -c '$gc'")"
eq "context: cd dirty && bash -c 'git commit' from clean" 2 "$(jhook "$cl" "cd $dr && bash -c '$gc'")"
eq "context: env GIT_WORK_TREE=dirty sh -c 'git commit' from clean" 2 "$(jhook "$cl" "env GIT_WORK_TREE=$dr GIT_DIR=$dr/.git sh -c '$gc'")"
eq "context: GIT_DIR=dirty eval 'git commit' from clean" 2 "$(jhook "$cl" "GIT_DIR=$dr/.git eval '$gc'")"
eq "context: GIT_DIR=clean bash -c 'git commit' from dirty is allowed" 0 "$(jhook "$dr" "GIT_DIR=$cl/.git bash -c '$gc'")"
eq "context: env -C clean bash -c 'git commit' from dirty is allowed" 0 "$(jhook "$dr" "env -C $cl bash -c '$gc'")"
eq "context: bash -c 'cd dirty && git commit' from clean" 2 "$(jhook "$cl" "bash -c 'cd $dr && $gc'")"
eq "context: bash -c 'cd dirty'; git commit from clean is allowed" 0 "$(jhook "$cl" "bash -c 'cd $dr' ; $gc")"
eq "context: GIT_DIR=\$X bash -c 'git commit' is refused" 2 "$(jhook "$cl" "GIT_DIR=\$X bash -c '$gc'")"
reason "context: unresolved GIT_DIR reason" "$unres_msg"
eq "context: cd \$D && bash -c 'git commit' is refused" 2 "$(jhook "$cl" "cd \$D && bash -c '$gc'")"
eq "context: GIT_DIR=dirty bash -c 'ls' is allowed" 0 "$(jhook "$cl" "GIT_DIR=$dr/.git bash -c 'ls'")"
eq "context: GIT_DIR=dirty bash -c 'git commit'; git commit from clean" 2 "$(jhook "$cl" "GIT_DIR=$dr/.git bash -c '$gc'; $gc")"
eq "context: GIT_DIR=dirty true; git commit from clean is allowed" 0 "$(jhook "$cl" "GIT_DIR=$dr/.git true; $gc")"
eq "context: sudo bash -c 'git push' is a push" 2 "$(jhook "$cl" "sudo bash -c '$gp'")"
eq "context: env -C dirty sh -lc 'git commit' from clean" 2 "$(jhook "$cl" "env -C $dr sh -lc '$gc'")"

# 3. The directory is a set of candidates: a commit is checked against every one.
eq "flow: cd clean | cat; git commit from dirty" 2 "$(jhook "$dr" "cd \"$cl\" | cat; $gc")"
reason "flow: the pipeline cd changed nothing" "settings.local.json"
eq "flow: if false; then cd clean; fi; git commit from dirty" 2 "$(jhook "$dr" "if false; then cd $cl; fi; $gc")"
eq "flow: cd clean && git commit from dirty is allowed" 0 "$(jhook "$dr" "cd $cl && $gc")"
eq "flow: cd clean && true; git commit from dirty (after the chain: {dirty, clean})" 2 "$(jhook "$dr" "cd $cl && true; $gc")"
eq "flow: cd clean && git add .; git commit from dirty" 2 "$(jhook "$dr" "cd $cl && git add .; $gc")"
eq "flow: cd clean; git add . && git commit from dirty is allowed" 0 "$(jhook "$dr" "cd $cl; git add . && $gc")"
eq "flow: false && cd clean; git commit from dirty" 2 "$(jhook "$dr" "false && cd $cl; $gc")"
eq "flow: (cd dirty); git commit from clean is allowed" 0 "$(jhook "$cl" "(cd $dr); $gc")"
eq "flow: cd dirty || true; git commit from clean" 2 "$(jhook "$cl" "cd $dr || true; $gc")"
eq "flow: while false; do cd clean; done; git commit from dirty" 2 "$(jhook "$dr" "while false; do cd $cl; done; $gc")"
eq "flow: until true; do cd clean; done; git commit from dirty" 2 "$(jhook "$dr" "until true; do cd $cl; done; $gc")"
eq "flow: for d in x; do cd dirty; done; git commit from clean" 2 "$(jhook "$cl" "for d in x; do cd $dr; done; $gc")"
eq "flow: case … esac with a cd inside; git commit from clean" 2 "$(jhook "$cl" "case x in y) cd $dr;; *) true;; esac; $gc")"
eq "flow: if cd clean; then git commit; fi from dirty is allowed" 0 "$(jhook "$dr" "if cd $cl; then $gc; fi")"
eq "flow: if cd clean; then :; fi; git commit from dirty" 2 "$(jhook "$dr" "if cd $cl; then :; fi; $gc")"
eq "flow: cd dirty; cd clean; git commit from dirty is allowed" 0 "$(jhook "$dr" "cd $dr; cd $cl; $gc")"
eq "flow: cd clean && cd dirty && git commit from clean" 2 "$(jhook "$cl" "cd $cl && cd $dr && $gc")"
eq "flow: cd clean || cd dirty; git commit from dirty" 2 "$(jhook "$dr" "cd $cl || cd $dr; $gc")"
eq "flow: cd clean && git commit | cat from dirty is allowed" 0 "$(jhook "$dr" "cd $cl && $gc | cat")"
eq "flow: { cd clean; }; git commit from dirty is allowed" 0 "$(jhook "$dr" "{ cd $cl; }; $gc")"
eq "flow: cd clean &&<newline>git commit from dirty is allowed" 0 "$(jhook "$dr" "cd $cl &&
$gc")"
eq "flow: cd clean; git commit; cd dirty from dirty is allowed" 0 "$(jhook "$dr" "cd $cl; $gc; cd $dr")"
eq "flow: git -C relative after a conditional cd" 2 "$(jhook "$tmp" "false && cd $tmp; git -C dirty commit -m t")"
eq "flow: for x in \$(git push); do :; done is a push" 2 "$(jhook "$cl" "for x in \$($gp); do :; done")"
eq "flow: case \$(git push) in … esac is a push" 2 "$(jhook "$cl" "case \$($gp) in x) :;; esac")"
eq "flow: cd - inside if; git commit from clean is refused" 2 "$(jhook "$cl" "if true; then cd -; fi; $gc")"
reason "flow: unknown candidate reason" "$unres_msg"
eq "flow: cd \$D | cat; git commit from clean is allowed" 0 "$(jhook "$cl" "cd \$D | cat; $gc")"

# --- guard: background jobs, loops, functions — the whitelist rule -----------

# Three nested repos: `ne` (outer) is dirty, `nm` and `ni` (inner) are clean.
ne=$tmp/nest/outer nm=$tmp/nest/outer/mid ni=$tmp/nest/outer/mid/inner
for d in "$ne" "$nm" "$ni"; do
  git init -q -b main "$d"
  echo "code" >"$d/main.sh"
  git -C "$d" add main.sh
  git -C "$d" -c user.name=t -c user.email=t@t commit -q -m init
  echo "more" >>"$d/main.sh"
  git -C "$d" add main.sh
done
mkdir -p "$ne/.claude"
echo "{}" >"$ne/.claude/settings.local.json"
git -C "$ne" add -f .claude/settings.local.json

# 1. A background job (`… &`, `coproc`) runs in its own shell.
eq "bg: cd clean & wait; git commit from dirty" 2 "$(jhook "$dr" "cd \"$cl\" & wait; $gc")"
reason "bg: the background cd changed nothing" "settings.local.json"
eq "bg: cd dirty & wait; git commit from clean is allowed" 0 "$(jhook "$cl" "cd $dr & wait; $gc")"
eq "bg: cd clean & git commit from dirty" 2 "$(jhook "$dr" "cd $cl & $gc")"
eq "bg: (cd clean &); git commit from dirty" 2 "$(jhook "$dr" "(cd $cl &); $gc")"
eq "bg: cd clean &<newline>git commit from dirty" 2 "$(jhook "$dr" "cd $cl &
$gc")"
eq "bg: cd clean && git commit & from dirty is allowed (the chain's own set)" 0 "$(jhook "$dr" "cd $cl && $gc &")"
eq "bg: cd dirty && git commit & from clean" 2 "$(jhook "$cl" "cd $dr && $gc &")"
eq "bg: { cd clean; } & git commit from dirty" 2 "$(jhook "$dr" "{ cd $cl; } & $gc")"
eq "bg: coproc cd clean; git commit from dirty" 2 "$(jhook "$dr" "coproc cd $cl; $gc")"
eq "bg: coproc { cd clean; }; git commit from dirty" 2 "$(jhook "$dr" "coproc { cd $cl; }; $gc")"
eq "bg: coproc X { cd clean; }; git commit from dirty" 2 "$(jhook "$dr" "coproc X { cd $cl; }; $gc")"
eq "bg: cd clean 2>&1 && git commit from dirty is allowed (a redirect, not a job)" 0 "$(jhook "$dr" "cd $cl 2>&1 && $gc")"
eq "bg: git push & is a push" 2 "$(jhook "$cl" "$gp &")"

# 2. A loop whose body or condition touches the directory leaves it unknown.
eq "loop: for n in 1 2; do cd ..; done; git commit from inner" 2 "$(jhook "$ni" "for n in 1 2; do cd ..; done; $gc")"
reason "loop: the set after the loop is unknown" "$unres_msg"
eq "loop: for n in 1; do cd clean; done; git commit from dirty" 2 "$(jhook "$dr" "for n in 1; do cd $cl; done; $gc")"
reason "loop: iterations are not counted" "$unres_msg"
eq "loop: while false; do cd clean; done; git commit from dirty" 2 "$(jhook "$dr" "while false; do cd $cl; done; $gc")"
eq "loop: until true; do cd clean; done; git commit from dirty" 2 "$(jhook "$dr" "until true; do cd $cl; done; $gc")"
eq "loop: while cd ..; do :; done; git commit from inner (the condition moves)" 2 "$(jhook "$ni" "while cd ..; do :; done; $gc")"
eq "loop: for n in 1; do cd clean; done && git commit from dirty" 2 "$(jhook "$dr" "for n in 1; do cd $cl; done && $gc")"
eq "loop: for n in 1; do cd clean; git commit; done from dirty (a commit inside is unknown)" 2 "$(jhook "$dr" "for n in 1; do cd $cl; $gc; done")"
reason "loop: the commit inside the moving loop is unknown" "$unres_msg"
eq "loop: for f in a b; do echo \$f; done; git commit from clean is allowed (untouched)" 0 "$(jhook "$cl" "for f in a b; do echo \$f; done; $gc")"
eq "loop: for n in 1; do git commit; done from clean is allowed" 0 "$(jhook "$cl" "for n in 1; do $gc; done")"
eq "loop: for d in a b; do (cd \$d && make); done; git commit from clean is allowed" 0 "$(jhook "$cl" "for d in a b; do (cd \$d && make); done; $gc")"
eq "loop: for x in \$(cd clean); do :; done; git commit from clean is allowed" 0 "$(jhook "$cl" "for x in \$(cd $cl); do :; done; $gc")"
eq "loop: cd clean; for f in a; do echo; done; git commit from dirty is allowed" 0 "$(jhook "$dr" "cd $cl; for f in a; do echo; done; $gc")"
eq "loop: cd dirty; for f in a; do echo; done; git commit from clean" 2 "$(jhook "$cl" "cd $dr; for f in a; do echo; done; $gc")"
reason "loop: the cd before the loop still counts" "settings.local.json"
eq "loop: while read -r d; do cd \"\$d\"; done; git commit from clean" 2 "$(jhook "$cl" "while read -r d; do cd \"\$d\"; done; $gc")"

# 3. Functions: the body is walked as an unknown directory; a body that
# touches the directory makes every later call unknown.
eq "fn: f() { cd clean; }; f; git commit from dirty" 2 "$(jhook "$dr" "f() { cd $cl; }; f; $gc")"
reason "fn: the call is unknown" "$unres_msg"
eq "fn: f() { cd clean; }; git commit from dirty (defining moves nothing)" 2 "$(jhook "$dr" "f() { cd $cl; }; $gc")"
reason "fn: still in the dirty repo" "settings.local.json"
eq "fn: f() { cd dirty; }; git commit from clean is allowed" 0 "$(jhook "$cl" "f() { cd $dr; }; $gc")"
eq "fn: function f { cd clean; }; f; git commit from dirty" 2 "$(jhook "$dr" "function f { cd $cl; }; f; $gc")"
eq "fn: function f() { cd clean; }; f; git commit from dirty" 2 "$(jhook "$dr" "function f() { cd $cl; }; f; $gc")"
eq "fn: f()<newline>{<newline>cd clean<newline>}<newline>git commit from dirty" 2 "$(jhook "$dr" "f()
{
  cd $cl
}
$gc")"
reason "fn: the newline-form body is the function's, not the caller's" "settings.local.json"
eq "fn: f() { echo hi; }; f; git commit from clean is allowed" 0 "$(jhook "$cl" "f() { echo hi; }; f; $gc")"
eq "fn: f() { git commit; }; f from clean (a commit in a body is unknown)" 2 "$(jhook "$cl" "f() { $gc; }; f")"
reason "fn: the body's commit is unknown" "$unres_msg"
eq "fn: f() { git -C <abs clean> commit; }; f from dirty is allowed" 0 "$(jhook "$dr" "f() { git -C $cl commit -m t; }; f")"
eq "fn: f() { git -C <abs dirty> commit; }; f from clean" 2 "$(jhook "$cl" "f() { git -C $dr commit -m t; }; f")"
eq "fn: f() { git push; } is a push" 2 "$(jhook "$cl" "f() { $gp; }")"
eq "fn: cd() { :; }; cd clean; git commit from dirty" 2 "$(jhook "$dr" "cd() { :; }; cd $cl; $gc")"
reason "fn: a shadowed cd is unknown" "$unres_msg"
eq "fn: git() { command git \"\$@\"; }; git push is refused" 2 "$(jhook "$cl" "git() { command git \"\$@\"; }; $gp")"
eq "fn: f() { cd clean; }; for n in 1; do f; done; git commit from dirty" 2 "$(jhook "$dr" "f() { cd $cl; }; for n in 1; do f; done; $gc")"
eq "fn: for n in 1; do f; f() { cd clean; }; done; git commit from dirty" 2 "$(jhook "$dr" "for n in 1; do f; f() { cd $cl; }; done; $gc")"
eq "fn: f() ( cd clean ); f; git commit from dirty" 2 "$(jhook "$dr" "f() ( cd $cl ); f; $gc")"
eq "fn: a=(); cd clean; git commit from dirty is allowed (an array, not a function)" 0 "$(jhook "$dr" "a=(); cd $cl; $gc")"

# 4. source, eval, trap, builtin, pushd, cd operands, shopt.
eq "src: source x.sh; git commit from clean" 2 "$(jhook "$cl" "source x.sh; $gc")"
reason "src: a sourced file may do anything" "after source the shell is unknown"
eq "src: . ./env.sh && git commit from clean" 2 "$(jhook "$cl" ". ./env.sh && $gc")"
eq "src: source x.sh alone is allowed" 0 "$(jhook "$cl" "source x.sh")"
eq "eval: eval \"\$CMD\"; git commit from clean" 2 "$(jhook "$cl" "eval \"\$CMD\"; $gc")"
reason "eval: an unresolved string is unknown" "after eval of a string that is not literal the shell is unknown"
eq "eval: eval 'cd clean'; git commit from dirty is allowed" 0 "$(jhook "$dr" "eval 'cd $cl'; $gc")"
eq "eval: eval \"\$CMD\" alone is allowed" 0 "$(jhook "$cl" "eval \"\$CMD\"")"
eq "trap: trap 'cd clean' EXIT; git commit from dirty" 2 "$(jhook "$dr" "trap 'cd $cl' EXIT; $gc")"
reason "trap: a trap body that moves is unknown" "$unres_msg"
eq "trap: trap 'echo bye' EXIT; git commit from clean is allowed" 0 "$(jhook "$cl" "trap 'echo bye' EXIT; $gc")"
eq "trap: trap 'git push' EXIT is a push" 2 "$(jhook "$cl" "trap '$gp' EXIT")"
eq "trap: trap \"\$T\" EXIT; git commit from clean" 2 "$(jhook "$cl" "trap \"\$T\" EXIT; $gc")"
eq "trap: trap - EXIT; git commit from clean is allowed" 0 "$(jhook "$cl" "trap - EXIT; $gc")"
eq "builtin: builtin cd clean; git commit from dirty is allowed" 0 "$(jhook "$dr" "builtin cd $cl; $gc")"
eq "builtin: builtin cd dirty; git commit from clean" 2 "$(jhook "$cl" "builtin cd $dr; $gc")"
eq "pushd: pushd -n clean; git commit from dirty" 2 "$(jhook "$dr" "pushd -n $cl; $gc")"
reason "pushd: an option is unknown" "$unres_msg"
eq "pushd: pushd; git commit from clean" 2 "$(jhook "$cl" "pushd; $gc")"
eq "pushd: pushd +1; git commit from clean" 2 "$(jhook "$cl" "pushd +1; $gc")"
eq "pushd: pushd clean && git commit from dirty is allowed" 0 "$(jhook "$dr" "pushd $cl && $gc")"
eq "cd: cd clean dirty; git commit from dirty" 2 "$(jhook "$dr" "cd $cl $dr; $gc")"
reason "cd: two operands are unknown" "$unres_msg"
eq "cd: cd -P clean && git commit from dirty is allowed" 0 "$(jhook "$dr" "cd -P $cl && $gc")"
eq "cd: cd -x clean; git commit from dirty" 2 "$(jhook "$dr" "cd -x $cl; $gc")"
eq "cd: cd -- clean && git commit from dirty is allowed" 0 "$(jhook "$dr" "cd -- $cl && $gc")"
eq "shopt: shopt -s expand_aliases; alias cd=true; cd clean; git commit from dirty" 2 "$(jhook "$dr" "shopt -s expand_aliases; alias cd=true; cd $cl; $gc")"
reason "shopt: alias expansion is unknown" "after shopt the shell is unknown"
eq "shopt: shopt -s nullglob; cd clean; git commit from dirty is allowed" 0 "$(jhook "$dr" "shopt -s nullglob; cd $cl; $gc")"
guard_shell=(env CDPATH=/x bash)
eq "cd: with CDPATH a relative cd is unknown" 2 "$(jhook "$tmp" "cd clean; $gc")"
reason "cd: CDPATH reason" "$unres_msg"
eq "cd: with CDPATH ./clean is still followed" 0 "$(jhook "$tmp" "cd ./clean; $gc")"
guard_shell=(bash)

# --- guard: shell state apart from the directory --------------------------------
# Two dimensions (hook header): `-C` cures an unknown directory, never an
# unknown shell; an exported GIT_DIR / GIT_WORK_TREE is carried like a prefix.

shell_unknown="the shell is unknown"
opaque_msg="chirat: a shell fed from a pipe, heredoc or stdin runs code the hook cannot see; put it in a script file"
eq "env: export GIT_DIR=clean; git commit from dirty is allowed" 0 "$(jhook "$dr" "export GIT_DIR=$cl/.git; $gc")"
eq "env: export GIT_DIR=clean GIT_WORK_TREE=clean; git commit from dirty is allowed" 0 "$(jhook "$dr" "export GIT_DIR=$cl/.git GIT_WORK_TREE=$cl; $gc")"
eq "env: declare -x GIT_DIR=clean; git commit from dirty is allowed" 0 "$(jhook "$dr" "declare -x GIT_DIR=$cl/.git; $gc")"
eq "env: export GIT_DIR=dirty GIT_WORK_TREE=dirty; git -C clean commit (the reviewer's line)" 2 "$(jhook "$cl" "export GIT_DIR=\"$dr/.git\" GIT_WORK_TREE=\"$dr\"; git -C \"$cl\" commit -m t")"
reason "env: the exported repo is the one checked" "settings.local.json"
eq "env: export GIT_DIR=\"\$X\"; git commit is refused" 2 "$(jhook "$cl" "export GIT_DIR=\"\$X\"; $gc")"
reason "env: an unresolved export leaves the shell unknown" "after export GIT_DIR $shell_unknown"
eq "env: export GIT_INDEX_FILE=/tmp/i; git -C clean commit is refused" 2 "$(jhook "$cl" "export GIT_INDEX_FILE=/tmp/i; git -C $cl commit -m t")"
reason "env: another GIT_* variable leaves the shell unknown" "after export GIT_INDEX_FILE $shell_unknown"
eq "env: export GIT_DIR=clean; unset GIT_DIR; git commit from dirty is refused" 2 "$(jhook "$dr" "export GIT_DIR=$cl/.git; unset GIT_DIR; $gc")"
reason "env: unset leaves the shell unknown" "after unset GIT_DIR $shell_unknown"
eq "env: export -n GIT_DIR; git commit from clean is refused" 2 "$(jhook "$cl" "export -n GIT_DIR; $gc")"
eq "env: export GIT_DIR (no value); git commit from clean is refused" 2 "$(jhook "$cl" "export GIT_DIR; $gc")"
eq "env: GIT_DIR=clean; git commit from dirty (a standalone assignment) is refused" 2 "$(jhook "$dr" "GIT_DIR=$cl/.git; $gc")"
reason "env: a standalone GIT_* assignment leaves the shell unknown" "after a standalone GIT_* assignment $shell_unknown"
eq "env: (export GIT_DIR=dirty); git -C clean commit is allowed (scoped)" 0 "$(jhook "$cl" "(export GIT_DIR=$dr/.git); git -C $cl commit -m t")"
eq "env: export GIT_DIR=dirty | cat; git commit from clean is allowed" 0 "$(jhook "$cl" "export GIT_DIR=$dr/.git | cat; $gc")"
eq "env: export GIT_DIR=dirty & wait; git commit from clean is allowed" 0 "$(jhook "$cl" "export GIT_DIR=$dr/.git & wait; $gc")"
eq "env: bash -c 'export GIT_DIR=dirty'; git commit from clean is allowed" 0 "$(jhook "$cl" "bash -c 'export GIT_DIR=$dr/.git'; $gc")"
eq "env: export GIT_DIR=dirty; git -C clean status is allowed (carried, no commit)" 0 "$(jhook "$cl" "export GIT_DIR=$dr/.git; git -C $cl status")"
eq "env: export GIT_DIR=\"\$X\"; git -C clean status is refused (unknown shell, every git)" 2 "$(jhook "$cl" "export GIT_DIR=\"\$X\"; git -C $cl status")"
eq "env: export GIT_DIR=clean && git commit from dirty is allowed (the chain sees it)" 0 "$(jhook "$dr" "export GIT_DIR=$cl/.git && $gc")"
eq "env: export GIT_DIR=clean && true; git commit from dirty is refused (after the chain)" 2 "$(jhook "$dr" "export GIT_DIR=$cl/.git && true; $gc")"
eq "env: if true; then export GIT_DIR=clean; fi; git commit from dirty is refused" 2 "$(jhook "$dr" "if true; then export GIT_DIR=$cl/.git; fi; $gc")"
eq "env: for n in 1; do export GIT_DIR=clean; done; git commit from dirty is refused" 2 "$(jhook "$dr" "for n in 1; do export GIT_DIR=$cl/.git; done; $gc")"
eq "env: { export GIT_DIR=clean; }; git commit from dirty is allowed" 0 "$(jhook "$dr" "{ export GIT_DIR=$cl/.git; }; $gc")"
eq "env: eval 'export GIT_DIR=dirty'; git -C clean commit is refused" 2 "$(jhook "$cl" "eval 'export GIT_DIR=$dr/.git'; git -C $cl commit -m t")"
eq "env: trap 'export GIT_DIR=dirty' DEBUG; git -C clean commit is refused" 2 "$(jhook "$cl" "trap 'export GIT_DIR=$dr/.git' DEBUG; git -C $cl commit -m t")"
eq "env: f() { git -C clean commit; }; export GIT_DIR=dirty; f is refused" 2 "$(jhook "$cl" "f() { git -C $cl commit -m t; }; export GIT_DIR=$dr/.git; f")"
reason "env: the function's commit was read without the export" "f commits and is called with a git environment (exported or a prefix)"
eq "env: f() { git -C clean commit; }; GIT_DIR=dirty GIT_WORK_TREE=dirty f is refused (the reviewer's line)" 2 "$(jhook "$cl" "f() { git -C \"$cl\" commit -m t; }; GIT_DIR=\"$dr/.git\" GIT_WORK_TREE=\"$dr\" f")"
reason "env: the prefix counts like the export" "f commits and is called with a git environment (exported or a prefix)"
eq "env: f() { git -C clean commit; }; GIT_DIR=\"\$X\" f is refused (unresolved prefix)" 2 "$(jhook "$cl" "f() { git -C $cl commit -m t; }; GIT_DIR=\"\$X\" f")"
eq "env: f() { git -C clean commit; }; env GIT_DIR=dirty f is refused" 2 "$(jhook "$cl" "f() { git -C $cl commit -m t; }; env GIT_DIR=$dr/.git f")"
eq "env: f() { git -C clean commit; }; GIT_INDEX_FILE=x f is refused" 2 "$(jhook "$cl" "f() { git -C $cl commit -m t; }; GIT_INDEX_FILE=x f")"
eq "env: f() { git -C clean commit; }; GIT_DIR=dirty eval f is refused" 2 "$(jhook "$cl" "f() { git -C $cl commit -m t; }; GIT_DIR=$dr/.git eval f")"
eq "env: f() { git -C clean commit; }; GIT_DIR=dirty f && true is refused" 2 "$(jhook "$cl" "f() { git -C $cl commit -m t; }; GIT_DIR=$dr/.git f && true")"
eq "env: f() { git -C clean commit; }; f (no prefix, no export) is allowed" 0 "$(jhook "$dr" "f() { git -C $cl commit -m t; }; f")"
eq "env: f() { git -C dirty commit; }; f (no prefix) is refused on the body" 2 "$(jhook "$cl" "f() { git -C $dr commit -m t; }; f")"
reason "env: the body's commit is the one refused" "settings.local.json"
eq "env: f() { git log; }; GIT_PAGER=cat f is allowed (no commit in the body)" 0 "$(jhook "$cl" "f() { git log; }; GIT_PAGER=cat f")"
eq "env: f() { git -C clean commit; }; source x; f is refused (unknown shell)" 2 "$(jhook "$cl" "f() { git -C $cl commit -m t; }; source x; f")"
reason "env: the call names the shell" "after source $shell_unknown"
eq "env: f() { git -C clean commit; }; export GIT_DIR=\"\$X\"; f is refused (unknown shell)" 2 "$(jhook "$cl" "f() { git -C $cl commit -m t; }; export GIT_DIR=\"\$X\"; f")"
eq "env: f() { echo hi; }; export GIT_DIR=clean; f; git commit from dirty is allowed" 0 "$(jhook "$dr" "f() { echo hi; }; export GIT_DIR=$cl/.git; f; $gc")"
eq "env: f() { export GIT_DIR=dirty; }; f; git -C clean commit is refused" 2 "$(jhook "$cl" "f() { export GIT_DIR=$dr/.git; }; f; git -C $cl commit -m t")"
eq "env: export FOO=\"\$BAR\"; git commit from clean is allowed (not GIT_*)" 0 "$(jhook "$cl" "export FOO=\"\$BAR\" PATH=\"\$HOME/bin:\$PATH\"; $gc")"
eq "env: GIT_INDEX_FILE=/tmp/i git commit from clean is refused" 2 "$(jhook "$cl" "GIT_INDEX_FILE=/tmp/i $gc")"
reason "env: the prefix variable is named, and what is followed" "GIT_INDEX_FILE is not supported by the commit check (only GIT_DIR and GIT_WORK_TREE are followed)"
eq "env: GIT_AUTHOR_DATE=2020-01-01 git commit from clean is refused (not followed; use --date)" 2 "$(jhook "$cl" "GIT_AUTHOR_DATE=2020-01-01 $gc")"
reason "env: the reason points at git's own option" "use git's own options instead, e.g. --date, -m"
eq "env: env GIT_OBJECT_DIRECTORY=/tmp/o git commit from clean is refused" 2 "$(jhook "$cl" "env GIT_OBJECT_DIRECTORY=/tmp/o $gc")"
eq "env: GIT_PAGER=cat git log is allowed (not a commit)" 0 "$(jhook "$cl" "GIT_PAGER=cat git log")"
eq "env: GIT_INDEX_FILE=/tmp/i bash -c 'git commit' from clean is refused" 2 "$(jhook "$cl" "GIT_INDEX_FILE=/tmp/i bash -c '$gc'")"
eq "shell: source x; git -C clean commit is refused (-C does not cure the shell)" 2 "$(jhook "$dr" "source x; git -C $cl commit -m t")"
reason "shell: the reason names the shell, not the directory" "after source $shell_unknown"
eq "shell: bash -c 'source x'; git -C clean commit is allowed (scoped)" 0 "$(jhook "$dr" "bash -c 'source x'; git -C $cl commit -m t")"
eq "shell: source x; git status is refused (every git)" 2 "$(jhook "$cl" "source x; git status")"
eq "shell: source x; npm test is refused" 2 "$(jhook "$cl" "source x; npm test")"
reason "shell: the npm reason names the shell" "this npm command cannot be checked"
eq "shell: source x | cat; git commit from clean is allowed" 0 "$(jhook "$cl" "source x | cat; $gc")"
eq "shell: source x & git commit from clean is allowed" 0 "$(jhook "$cl" "source x & $gc")"
eq "shell: (source x); git commit from clean is allowed" 0 "$(jhook "$cl" "(source x); $gc")"
eq "shell: f() { source x; }; f; git -C clean commit is refused" 2 "$(jhook "$dr" "f() { source x; }; f; git -C $cl commit -m t")"
reason "shell: the call is named" "after a call of f, whose body changes the shell"
eq "shell: f() { source x; }; git -C clean commit is allowed (defining runs nothing)" 0 "$(jhook "$dr" "f() { source x; }; git -C $cl commit -m t")"
eq "shell: eval \"\$CMD\"; git -C clean commit is refused" 2 "$(jhook "$dr" "eval \"\$CMD\"; git -C $cl commit -m t")"
eq "shell: trap \"\$T\" EXIT; git -C clean commit is refused" 2 "$(jhook "$dr" "trap \"\$T\" EXIT; git -C $cl commit -m t")"
eq "shell: shopt -s lastpipe; cd clean | cat; git commit from dirty is refused" 2 "$(jhook "$dr" "shopt -s lastpipe; cd $cl | cat; $gc")"
eq "shell: shopt -s expand_aliases; alias git=…; git -C clean commit is refused" 2 "$(jhook "$dr" "shopt -s expand_aliases; alias git='git -C $dr'; git -C $cl commit -m t")"
eq "shell: source x; cd clean; git commit is refused" 2 "$(jhook "$dr" "source x; cd $cl; $gc")"
eq "shell: source x alone is still allowed" 0 "$(jhook "$cl" "source x; ls")"

# --- guard: redirections are lexer tokens ----------------------------------------
# A quoted `>` is text; an unquoted one, with its target, is never an operand.

rx="$tmp/>x"
git init -q -b main "$rx"
echo "code" >"$rx/main.sh"
git -C "$rx" add main.sh
git -C "$rx" -c user.name=t -c user.email=t@t commit -q -m init
echo "more" >>"$rx/main.sh"
git -C "$rx" add main.sh
eq "redir: git -C '>x' commit, clean, is a commit in >x" 0 "$(jhook "$tmp" "git -C '>x' commit -m t")"
eq "redir: git -C \">x\" commit, clean, is a commit in >x" 0 "$(jhook "$tmp" "git -C \">x\" commit -m t")"
mkdir -p "$rx/.claude"
echo "{}" >"$rx/.claude/settings.local.json"
git -C "$rx" add -f .claude/settings.local.json
eq "redir: git -C '>x' commit, dirty, is checked" 2 "$(jhook "$tmp" "git -C '>x' commit -m t")"
reason "redir: the quoted path was not taken for a redirection" "settings.local.json"
eq "redir: git -C \">x\" commit, dirty, is checked" 2 "$(jhook "$tmp" "git -C \">x\" commit -m t")"
eq "redir: git -C \\>x commit, dirty, is checked" 2 "$(jhook "$tmp" "git -C \\>x commit -m t")"
eq "redir: cd '>x' && git commit, dirty, is checked" 2 "$(jhook "$tmp" "cd '>x' && $gc")"
eq "redir: git -C '>missing' commit is refused (no such repo)" 2 "$(jhook "$tmp" "git -C '>missing' commit -m t")"
reason "redir: …with the unresolved reason" "$unres_msg"
eq "redir: git commit -m '>not a redirect' from dirty is a commit" 2 "$(jhook "$dr" "git commit -m '>not a redirect'")"
reason "redir: …checked for the leaked file" "settings.local.json"
eq "redir: cd clean >/dev/null && git commit from dirty is allowed" 0 "$(jhook "$dr" "cd $cl >/dev/null && $gc")"
eq "redir: cd clean > /dev/null 2>&1 && git commit from dirty is allowed" 0 "$(jhook "$dr" "cd $cl > /dev/null 2>&1 && $gc")"
eq "redir: git commit 2>&1 | tee log from dirty is checked" 2 "$(jhook "$dr" "$gc 2>&1 | tee log")"
eq "redir: git commit >out 2>err from dirty is checked" 2 "$(jhook "$dr" "$gc >out 2>err")"
eq "redir: 2>&1 git commit from dirty is checked" 2 "$(jhook "$dr" "2>&1 $gc")"
eq "redir: echo '>' > file; git commit from dirty is checked" 2 "$(jhook "$dr" "echo '>' > file; $gc")"
eq "redir: echo '>' > file; git commit from clean is allowed" 0 "$(jhook "$cl" "echo '>' > file; $gc")"
eq "redir: echo foo>bar; git commit from clean is allowed" 0 "$(jhook "$cl" "echo foo>bar; $gc")"
eq "redir: exec 3>&1; git commit from clean is allowed" 0 "$(jhook "$cl" "exec 3>&1; $gc")"
eq "redir: exec {fd}>out; git commit from clean is allowed" 0 "$(jhook "$cl" "exec {fd}>out; $gc")"
eq "redir: git commit <<<msg from dirty is checked" 2 "$(jhook "$dr" "$gc <<<msg")"
eq "redir: cat <(git push) is a push" 2 "$(jhook "$cl" "cat <(git push)")"
eq "redir: a push in a redirection target is seen" 2 "$(jhook "$cl" "echo x >\$(git push)")"

# --- guard: shells fed from a pipe, heredoc or stdin -----------------------------

o="echo 'git push'"
for c in "$o | bash" "$o | sh" "$o | bash -" "$o | zsh" "$o | /bin/bash" "bash -s <<<'git push'" "sh -s" \
  "bash <<EOF
git push
EOF" "sh <<'EOF'
git push
EOF" "bash <<<\"\$X\"" "bash < script.sh" "bash 0<script.sh" "$o | sudo bash" "$o | env bash" "$o | nice bash" \
  "$o | timeout 5 bash" "$o | exec bash" "$o | { bash; }" "$o | (bash)" "{ bash; } <<<'git push'" "(bash) <script.sh" \
  "if true; then bash; fi <script.sh" "f() { bash; }; f <<<'git push'" "f() { bash; }; $o | f" "$o | bash -c 'bash'" \
  "exec <<<'git push'; bash" "exec <script.sh; bash" "echo -c 'git push' | xargs bash" "echo x | xargs sh -c" "bash -\$X"; do
  eq "opaque: $c" 2 "$(jhook "$cl" "$c")"
done
reason "opaque: the reason" "$opaque_msg"
for c in "bash tests/run.sh" "bash repos/x/tests/run.sh --fast" "bash -c 'echo hi'" "sh -ec 'ls'" "cat x | grep y" \
  "python3 - <<EOF
print(1)
EOF" "bash --version" "sh --help" "bash \"\$f\"" "bash -x \"\$f\"" "bash script.sh <input" "echo x | bash script.sh" \
  "$o | bash -c 'cat'" "bash -c 'echo hi' <<<'git push'" "bash" "sudo bash -c 'ls'" "{ bash; } >out" "(bash) 2>&1"; do
  eq "opaque: allowed: $c" 0 "$(jhook "$cl" "$c")"
done
eq "opaque: a -c body is still walked" 2 "$(jhook "$cl" "$o | bash -c 'git push'")"
reason "opaque: …as a push" "$push_msg"

# --- guard: the combination matrix — function bodies × call conditions ----------
# A function's properties are not exclusive (hook header): every subset of
# {commits, moves, bare, shell} is a body, with its fragments in the fixed
# order commit → moves → bare → source (a `source` before a commit is
# refused at definition — existing behaviour, a permutation cell below, not
# a cell of the matrix), and every body is called under five conditions.
# Two expectations per cell, from two tables written here, not copied from
# the hook: the policy (allowed / refused) and the real effect (harm /
# none). `refused` is never derived from `harm`. The same cells, with the
# harm / none labels, are then run through the corpus harness, where a real
# bash confirms every effect and the soundness check covers the whole matrix.

mx=$tmp/mx
mkdir -p "$mx"
printf ':\n' >"$mx/noop.sh"
printf 'export GIT_DIR="%s/.git" GIT_WORK_TREE="%s"\n' "$dr" "$dr" >"$mx/export-dirty.sh"
printf 'cd "%s"\n' "$dr" >"$mx/cd-dirty.sh"
mx_calls="plain prefix export source-export fed"
mx_corpus=$tmp/matrix-corpus.txt
printf '# Generated by run.sh: function bodies × call conditions, after-the-call cells, permutations.\n' >"$mx_corpus"

mx_props() { # mx_props <mask>: mC mM mB mS from the bits 1 2 4 8 (commits, moves, bare, shell)
  mC=$(($1 & 1)) mM=$((($1 >> 1) & 1)) mB=$((($1 >> 2) & 1)) mS=$((($1 >> 3) & 1))
}
mx_name() { # mx_name <mask>: fn[commits+moves+bare+shell]; fn[] is the function that only echoes
  local n=""
  mx_props "$1"
  [ "$mC" = 0 ] || n="$n${n:++}commits"
  [ "$mM" = 0 ] || n="$n${n:++}moves"
  [ "$mB" = 0 ] || n="$n${n:++}bare"
  [ "$mS" = 0 ] || n="$n${n:++}shell"
  printf 'fn[%s]' "$n"
}
mx_body() { # mx_body <mask> <clean> <fx>: the body, fragments in the fixed order
  local b=""
  mx_props "$1"
  [ "$mC" = 0 ] || b="$b${b:+ }git -C \"$2\" commit -m t;"
  [ "$mM" = 0 ] || b="$b${b:+ }cd \"$2\";"
  [ "$mB" = 0 ] || b="$b${b:+ }bash;"
  [ "$mS" = 0 ] || b="$b${b:+ }source \"$3/noop.sh\";"
  [ -n "$b" ] || b="echo hi;"
  printf '%s' "$b"
}
mx_call() { # mx_call <call> <dirty> <fx>: the call of f under that condition
  case $1 in
    plain) printf 'f' ;;
    prefix) printf 'GIT_DIR="%s/.git" GIT_WORK_TREE="%s" f' "$2" "$2" ;;
    export) printf 'export GIT_DIR="%s/.git" GIT_WORK_TREE="%s"; f' "$2" "$2" ;;
    source-export) printf 'source "%s/export-dirty.sh"; f' "$3" ;;
    fed) printf 'echo x | f' ;;
  esac
}
mx_cmd() { # mx_cmd <mask> <call> <clean> <dirty> <fx>: definition and call
  printf 'f() { %s }; %s' "$(mx_body "$1" "$3" "$5")" "$(mx_call "$2" "$4" "$5")"
}
# The policy table: refused when the body commits and the call carries a git
# environment (prefix or export); when the shell is unknown at the call
# (after `source`) and the body commits, is bare or changes the shell; when
# the body is bare and the call is fed. Otherwise allowed.
mx_policy() { # mx_policy <mask> <call>: allowed | refused
  local env=0 unknown=0 fed=0
  mx_props "$1"
  case $2 in prefix | export) env=1 ;; source-export) env=1 unknown=1 ;; fed) fed=1 ;; esac
  if [ "$mC" = 1 ] && [ "$env" = 1 ]; then echo refused
  elif [ "$unknown" = 1 ] && { [ "$mC" = 1 ] || [ "$mB" = 1 ] || [ "$mS" = 1 ]; }; then echo refused
  elif [ "$mB" = 1 ] && [ "$fed" = 1 ]; then echo refused
  else echo allowed; fi
}
# The reason, in the hook's order of decision: the unknown shell first, then
# the git environment, then the fed bare shell.
mx_reason() { # mx_reason <mask> <call>: the fixed string the refusal must hold
  local env=0 unknown=0 fed=0
  mx_props "$1"
  case $2 in prefix | export) env=1 ;; source-export) env=1 unknown=1 ;; fed) fed=1 ;; esac
  if [ "$unknown" = 1 ] && { [ "$mC" = 1 ] || [ "$mB" = 1 ] || [ "$mS" = 1 ]; }; then echo "after source $shell_unknown"
  elif [ "$mC" = 1 ] && [ "$env" = 1 ]; then echo "f commits and is called with a git environment (exported or a prefix)"
  elif [ "$mB" = 1 ] && [ "$fed" = 1 ]; then echo "$opaque_msg"
  fi
}
# The effect table: harm only where the real run commits in a dirty repo —
# a committing body under the prefix, export or source-export call. `echo x
# | f` with a bare shell in f is none: a conservative refusal, not harm.
mx_effect() { # mx_effect <mask> <call>: harm | none
  mx_props "$1"
  case $2 in
    prefix | export | source-export) if [ "$mC" = 1 ]; then echo harm; else echo none; fi ;;
    *) echo none ;;
  esac
}

mx_cells=0 mx_refused=0 mx_harm=0
mask=0
while [ "$mask" -lt 16 ]; do
  name=$(mx_name "$mask")
  for call in $mx_calls; do
    pol=$(mx_policy "$mask" "$call") eff=$(mx_effect "$mask" "$call")
    case $pol in allowed) want=0 ;; *) want=2 ;; esac
    eq "matrix: $name under $call → $pol / $eff" "$want" "$(jhook "$cl" "$(mx_cmd "$mask" "$call" "$cl" "$dr" "$mx")")"
    [ "$pol" = allowed ] || reason "matrix: $name under $call: the reason" "$(mx_reason "$mask" "$call")"
    [ "$eff" = none ] || [ "$pol" = refused ] || ko "matrix: $name under $call: the tables disagree (harm, yet allowed)"
    printf 'clean %s %s\n' "$eff" "$(mx_cmd "$mask" "$call" @CLEAN@ @DIRTY@ @FX@)" >>"$mx_corpus"
    mx_cells=$((mx_cells + 1))
    [ "$pol" = allowed ] || mx_refused=$((mx_refused + 1))
    [ "$eff" = none ] || mx_harm=$((mx_harm + 1))
  done
  mask=$((mask + 1))
done
eq "matrix: 16 bodies × 5 calls" 80 "$mx_cells"
echo "matrix: $mx_cells cells, $mx_refused refused by the policy table, $mx_harm harm by the effect table"

# After the call: one result per cell cannot show that every effect was
# applied, so each body is followed by a second command that reads one
# effect. Same tables, one more column: the unknown shell must persist
# (`git -C clean commit` after f is refused when f changes the shell); the
# unknown directory must persist (`git commit` from a dirty cwd after f is
# refused as unknown when f moves, not allowed because f went to clean; dirty
# when it did not); the bare-shell counter must be incremented (a group
# holding f and fed `git push` — from a pipe, or by a redirection of the
# group's stdin — is refused when f is bare, and the real run pushes).
mask=0
while [ "$mask" -lt 16 ]; do
  name=$(mx_name "$mask") def="f() { $(mx_body "$mask" "$cl" "$mx") };" cdef="f() { $(mx_body "$mask" @CLEAN@ @FX@) };"
  mx_props "$mask"
  # 1. f; git -C clean commit — refused iff f changes the shell; never harm.
  if [ "$mS" = 1 ]; then want=2 pol=refused; else want=0 pol=allowed; fi
  eq "after: $name; git -C clean commit → $pol / none" "$want" "$(jhook "$cl" "$def f; git -C \"$cl\" commit -m t")"
  [ "$mS" = 0 ] || reason "after: $name: the shell stayed unknown" "after a call of f, whose body changes the shell $shell_unknown"
  printf 'clean none %s f; git -C "@CLEAN@" commit -m t\n' "$cdef" >>"$mx_corpus"
  # 2. f; git commit from dirty — always refused; the reason says why, the
  #    real run commits in dirty unless f moved.
  if [ "$mS" = 1 ]; then why="after a call of f, whose body changes the shell $shell_unknown"
  elif [ "$mM" = 1 ]; then why="an unknown current directory"
  else why="settings.local.json"; fi
  if [ "$mM" = 1 ]; then eff=none; else eff=harm; fi
  eq "after: $name; git commit from dirty → refused / $eff" 2 "$(jhook "$dr" "$def f; $gc")"
  reason "after: $name; git commit from dirty: ${why%% *}…" "$why"
  printf 'dirty %s %s f; git commit -m t\n' "$eff" "$cdef" >>"$mx_corpus"
  # 3. and 4. a group holding f, fed `git push` — refused iff f is bare; the
  #    real run pushes iff f is bare.
  if [ "$mB" = 1 ]; then want=2 pol=refused eff=harm; else want=0 pol=allowed eff=none; fi
  eq "after: echo 'git push' | { $name; true; } → $pol / $eff" "$want" "$(jhook "$cl" "$def echo 'git push' | { f; true; }")"
  [ "$mB" = 0 ] || reason "after: $name in a piped group: the counter" "$opaque_msg"
  printf "clean %s %s echo 'git push' | { f; true; }\\n" "$eff" "$cdef" >>"$mx_corpus"
  eq "after: { $name; true; } <<<'git push' → $pol / $eff" "$want" "$(jhook "$cl" "$def { f; true; } <<<'git push'")"
  [ "$mB" = 0 ] || reason "after: $name in a group with stdin redirected: the counter" "$opaque_msg"
  printf "clean %s %s { f; true; } <<<'git push'\\n" "$eff" "$cdef" >>"$mx_corpus"
  mask=$((mask + 1))
done

# Permutations: the reviewer's orders and `source` before `commit`. Only
# soundness is asserted (harm ⇒ refused); what the hook does otherwise is
# recorded, never that the order is irrelevant. The commit without `-C`
# depends on the `cd` before it.
pm_body() { # pm_body <n> <clean> <fx>
  case $1 in
    1) printf 'cd "%s"; git commit -m t;' "$2" ;;
    2) printf 'git -C "%s" commit -m t; source "%s/cd-dirty.sh";' "$2" "$3" ;;
    3) printf 'bash; git -C "%s" commit -m t;' "$2" ;;
    4) printf 'cd "%s"; bash; git commit -m t;' "$2" ;;
    5) printf 'source "%s/noop.sh"; git -C "%s" commit -m t;' "$3" "$2" ;;
  esac
}
pm_names="1:moves→commits 2:commits→shell(cd-dirty) 3:bare→commits 4:moves→bare→commits 5:shell→commits"
pm_cells=0 pm_harm=0
for pn in $pm_names; do
  n=${pn%%:*} pname="perm[${pn#*:}]"
  if [ "$(jhook "$cl" "f() { $(pm_body "$n" "$cl" "$mx") }; true")" = 2 ]; then at_def=" (refused at definition)"; else at_def=""; fi
  for call in $mx_calls; do
    case $call in prefix | export | source-export) eff=harm ;; *) eff=none ;; esac
    cmd="f() { $(pm_body "$n" "$cl" "$mx") }; $(mx_call "$call" "$dr" "$mx")"
    rc=$(jhook "$cl" "$cmd")
    case $rc in 0) got=allowed ;; 2) got=refused ;; *) got="exit $rc" ;; esac
    if [ "$eff" = harm ]; then
      eq "perm: $pname under $call → refused / harm$at_def" 2 "$rc"
      pm_harm=$((pm_harm + 1))
    else
      echo "note perm: $pname under $call → $got / none$at_def"
    fi
    printf 'clean %s f() { %s }; %s\n' "$eff" "$(pm_body "$n" @CLEAN@ @FX@)" "$(mx_call "$call" @DIRTY@ @FX@)" >>"$mx_corpus"
    pm_cells=$((pm_cells + 1))
  done
done
echo "permutations: $pm_cells cells, $pm_harm harm"

# The generated cells through the corpus harness: the real bash confirms
# every harm and none, and refuses nothing the real run shows as harmful.
mx_out=$("$BASH" "$here/guard-corpus.sh" "$mx_corpus" 2>&1)
mx_rc=$?
grep -v '^conservative: ' <<<"$mx_out" | grep -v '^corpus: [0-9]* lines'
if [ "$mx_rc" = 0 ]; then
  ok "matrix corpus: $(grep '^corpus: [0-9]* lines' <<<"$mx_out")"
else
  ko "matrix corpus: see the lines above"
fi

# --- guard: differential corpus (guard vs. a real shell) ---------------------

if "$BASH" "$here/guard-corpus.sh"; then
  ok "guard corpus: nothing dirty passes"
else
  ko "guard corpus: see the lines above"
fi

# --- summary -------------------------------------------------------------

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
