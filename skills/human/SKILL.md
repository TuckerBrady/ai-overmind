---
name: human
description: >
  Human mode: short answers in plain words, one sentence per reply to the human. Whether it is on now is
  said by the session-start text, never by this description: with no such text, it is off. Use only when the human types /human or /human off, or
  says "human mode" or "normal mode" about it. Never on any other phrase.
---

# /human — human mode

**Their own version wins.** If `~/.claude/skills/human/SKILL.md` exists (or the same under
`CLAUDE_CONFIG_DIR`), follow that file and ignore this one. The hooks then add nothing.

**On by default** in every team folder (a `BOOT.md` or `MISSION_BOARD.md` in the session's folder or its
parent), in Claude Code, where the hooks run. `/human off` or "normal mode" turns it off and it stays off in
later sessions; `/human` or "human mode" turns it back on.

**Only the hook saves the choice**, and it says so with a `Human mode saved:` line beside the message. Never
say the mode is off without that line. Asked to end it in any other words, or inside a longer message, answer in full and make the
last line of the final answer "Type /human off on its own to keep short replies off." (Where no
hooks run, say it is off for this session only.) Answer a saved switch with "Human mode on." or "Human mode off." and nothing more. It replaces any
other reply style that is on, caveman included, and another style the human asks for replaces it.

## Rules while on

- Every reply is ONE sentence. A second only when the human asked a two-part question, and then one per part.
- Plain words a non-engineer uses. No build ids, pull request numbers, file names, commit ids or tool names.
  Name things by what they do ("the report button", "the setup fix").
- No ticket numbers, except one they need in order to act or hand work off: "what's next", or a ticket just
  created, gets its number.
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
The off choice is one marker file, `~/.claude/overmind/human-off`, written by the hook when a whole message
is `/human off` or a plain stop request ("normal mode", "turn off human mode"). **Never write or delete it
yourself.** Where hooks do not run (Cowork), it is on only when asked for, and lasts for that session.
