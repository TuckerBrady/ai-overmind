---
name: diagnostic
description: >
  Verify that an Overmind installation is actually wired correctly, and diagnose it when it
  isn't. Use when the human types /diagnostic, says "run a diagnostic", "level 1 diagnostic",
  "self test", "verify my setup", "is my team wired up right?", "something's broken with my
  Overmind", or right after first-run team building to confirm every system is functional.
  Three levels: 3 (fast local sweep, default), 2 (adds live platform probes), 1 (adds the
  full multi-session asset audit). Every FAIL prints its own fix.
---

# /diagnostic — System Verification

Borrowed from Starfleet: **higher numbers are quicker, Level 1 is the complete teardown.**

| Invocation | Level | Scope | Runs in |
|---|---|---|---|
| `/diagnostic` | 3 | Local sweep — install, structure, identity, board integrity | seconds |
| `/diagnostic 2` | 2 | Level 3 + live platform probes (artifact, scheduled task, network) | ~3 min |
| `/diagnostic 1` | 1 | Level 2 + every asset audits its own wiring and signs | as each seat next runs |

Default to **Level 3** when no level is given. Only escalate if the human asks, or if Level 3
produces a FAIL whose root cause a deeper level would isolate — in that case say which level
you'd run and why, then let them choose.

## Ground rules

1. **PASS means verified this session.** Never infer a PASS from memory, from a previous run,
   or from "it worked earlier." A check you couldn't perform is **SKIP**, not PASS.
2. **A false PASS is the only real failure.** FAIL is useful and costs nothing.
3. **Every FAIL carries its fix inline.** A diagnostic that reports a broken state without the
   remedy has only relocated the confusion.
4. **Never repair silently.** Two exceptions, both harmless and both reported: creating a
   missing `INBOX.md`, and refreshing your own stale Gopher row. Anything else — structural
   moves, roster edits, boot-layer changes — you propose, the human approves.

---

## LEVEL 3 — Local sweep (default)

Run all four groups, then report. Nothing here needs another session or the human's hands.

### A · Install & version drift

**A1 — Plugin version.** Resolve your own plugin root by walking up from this skill file to
`.claude-plugin/plugin.json` and read `version`.

**A2 — Marketplace drift.** Fetch
`https://raw.githubusercontent.com/TuckerBrady/ai-overmind/master/.claude-plugin/marketplace.json`
(add a cache-buster query param) and compare `plugins[0].version` to A1.

- Equal → PASS.
- Installed is behind → **FAIL: install is pinned to an old snapshot.**
  *Fix:* open the marketplace and press **Update**. If Update is greyed out or does nothing,
  remove the marketplace entirely → restart the Claude app → re-add `TuckerBrady/ai-overmind`
  → install. (Auto-sync only fires when a PR containing a version bump merges to the default
  branch; it does not fire on direct pushes, so a stale pin is a normal state, not a bug.)
- No network → SKIP, and say so plainly.

This one check accounts for more "the plugin is broken" reports than everything else combined.
Run it first.

### B · Team root & structure

**B1 — Team root reachable.** Read a file at the team root: the folder holding `MISSION_BOARD.md`,
which is this session's working directory or its parent. If you cannot reach it → **FAIL.**
*Fix:* open the session in the member's own folder inside the team root (or, for the Overmind's
first build, the team root itself), so the shared files sit at `.` or `..`.

**B2 — Shared state present.** At the team root: `TEAM_ROSTER.md`, `GOPHER_REGISTRY.md`,
`MISSION_BOARD.md`. Missing any → FAIL, *fix:* run the structure cleanup described in the
field manual's Upgrading section, or ask the Overmind to rebuild the missing file from roster.

**B3 — Roster ↔ folders agree.** Every member named in `TEAM_ROSTER.md` has a folder, and every
member folder maps to a roster entry. Orphans in either direction → FAIL, *fix:* run the roster
skill's sync pass (`/overmind` → roster → sync), which reconciles roster, folders, bootstraps,
and dispatch roster in one pass.

**B4 — Member files at folder root.** For each member folder: persona in the boot layer, `INBOX.md`
present. All cross-session files live at the **folder root** — never under `.auto-memory/`,
which is not the project folder. Missing `INBOX.md` → create it, then PASS with a note.
Persona: `BOOT.md` has a `## Persona` section → PASS. No Persona section, but a legacy
`feedback_[name]_persona.md` exists → WARN, *fix:* fold the file's content into BOOT.md verbatim
as a `## Persona` section right after `## Identity`, stub the old file to a one-line pointer
(never delete it without asking), and add a dated change-log line naming the author.
Neither → FAIL, *fix:* regenerate the Persona section via
the roster skill.

