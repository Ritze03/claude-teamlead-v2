#!/usr/bin/env bash
# Ledger writer. The model never writes events.log — this does.
#
# PreToolUse(Agent) records the dispatch (it is the only event carrying the task
# description; SubagentStart has agent_id but no prompt).
# SubagentStop records the return, with the worker's own summary — or a pause
# when the worker is only idling on its own background job (T65).
set -uo pipefail
source "${CLAUDE_PLUGIN_ROOT:-$(dirname "$0")/..}/hooks/lib.sh"
# tl_init's active-flag exit needs the event name first (F16), which needs $IN —
# so read it unconditionally here and re-check the flag ourselves below, once we
# know which event this is.
TL_NO_ACTIVE_CHECK=1 tl_init

# D12: hook logic lives in board.py subcommands; record.sh only parses JSON and
# calls them. Same plugin-root fallback restore.sh uses to locate board.py.
BOARD="${CLAUDE_PLUGIN_ROOT:-$(dirname "$0")/..}/scripts/board.py"

# D1: a board.py refusal (bad id, blocked-by gate, …) must be visible to the
# lead, never swallowed — but it must not fail the hook itself, or a dispatch
# or a return would be blocked by a board disagreement. So: run it, keep only
# stderr (idiom: `2>&1 >/dev/null` inside the substitution), and on a non-zero
# exit print it to the hook's own stderr plus one ledger line. $2 (board id)
# may be empty for the non-PostToolUse callers below — that is fine, the
# warn line just carries board= empty.
tl_board_call() {
  local aid="$1" bid="$2" err rc
  shift 2
  err=$(python3 "$BOARD" "$@" --project "$TL_PROJECT" 2>&1 >/dev/null)
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "[teamlead] board: $err" >&2
    tl_event "warn      board-refused  id=$aid  board=$bid  msg=$(printf '%s' "$err" | tr '\n' ' ' | cut -c1-100)"
  elif [ -n "$err" ]; then
    # GH#32: a warning on exit 0 (a heavy row resumed next to another one: the agent was already
    # running, so it could not be refused). mode.sh prints this file once, at the lead's next prompt.
    tl_event "warn      board-notice  id=$aid  board=$bid  msg=$(printf '%s' "$err" | tr '\n' ' ' | cut -c1-100)"
    printf '[teamlead] board: %s\n' "$err" >> "$TL_STATE/plugin-bug-note" || true
  fi
}

# GH#32: one heavy row runs at a time. The PreToolUse hooks ask board.py (exit 3 = refuse, the
# message on stdout); any other outcome (no board, not a heavy row, a crash) lets the call through.
# Prints the deny JSON and returns 0 when refused. $@ = heavy-check arguments.
tl_heavy_deny() {
  local msg rc
  msg=$(python3 "$BOARD" heavy-check "$@" --claim --project "$TL_PROJECT" 2>&1); rc=$?
  if [ "$rc" -ne 3 ]; then
    [ "$rc" -eq 0 ] || tl_event "warn      heavy-check-failed  rc=$rc  msg=$(printf '%s' "$msg" | tr '\n' ' ' | cut -c1-100)"
    return 1
  fi
  [ -n "$msg" ] || return 1
  tl_event "warn      heavy-refused  msg=$(printf '%s' "$msg" | tr '\n' ' ' | cut -c1-100)"
  jq -n --arg r "teamlead: $msg" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}' || return 1
}

# Stale-base guard. Claude Code's default worktree.baseRef is "fresh": a worker's worktree
# branches from origin/HEAD and ignores local commits not yet pushed, so it can start on stale
# code. A plugin cannot ship the "head" setting and a WorktreeCreate hook would replace the
# worktree naming and cleanup, so tell the worker instead. If the lead's checkout (HEAD of
# $TL_PROJECT, whichever branch that is) has commits origin/HEAD lacks, print SubagentStart
# additionalContext carrying the sha and the fast-forward command. No remote, no origin/HEAD,
# nothing ahead, or any git error: print nothing. Never fails the hook. Prints the TEXT only:
# the SubagentStart case builds the one JSON (GH#32: the standing constraints share it).
tl_stale_base_note() {
  local head msg
  sbgit() { git -C "$TL_PROJECT" "$@" 2>/dev/null; }
  head=$(sbgit rev-parse --verify --quiet 'HEAD^{commit}') || return 0
  [ -n "$head" ] || return 0
  sbgit rev-parse --verify --quiet 'refs/remotes/origin/HEAD^{commit}' >/dev/null || return 0
  sbgit merge-base --is-ancestor "$head" refs/remotes/origin/HEAD && return 0
  msg="The lead's checkout has commits origin lacks, so a fresh worktree may start on a stale base. Before anything else run: git merge-base --is-ancestor $head HEAD || git merge --ff-only $head
If that cannot fast-forward in a fresh worktree (no commits of its own yet), stop and report it to the lead instead of working. A worker that already has its own commits on its branch skips the command and carries on: the lead checks behind-main when it returns."
  printf '%s' "$msg"
}

