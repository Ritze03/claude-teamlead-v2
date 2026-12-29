# claude-teamlead v2

A [Claude Code](https://code.claude.com) plugin that turns the main agent into a **team lead**:
it splits work into a tracked task list, dispatches sub-agent workers, picks the model and
effort for each, and keeps the state on disk so nothing is lost when context is compacted.

> 🚧 **Ready for human testing, not yet battle-tested.** Rework of
> [claude-teamlead](https://github.com/Ritze03/claude-teamlead) from a skill into a plugin.
> Every mode has been exercised end-to-end against real projects — orchestration, plan mode
> (both gates, live editor watching), brainstorm, superdoc, greenfield, and an adversarial
> run. 94 unit tests. See [`docs/plan.md`](docs/plan.md) for the design and every bug the
> testing found.

## Core idea

A smart lead that **thinks** plus cheap sub-agents that **implement** is the efficient shape.
The lead's context is the scarce resource, so task state, worker results and settings live in
files under `.claude/teamlead/` — not in its head.

That matters because the failures this rewrite targets are all one bug: **the lead had no
durable ledger.** Ignoring its own task list, losing a worker's result, leaving worktrees
behind, never merging a branch back — every one of those is state that lived only in
conversation context, and context gets thrown away.

## What's enforced, not just asked

v1 defended its rules with prose and lost. v2 uses hooks where an invariant should be
impossible to break rather than merely discouraged:

- **Decompose** — changed 2+ files without writing a board? Blocked once.
- **Outstanding** — dispatched workers that never returned? Blocked once.
- **Reconcile** — the ledger says a worker returned but the board still says `running`?
  Blocked once. That gap is where work used to evaporate.
- **Worktrees** — uncommitted or unmerged worker branches? Blocked once. Only `.claude/worktrees/agent-*` worktrees and ones whose branch a board row names are checked; a hand-made worktree with no row is ignored. A worktree you keep on purpose is marked with `board.py hold`; the hold survives new commits (one note when it sees new work) and ends when the row is re-dispatched or merged or the worktree is removed (`--until-change` makes it lapse on a new commit or edit instead).
- **Board format** — an invented format silently breaks every check, so it is checked.
- **Worker fence** — a worker can only write inside its own worktree. Claude Code already
  refuses writes into the shared checkout; this closes everywhere else on disk. The lead can
  authorise an out-of-project absolute path by putting it in the row's `owns` (`~` is expanded).
  Bash writes are not checked by the fence, so the brief has to state the scope. An owned
  absolute path also skips Claude Code's own permission prompt for the file tools, which a
  background worker could not answer. A worker that needs a path it was not given sends the
  lead a `SCOPE REQUEST`; the lead checks it, adds it to the row's `owns` and replies
  (outside the project it asks you first).
- **Stale worktree base** — Claude Code branches a worker's worktree from `origin/HEAD`, so unpushed local commits can be missing. When your checkout is ahead of origin, each worker is told at start to fast-forward to your exact commit first. Optional: `{"worktree":{"baseRef":"head"}}` in a project's `.claude/settings.local.json` makes Claude Code branch from your current HEAD directly (whichever branch that is).
- **Restore** — after `/clear` or a compaction, open state is re-injected automatically.
- **Heavy rows** — a board row marked `heavy` (training, builds, GPU work) cannot run next to another heavy row: moving a second one to `running`, or dispatching its worker, is refused, naming the row in the way and how to free it if its worker is dead. At most one heavy row runs at a time.
- **Standing constraints** — rules you state once for the whole run ("one heavy job at a time") go in `.claude/teamlead/constraints.md`; the lead is shown the file after every compaction and resume, and every worker gets it at start.
- **Orphaned rows on resume** — resuming a session whose workers were killed lists each row still `running` whose worker never stopped, with the two ways out (wake it with `SendMessage`, or requeue it with `forget`). Nothing is changed for you.
- **Merged means merged** — a task marked merged whose branch still has unmerged commits is
  caught against git, not taken on trust.

Workers are tracked by agent id, so a worker is followed however long it runs, and a worktree
is only flagged once its worker has actually **finished** — a check that fires during normal
work teaches you to ignore it.

A `Stop` hook can only block once per turn, so the worst case is a forced second look, never
a stuck session.

## Linux only

v2 targets **Linux**, deliberately. macOS and Windows are not supported and not planned.

Planning mode watches the plan file with `inotify`, so you edit it in your own editor and the
lead reacts to your changes without you retyping them into chat. Rather than carry a
portability layer for a personal tool, v2 requires it outright.

**Requires:** `inotify-tools`, `git`, `jq`, and access to both Opus and Sonnet — the
workers pick a model family (always its latest version) and a reasoning-effort level.

## Install

```bash
claude plugin marketplace add Ritze03/claude-teamlead-v2
claude plugin install teamlead@teamlead
```

Or run against a local checkout without installing:

```bash
claude --plugin-dir /path/to/claude-teamlead-v2
```

To update later: `claude plugin update teamlead@teamlead`, then restart Claude Code. To get
updates automatically, turn on auto-update for the `teamlead` marketplace in `/plugin` →
Marketplaces (third-party marketplaces have it off by default); Claude Code then checks at
startup and asks you to restart when a new version lands. Check
which build you have with `/plugin`, the `[teamlead vX.Y.Z]` line at session start, or
`jq '.plugins["teamlead@teamlead"]' ~/.claude/plugins/installed_plugins.json` (version and
`gitCommitSha`). See [CHANGELOG.md](CHANGELOG.md).

Then say `/teamlead` — or just ask it to act as a team lead. Activation is per project and
**persists across sessions** until you say `/teamlead stop`.

## Modes

| | |
|---|---|
| **orchestration** | The always-on mode. Board, dispatch, gates. |
| **`/teamlead plan <topic>`** | Interactive planning in a file you keep open in your editor. Scouts first, asks second, never decides the plan is finished — you type "Go". |
| **`/teamlead brainstorm <agents> <iterations> <topic>`** | N independent thinkers × M rounds, overlapping lenses, questions back to you between rounds, a final Opus verify. |
| **`/teamlead superdoc`** | Sets up / audits the agent-facing knowledge base in `superdoc/` (or another folder if you ask for one). `docs/` stays user-facing. |

## What a session looks like

```
$ claude
> act as teamlead for this project
✅ TEAMLEAD ACTIVATED
```

First run in a project asks three questions once (effort direction, hard cap, Opus policy)
and never asks again. Then give it work:

```
> every page needs an intro paragraph and a meta description
```

It writes the task list to the board *before* dispatching, fans out one worker per
independent unit in its own git worktree, and reports back when they land. Ask it something
else meanwhile — the main thread never blocks.

```
> /teamlead status
teamlead — 2 open task(s), 1 worker(s) out
  #3   running   Intro + meta for seasonal.html, about.html [wt/task-3]
  #4   blocked   QC over 3
```

## Commands

| | |
|---|---|
| `/teamlead` | Activate. Persistent, per project. |
| `/teamlead stop` | Deactivate. This exact command is the only phrase that deactivates the mode — loose wordings are deliberately not matched, because a subagent quoting one used to kill the mode. |
| `/teamlead help` | Print the help card. |
| `/teamlead status` | Open tasks, workers still out, and anything the checks would flag. |
| `/teamlead board` | The full board table, inline in the terminal. |
| `/teamlead board clean` | Forget every finished task, and with it the "how it was solved" notes. Open tasks are untouched and ids keep counting up. No confirmation — nothing live is at risk. |
| `/teamlead board drop` | Empty the board completely, open tasks included. It tells you first how many open rows and which workers it is about to stop, then asks once. Workers are stopped; **their worktrees are not touched** — removing those is a separate question it asks afterwards, naming any worktree holding commits you have not merged. The old board is backed up to `.state/board.json.dropped`, which is overwritten by the next drop, so it is one level of undo and no more — and it is a **board-only** undo: the drop also clears the event ledger, which is not backed up, so restoring the file brings back rows with no worker history behind them (a restored `running` task then reads as a worker that is not there). |
| `/teamlead plan <topic>` | Interactive planning — see below. |
| `/teamlead plan continue` | Resume the active plan from where it left off; the way back in after a `/clear`. |
| `/teamlead brainstorm <agents> <iterations> <topic>` | N thinkers over M rounds, then an Opus verify. |
| `/teamlead superdoc` | Set up / audit the agent-facing docs in `superdoc/`. |
| `/teamlead superdoc map` | Print the doc link graph (pages, links in and out) and its findings: dangling links, orphan pages. |
| `/teamlead statusbar` | Show the configured status line and what it renders. Changes nothing. |
| `/teamlead statusbar install` | Install teamlead's status line — see [Status line](#status-line-optional). |
| `/teamlead statusbar uninstall` | Put the status line you had before back. |

## Dials

Asked once per project, stored in `.claude/teamlead/settings.md`, changeable anytime.
Running any of these with no argument re-opens the picker.

| | |
|---|---|
| `/teamlead effort <level>` | `low` · `xlow` · **`medium`** · `xmedium` · `high` · `xhigh` — biases which worker tier gets reached for first. The `x` levels are hard caps, not just a bias. |
| `/teamlead opus <mode>` | **`on-demand`** (Opus only after a Sonnet worker actually fails) · `role-dependant` (Opus first-choice when the role calls for it, ordinary execution still starts on Sonnet) · `always` (every task goes to an Opus worker first-choice, Sonnet is never dispatched, and the effort dial only picks which Opus tier) · `never` (no Opus workers at all — a stuck worker reports its blocker and the lead reasons through it) |
| `/teamlead settings` | Re-opens the picker for both dials at once. |

**Vision is exempt from both dials.** Anything whose input is an image goes to
`tl-opus-medium` automatically — Opus reads images materially better and there's no Sonnet
fallback worth having — but capped below high effort so the exemption stays cheap.

## Planning mode

The mode worth trying first, because it's the one that isn't just delegation.

`/teamlead plan <topic>` creates the file and shows you its **absolute path first** — before
it starts scouting, so you can open it while that runs rather than waiting to find out where
it is. Passing the topic in the command skips the "what are we planning" step entirely. It scouts the repo before asking you anything, then asks. You can
answer in chat *or* type into the file and save — it watches the file and picks up your edit,
promotes it into a decision, and strikes the question.

It never decides the plan is finished. Every turn ends with the same fixed line:

```
Type "Go" if you want me to plan the implementation.
```

"Go" advances exactly one stage — first to the implementation plan, where it **stops again**,
then to execution. Your plan of *what*, and its plan of *how*, are separate approvals.

## Status line (optional)

A plugin **cannot** install a main status line — only your `settings.json` can. So this ships
a segment, and `/teamlead statusbar install` puts it there when you ask:

```
⚑ teamlead 📄 Planning: recipes-section · stage 3/5 working it out · 2 open
```

Each part appears only when it applies, so the line is short almost always and grows exactly
when something needs you:

| | |
|---|---|
| `📄 Planning: <name> · stage N/5 <what it is for>` | Plan mode, which plan, and what the current stage is actually doing. The stage comes from the plan file's header so it disappears at handoff; the label is keyed on the *number* rather than the header prose, which can go stale when a stage is bumped without rewording. Stage 4 adds an amber `Go ⏎` — that stage is finished and waiting on you specifically. A trailing `👀` means the file is being watched right now, so an edit you save will be picked up; it disappears while the agent holds control and is writing. |
| `N open` | Unfinished tasks. |
| `N working` | Workers actually running, paired by agent id — accurate however long they run. Deliberately not called `running`: the board has a `running` state, and when the two disagree that divergence is the bug the reconcile gate catches. |
| `N returned` | **A worker came back and you have not acted on it.** The window where work used to evaporate; amber because it is the one number worth chasing. |
| `N blocked` | Tasks that cannot proceed. |
| `⚠` | A real problem: board/JSON drift, a `merged` task git says is not merged, or two unfinished tasks owning the same path. |

It prints nothing unless teamlead is active in the current project, and resolves a worker's
worktree back to the main checkout so it reads the same everywhere — including in non-git
projects, where worktree resolution is skipped rather than fatal.

### Install it

Run `/teamlead statusbar install`. It edits your global `settings.json` (`$CLAUDE_CONFIG_DIR` or
`~/.claude`) and writes a `settings.json.bak.<timestamp>` backup first. With no status line
configured it installs teamlead's alone; if you already have one it asks once whether to
**combine** (keeps yours and adds teamlead's segment next to it, through a combiner script
`statusline.sh` in the config dir you can add more segments to) or **replace** it. It takes
effect in new sessions. `/teamlead statusbar` shows what is configured, and
`/teamlead statusbar uninstall` restores what you had.

### By hand

If you have no status line yet:

```json
{ "statusLine": { "type": "command",
    "command": "bash \"$HOME/.claude/plugins/cache/teamlead/teamlead/*/hooks/statusline.sh\"" } }
```

**If you already have one, compose — don't replace.** Point `statusLine` at a small script of
your own that runs both and joins the output:

```bash
#!/usr/bin/env bash
in=$(cat)
a=$(printf '%s' "$in" | bash /path/to/your/existing/statusline.sh)
b=$(printf '%s' "$in" | bash "$HOME"/.claude/plugins/cache/teamlead/teamlead/*/hooks/statusline.sh)
printf '%s' "$a"; [ -n "$b" ] && printf ' · %s' "$b"
```

Note the glob instead of a pinned version directory: a hard-coded `.../4.7.0/...` path breaks
silently the next time the plugin updates.

## Seeing what's happening

```bash
python3 <plugin>/scripts/board.py status --project "$PWD"
```

Open tasks, workers still out, and anything the checks would flag.

## State

```
.claude/teamlead/
├── settings.md      effort / opus
├── board.md         live working set
├── constraints.md   standing rules for the run (optional, the lead writes it)
├── plan/            plan files you open
├── brainstorm/      live brainstorm runs
└── .state/          hook-owned, never hand-edited
```

All of `.claude/teamlead/` is gitignored, as is `.claude/worktrees/` (the per-worker git worktrees); both are added to the project's `.gitignore` automatically, unless git already ignores them. The rest of `.claude/` is left alone, so `settings.json`, `agents/` and `commands/` stay shareable.

Nothing is stored in your home folder. Everything is per project.

## Troubleshooting

**The gate blocked me and I disagree.** Say so plainly — *"skipping the worktree check, that
branch is deliberate"* — and it proceeds. It blocks once per turn, never traps a session. If
you're dismissing it repeatedly for the same reason, that's a bug in the check; file it.

**`board.md` looks wrong.** It's generated from `.claude/teamlead/.state/board.json`. Don't
hand-edit it — `board.py render` rebuilds it, and `board.py check` will tell you if the two
have drifted.

**It says a worker is working but nothing is running.** A cancelled or killed agent
emits no stop event, so the ledger counts it until a long timeout. Close it out:

```bash
python3 <plugin>/scripts/board.py forget --project "$PWD"
```

`board.py status` lists the stuck ids first. This appends a `cancel` event rather
than editing history.

**A worker couldn't write somewhere.** Workers are fenced to their own worktree. That's
deliberate: the refusal message tells them to report to the lead instead.

**A tool call was refused by a permission prompt or auto mode.** The lead stops, tells you, and offers the allow rule; see [`docs/permissions.md`](docs/permissions.md).

**A worker's tool call prompts about a symlink or the scratchpad.** The worker touched the
lead's session scratchpad under `/tmp`, which is outside its allowed directories. Since 2.3.1
workers keep scratch files in a git-excluded `.tl-scratch/` in their own worktree; see
[`docs/permissions.md`](docs/permissions.md).

**I edited the plan file and nothing happened.** The watcher is armed at stage 2 of plan
mode. If the session was restarted since, re-enter plan mode on that topic.

**`CLAUDE_PLUGIN_ROOT` is empty in a shell.** It isn't set in the agent's shell, only in
hooks. The absolute path is in `.claude/teamlead/.state/plugin-root`.

**A worker's Bash is refused with "names git in a form too complex to verify".** That is
Claude Code's guard for worktree-isolated agents, not this plugin. It refuses write-capable
Bash (`cp`, `>`) that names an absolute path with `Git` in a segment, such as a plugin
root under `~/GitHubProjects/`, and any `git -C <main checkout>` or `cd <main checkout>`
followed by git. Read-only commands (`cat`, `ls`) on such paths still run. Workers use the
Read and Write tools for plugin files and report to the lead for anything needing the main
checkout. Worktrees have no `.claude/teamlead/.state/`, so briefs carry the literal plugin root.

## License

MIT