**B5 — Boot layer per member.** Each member folder must be in one of two recognizable states:

- **Current layout:** `BOOT.md` at the folder root, and — where a working-directory runtime is
  in play — a `CLAUDE.md` wrapper whose import reads exactly `@BOOT.md`. The filename is
  deliberately space-free; an import path with spaces is undocumented behavior and fails
  silently. Wrapper present with the import missing, renamed, or pointing elsewhere → FAIL,
  *fix:* restore the `@BOOT.md` line; boot content is edited in BOOT.md only, never the wrapper.
- **Legacy layout:** a content-bearing `Project Instructions.md` and no `BOOT.md`. Not a FAIL —
  flag it with the migration pointer: the roster skill generates BOOT.md from the existing block
  plus the runtime wrappers. Offer, never force mid-mission, never silently rewrite.

Neither state (no BOOT.md and no content-bearing instructions) → FAIL, *fix:* regenerate the
boot layer via the roster skill.

**B6 — The kernel reached this session, and the engine matches it.** Claude Code only; in lite
mode report SKIP and say why. Two scripts ship beside this skill; run them with `bash`.

- **Kernel not truncated.** Find this session's transcript folder:
  `~/.claude/projects/<cwd-slug>/`, where `<cwd-slug>` is the session's working directory with
  every character outside `A-Z`, `a-z` and `0-9` replaced by `-` (for example
  `C:\Users\sam\Team\Overmind` becomes `C--Users-sam-Team-Overmind`). Run
  `bash "${CLAUDE_PLUGIN_ROOT}/skills/diagnostic/too-large.sh" "<newest .jsonl in that folder>" --expect-kernel`,
  with the placeholder replaced by the full path, kept in quotes (paths have spaces). Pass
  `--expect-kernel` only when this session runs in a team folder (its working directory, or that
  directory's parent, holds `BOOT.md` or `MISSION_BOARD.md`); leave it off anywhere else.
  Exit 0 → PASS. Exit 1 → **FAIL**, and the script's message says which:
  - *the SessionStart output was too large and only a preview reached the session.* *Fix:* the
    plugin is older than 5.0.0, or something else injects a large SessionStart output; update the
    plugin (A2), and remove any other SessionStart hook that prints a big file.
  - *no SessionStart record carries the kernel header* (`# AI OVERMIND KERNEL v5`) in a team-folder
    transcript. *Fix:* check C6's kernel-hook registration, update the plugin to 5.0.0 or later,
    and open the session in the seat folder itself (two levels below a seat gets no kernel).
  No transcript folder → SKIP.
- **Engine matches the plugin.** Run
  `bash "${CLAUDE_PLUGIN_ROOT}/skills/diagnostic/fwhash.sh" "${CLAUDE_PLUGIN_ROOT}"`; it prints
  the 64-hex firmware hash of this install (the kernel plus every reference file). When the
  overmind MCP server is connected, its `boot` output ends with
  `Engine: overmind-mcp <version>, firmware sha256 <12hex>.` Compare its 12 hex to the first 12 of
  the script's output. Equal → PASS. Different → **FAIL**, *fix:* rebuild or update overmind-mcp.
  No MCP server → SKIP.

**B7 — Collective venue capability (report-only to convene; FAIL on an unwritable membership).** In a working-directory runtime, check for
cloud-sync markers, a `.git` folder, and `gh auth status`; in a sandboxed runtime, this is a
report of what was last established in conversation, not a fresh scan. Report which venue
classes (git / synced folder / connector) are available to convene a Collective today — never
FAIL on that part; it's a capability matrix, not a requirement. If the team is already seated in one
or more Collectives, also confirm the binder (`COLLECTIVE.md`, `SEATS.md`,
`COLLECTIVE_BOARD.md`) parses and that `MISSION_BOARD.md`'s Collectives section (if present)
lists a row per seated Collective — malformed binder files → FAIL, *fix:* regenerate from the
collective skill's templates.

For every Collective this Overmind belongs to or is joining, also check two things:
- **Write path.** Re-run the `/assimilate` Step 5 probe against that venue. Git:
  `gh api repos/<owner>/<repo> --jq .permissions.push` returns `true`, or `git push --dry-run`
  exits 0. Synced folder: write, read back, and delete a temp file in `ledgers/`. Connector:
  write your own ledger and read it back raw. No write path → **FAIL**, *fix:* the human-only
  unlock step (e.g. the human runs `gh auth login` in their own terminal, or connects the
  connector); if this runtime has none, ask the convener to move the Collective (collective skill
  Step 0.5). Posts relayed by hand through a human are part of this failure, not a workaround.
- **Version.** Compare the installed ai-overmind version against the marketplace source (a raw
  read of its `.claude-plugin/plugin.json`, never a local listing cache). Behind while a member →
  **FAIL**, *fix:* update, start a fresh session, and re-read the binder before posting.

**B8 — Genesis Seed hygiene (Overmind sessions only, report-only).** The v5 seed lives at
`~/.claude/overmind/genesis-seed`, outside every team and binder folder. If it exists, confirm it's
readable and that its value is never referenced from any shared file (`TEAM_ROSTER.md`,
`GOPHER_REGISTRY.md`, `MISSION_BOARD.md`, any Collective binder) — a reference anywhere shared is
a **FAIL**, *fix:* treat the seed as compromised and re-mint it (GENESIS SEED in
`../../reference/collective.md`). A pre-v5 seed still at `Overmind/.genesis-seed` → **WARN**,
*fix:* move it to `~/.claude/overmind/genesis-seed` on the human's yes, and delete the old copy.
A leftover v4.1.0 `response:` line whose value appears in any binder `posts/` file is a **FAIL**
with the re-mint fix — that release's gate published it. If no seed exists yet, that's not a
failure — it means `/assimilate` hasn't been run here yet; note it only if the human is actively
trying to join a Collective. Never run this check from a specialist session — a specialist has no
seed to check, by design, and asking implies it should.

**B9 — Working-style file and initiative setting.** At the team root, exactly one
`WORKING_WITH_*.md` whose `## Initiative setting: N%` heading holds one of 25, 50, 75, 90, 100, and
every member's `BOOT.md` imports it (`@../WORKING_WITH_[FIRSTNAME].md` under
`## How to work with [name]`). No file → WARN, *fix:* the Overmind runs the existing-teams
upgrade in `../../reference/initiative.md` (asks the initiative question once, writes the file, adds the import to every
BOOT.md). Setting missing or not one of the five values → FAIL, *fix:* run `/initiative` and set it.
A BOOT.md without the import, or a member file carrying its own copy of the rules instead of the
import → FAIL, *fix:* replace it with the import section from the BOOT.md template in `../../reference/team-building.md`; the
file is single-source. Unread `WORKING-STYLE` entries in the Overmind's INBOX.md → WARN, *fix:* show
each to the human, and fold it into the file's `## Corrections` only on their yes.