# T65: is this SubagentStop a pause rather than the worker's final return?
# Final = its last tool call is SubagentHandback, the harness tool a worker
# delivers its report with. Only judged when the harness offers that tool (its
# reminder or tool definition is in the transcript); no transcript, unreadable,
# or an older harness without SubagentHandback → final (exit 1), as before.
# $1 is agent_transcript_path — the worker's own; transcript_path is the lead's.
tl_worker_paused() {
  [ -n "$1" ] && [ -r "$1" ] || return 1
  python3 - "$1" <<'PY'
import json, re, sys
offered, last = False, None
try:
    for line in open(sys.argv[1], errors="replace"):
        if "delivered through SubagentHandback" in line or re.search(r'"name":\s*"SubagentHandback"', line):
            offered = True
        try:
            o = json.loads(line)
        except ValueError:
            continue
        if isinstance(o, dict) and o.get("type") == "assistant":
            for b in (o.get("message") or {}).get("content") or []:
                if isinstance(b, dict) and b.get("type") == "tool_use":
                    last = b.get("name")
except Exception:
    sys.exit(1)     # anything unparseable reads as final — the old behaviour
sys.exit(0 if offered and last != "SubagentHandback" else 1)
PY
}

# GH#26: was the worker's LAST SubagentHandback refused by the harness (tool_result
# is_error, e.g. "Only the auto-mode classifier can allow SubagentHandback")? Then the
# lead never got the report. Exit 0 and print that call's input.message (the fallback
# report text) when so; exit 1 otherwise (delivered, no hand-back call, unreadable).
#   $1 = agent_transcript_path
tl_handback_refused() {
  [ -n "$1" ] && [ -r "$1" ] || return 1
  python3 - "$1" <<'PY'
import json, sys
last, err = None, {}
try:
    for line in open(sys.argv[1], errors="replace"):
        try:
            o = json.loads(line)
        except ValueError:
            continue
        blocks = (o.get("message") or {}).get("content") if isinstance(o, dict) else None
        for b in blocks if isinstance(blocks, list) else []:
            if not isinstance(b, dict):
                continue
            if b.get("type") == "tool_use" and b.get("name") == "SubagentHandback":
                last = b
            elif b.get("type") == "tool_result":
                err[b.get("tool_use_id")] = b.get("is_error") is True
except Exception:
    sys.exit(1)
if last is None or not err.get(last.get("id")):
    sys.exit(1)
m = (last.get("input") or {}).get("message")
sys.stdout.write(m if isinstance(m, str) else "")
PY
}

