# shellcheck shell=bash
# Notification code shared by bin/chirat-watch and plugin/bin/chirat-prompt.
# Only sourced, never run: no shebang, not executable.
#
# Contract with the script that sources it:
#   - it defines the function `chirat_config <ws> <key> <default>`;
#   - it sets the variable `chirat_prompt` to the path of chirat-prompt;
#   - everything else read here is an environment variable with a default
#     (CHIRAT_NOTIFY, CHIRAT_NOTIFY_OPEN, CHIRAT_NOTIFY_ACTIVATE) or a function
#     argument (optional ones with a default).
# Safe under `set -u`; does not depend on `set -e` being off.

# Portable to GNU and BSD userland: GNU flags first, BSD as fallback (GNU fails
# on BSD flags; BSD flags do not fail on GNU).
file_mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

# status_file_for <ws> <stem> [min mtime]: the newest <status_dir>/*<stem>*.md
# (modified at or after min mtime), relative to <ws>; nothing when none.
# prompt-1 does not match prompt-16: a digit may not follow the stem. A review
# file (*.review.md, or the older *-review-<stem>.md) and a draft review
# (*.draft-review.md) are never a status file.
status_file_for() {
  local ws=$1 stem=$2 min=${3:-0} f name t best="" best_t=0 sd
  sd=$(chirat_config "$ws" status_dir docs/status)
  for f in "$ws/$sd"/*"$stem"*.md; do
    [ -f "$f" ] || continue
    name=${f##*/}
    case ${name#*"$stem"} in [0-9]*) continue ;; esac
    case $name in *.review.md | *-review-"$stem".md | *.draft-review.md) continue ;; esac
    t=$(file_mtime "$f") || continue
    [ "$t" -ge "$min" ] || continue
    if [ -z "$best" ] || [ "$t" -ge "$best_t" ]; then best=$f best_t=$t; fi
  done
  [ -n "$best" ] && printf '%s\n' "${best#"$ws"/}"
  return 0
}