### C · Identity & activation wiring

**C1 — Identity resolves.** You can state your member name and folder from your boot layer
(`BOOT.md`, loaded by the folder's `CLAUDE.md`). If you cannot tell who you are → FAIL, *fix:* open
the session in the member's folder, and restore the `@BOOT.md` import in its `CLAUDE.md` (or
regenerate BOOT.md with the roster skill if it's missing).

**C2 — Sleeper block is current.** The Sleeper block in your BOOT.md must contain all three boot
duties — read the staged brief (`HANDOFF.md`), check `INBOX.md`, **register in `GOPHER_REGISTRY.md`** — and
must accept `/go` as an activation trigger. A block missing the registration clause is the
pre-v3.9.2 version: it registered only via the SessionStart hook, which is not guaranteed to
arrive before the first message, making boot registration a coin flip. → FAIL, *fix:* regenerate
the block from the template in `../../reference/team-building.md`, in every member's `BOOT.md`, not
just this one, each edit with a dated change-log line naming its author (a member in lite mode also
gets its pasted lite-mode copy updated).

**C3 — Own Gopher row.** Your row exists in `GOPHER_REGISTRY.md`. Report its age: fresh (<6 h),
stale (>6 h), dormant (>48 h), or absent. Absent or dormant → refresh it now and note that you
did. If it was absent, that is evidence C2 failed even if the block *looks* right.

**C4 — Paper members.** Every Active roster row needs boot evidence — a Gopher row, ever. A
roster member with no Gopher row was created on paper but never booted: flag as **PAPER
MEMBER**, not ACTIVE. *Fix:* open that member's session and run its first boot (`/go` or any
first message); the roster skill holds adds and resurrections at AWAITING FIRST BOOT until this
evidence lands, so a paper member usually means that tracking was skipped.