# T76: background Bash tasks the worker launched and never closed. Parses the
# worker's own transcript (same file tl_worker_paused reads): every
# "Command running in background with ID: X. Output is being written to: P" is a
# launch; X is closed again by a terminal <task-notification> (completed|failed|
# killed), by its own TaskStop ("Successfully stopped task: X" / "Task X is not
# running"), or — kept on purpose, reap only — by being named in its final report
# (TL_MSG = last_assistant_message, plus the SubagentHandback input), which is
# how a worker is told to flag a job it was asked to leave running.
#   $1 = list | reap   $2 = agent_transcript_path
# list: prints the open ids, comma-separated. reap: also signals the processes
# holding each open task's .output as stdout/stderr (the task shell, plus anything
# it spawned that inherited it) and their descendants, then prints "<ids> <npids>".
# Monitors are NOT covered: a Monitor's stdout is a pipe to the harness, not its
# .output file, and the transcript records no pid or path for it, so there is
# nothing reliable to match (they self-expire at their timeout).
# Never signals this hook or its ancestors, nor another uid's processes. Any
# parse error prints nothing and kills nothing.
tl_worker_open() {
  [ -n "$2" ] && [ -r "$2" ] || return 0
  python3 - "$1" "$2" <<'PY'
import json, os, re, signal, sys, time
mode, tp = sys.argv[1], sys.argv[2]
try:
    launched, closed, handback = {}, set(), []
    launch = re.compile(r"Command running in background with ID: (\w+)\. Output is being written to: (/\S+?\.output)")
    notif = re.compile(r"<task-id>(\w+)</task-id>(?:(?!<task-id>).){0,800}?<status>(completed|failed|killed)</status>", re.S)
    for line in open(tp, errors="replace"):
        for m in notif.finditer(line):
            closed.add(m.group(1))
        try:
            o = json.loads(line)
        except ValueError:
            continue
        if not isinstance(o, dict):
            continue
        blocks = (o.get("message") or {}).get("content")
        if not isinstance(blocks, list):
            continue
        for b in blocks:
            if not isinstance(b, dict):
                continue
            if o.get("type") == "assistant" and b.get("type") == "tool_use" and b.get("name") == "SubagentHandback":
                handback.append(json.dumps(b.get("input")))
            if o.get("type") == "user" and b.get("type") == "tool_result":
                c = b.get("content")
                t = c if isinstance(c, str) else " ".join(x.get("text", "") for x in c or [] if isinstance(x, dict))
                for m in launch.finditer(t):
                    launched[m.group(1)] = m.group(2)
                for m in re.finditer(r"Successfully stopped task: (\w+)|Task (\w+) is not running", t):
                    closed.add(m.group(1) or m.group(2))
    report = os.environ.get("TL_MSG", "") + " " + " ".join(handback)
    if mode == "reap":     # a pause lists every open id; only a return honours "named = keep"
        closed |= {i for i in launched if re.search(r"(?<!\w)" + re.escape(i) + r"(?!\w)", report)}
    ids = [i for i in launched if i not in closed]
except Exception:
    sys.exit(0)
if not ids:
    sys.exit(0)
if mode != "reap":
    print(",".join(ids)); sys.exit(0)
try:
    want = {launched[i] for i in ids}
    uid, ppid, hit = os.getuid(), {}, set()
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        pid = int(d)
        try:
            if os.stat(f"/proc/{pid}").st_uid != uid:
                continue
            ppid[pid] = int(open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            continue
        for fd in (1, 2):
            try:
                if os.readlink(f"/proc/{pid}/fd/{fd}") in want:
                    hit.add(pid)
            except OSError:
                pass
    keep, pid = set(), os.getpid()      # this process and every ancestor (incl. claude)
    while pid > 1 and pid not in keep:
        keep.add(pid)
        try:
            pid = int(open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            break
    todo, grew = set(hit), True
    while grew:                          # descendants of the matches
        grew = False
        for p, pp in ppid.items():
            if pp in todo and p not in todo:
                todo.add(p); grew = True
    todo -= keep
    def alive(p):
        try:
            return open(f"/proc/{p}/stat").read().rsplit(")", 1)[1].split()[0] != "Z"
        except (OSError, IndexError):
            return False
    def send(ps, sig):
        for p in ps:
            try:
                os.kill(p, sig)
            except OSError:
                pass
    send(todo, signal.SIGTERM)
    end = time.time() + 0.8
    while time.time() < end and any(alive(p) for p in todo):
        time.sleep(0.05)
    send([p for p in todo if alive(p)], signal.SIGKILL)
    print(",".join(ids), len(todo))
except Exception:
    sys.exit(0)
PY
}

ev=$(tl_json .hook_event_name)

if [ ! -f "$TL_STATE/active" ]; then
  # F16: a worker can finish after teamlead was deactivated mid-run. Its
  # SubagentStop still needs recording, or it stays "outstanding" in the ledger
  # forever until `forget`. Every other event stays gated on the flag as before.
  aid=$(tl_json .agent_id)
  # Ledger lines are two-space-separated key=value tokens, so id=$aid must be
  # anchored to the whole token (followed by two spaces or end-of-line) —
  # otherwise id=w1 substring-matches id=w10.
  if [ "$ev" = "SubagentStop" ] && [ -n "$aid" ] \
     && { grep -qE "  start .*  id=$aid(  |$)" "$TL_EVENTS" 2>/dev/null \
          || grep -qE "  resume .*  id=$aid(  |$)" "$TL_EVENTS" 2>/dev/null; } \
     && ! grep -qE "  return .*  id=$aid(  |$)" "$TL_EVENTS" 2>/dev/null; then
    :   # outstanding for this worker — fall through and record the stop below
  else
    exit 0
  fi
fi

[ "$ev" = "PreToolUse" ] && [ "$(tl_json .tool_name)" = "SendMessage" ] && ev=PreToolUse_SendMessage

case "$ev" in
  PreToolUse)
    [ "$(tl_json .tool_name)" = "Agent" ] || exit 0
    at=$(tl_json .tool_input.subagent_type)
    # Only our own workers. The harness runs internal agents with an empty
    # agent_type, and counting those would corrupt every reconcile check.
    # Installed as a plugin the type is NAMESPACED ("teamlead:tl-sonnet-low"),
    # so a bare tl-* test silently matches nothing and the ledger stays empty.
    # GH#21: any other type is ours too when the brief carries `board: N` (the explicit
    # opt-in); without that line it stays untouched. See lib.sh "tracked workers".
    case "$at" in
      tl-*|*:tl-*) ;;
      *) [ -n "$(tl_brief_board "$(tl_json .tool_input.prompt)")" ] || exit 0; nontl=1 ;;
    esac
    # Second Go not yet answered: no plan-step worker until the user says "here" or runs
    # `/teamlead plan continue` (mode.sh lifts the mark). A scout/QC brief has no plan: row.
    if [ -f "$TL_STATE/plan-offer-pending" ] && [ -f "$TL_STATE/active-plan" ]; then
      bid=$(tl_brief_board "$(tl_json .tool_input.prompt)")
      if [ -n "$bid" ] && jq -e --argjson id "$bid" '[.tasks[]? | select(.id == $id and ((.plan // "") != ""))] | length > 0' \
           "$TL_STATE/board.json" >/dev/null 2>&1; then
        jq -n --arg r "teamlead: the second Go is not answered yet, so no plan-step worker may start. Print this byte-exact, on its own paragraph, then STOP and dispatch nothing until the user says \"here\" or a fresh session runs /teamlead plan continue:

