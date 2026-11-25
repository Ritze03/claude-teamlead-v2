#!/usr/bin/env bash
# Retire a finished plan: datestamp it into plan/done/, clear the pointer, stop
# the watcher. Never deletes — a plan is the record of why the work looks like it
# does, and that outlives the work.
#
#   plan-archive.sh <plan-file> [--project DIR] [--abandon]
#
# Refuses a plan with unticked 'Done when' boxes: "confirm before retiring" is the
# whole point, and a rule that lives only in the skill text erodes. --abandon is the
# way out for a plan that was dropped rather than finished, and says so in the name.
# --abandon also runs `board.py forget` to close out any workers still outstanding.
# Both restamp the plan's board rows with the archived file's name (board.py restamp, GH#33).
set -uo pipefail
plan="${1:-}"; shift || true
proj="$PWD"; abandon=""
while [ $# -gt 0 ]; do case "$1" in
  --project) proj="$2"; shift 2 ;;
  --abandon) abandon=1; shift ;;
  *) shift ;;
esac; done
[ -f "$plan" ] || { echo "plan-archive: no such plan: $plan" >&2; exit 1; }

# Resolve a worktree to the main checkout, same rule as everything else.
if c=$(git -C "$proj" rev-parse --git-common-dir 2>/dev/null); then
  case "$c" in /*) ;; *) c="$proj/$c" ;; esac
  r=$(cd "$(dirname "$c")" 2>/dev/null && pwd) && proj="$r"
fi
state="$proj/.claude/teamlead/.state"
dest="$proj/.claude/teamlead/plan/done"
mkdir -p "$dest"

# An abandoned plan usually has workers still out, and a killed worker never
# reports back — this is the one place the cancel step belongs. `forget` with
# no id closes out every outstanding worker; it only appends `cancel` events
# to the ledger, never edits history, so it is safe even when nothing is
# outstanding.
if [ -n "$abandon" ]; then
  fout=$(python3 "$(dirname "$0")/board.py" forget --project "$proj" 2>&1) \
    || echo "plan-archive: board.py forget failed (continuing with archive)" >&2
  printf '%s\n' "$fout"
fi

# A finished plan has every box ticked. Unticked ones mean the confirmation step
# never happened — which is exactly when a plan gets quietly filed away and the
# leftover work is lost.
if [ -z "$abandon" ]; then
  dw=$(awk '/^## Done when/{o=1;next} /^## /{o=0} o' "$plan")
  open=$(printf '%s' "$dw" | grep -cE '^[[:space:]]*-[[:space:]]*\[[[:space:]]\]') || open=0
  done_=$(printf '%s' "$dw" | grep -cE '^[[:space:]]*-[[:space:]]*\[[^[:space:]]\]') || done_=0
  if [ "$open" -gt 0 ]; then
    echo "plan-archive: $open of $((open+done_)) 'Done when' item(s) are still unticked." >&2
    printf '%s' "$dw" | grep -E '^[[:space:]]*-[[:space:]]*\[[[:space:]]\]' >&2
    echo "Confirm them first, or pass --abandon if this plan was dropped." >&2
    exit 1
  fi
  if [ "$done_" -eq 0 ]; then
    echo "plan-archive: no 'Done when' criteria — this plan was never confirmed finished." >&2
    echo "Add what must be true and verify it, or pass --abandon." >&2
    exit 1
  fi
fi

base=$(basename "$plan" .md)
[ -n "$abandon" ] && base="abandoned-$base"
out="$dest/$(date +%Y-%m-%d)-$base.md"
n=1; while [ -e "$out" ]; do n=$((n+1)); out="$dest/$(date +%Y-%m-%d)-$base-$n.md"; done

# Is this the ACTIVE plan? Decided here, before the file moves (a pointer that holds a symlink
# no longer resolves to the plan afterwards). The shared live state below (pointer, watcher,
# marks, phase-accepted) belongs to the active plan: archiving some other plan leaves it alone,
# unless there is no valid pointer at all (missing, empty or dangling), where today's cleanup stands.
planabs=$(realpath "$plan" 2>/dev/null || printf '%s' "$plan")
apv=$(cat "$state/active-plan" 2>/dev/null)
is_active=no; own_state=""
if [ -n "$apv" ] && [ -e "$apv" ]; then
  [ "$(realpath "$apv" 2>/dev/null)" = "$planabs" ] && is_active=yes
else
  own_state=1                       # no valid pointer: nothing live to protect
fi
[ "$is_active" = yes ] && own_state=1

# Stop the watcher before moving the file out from under it.
pidf="$state/plan-watch.pid"
if [ -n "$own_state" ] && [ -f "$pidf" ]; then
  wp=$(cat "$pidf" 2>/dev/null); [ -n "$wp" ] && kill "$wp" 2>/dev/null
  rm -f "$pidf"
fi

mv "$plan" "$out"
# GH#33: the plan's board rows take the archived file's name, so a later plan with the same file
# name does not inherit them (its step ids start at I1 again). Must run before active-plan is
# removed below: the rows that counted for the active plan are told apart by it. No board, or a
# restamp that fails: warn and carry on, archiving never depends on it.
if [ -f "$state/board.json" ]; then
  python3 "$(dirname "$0")/board.py" restamp --project "$proj" --file "$planabs" --active "$is_active" --to "$(basename "$out")" >/dev/null 2>&1 \
    || echo "plan-archive: board.py restamp failed — the plan's board rows keep the old plan name (continuing with archive)" >&2
fi
[ -n "$own_state" ] && rm -f "$state/active-plan" "$state/plan-watch" "$state/plan-touched" \
      "$state/plan-offer-pending" "$state/phase-accepted" 2>/dev/null
rm -f "$state/snap/$(basename "$plan")" 2>/dev/null

printf 'archived: %s\n' "$out"
