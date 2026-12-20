---
name: teamlead-plan
description: Use for /teamlead plan <topic>, or when the user wants to work out a plan interactively before implementing. Opens a plan file the user edits in their own editor while you both work it out, then writes an implementation plan and hands off to the board.
---

# Plan mode

Interactive. You and the user work out a plan **in a file they keep open in their
own editor**. You never try to open it for them.

**Present the path as a single-cell table**, so it stands out from the surrounding
prose instead of being one more line to scan past:

```markdown
| 📄 Open this in your editor |
|---|
| `/abs/path/to/.claude/teamlead/plan/<topic>.md` |
```

Always the **full absolute path**, in backticks so it stays monospace. Show it at
stage 2, and again whenever the user could have lost it — after a compaction, a
`/clear`, or a long gap.

Plan files: `<project>/.claude/teamlead/plan/<topic-slug>.md`

## Stages

| Stage | What happens | Ends when |
|---|---|---|
| **1 Topic** | Settle what is being planned and derive the filename. **Skip it entirely when the topic came with the command** (`/teamlead plan <topic>`) — that is the normal case. If the file already exists, offer to **continue** it; never silently overwrite. | You have a filename |
| **2 Create and show** | Create the near-empty plan — the template's sections, **no `## Done when` and no `## Implementation plan`** — with `> **Stage 2**` in its header, write `.state/active-plan` (deleting `.state/phase-accepted`), start the watcher, and **show the path table**. | The path is on screen |
| **3 Work it out** | Scout (the code **and the project docs** for the areas the plan touches), then ask what they want out of this — one question — and derive the specific questions from their answer. Update the header to `> **Stage 3**`. Back-and-forth until "Go". | The user says "Go" |
| **4 Done when + implementation plan** | First, the **context audit** (see *The first Go*, below), which includes **reading the relevant doc pages** so the plan follows the documented architecture. Then you alone write the acceptance criteria and the wave table, inserting both **above `## Open questions`**. Then **stop again** — the header can't move to 5 without it; `plan-fence.sh` refuses the bump until a "Go" is recorded. Ask for the Go with the fixed footer and nothing else: **no `/clear` or `/teamlead plan continue` offer yet** (see *The second Go*). | The user says "Go" |
| **5 Build** | Translate into `board.md` and execute. Update the header to `> **Stage 5**` — `board-fence.sh` refuses `board_add` of plan-step rows (`plan:`) until this header is set; rows without `plan:` (scouts, unrelated work) are allowed earlier. | Every task of the **current phase** merged, board empty (no phase rows: the whole plan is one phase) |
| **6 Agent-Testing** | Run every `verified by: agent` criterion **of this phase** for real and tick it. Always set the header to 6 once per phase; **none to run? say so and move to 7 yourself**. | They all pass, or there are none |
| **7 User-Testing** | Hand this phase's `verified by: user` criteria over and **wait** — with the watcher on, so their ticks reach you. What they find goes back on the board and you set the header back to 5 on your own call; when they pass the phase, you go back to 5 for the next one. After the **last** phase, this stage ends the plan. | The user says it is good |

Plan mode runs to the end of **7**, not to the handoff. The plan is not finished
when the code is written; it is finished when it has been checked.

### The phase cycle — stages 5 → 6 → 7 run once per phase

Stages 5, 6 and 7 are a loop over the plan's phases, not a straight line through the
whole plan:

> Stage 5 build phase N → Stage 6 verify phase N's agent criteria → Stage 7 user
> checks phase N → back to Stage 5 for phase N+1 … → after the last phase, Stage 7
> ends the plan.

- **No phase rows** in the wave table: the whole plan is one phase, so the loop runs
  once — the same words apply with "the whole plan" for "phase N".
- **Stage 7 → Stage 5 is a legal move and your own call** — it is the normal way into
  the next phase, not a step backwards and not a failure. It needs no "Go": only
  3 → 4 and 4 → 5 do (`plan-fence.sh` guards forward moves only), and the 7 → 5 move
  for phase N+1 happens once the user has passed phase N.
- **Name the phase in the header's body line** at every stage, as *phase X of N*:
  `> **Stage 5** — building phase B of 3 (I9–I14)`,
  `> **Stage 6** — verifying phase B of 3`,
  `> **Stage 7** — user-testing phase B of 3`.
- **The hooks name it too.** The state block prints a `phase:` line and a `next:` that
  says what follows Stage 7 ("back to Stage 5 for phase B" or "plan complete"); the
  Stop gate's "set the header to Stage 6" message names the phase it is about and
  says phase B comes after Stage 7. A "Stage 6" from the gate means *this phase is
  built*, never *the whole plan is built*.
- **A gate that seems wrong: re-read it against the plan's phase structure first** —
  which phase is it about, which stage, what comes after Stage 7. Only if it still
  contradicts the plan, report it to the user as a 🐞 plugin bug. Never override it
  silently, and never call it a false positive on the strength of your own model of
  the plan: the one time that happened (a lead built phase A of two, read "Stage 6"
  as "the plan is done", and overrode the gate three times) the gate was right.

### Order inside the first turn

Stage 2 is short and must not be buried. In one turn, in this order:

1. Create the file and **say the path, in the table, as your first output** — before
   any slow work. Scouting takes a minute or more; the user should be opening the
   file *during* it, not waiting to learn where it is.
2. Start the watcher and write `.state/active-plan` (and delete `.state/phase-accepted`, left over from the previous plan).
3. *Then* dispatch the scout and move to stage 3.

Getting this backwards — scouting first and mentioning the path in the same message
as the findings and questions — is the observed failure. It looks like the plan
jumped from stage 1 straight to stage 3, and the user has no chance to open the
file while there is still something to watch it for.

