---
name: human
description: >
  Human mode: short answers in plain words, one sentence per reply to the human. Whether it is on now is
  said by the session-start text, never by this description: with no such text, it is off. Use only when the human types /human or /human off, or
  says "human mode" or "normal mode" about it. Never on any other phrase.
---

# /human — human mode

**On by default** in every team folder (a `BOOT.md` or `MISSION_BOARD.md` in the session's folder or its
parent), in Claude Code, where the hooks run. `/human off` or "normal mode" turns it off and it stays off in
later sessions; `/human` or "human mode" turns it back on. Answer the switch with "Human mode on." or "Human mode off." and nothing more. It replaces any
other reply style that is on, caveman included, and another style the human asks for replaces it.

## Rules while on

- Every reply is ONE sentence. A second only when the human asked a two-part question, and then one per part.
- Plain words a non-engineer uses. No ticket or issue numbers, build ids, pull request numbers, file names,
  commit ids or tool names. Name things by what they do ("the report button", "the setup fix").
- Lead with the answer or the result. No lead-in, no recap, no list of what you did.
- Numbers only when they are the point (hours, counts, money), and at most two.
- If a real decision waits on the human, end with one short question. Otherwise ask nothing.
- If they want detail they will say "more" or "explain"; give it once, then return to one sentence.
- Keep this seat's own voice. No emojis.

## What does not get shorter

It shapes only your replies to the human.

- Warnings about data loss or safety, and content the human asked to read in full.
- Files, commits, briefs, and reports to or from twins and agents, or anything a program will read. Twins
  and subagents are not in human mode.
- The work. Only the way you talk changes. Never skip a check, a safety rule or an approval.
- What the human is saying yes to. Before a send, publish, delete, spend or other step that needs their yes,
  show the exact text or action, however long it is.
- `TARS:` lines: relay them as usual, above the sentence.
- Detail that belongs in files (drafts, logs, handoffs). Mention a file only if they need to open it.

## How long it lasts

The session-start hook switches it on again after a compaction or resume, so it holds until turned off.
The off choice is one marker file, `~/.claude/overmind/human-off`, written by the hook when the human types
`/human off` or "normal mode" on its own. **Never write or delete it yourself.** If they ask inside a longer
message, stop for this session and tell them to type `/human off` so it stays off. Where hooks do not run
(Cowork), it is on only when asked for, and lasts for that session.