# review_file_for <ws> <stem> [min mtime]: the newest review file of the
# prompt, <status_dir>/*-<stem>.review.md or the older *-review-<stem>.md
# (modified at or after min mtime), relative to <ws>; nothing when none
review_file_for() {
  local ws=$1 stem=$2 min=${3:-0} f t best="" best_t=0 sd
  sd=$(chirat_config "$ws" status_dir docs/status)
  for f in "$ws/$sd"/*-"$stem".review.md "$ws/$sd"/*-review-"$stem".md; do
    [ -f "$f" ] || continue
    t=$(file_mtime "$f") || continue
    [ "$t" -ge "$min" ] || continue
    if [ -z "$best" ] || [ "$t" -ge "$best_t" ]; then best=$f best_t=$t; fi
  done
  [ -n "$best" ] && printf '%s\n' "${best#"$ws"/}"
  return 0
}

# draft_review_file_for <ws> <stem> [min mtime]: the newest draft review of
# the prompt, <status_dir>/YYYY-MM-DD-<stem>.draft-review.md (modified at or
# after min mtime), relative to <ws>; nothing when none
draft_review_file_for() {
  local ws=$1 stem=$2 min=${3:-0} f t best="" best_t=0 sd
  sd=$(chirat_config "$ws" status_dir docs/status)
  for f in "$ws/$sd"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$stem".draft-review.md; do
    [ -f "$f" ] || continue
    t=$(file_mtime "$f") || continue
    [ "$t" -ge "$min" ] || continue
    if [ -z "$best" ] || [ "$t" -ge "$best_t" ]; then best=$f best_t=$t; fi
  done
  [ -n "$best" ] && printf '%s\n' "${best#"$ws"/}"
  return 0
}

# notify_level <ws>: the notify= key in effect, `all` or `end`; any other
# value counts as `all`.
notify_level() {
  case $(chirat_config "$1" notify all) in
    end) echo end ;;
    *) echo all ;;
  esac
}

# notify <ws> <stem> <status> <started epoch> <run> [<extra>]: desktop
# notification, best effort. <extra> is the model for `started`; the review
# model for a `done` run whose review starts now; with <status> `review` it is
# the verdict, and <started epoch> is the start of the review (its file is the
# "status file"). With <status> `draft-review` (chirat-prompt draft-review) it
# is the draft review's verdict, <started epoch> the start of that review and
# <run> its <stem>.<stamp> under .chirat/draft-reviews/; it has its own group
# (`chirat:<ws name>:draft`) and is sent with notify=all and notify=end alike.
# With notify=end only the last notification of a run is sent: no `started`,
# no `done` whose review starts now.
notify() {
  [ "${CHIRAT_NOTIFY:-1}" != 0 ] || return 0
  local ws=$1 stem=$2 st=$3 sf="" branch text title="chirat: $3" pd sd extra=${6:-} group
  if [ "$(notify_level "$ws")" = end ]; then
    case $st in
      started) return 0 ;;
      done) [ -z "$extra" ] || return 0 ;;
    esac
  fi
  pd=$(chirat_config "$ws" plans_dir docs/plans)
  sd=$(chirat_config "$ws" status_dir docs/status)
  case $st in
    started) ;; # no status file yet
    review) sf=$(review_file_for "$ws" "$stem" "${4:-0}") ;;
    draft-review) sf=$(draft_review_file_for "$ws" "$stem" "${4:-0}"); title="chirat: draft review" ;;
    *) sf=$(status_file_for "$ws" "$stem" "${4:-0}") ;;
  esac
  # shellcheck disable=SC2154 # chirat_prompt is set by the caller
  branch=$("$chirat_prompt" get "$ws/$pd/$stem.md" branch 2>/dev/null) || branch=""
  case $st in
    started) text="$stem started (${extra:--}) on ${branch:--}" ;;
    done)
      if [ -n "$extra" ]; then text="$stem done → review started ($extra), ${sf:-(no status file)}"
      else text="$stem done → review ${sf:-(no status file)}, merge ${branch:--}"; fi ;;
    review)
      if [ "$extra" = failed ]; then text="$stem review: failed → .chirat/runs/${5:-$stem.*}.review.err, merge ${branch:--}"
      else text="$stem review: $extra → ${sf:-(no review file)}, merge ${branch:--}"; fi ;;
    draft-review)
      if [ "$extra" = failed ]; then text="$stem draft review: failed → .chirat/draft-reviews/${5:-$stem.*}.err"
      else text="$stem draft review: $extra → ${sf:-(no review file)}"; fi ;;
    blocked) text="$stem needs a decision → question at the top of ${sf:-(no status file)}" ;;
    failed) text="$stem failed → ${sf:-(no status file)}, .chirat/runs/${5:-$stem.*}.err" ;;
    *) text="$stem $st → ${ws##*/}/$sd" ;;
  esac
  text=${text//\\/}
  text=${text//\"/}
  local ws_name=${ws##*/} cmd="" url q="'" open_file="" tn=0 errf="" rc=0 tnerr
  local activate=${CHIRAT_NOTIFY_ACTIVATE-com.anthropic.claudefordesktop}
  command -v terminal-notifier >/dev/null 2>&1 && tn=1
  group="chirat:$ws_name"
  if [ -n "${5:-}" ]; then
    case $st in
      draft-review) errf="$ws/.chirat/draft-reviews/$5.err" ;;
      *) errf="$ws/.chirat/runs/$5.err" ;;
    esac
  fi
  [ "$st" != draft-review ] || group="chirat:$ws_name:draft"
  if [ "${CHIRAT_NOTIFY_OPEN:-0}" = 1 ] && [ -n "$sf" ]; then
    case $st in done | blocked | failed | review | draft-review) open_file="$ws/$sf" ;; esac
  fi
  url=$(chirat_config "$ws" notify_open "")
  case $url in
    *"$q"*) echo "chirat: warning: notify_open contains a quote, ignored" >&2; url="" ;;
  esac
  if [ "$tn" = 1 ]; then
    if [ -n "$open_file" ]; then
      case $open_file in
        *"$q"*) echo "chirat: warning: notify: $open_file contains a quote, click will not open it" >&2 ;;
        *) cmd="open '$open_file'" ;;
      esac
    fi
    local args=(-title "$title" -subtitle "$ws_name" -message "$text" -group "$group")
    if [ -n "$cmd" ]; then
      [ -z "$url" ] || cmd="$cmd; open '$url'"
      args+=(-execute "$cmd")
    elif [ -n "$url" ]; then args+=(-open "$url")
    elif [ -n "$activate" ]; then args+=(-activate "$activate"); fi
    tnerr=$(terminal-notifier "${args[@]}" 2>&1 >/dev/null) || rc=$?
    if [ -n "$errf" ] && { [ -n "$tnerr" ] || [ "$rc" != 0 ]; }; then
      {
        [ -z "$tnerr" ] || printf 'notify: terminal-notifier said:\n%s\n' "$tnerr"
        [ "$rc" = 0 ] || printf 'notify: terminal-notifier exit %s\n' "$rc"
      } >>"$errf" 2>/dev/null || true
    fi
  else
    if command -v osascript >/dev/null 2>&1; then
      osascript -e "display notification \"$text\" with title \"$title\" subtitle \"$ws_name\"" >/dev/null 2>&1 || true
    fi
    [ -z "$open_file" ] || open "$open_file" >/dev/null 2>&1 || true
  fi
}