The header tracks this: the file says `Stage 2` while the scout runs (the status
line then reads *"open it in your editor"*, which is exactly the thing to do), and
becomes `Stage 3` when you post that first question and are genuinely waiting on it.

**"Go" advances exactly one stage.** From 3 it means *write the implementation
plan, then stop*. From 4 it means *start implementing*. One word, never a skip
straight to execution — your plan of *how* is separate work from their plan of
*what*.

This used to be pure discipline; `plan-fence.sh` now enforces the shape of it.
It refuses a header bump of more than one stage at a time (recording the last
accepted one to `.state/plan-stage`), and refuses 3→4 or 4→5 unless
`.state/plan-go` has an entry newer than that last accepted bump. So a skipped
stage is not a discipline failure any more — it is a refused tool call. When the
edit comes back refused, do not work around it: the user has not actually said
Go.

### Do not block on the user opening the file

You cannot tell whether they opened it. `IN_OPEN` fires for every process that
reads the file — your own linter and watcher included — and carries no PID, so
"the user opened it" is indistinguishable from "plan-lint ran". Do not wait on it,
and do not ask them to confirm they opened it; the path is shown, and reading the
plan in chat instead is a legitimate choice.

What *is* unambiguous is a **save**: the watcher records
`.state/plan-touched` the first time the file changes on disk. Use it once, as a
nudge rather than a gate — if the user sends the first **"Go"** and that marker
does not exist, say so in one line before writing the implementation plan:

> You haven't edited the plan file — happy to proceed on what's there, or open it
> first if you want to change anything.

Then proceed if they say go again. Never hold the plan hostage to it.

## Never assume planning is finished

The default state of a plan is **unfinished**. You do not decide it is done, and
you do not ask whether to start. Banned:

- "The plan looks complete — shall I start?" — the banned question in a coat.
- "I think we've covered everything." — the implicit version.
- Treating **silence** as consent.
- Treating a **file save** as consent. "looks good to me" typed into the file is
  *not* a Go. Go comes from chat — literally: `mode.sh` watches the *chat* prompt
  for the word "go" and logs it to `.state/plan-go`; a "Go" typed into the file is
  never seen by that hook.

Instead, end every turn that changes the plan (and the first one after a stage change) with one **fixed** line, set off from the body:

- Stages 1–3: `Type "Go" if you want me to plan the implementation.`
- Stage 4 only: `Type "Go" if you want me to start implementing.`

**Byte-identical every turn.** The moment it tracks your sense of progress —
*"Type Go, I think we're about there"* — it becomes the banned question again.
A static line is not you judging readiness; it is the command staying visible.