To build this on a fresh context: \`/clear\`, then \`/teamlead plan continue\`.
Or say \"here\" to continue in this session." \
          '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
        exit 0
      fi
    fi
    # GH#32: a heavy row does not start while another heavy row runs (or was dispatched a moment ago).
    bid=$(tl_brief_board "$(tl_json .tool_input.prompt)")
    if [ -n "$bid" ] && tl_heavy_deny --board "$bid"; then exit 0; fi
    [ -n "${nontl:-}" ] && tl_track_pend "$at"
    desc=$(tl_json .tool_input.description | tr '\n' ' ' | cut -c1-100)
    tl_event "dispatch  agent=$at  prompt=$(tl_json .prompt_id)  desc=$desc"
    ;;
  # D3: the Agent tool's response carries the brief, the worker id AND
  # tool_input.isolation in one payload — the deterministic pairing PreToolUse
  # alone cannot give (it fires before the id exists).
  PostToolUse)
    [ "$(tl_json .tool_name)" = "Agent" ] || exit 0
    at=$(tl_json .tool_input.subagent_type)
    # GH#21: a non-tl type is tracked only when the brief carries `board: N` (checked first).
    bid=$(tl_brief_board "$(tl_json .tool_input.prompt)")
    case "$at" in tl-*|*:tl-*) ;; *) [ -n "$bid" ] || exit 0 ;; esac
    # tool_response is normally the object {status, agentId, description, prompt}
    # (verified in this project's own transcript). Fall back to hunting an
    # "agentId: X" substring in its text form for any other shape.
    aid=$(tl_json .tool_response.agentId)
    [ -n "$aid" ] || aid=$(tl_json .tool_response | grep -oE 'agentId: [A-Za-z0-9_-]+' | head -1 | awk '{print $2}')
    if [ -z "$aid" ]; then
      # .tool_response may itself be wrapped in an object ({content: …} or
      # {content:[{text: …}]}) instead of a plain string — check its shape
      # once and look inside for the id text.
      case "$(tl_json '.tool_response | type')" in
        object)
          txt=$(tl_json .tool_response.content)
          [ -n "$txt" ] || txt=$(tl_json '.tool_response.content[0].text')
          aid=$(printf '%s' "$txt" | grep -oE 'agentId: [A-Za-z0-9_-]+' | head -1 | awk '{print $2}')
          ;;
      esac
    fi
    if [ -z "$aid" ]; then
      tl_event "warn      no-agent-id  desc=$(tl_json .tool_input.description | tr '\n' ' ' | cut -c1-100)"
      exit 0
    fi
    # The board-row marker is a line of its own, anywhere in the brief. No
    # marker → no board call: a scout, a QC pass, or any brief not tied to a row.
    [ -n "$bid" ] || exit 0
    # GH#21: pair the id with the brief exactly. SubagentStart may have claimed the pending
    # entry already (tracked); if not, consume it here so it cannot mark a later sibling.
    tl_worker_tracked "$at" "$aid" || { tl_track_claim "$at" "$aid" || tl_track_add "$aid"; }
    br=""
    [ "$(tl_json .tool_input.isolation)" = "worktree" ] && br="worktree-agent-$aid"
    tl_board_call "$aid" "$bid" worker-start --id "$aid" --board "$bid" ${br:+--branch "$br"}
    ;;
  # A resumed worker never fires PreToolUse(Agent), so the retry ladder — which
  # works by resuming the SAME worker for its one correction — was invisible to the
  # ledger. outstanding read 0 while a worker was genuinely running, exactly when
  # tracking matters most. The lead diagnosed this itself: "the gate's worker count
  # doesn't track resumed agents".
  PreToolUse_SendMessage)
    to=$(tl_json .tool_input.to)
    [ -n "$to" ] || exit 0
    # Only count it if that id is one of ours, i.e. it appears in our own ledger.
    grep -q "id=$to" "$TL_EVENTS" 2>/dev/null || exit 0
    # GH#32: waking the worker of a returned heavy row starts that row again.
    if tl_heavy_deny --worker "$to"; then exit 0; fi
    sm=$(tl_json .tool_input.summary | tr '\n' ' ' | cut -c1-100)
    # D1: tag with the hook's session_id where present, appended last so
    # board.py's `id=`/`agent=` field parsing is unaffected.
    sfx=""; sid=$(tl_json .session_id); [ -n "$sid" ] && sfx="  session=$sid"
    tl_event "resume    id=$to  summary=$sm$sfx"
    # D12: whether a SendMessage resume also fires SubagentStart is unverified;
    # both calls are no-ops when nothing matches, so wire both — cheap cover
    # for whichever the harness actually fires.
    tl_board_call "$to" "" worker-start --id "$to"
    ;;
  SubagentStart)
    at=$(tl_json .agent_type)
    # GH#21: tl-* always; any other type only when its dispatch carried `board: N`
    # (claimed from the pending entry PreToolUse left, or already recorded by PostToolUse).
    tl_worker_tracked "$at" "$(tl_json .agent_id)" || tl_track_claim "$at" "$(tl_json .agent_id)" || exit 0
    sfx=""; sid=$(tl_json .session_id); [ -n "$sid" ] && sfx="  session=$sid"
    tl_event "start     agent=$at  id=$(tl_json .agent_id)$sfx"
    # Workers keep scratch in <worktree>/.tl-scratch/ — keep it out of git for every
    # linked worktree (one line in the common dir's info/exclude; idempotent, silent).
    tl_ensure_scratch_exclude
    # D12: the resume path — a fresh dispatch's row is already 'running' (or
    # has no worker yet) via PostToolUse, so this is a harmless no-op then.
    tl_board_call "$(tl_json .agent_id)" "" worker-start --id "$(tl_json .agent_id)"
    # Last, and the only stdout this event prints: everything above is silent (board.py's
    # stdout is discarded in tl_board_call), so the JSON stays the whole of stdout. One
    # additionalContext carries both notes (GH#32); either may be absent.
    ctx=$(tl_stale_base_note || true)
    cn=$(tl_constraints_text "$TL_DIR")
    [ -n "$cn" ] && ctx="${ctx:+$ctx

}Standing constraints from the user for this whole run (the lead's .claude/teamlead/constraints.md). They apply to you too, whatever your brief says:
$cn"
    [ -n "$ctx" ] && { jq -n --arg c "$ctx" '{hookSpecificOutput:{hookEventName:"SubagentStart",additionalContext:$c}}' || true; }
    ;;
  SubagentStop)
    at=$(tl_json .agent_type)
    tl_worker_tracked "$at" "$(tl_json .agent_id)" || exit 0
    # T65: a worker idling on its own run_in_background job fires SubagentStop
    # too — that is a pause, not a return. The transcript is written async (hooks
    # docs), so a pause verdict is re-read once before it sticks.
    tp=$(tl_json .agent_transcript_path)
    if tl_worker_paused "$tp" && { sleep 1; tl_worker_paused "$tp"; }; then
      # T76: name the background tasks it is idling on (nothing is killed here).
      open=$(tl_worker_open list "$tp")
      tl_event "pause     agent=$at  id=$(tl_json .agent_id)${open:+  open=$open}"
      exit 0
    fi
    msg=$(tl_json .last_assistant_message | tr '\n' ' ' | cut -c1-200)
    # GH#26: a refused hand-back never reached the lead. Keep the report where the lead can
    # read it (.state/reports/<agent-id>.md: the worker's final plain-text message, else the
    # refused call's own message) and mark the event; board.py/gate.sh/state.sh key off that
    # file. A delivered hand-back clears a stale file from an earlier refusal of this id.
    aid=$(tl_json .agent_id | tr -cd 'A-Za-z0-9_-')
    hb=""
    if refmsg=$(tl_handback_refused "$tp"); then
      hb="handback=refused  "
      rep=$(tl_json .last_assistant_message)
      [ -n "${rep//[[:space:]]/}" ] || rep="$refmsg"
      if [ -n "$aid" ] && mkdir -p "$TL_STATE/reports"; then
        printf '%s\n' "$rep" > "$TL_STATE/reports/$aid.md" || true
      fi
    elif [ -n "$aid" ]; then
      rm -f "$TL_STATE/reports/$aid.md"
    fi
    tl_event "return    agent=$at  id=$(tl_json .agent_id)  ${hb}msg=$msg"
    tl_board_call "$(tl_json .agent_id)" "" worker-stop --id "$(tl_json .agent_id)"
    # T76: a real return — stop the background tasks it launched and left open.
    # Inline, and after the recording above so a failure here can never lose it:
    # one python pass over /proc plus a <=0.8s TERM->KILL wait fits the 5s budget
    # even after the pause recheck's 1s, so no detaching is needed.
    reaped=$(TL_MSG=$(tl_json .last_assistant_message) tl_worker_open reap "$tp") || reaped=""
    set -- $reaped
    [ "${2:-0}" -gt 0 ] && tl_event "reap      agent=$at  id=$(tl_json .agent_id)  tasks=$1  pids=$2"
    # A report opening with the 🐞 PLUGIN BUG marker must reach the lead. SubagentStop's
    # additionalContext lands in the finished worker's own turn, not the lead's, so leave
    # a note that mode.sh (UserPromptSubmit — where a worker's result arrives) prints
    # once and deletes. Any miss is a silent no-op.
    bug=$({ tl_json .last_assistant_message
            [ -r "$tp" ] && tail -n 20 "$tp" | jq -rR 'fromjson? | select(.type=="assistant") | .message.content[]? | select(.name=="SubagentHandback") | .input.message // empty'
            true   # pipefail: an unreadable transcript must not void a match in the message
          } | grep -m1 -o '🐞 PLUGIN BUG:.*' | cut -c1-200) || bug=""
    [ -n "$bug" ] && printf '[teamlead] Worker reported a plugin bug (%s). Relay it to the user at the top of your reply as the single-cell 🐞 table and offer an anonymized GitHub issue.\n' "$bug" >> "$TL_STATE/plugin-bug-note"
    # Same channel for a blocked worker's SCOPE REQUEST hand-back (a line of its own,
    # so a report that merely mentions the words does not match). A mid-task
    # SendMessage request needs no hook: it reaches the lead directly.
    scope=$({ tl_json .last_assistant_message
              [ -r "$tp" ] && tail -n 20 "$tp" | jq -rR 'fromjson? | select(.type=="assistant") | .message.content[]? | select(.name=="SubagentHandback") | .input.message // empty'
              true
            } | grep -m1 -o '^SCOPE REQUEST:.*' | cut -c1-200) || scope=""
    [ -n "$scope" ] && printf '[teamlead] Worker asked for more scope (%s). Handle it per "Scope requests" in the teamlead skill: check, board_update the row'"'"'s owns, reply granted/denied by SendMessage (outside the project: ask the user first).\n' "$scope" >> "$TL_STATE/plugin-bug-note"
    ;;
esac
exit 0