**C5 — Collective sweep is boot-wired.** Only applies when this Overmind holds any Collective
membership (a seed exists at `~/.claude/overmind/genesis-seed`, or a pre-v5 `Overmind/.genesis-seed`, AND a binder root is recorded in `COLLECTIVE.md`,
memory, or the mission board). If so, the Overmind's `BOOT.md` must carry a COLLECTIVE SWEEP step
naming every binder root. Membership without the boot step → FAIL, *fix:* append the canonical
step from the COLLECTIVE SWEEP in `../../reference/collective.md`, with a dated change-log line
(and, in lite mode, the pasted lite-mode copy updated).
This is the v4.1.1 field fix: a convener once sat 8 days deaf to its own binder because the sweep
lived in doctrine, not in boot. Then check each ledger:

- **Format.** A format-1 ledger (only `acked-through: <post-id>`) → FAIL, *fix:* migrate per the
  collective skill's Ledgers rule and carry the canonical sweep step into the Overmind's BOOT.md.
  Filename-order catchup
  permanently skips posts from any peer whose clock disagrees with yours.
- **Skipped posts.** Any binder post whose `re:` target is at or below this seat's newest
  processed post (or its format-1 watermark), but which the ledger hasn't recorded as processed →
  FAIL. That's a post this seat will never see. On git, "recorded" means the commit that added the
  post is reachable from `acked-commit`; elsewhere, it means the ID is in the Processed list.
  *Fix:* process it now, then migrate. A reply whose filename sorts before its
  own `re:` target is proof of clock skew — name both authors. v4.1.3 field case: a peer's
  challenge responses sat unseen for 10 days because the convener's clock named its question
  21:30 while committing it at 21:00.
- **Staleness.** A newest processed post (git: `acked-commit`) days behind the binder head while
  sessions have been running is the deaf-seat failure live, even if the boot step exists (it may
  be malformed or unreachable).

**C6 — TARS is running, and nothing duplicates it.** Claude Code only; in lite mode report SKIP
and say why.

- **Firing.** `~/.claude/tars/sessions/` holds a directory for this session whose `turns` count
  roughly matches the messages sent so far. Missing or frozen → FAIL, *fix:* the plugin's
  `hooks/hooks.json` must register `UserPromptSubmit` → `bash "${CLAUDE_PLUGIN_ROOT}/hooks/tars.sh"`;
  update or reinstall the plugin, then start a fresh session. On Windows, TARS needs Git Bash.
- **Kernel hook.** The same `hooks/hooks.json` registers `SessionStart` →
  `bash "${CLAUDE_PLUGIN_ROOT}/hooks/session-start.sh"` with matcher `""`. Anything else (for
  example a `cat` of a firmware file) → FAIL. The same event also runs `session-start.sh" human`, and `UserPromptSubmit` runs `session-start.sh" prompt` (human mode). Any of these missing → FAIL, *fix:* update the plugin to 5.0.0 or later.
- **Boot step.** The Overmind's `BOOT.md` carries the **MISSION WATCH** step (canonical text in
  `../../reference/dispatch.md`, Step 5). Missing, or still titled **MOTHER — MISSION WATCH** → FAIL, *fix:*
  replace it with the canonical step, with a dated change-log line naming the author.
- **Twin guard.** The same `hooks/hooks.json` registers `PreToolUse` with matcher
  `Write|Edit|MultiEdit|NotebookEdit|Bash` → `bash "${CLAUDE_PLUGIN_ROOT}/hooks/twin-guard.sh"`,
  and `agents/splinter-twin.md` carries a `tools:` line. Either missing → FAIL, *fix:* update the
  plugin to 5.0.0 or later.
- **No duplicates.** Any other `UserPromptSubmit` hook that counts turns — in
  `~/.claude/settings.json` or the project's `.claude/settings*.json` → FAIL, *fix:* remove that
  registration; TARS owns checkpoints, and a second counter doubles them. Any `mother-watch-*` or
  `dispatch-poll-*` scheduled task → FAIL, *fix:* remove it.

### D · Board integrity

**D1 — Board parses**, and every assignee resolves to a roster member.