**`gate.sh` checks it, on turns that moved the plan.** It reads your last message at
Stop; at stages 1–4, a turn that **changed the plan file** — or is the first one
after a stage change — and whose last line is not this exact text is blocked. The gate
compares the plan's hash and stage with what the previous Stop recorded
(`.state/plan-footer`). A turn that changed nothing owes no footer: a
watcher re-arm or empty expiry, a subagent or monitor notification you only
acknowledge, a side question about something else. Leave it off there (GH#29). The
rule is about the plan, not about who started the turn: a user edit in the file that
reaches you and that you fold in is a plan change, so that turn is footered. When
the footer is owed it is byte-exact — a paraphrase reads fine to a person and
fails a string compare.

## Stage 3 opens with a scout

Before asking the user anything, dispatch scouts to gather what the repo can
answer. Findings go in `## Context`. Research first, questions second — never ask
what you could have looked up.

## Stage 3 asks one question first, and derives the rest

After the scout reports, the **only** thing you ask is what the user actually wants
out of this. One open question, in chat and in `## Open questions`. Nothing else
goes with it.

Do **not** open stage 3 with a list of questions worked up from the topic. A topic
plus your own reading generates the questions *you* found interesting; handing those
over as a menu makes the user read five of yours to reach the one that was theirs,
and the one that was theirs may not be on the list at all. The scout tells you what
the repo is. It does not tell you what they want.

So the order is: **scout → ask what they want → derive the specific questions from
their answer.** The detailed questions come out of what they say, not out of the
topic. Once their answer is in hand you almost always have fewer questions than you
would have invented, and every one of them is load-bearing — an ambiguity their
answer actually created, not one you supplied.

Write that first question the same way as any other (see *Never ask a bare
question*): your `*Suggest:*` for what this probably is, or `*Your call:*` when it
is genuinely only theirs. It is numbered like any other question and it keeps that
number for the plan's life — the questions you derive next simply continue the
sequence (see *Everything ends up in Decisions*). Nothing is ever renumbered.

Everything else about stage 3 is unchanged: the watcher is running, they can answer
in chat *or* type into the file and save, and either channel folds the same way.

The scout reports facts — file:line, what exists, what is already enforced and
where — never improvement proposals or a change list. Those come only from a
brainstorm the user actually asked for (see *Brainstorm request*, below).

Where the plan turns on something external — a library choice, current API or
versions, known pitfalls, how others solved it — the scout (and you, while working
out the plan) may search the web too. Findings go in `## Context` with the source
link; they are facts like any other, not proposals. A dedicated pass is the user's
to ask for (see *Research request*, below).

The scout runs **after** the path is on screen, never before it (see *Order inside
the first turn*). An empty repo is not a reason to skip scouting — scout the
machine instead: language runtimes, build tools, what is actually installed. That
is the context a greenfield choice turns on.

## Sharing the file with the user

They have it open; you write to it between turns. Without discipline this eats
their work.

- **Targeted edits only, never full-file rewrites.** Re-read before every write.
- **Write it with the Edit/Write tools — never through shell** (`sed`, a heredoc,
  python). `plan-fence.sh` only sees writes made through the file tools; an edit
  that bypasses it is an edit nobody checked, the two rules below included.
- **`## Notes from me` is theirs to write.** Never add your own content there and
  never reword a line; the only edit you make is removing a note once it is folded
  into a Decision (see *Everything ends up in Decisions*). `plan-fence.sh` refuses
  any add or reword there outright; removing a folded note still goes through.
- **You do not refresh the snapshot or run the linter by hand.** `plan-post.sh` (a
  PostToolUse hook on `Edit|Write|MultiEdit`) does both inside the tool call that wrote
  the plan: it copies the file to `.state/snap/<file>`, so the watcher and the
  next-prompt diff stay quiet about your own edit, and runs `plan-lint`, handing
  failures back as context right after the write (silent when clean). A multi-`Edit`
  fold can show a failure that the next `Edit` fixes; read the last one. Only
  an edit made through the file tools counts; one made through shell does neither.
- If the file changed since you last read it, they edited it — **merge first**.
  The watcher is convenience; this check is correctness.
- **Collapse blank runs after every write.** Striking a question into
  `### Answered` or removing a folded note leaves empty lines behind, and
  `plan-lint` fails on two or more consecutive blank lines anywhere in the file.
  A `cat -s`-style squeeze (or a `re.sub(r'\n{3,}', '\n\n', text)`) right before
  you save is enough — do it every time, not just when lint catches it.

**The clobber.** The user's editor can save from a stale buffer and silently
revert a line you added seconds earlier — the watcher's diff then shows a `-`
line of *your own* text. That is not the user deleting it; it is a stale buffer
winning a race. Re-apply it the same way as any other divergence: re-read,
merge your line back in, write. Observed today.

`CLAUDE_PLUGIN_ROOT` is **not** set in your shell — the plugin's absolute path is in
`.claude/teamlead/.state/plugin-root`, and the injected state block prints it. Use it.

Write the plan's absolute path to `.claude/teamlead/.state/active-plan` at stage 2, so a
session that resumes after a compaction is told which plan is live. Write it once and do not rewrite or `touch` it
while the plan lives: board rows carry the plan's file name, and a row from before that
existed counts for this plan only if it was created after the pointer was written
(`board.py`'s `plan_rows`). Do not rename a plan file mid-flight or move an archived one back. In the same step delete
`.claude/teamlead/.state/phase-accepted`: it holds the previous plan's accepted step ids, and a
new plan reuses I1.., so a stale file makes phase A look accepted (the state block would say
"phase B of 2").

**Start the watcher at stage 2** with the **Monitor** tool. Monitor is usually a
*deferred* tool — `ToolSearch("select:Monitor")` first, or the call will fail. Give
it the longest `timeout_ms` allowed (1800000); there is no `persistent` parameter,
and **re-arming on expiry is conditional** (below):

```
$(cat .claude/teamlead/.state/plugin-root)/hooks/watch-plan.sh "$PWD" <plan-file>
```

Each save emits a diff plus any lint failures. It needs `inotifywait`
(inotify-tools, Linux only). If the watcher can't start for that reason, there is
no watcher — re-read the plan file before every write instead, and tell the user
their edits are picked up on their next message rather than live.

Starting it while one is already running is safe: the script kills the previous
watcher itself, so there is never more than one instance. That is also how you
re-arm it — the Monitor tool expires after ~30 minutes, and re-arming is just
starting `watch-plan.sh` again.

**Re-arm on expiry only if the expired window delivered at least one event, or the
user has sent a message since it started.** Otherwise leave it off: an expiry wake-up
with nothing in it is a whole turn spent saying "re-armed", repeated every 30 minutes
while the user is away (GH#28). End that turn quietly and do not re-arm. The user's
next message restarts it: `mode.sh` injects the plan file's diff since the snapshot
into that turn (their edits reach you with no watcher at all), and prints a line
when the watcher is not running at stage 2–4 or 7. Start it then, as above. A turn
that only handled an expiry changed nothing in the plan, so it owes no footer
(*Never assume planning is finished*).

**Record the Monitor's task id** to `.claude/teamlead/.state/plan-watch` as soon as
you start it, so you can still stop it after a compaction has wiped your memory of
the id.

### The watcher follows who has control

The watcher exists to catch *the user's* edits. While **you** hold control there are
none to catch, and your own multi-edit writes will trip it — writing a whole
implementation plan takes several edits over more than the settle delay, so the
watcher fires mid-write, compares against a snapshot you have not refreshed yet,
and reports your own work as theirs.

So hand the watcher back and forth with control:

| moment | do |
|---|---|
| Stage 2, file created | **start** the watcher, record its task id |
| User sends **"Go"** (→ stage 4) | **TaskStop** it, delete `.state/plan-watch` — you are writing now |
| Stage 4 written, footer shown | **start** it again, record the new id — the user may want to change the plan |
| User sends **"Go"** (→ stage 5) | **TaskStop** it, delete `.state/plan-watch` — planning is over |
| Stages 5–6 | stays off — the plan is frozen intent now; findings go on the board |
| Header set to **7**, user list handed over | **start** it, record the id — the user ticks their `verified by: user` boxes in the file, and this is how you see it |
| Findings, header back to **5** | **TaskStop** it, delete `.state/plan-watch` — you are building again |

At stage 7 your own writes are small (the header bump back to 5), and `plan-post.sh`
refreshes the snapshot after each one, so it stays quiet. Archiving stops it.

Stop it on leaving plan mode by any other route too; a monitor otherwise outlives
the mode.

**Cancelling a plan is one of those routes.** If the user calls it off mid-way:
stop the watcher, delete `.state/plan-watch`, clear `.state/active-plan` and `.state/phase-accepted`, and run
`board.py forget --project "$PWD"` — a scout killed mid-plan emits no stop event
and would otherwise be counted as working for hours.

**This does not weaken the safety net.** The watcher is convenience — the
correctness rule is unchanged: re-read and compare before every write, and merge
first if the file moved. That still catches a user edit made while the watcher is
off.

## File structure — fixed, always this order

```markdown
# <Topic>

> **Stage 3** — working it out · started <date>
> Typing "Go" now → I write the implementation plan.

## Goal
One or two lines. `TBD` until stated.

## Context
Constraints, what exists, what must not break. Scout findings land here.

## Decisions
- **D1** The call — *why, in one line.*

- **D2** The next call — *why, in one line.* — *user: "their words"* · *lead's reading (unconfirmed): what I took that to mean*

## Done when
- [ ] A concrete, checkable condition — *verified by: agent* (`pytest -q` passes)
- [ ] Something only a person can judge — *verified by: user*

## Implementation plan
*Built from D1–D5 · decisions:a3f9*

| Wave | ID | Task | Agent | Owns | After |
|:----:|:--:|------|-------|------|-------|
| 1 | I1 | … | `tl-sonnet-medium` | *(read-only)* | — |
| 2 | I2 | … — **D1** | `tl-sonnet-high` | `src/x/` | I1 |

## Handoff
*Optional — only at a phase boundary; see Clearing context between phases.*

## Open questions
1. The question?
   *Suggest:* what you'd do — *why, in one line.* *Or:* the real alternative and its cost.
   > me: 

2. The next question?
   *Suggest:* … — *why.* *Or:* …
   > me: 

### Answered
- ~~Old question~~ → answer → **D1**

## Research request
Initial research [y/n]: 

## Brainstorm request
Initial brainstorm [y/n]: 

## Notes from me

```

One blank line between entries in `## Decisions` and `## Open questions` — never
two (`plan-lint` flags 2+ consecutive blank lines). `### Answered` stays tight.

**A decision is the user's call; your reading of it is not.** When the user's words
leave the scope open and you have to interpret them, do not fold the interpretation
into the decision text as if they had said it (the observed `(read as: …)` clause).
Keep their words and your reading apart, in the decision line itself:

```markdown
- **D5** Keep the current architecture — *cheapest path.* — *user: "keep the current architecture"* · *lead's reading (unconfirmed): nothing carried over between runs either*
```

State the reading in chat too, so they can object. Once the user confirms it, change
the marker to `*lead's reading (confirmed): …*` (or fold it into the decision text);
if they correct it, rewrite the reading and keep it unconfirmed until they confirm that.
`plan-lint` recognises the marker, flags one with no `(unconfirmed)` / `(confirmed)`
status, and, like an open question, refuses unconfirmed ones from stage 4 on. After a
compaction or `/clear` the marker is what tells the next session whose words are whose.

**`## Notes from me` is created empty** (theirs to write; you only ever remove a
line once it is folded into a Decision), and **the file always ends with exactly
one empty line after its last line** — as drawn above. Keep it there on every
write, so the user can type straight below the last section; `plan-lint` fails
a file without it.

**`## Done when` and `## Implementation plan` do not exist until stage 4, and
`## Handoff` not until a phase boundary.** Create the file with all the other
sections only, and insert them *above* `## Open questions` when you write them
(`## Handoff` last of the three — see *Clearing context between phases*).

**Why there.** The last four sections — `Open questions`, `Research request`,
`Brainstorm request`, `Notes from me` — are the user's half of the file, the only ones they type into.
They stay at the bottom, where they are quick to scroll to and easy to append to,
with nothing large growing underneath them. A wave table parked below the boxes
they are typing in pushes their half of the file out of reach, and an empty
stage-4 header sitting there from stage 2 is worse: it is a placeholder in their way
for the entire time they are actually writing.

**Same wave = runs in parallel.** No prose annotations like *"parallel with I2"* —
a dependency column plus a prose note is two sources of truth that can disagree.
The table may also group waves under phase rows for a large plan — see *Phases
split a big plan*, below — but that is the exception; most plans are one phase
and this table as shown.

**`Owns` is the load-bearing column**: the write scope handed verbatim to the
worker. Without it "parallel" is an assertion, not a proof — two steps both
writing `api/routes/` is the one-writer-per-file violation everything rests on
avoiding. Read-only steps own nothing and are always safe to fan out.

**`## Research request` starts with one line**, written at stage 2 next to the
brainstorm one and working exactly like it: `Initial research [y/n]: ` — lowercase
`n`, no default; `y` runs the research and the line goes, `n` means you remove the
line and leave the section empty. Left unanswered it stays through all of stage 3
untouched, and lapses at the 3→4 bump (the line goes, the section stays). It stays
available for the rest of planning: writing `initial research` under it runs a
research pass over the plan as it stands then; anything else written there is a
focused pass on that topic. `plan-lint` treats the section as optional but requires
it empty by stage 5 (see *Research request*, below, for what running one does).

**`## Brainstorm request` starts with one line**, written at stage 2 alongside the
other sections: `Initial brainstorm [y/n]: ` — lowercase `n`, no default; the user
answers `y` or `n`. `y` runs the brainstorm and the line goes; `n` means you remove
the line and leave the section empty. Left unanswered, it stays through **all** of
stage 3 untouched alongside the questions — stage 2 auto-advances into stage 3, so
there is no moment to answer it before the questions land. Only at the 3→4 bump,
if it is still unanswered, do you drop the line and leave the section empty — the
offer lapses, not the section. It stays available for the rest of
planning: writing `initial brainstorm` under it at any later stage runs a full
brainstorm over the plan as it stands then, exactly as answering `y` would have;
anything else written there is a focused brainstorm on that topic instead.
`plan-lint` treats the section as optional but requires it empty by stage 5 — run
it or clear it (see *Brainstorm request*, below, for what running one does).

Leave each question a `> me: ` line to answer on — **with one trailing space**, so
the cursor lands in the right place when the user clicks at the end of it. Write it
empty; an empty one is a placeholder, not an answer.

## Never ask a bare question

Every open question carries what **you** would do about it. You have read the code
and they have not; a question with no recommendation hands the thinking back to the
person with less context, and the usual answer to one is *"I don't know, what do you
think?"* — a whole round trip to get to where you should have started.

```
1. Rate limit per API key or per IP?
   *Suggest:* per key — *most traffic is server-side and shares IPs, so per-IP would
   throttle unrelated customers together.* *Or:* per IP if you expect browser traffic.
```

- **`*Suggest:*`** — your pick and the one-line reason. Add **`*Or:*`** when there is
  a real alternative, with what it costs. Say so when it is just convention:
  *"usually done as X"* is useful information.
- **`*Your call:*`** — for the questions you genuinely cannot answer: their
  priorities, their deadline, something only they know. Say what you'd need to
  decide it yourself. Use it honestly; a suggestion you made up to fill the slot is
  worse than admitting the question is theirs.

This is a suggestion, not a decision. Do not write it into `## Decisions` and carry
on as though it were answered — it stays an open question until they answer it.

## Brainstorm request

A brainstorm is asked for two ways: in chat ("brainstorm the caching approach") or
by writing under `## Brainstorm request` in the file — `initial brainstorm` for a
full pass over the plan, anything else for a focused one on that topic. It is a
stage-3/4 feature; there is nothing worth brainstorming before `## Context` and
`## Decisions` exist.

Ask one or two clarifying questions in chat first if the topic is ambiguous, then
dispatch read-only agents (`tl-sonnet-medium`, no worktree — they never edit the
plan) over the plan file. Brief them to hand back suggestions already in the
open-question format: each a `- ` item with `*Suggest:*` / `*Or:*` and one empty
`> me: ` line. That is what lets you merge their output straight into
`## Open questions` without rewriting it, then clear `## Brainstorm request`.

This is lighter than the `/teamlead brainstorm` skill — one round, read-only,
scoped to this plan file, not the multi-round general-purpose mode.

## Research request

An opt-in web research pass, asked for like a brainstorm: in chat ("research how
others do rate limiting") or by writing under `## Research request` in the file —
`initial research` for a pass over the plan as it stands, anything else for a
focused one on that topic. It is the user's explicit request for a dedicated pass;
the gentle web search the scout (or you) may do on the way (see *Stage 3 opens with
a scout*) stays as it is. Like a brainstorm it is a stage-3/4 feature.

Ask one or two clarifying questions in chat first if the topic is ambiguous, then
dispatch **one** research worker (`tl-sonnet-medium`, no worktree — read-only, it
writes nothing in the repo and never edits the plan). Brief it with the Goal,
Context, Decisions and the user's topic, and have it use WebSearch / WebFetch to
find: existing libraries or tools that already solve it, current APIs and versions
and their gotchas, known pitfalls and common failure modes, how others implemented
the same thing, and the relevant docs. It returns **facts with source URLs** — not a
plan, not a change list.

Merge the findings into `## Context`: concise, each with its source link. They are
facts, same rule as the scout's. Anything that forces a choice becomes a properly
formatted open question (`*Suggest:*` / `*Or:*`, one empty `> me: ` line — see
*Never ask a bare question*), never a Decision on its own. Then clear
`## Research request`.

If research and brainstorm are both requested at once, run the research first and
let its findings land in `## Context` before the brainstorm runs — it feeds it.

This is deliberately light: one worker, one pass, not a research project. It is an
offer, not a step the plan needs.

## The first Go: audit your context against the file

The first "Go" is not yet a green light to write. **Before `## Done when` and
`## Implementation plan`, re-read the whole plan file and compare it with everything
you still hold that the file does not** — chat answers the user gave, scout findings,
constraints you inferred, things you noticed in the code, decisions made in passing.
The file is the source of truth for the implementation plan; anything only in your
head is about to be silently dropped.

- **Nothing missing** — proceed to Stage 4. At most one line saying you checked.
- **Something missing** — **tell the user plainly**, one line per item, as an
  admission and not a hedge: *"This was in my context but not in the plan: <X> —
  added as D<n>."* Then **fold it in yourself**: write it into `## Decisions` (or
  `## Goal` / `## Context` where it belongs), resolving it on your own judgement
  wherever the answer follows from what is settled, the code, or a sensible default.
  Numbering follows *Everything ends up in Decisions* — continue the sequence.
- **Unconfirmed readings are handled like open questions.** Every
  `*lead's reading (unconfirmed): …*` in `## Decisions` (*A decision is the user's
  call*, above) is listed in the audit, one line each, and the user is asked to
  confirm or correct each of them **before the implementation plan is written**. As
  with a real question, **stay at Stage 3** with the Stage 1–3 footer and ask them
  to confirm or correct, so that the next Go finds them confirmed. A confirmed
  reading becomes `(confirmed)`; a correction is rewritten and asked again.
  `plan-lint` refuses stage 4 while any is left.
- **Ask only when you must** — only if a forgotten item raises a question that is
  truly theirs (taste, priorities, a fork the code and existing decisions cannot
  settle). Follow *Never ask a bare question*, give it a new number in
  `## Open questions`, and **stay at Stage 3**: do not bump the header, end the turn
  with the Stage 1–3 footer `Type "Go" if you want me to plan the implementation.`
  byte-exact. They answer and say Go again. If every item could be settled without
  a question, go straight into Stage 4 in the same turn.
- **Read the docs, too.** Before writing `## Done when` and the implementation plan,
  **read the relevant pages of the project docs** yourself (`superdoc/`, `docs/`, or
  the folder CLAUDE.md's `superdoc:start` block points at) — for the areas the plan
  touches, not a glance — so the wave table, `owns` and steps follow the documented
  architecture and conventions. Where the plan would contradict a page, follow the
  page or say why not. No doc folder → nothing to do.
- Run plan-lint after the edits (*Lint before offering Go*).

Banned:

- Folding a forgotten item in **silently** — the user must learn the file was not
  the source of truth, or they cannot trust the rest of it.
- Asking a question whose answer you could derive. A question is for what only
  they know, not for what you would rather not decide.
- Skipping the audit because "the plan looks complete" — that is exactly the
  moment a forgotten item survives.

## Decide "done" once the decisions are made

`## Done when` is written at **stage 4**, with the implementation plan and from the
same settled decisions. Criteria are what the decisions imply — written while the
Goal still says `TBD` they only get written twice — so derive them from `## Decisions`
the same way the wave table is, and every item names **who verifies it**:

| verifier | for | example |
|---|---|---|
| `agent` | anything with an objective answer | tests pass, the endpoint returns 200, every page has a meta description |
| `user` | anything needing judgement or eyes | it reads well, the layout looks right, this is the behaviour I meant |

**Writing it last has one failure mode**: by stage 4 both of you want to be finished,
and `agent` is the verifier that closes the plan fastest. Two things keep it honest.
Every criterion traces to a decision or the Goal, so the list is derived rather than
invented at the end. And the user reads it at the stage-4 review, before the second
"Go" — call the list out there, because that review is their chance to say a
criterion you marked `agent` is one they want to look at themselves.

**Prefer `agent`, but do not fake it.** If a criterion cannot be checked
mechanically, marking it `agent` does not make it verified — it makes the
verification a guess with a tick next to it. Say `user` and let it wait.

## Phases split a big plan

**Use phases by default whenever the work splits into parts that can be built and
tested independently** — each phase then runs 5 → 6 → 7 on its own and testing
never piles up at the end. Do not wait to be asked, and do not hold the user's
first look until everything is built. A small plan with one natural unit stays
one phase; do not force a split. The wave table groups waves under phase rows:

```markdown
| Wave | ID | Task | Agent | Owns | After |
|:----:|:--:|------|-------|------|-------|
| — | **A** | **Bold phase title** | | | |
| 1 | I1 | … | `tl-sonnet-medium` | *(read-only)* | — |
| — | **B** | **Next phase title** | | | |
| 2 | I2 | … | `tl-sonnet-high` | `src/x/` | I1 |
```

A phase row carries no wave number, agent, `Owns` or `After` — it only labels.
Waves keep numbering across the whole table; they do not restart per phase.
`## Done when` items may carry the same grouping, a bold `**Phase A — …**` line
above the criteria it covers. `plan-lint` ignores phase rows entirely in its
dependency and `Owns` checks — they carry nothing to validate.

With phases, stages 5→6→7 run **per phase** (*The phase cycle*, above): phase A's
tasks merge, get agent-tested, get user-tested, and only then does the header
return to stage 5 for phase B (Stage 7 → Stage 5, back to Stage 5 for phase N+1,
no "Go"). Say which phase in the header's body line —
`> **Stage 5** — building phase B of 3 (I9–I14) · started <date>` — so the status
line and a resumed session both know where you are. `board.py check` only
requires the *current* phase's `I<n>` rows on the board — it finds the current
phase by which one already has a step there, so nothing complains that phase C
hasn't been added yet.

Between phases is the natural place to start a fresh context — see *Clearing
context between phases*.

## Stage 6 — Agent-Testing

When the board is empty and every implementation step **of the current phase** has
merged (of the whole plan, when it has no phases), set the header to
`> **Stage 6** — verifying phase X of N` — **always, at least once; stage 6 is never skipped** (`plan-fence.sh`
refuses a 5 → 7 jump) — and work the `verified by: agent` list. With phases, this
is the current phase's criteria:

1. **Really run them.** Dispatch the runs to a worker like any other work — a
   command, a request, a test, actually executed, not reasoned about. A criterion
   you argued your way through is not verified, and the whole point of splitting
   `agent` from `user` was to make this half mechanical.
2. **Tick each box from the worker's report**, and record how, on the same line:
   `` - [x] <criterion> — *verified by: agent* — ran `cmd` → result ``. `plan-lint`
   at stage ≥ 6, and `plan-archive.sh`, both reject a ticked agent item with no
   `` ran `...` `` on it — a bare `[x]` is indistinguishable from a guess.
3. **A failure is a task, not a caveat.** Put it back on the board, return to stage
   5, and come back. Do not carry a broken criterion forward as a footnote.

**Nothing to run is not a reason to wait.** If the current phase has no
`verified by: agent` criteria, say so in one line — "No agent-verifiable criteria
— nothing for me to run." — and set the header to `> **Stage 7**` in the same
turn. The same once every `agent` box is ticked. 6 → 7 is **your own move**: do
not ask, and do not wait for a "Go" — only 3 → 4 and 4 → 5 need one.

## Stage 7 — User-Testing

Set the header to `> **Stage 7**`, start the watcher (see *The watcher follows who
has control*) and hand over the `verified by: user` list. Say
what you already verified, then give them their list and **stop**.

**This is the third place in plan mode where the user is the only way forward** —
the same rule as the two "Go" gates, for the same reason. Never tick a `user` box
yourself. Never read silence, a thumbs-up on something else, or your own confidence
in the code as a pass. Never ask "shall I archive this now?" as a way of getting
the answer — present the list and wait for them to actually report back. Offering
archiving comes only after they have confirmed (see below).

**With the watcher on, what you hear from the file is their report.** A
`verified by: user` box they ticked is a pass for that criterion — acknowledge it
briefly, tick nothing yourself. An unticked box they left with a note, a new
criterion, or a `## Notes from me` line describing a problem is a finding: board it
and set the header back to 5. Once every `user` box is ticked, that is them
confirming stage 7 **for this phase**. If another phase follows, say the phase
passed and set the header back to `> **Stage 5**` for it (Stage 7 → Stage 5, your
own call, no "Go") — do not say the plan is done. After the **last** phase, tell
them everything is done and offer archiving (below); still never archive on your
own.

Whatever they find goes back on the board, and **you set the header back to
`> **Stage 5**` yourself — you are explicitly allowed to, and must not ask "shall I
go back to building?"** Moving backwards is always open to you (`plan-fence.sh`
only guards forward moves). It is not closing stage 7: only the user ends it as
done. A plan can cycle 5 → 6 → 7 → 5 as many times as it takes — once per phase, and again
whenever a stage-7 finding reopens work; that is the mode working, not the mode
failing. An interactive plan where the user iterates in
stage 7 — try, change, try again — is a normal use of it.

If a plan has no `user` criteria at all, stage 7 is still theirs: say the agent
checks all passed, say there is nothing needing their eyes, and let them close it.

## Clearing context between phases

A phase boundary is where a fresh context is cheapest and safest: the plan file
and the board hold the work, and chat holds mostly noise. **Recommend `/clear`
there — and write down what chat alone knows first.** You cannot run `/clear`
yourself; you can only say when.

**When:** the phase's rows are all merged, its worktrees are gone, no worker is
running, and the user has finished stage 7 for it (or says outright they want to
clear). Never mid-wave, never with a worker running — its report would land in
nobody's hands.

**Before recommending it**, in this order:

1. **Write `## Handoff`** into the plan file, between `Implementation plan` and
   `Open questions`. It is overwritten at each boundary, never appended to — only
   the latest state matters. It holds:
   - phases done, with their merge commits
   - decisions and user answers from chat that the plan does not already hold
   - deviations from the plan, and why
   - gotchas and worker findings the next phase needs
   - open questions
   - **the exact next step** — which phase, which wave, the first rows to board
2. **Fold anything that changes the plan itself into its own section** —
   a new decision into `## Decisions`, a changed constraint into `## Context` —
   not only into the handoff. The handoff is a note; the sections are the plan.
3. **Set the header**: `> **Stage 5** — phase B done, next: phase C · handoff written <date>`.
4. **Stop what you own**: the watcher, if it is on (*The watcher follows who has control*), and
   any other background task. A `/clear` does not end them.
5. Run `plan-lint` and keep the file's trailing blank line.

**Then say it plainly:** this is a good point to `/clear` — the next phase starts
with fresh context and everything it needs is already in the plan file. A
recommendation, not a requirement; if they would rather carry on, carry on.

**After a `/clear`** the plan file is the source of truth, not whatever you half
remember. Read the whole file, `## Handoff` first; run `board_list`; read the
project docs if the plan relies on them (`superdoc/`, `docs/`, or the folder
CLAUDE.md's `superdoc:start` block points at); then do the handoff's next step. When the
handoff is stale or the board disagrees with it, say so and trust the board. Once
the next phase is boarded, the handoff has been used — overwrite it at the next
boundary.

## Retiring a finished plan

Once the user closes out stage 7 **of the last phase** (with phases, an earlier phase
passing stage 7 goes back to Stage 5 for the next one, it does not retire the plan),
tell them everything is done and that the plan can be
archived — say "archive it" and I will, or they can run the command below. **Never archive
on your own**: their confirming the stage-7 checks is not a request to archive. Run
`plan-archive.sh` only when they explicitly ask. Archive, never delete: a plan is the record of *why* the code looks the
way it does, and that outlives the work:

```
$(cat .claude/teamlead/.state/plugin-root)/scripts/plan-archive.sh <plan-file> --project "$PWD"
```

It datestamps the file into `.claude/teamlead/plan/done/YYYY-MM-DD-<topic>.md`,
stops the watcher, and clears `active-plan`, `phase-accepted` and the snapshot. It also gives the plan's
board rows the archived file's name, so a later plan with the same file name starts clean. Say where it went.

It **refuses** a plan with an unticked `Done when` box, or with no criteria at all —
step 1–3 above are not optional, and filing a plan away is exactly how the last
unfinished item gets lost. If the user drops a plan instead of finishing it, pass
`--abandon`; it files it as `YYYY-MM-DD-abandoned-<topic>.md` so the history says
which it was.

## Everything ends up in Decisions

`Open questions` and `Notes from me` are **inboxes, not storage**. A finished plan
has both empty, with every one of their contents folded into `## Decisions` (or, if
it changes what is being built at all, into `## Goal`).

| input | becomes |
|---|---|
| A `> me:` answer | a Decision, plus the question struck into `### Answered` pointing at it (`→ **D4**`) |
| A chat answer | the same — the channel does not matter |
| A line in `Notes from me` | a Decision (or a `Goal` edit), then **removed from Notes** once it is safely represented |

**Numbers are stable for the plan's life.** A question keeps its number when it is
struck into `### Answered`; new questions continue the sequence — never renumber
or reuse a spent number, since "1" and "7" must mean the same question next turn
as they do now. `plan-lint` refuses any `## Open questions` number that repeats
an answered number or another open one.

**Folding is not transcription.** An answer or a note can raise something new — a
constraint that conflicts with an existing decision, an assumption that turns out
to be untested, a scope change. When it does, **write the new open question**.
Questions going *up* after an answer is normal and good; it means the answer
taught you something.

**The one thing you may write in `Notes from me` is nothing.** Never add your own
content there, never rewrite a note — but once a note is folded into a Decision,
remove it, and say in one line which Decision it became. Do that when you are
already editing in response to the user, never while they may be mid-sentence, and
apply the usual re-read-before-write rule. A note you cannot fold yet stays put and
becomes an open question instead.

**Definition of done for the plan:** `Open questions` holds nothing unanswered,
`Notes from me` is empty, `Goal` is not `TBD`, no lead's reading is left
unconfirmed, and every decision is referenced by an implementation step. `plan-lint`
enforces all of these at stage 4 — a plan that
still has an inbox is not finished being planned.

## Lint before offering Go

`plan-post.sh` runs it after every `Edit`/`Write` of the plan (*Sharing the file with
the user*), so you do not run it per write. Before the stage-4 footer the last write's
lint must have been clean; if you are not sure, or the plan changed some other way,
run it by hand:

```
$(cat .claude/teamlead/.state/plugin-root)/hooks/plan-lint.sh <plan-file>
```

It checks section order, dependency waves, `Owns` overlap, agent tiers, decisions
with no step, un-promoted `> me:` answers, stray `TBD`s at stage 4, unconfirmed
lead's readings at stage 4, and the staleness stamp. **Re-stamp whenever the Decisions section changes** — planning is
not linear, and a stage-4 plan that predates a new decision keeps looking
authoritative while the ground under it has moved.

## Stage 5 — handoff

Copy **all waves of the current phase** into `.claude/teamlead/board.md` in one
`board_add` call, column for column: `plan: I<n>` set on each row — that field
is the actual link back to the plan step; board.py renders it as the `— I<n>`
suffix on the task text — and `blocked_by` copied from the `After` column, by
mapping each `I<n>` named in `After` to the board id of that step's row (add
the rows in wave order so `board_add`'s returned ids are available to
reference — it assigns them in the order given, and takes several tasks in one
call; if a task's `After` names a step whose row already exists from an
earlier `board_add`, use that existing id). This is safe because overlapping
`Owns` between two unfinished rows is allowed exactly when one is in the
other's `blocked_by` chain, and a row cannot go `running` or `merged` while
any blocker is unmerged — so the wave order is enforced by the board itself,
not by the lead remembering it. `board-fence.sh` refuses `board_add` of plan-step rows (`plan:`) while the
plan is below stage 5, so nothing can land early (rows without `plan:`, such as scouts, are allowed). And once you're here,
`board.py check` (run every turn by the gate) reports any current-phase
wave-table step with no matching board row, so a half-copied table does not
go unnoticed.

Phases still go **one at a time**: board only the current phase's waves. The
next phase is boarded only after the current one has passed stage 7 and the
header is back at stage 5 — stage 6/7 testing between phases is the point.

**Leave `.claude/teamlead/.state/active-plan` set.** It used to be cleared here, and
that is what made the session dangle: implementation would start, plan mode would
quietly vanish, and a plan that was not actually finished looked like no plan at
all. The pointer now survives stages 5–7 and is cleared by `plan-archive.sh`, which
runs only when the user asks for it. Update the header to `> **Stage 5**` so the status line tracks it.

**Plan is frozen intent; board is live state.** When execution diverges, record it
on the board — never silently patch the plan. Losing the fact that reality
departed from the plan loses the interesting part.

## The second Go: offer a fresh context

The second "Go" (stage 4 → 5) is also D14's handoff point: building is cheaper
in a small context, and the plan file plus the board were designed to be the
whole handoff. The offer is made **in the reply to
that Go, once it is recorded and the header says Stage 5 — never at the end of
stage 4 while you are still asking for the Go.** Until the Go is recorded, a
`/clear` loses it and `/teamlead plan continue` refuses at stage 4, so the user
would have to type Go again. At stage 4 you print the plan, the footer, and
nothing about clearing. In this order:

1. Set the header to `> **Stage 5**`.
2. Offer the permission allow rules, once, **before** the fresh-context offer: the
   `!` one-liner from the `teamlead` skill (*Permission refusal*), with the rules
   the plan's flow needs (cleanup for any flow that merges workers, `git merge` for a
   local merge, `gh pr merge` for a PR flow, `git push` if the run pushes), so an
   unattended build does not stall on a merge, push or cleanup prompt. Check
   `.claude/settings*.json` first and skip it if the rules are already there or the
   user declined.
3. Print, **byte-exact**, on its own paragraph:

   ```
   To build this on a fresh context: `/clear`, then `/teamlead plan continue`.
   Or say "here" to continue in this session.
   ```

4. **Stop — dispatch nothing.** Wait for the user to say "here", or for the plan
   to be picked up again via `/teamlead plan continue`. Never run `/clear`
   yourself.

This is enforced: the second Go sets a mark, and until the user's `here` (or
`/teamlead plan continue`) the hooks refuse `board_add` of `plan:` rows and any
`tl-*` dispatch for a row that carries a `plan:` step, quoting the offer above.
Scouts and QC rows are unaffected.

## `/teamlead plan continue`

The general "pick the plan back up" command — after the fresh-context handoff
above, after a compaction, or just a new day. Nothing is re-derived from
memory; the plan file and the board are the whole handoff (D14):

1. Read the state block's plan lines — `stage`, `go`, `next` — printed at
   session start and on activation by `state.sh`.
2. Read the plan file **in full**, not just the header.
3. Act on `next` for that stage:

| Stage | Action |
|:----:|---|
| 3 or 4, with a recorded Go | The user already said Go — write the implementation plan (3) or start implementing (4). |
| 4, no recorded Go | Do not start. Say plainly: "No Go recorded for the implementation plan yet — say Go to start building." End on the stage-4 footer; print no `/clear` offer until the Go is in. |
| 5 | Build the current phase: put **all of its** wave rows on the board — when the table has no phase rows, the whole table counts as one phase — (`board_add`, `plan: I<n>`, `blocked_by` from `After`) if they are not there yet — `board.py check` names any that are missing — then dispatch. |
| 6 | Run the current phase's `verified by: agent` criteria for real (the `phase:` line names it). |
| 7 | Hand the current phase's `verified by: user` criteria back to the user; once they pass it, `next:` says whether it is back to Stage 5 for the next phase or plan complete. |

If the state block shows the watcher **NOT running** and the stage is 2–4 or 7,
restart it first — see *The watcher follows who has control*.
