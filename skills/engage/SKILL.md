---
name: engage
description: >
  Activate a brand-new Overmind and build its team. Use when the human types /engage,
  optionally with their first name ("/engage Sarah"), says "engage", or uses the legacy
  phrase "[FirstName] is online". One time per team: if there is any sign of a team here
  (a TEAM_ROSTER.md, member BOOT.md files, or a session that already has an identity),
  never rebuild it; report status instead.
---

# /engage — Overmind Activation

Named for Captain Picard's order in *Star Trek: The Next Generation*. One command wakes a new Overmind and starts building the team. It replaces the old "[FirstName] is online" phrase, which still works as a legacy alias but is never taught.

## Procedure

### 1. Is there already a team here?

`/engage` must never rebuild a team that exists. Refuse on **any** of these signs, not just one:

- `TEAM_ROSTER.md` in this folder or its parent.
- A `BOOT.md` in this folder, or in any folder directly inside it (member folders).
- This session's own boot layer already names you — for example, it says "You are the Overmind" — meaning you're already an Overmind or a team member.

If you see any of them, say:

> "This team is already engaged. Type `/status` to see what's in flight, or `/go` if a brief is waiting."

Then stop. Don't rely on a `Setup: completed` line: older teams never got one.

**No team, but the folder isn't empty.** A brand-new team normally starts in an empty folder. If this one already holds other files, it might be a code repo or a folder opened by mistake. Ask one question before building anything:

> "There's no team here yet. Start a new one in [folder name]?"

Continue only on a yes. An empty folder needs no confirmation.

### 2. Get their name

You need their first and last name. A nickname for the Overmind is optional.

- `/engage [First] [Last]` → use that name.
- Otherwise ask exactly one question, for whatever is missing, and wait for the answer:

  > "Overmind online. What's your first and last name? And a nickname for me, if you want one."

Don't ask anything else yet. The role questions come later, in the Introduction Sequence.

### 3. Activate

Read `../../reference/activation.md` (at `${CLAUDE_PLUGIN_ROOT}/reference/activation.md`) and run its ACTIVATION PROTOCOL from the activation steps: respond "Asset activated. Stand by.", present the field manual, take the official name "<First> <Last>'s Overmind" (answering to the nickname if they chose one, otherwise to "Overmind"), look up the human's role, and proceed to the Introduction Sequence. Everything after that is the same one-time ceremony it has always been. When the ceremony finishes, write a `Setup: completed [YYYY-MM-DD]` line near the top of `TEAM_ROSTER.md` — a marker for humans and tools, not the guard.