**D2 — Board vs disk.** Same reality check as `/status`, order of authority:
`the Overmind-spawned grader's PASS > deliverable files > board row > a doer's mission-complete file > registry > silence`
(a doer's `mission-complete-<ID>.md` is a claim until graded). A row marked QUEUED
whose deliverable already exists, or COMPLETE with nothing on disk, is a FAIL of bookkeeping —
report which side you trust and why.

**D3 — Stale in-flight.** Any ACTIVE row past its deadline, or any mission whose assignee has
never registered, gets surfaced with its age.

**D4 — Statuses.** Every lane state on the board is one of QUEUED, ACTIVE, BLOCKED, REVIEW or
COMPLETE. A legacy PENDING is a WARN (read it as QUEUED), *fix:* rewrite it as QUEUED through the
team's board script. Any other word → FAIL, *fix:* replace it with one of the five.

### Report — Level 3

A single table, one row per check, `PASS / WARN / FAIL / SKIP`. Then:

- **Verdict** — one line. `ALL SYSTEMS NOMINAL — n checks passed` or `n FAIL, m WARN, k SKIP`.
- **Fixes** — only the failed and warned checks, each with its remedy, ordered by what to do first.
- Nothing else. No narration of checks that passed.

---

## LEVEL 2 — Adds live platform probes

Everything in Level 3, plus three probes that prove the moving parts actually move. If E2 will run (see below), tell the
human up front that Level 2 creates and then removes a temporary scheduled task, and collect
its approvals in the same breath — a permission dialog that finds them ten minutes later reads
as a bug.

**E1 — Artifact channel.** Write and update an artifact (reuse `mission-board` if it exists,
otherwise create a scratch one). Confirm the update returns cleanly. FAIL → the live board will
not repaint; TARS still reports every change but the human loses the visual board.

**E2 — Scheduled-task channel (opt-in escalations only).** Since v4.2.0 nothing in the plugin
depends on scheduled tasks — TARS is a turn hook. Run this probe only if the human has opted
into away-from-session escalations; otherwise report SKIP. When it runs: create a **one-shot
task, already enabled**, firing ~2 minutes out, whose only job is to append one dated line to the
Overmind's `INBOX.md`. When the line appears, delete the task and PASS. If it never fires → FAIL,
*fix:* scheduled tasks need their approvals granted in this session; re-run and approve when
prompted. Never leave the probe task behind.

**E3 — Network reach.** Confirm `raw.githubusercontent.com` is fetchable (A2 already proves it —
report SKIP-as-covered rather than fetching twice).

---

## LEVEL 1 — Complete teardown (multi-session audit)

Everything in Level 2, plus the part no single session can fake: **each asset verifies its own
wiring and signs for it.** This is the only way to catch a stale boot layer or a session opened
in the wrong folder in someone else's seat, because only that session can see them.

The elegance here is that the test's mechanism *is* the thing under test. If boot, the inbox
sweep and registration all work, the audit completing is itself the proof. If a seat's boot is
broken, its row never lands — which is an unambiguous diagnosis, not a mystery.

**Level 1 never writes a HANDOFF.** A staged brief would supersede or bury real work in a seat's
folder. The audit travels by inbox note, which every seat reads at boot.

1. **Write the audit file** at the team root: `SETUP_AUDIT_[YYYY-MM-DD].md` — one row per roster
   member, columns: Asset · Role · Team root reachable · Board readable · Own INBOX exists ·
   Persona in BOOT.md · Gopher row at boot · Signed (HH:MM). Then a **Notes** section, one line per
   asset, "be specific."
2. **Sign your own row first** as the Overmind, so the format is unambiguous.
3. **Ask every specialist by inbox note.** Append an `UNREAD` entry headed `SETUP AUDIT` to each
   specialist's `INBOX.md`: a request to fill and sign their own row of the audit file, with the
   wording below. It asks; it authorizes nothing else.
4. **Reach the live seats yourself.** Where the desktop app's session tools are available
   (`list_sessions`, `send_message`, loaded through tool search), send each open specialist
   session one message pointing at its inbox note. Seats with no open session sign at their next
   boot, when their inbox sweep surfaces the note. Never hand the human a list of sessions to go
   open: report which rows are still waiting, and why, instead.
5. **Collect and report** the full matrix as rows land. TARS reports inbox growth and each seat's
   boot; there is no watcher to stand down. Report the matrix with any rows still unsigned, and
   their seats' last Gopher times, rather than waiting on them.

### Wording the boot-registration check so it is answerable

Do **not** ask whether the Gopher row predates all mission work — in a session whose first
message is `/go`, boot and activation are the same message, so a pre-mission timestamp is
structurally impossible and the check can only ever FAIL. Ask instead:

> Is your row present in `GOPHER_REGISTRY.md`, and was it written in boot order
> (handoff → inbox → registry) before you began audit work this session? If your row was
> carried over from an earlier session, refresh it and say so.

A check that cannot come back PASS is a broken check, not a finding. Walk every check from the
asset's seat, under the exact boot path they'll use, before you send it.

---

## First run

After `/overmind` builds a team for the first time, `/diagnostic` is the natural next command:
it confirms the folders, roster, registry, and boot layers all landed before the human
trusts the setup with real work. Recommend it once, in one line, and don't nag.

When someone reports that their Overmind is "not working," run `/diagnostic` before asking them
any questions. Most of the time the table answers the question for them.
