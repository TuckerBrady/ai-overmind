# Remote seats: overmind-mcp over HTTP

Design note, 2026-11-28. Replaces the OPS-215 trial bridge (`tools/nolan-mcp-http/bridge.mjs`, a
Node wrapper around the stdio binary, pointed at a hand-made mirror folder, published on a
cloudflared quick tunnel).

## Goal

A cloud AI (first: a Grok Bot, seat Rook) joins the team as a seat by adding one remote MCP
connector: a URL and an `Authorization: Bearer <token>` header. It boots, reads its own missions
and mail, and does its own paperwork. It never sees another seat's files, and nothing from the
household, finance or family folders can leave the machine through it.

## Shape

```
cloud AI  --HTTPS-->  tunnel (stable hostname)  -->  127.0.0.1:8765/mcp  overmind-mcp --http
                                                                          |  one token = one seat
                                                                          v
                                                                      team root (read)
                                                                      _Team/team.py (writes)
```

One process, no Node, no mirror. `overmind-mcp --root <team> --http 127.0.0.1:8765 --remote
remote.json` serves Streamable HTTP at `/mcp`. Without `--http` the binary is the same stdio server
as before, read-only, unchanged.

## 1. Transport

- The Go SDK's `StreamableHTTPHandler` in **stateless** mode. Each POST is a complete exchange:
  no `Mcp-Session-Id` is issued or read, nothing is kept between requests. Grok opens a fresh MCP
  session (initialize) for every tool call, so per-session state would be thrown away anyway, and
  a stateless server scales to any client behaviour. GET and DELETE return 405.
- The listen address must be loopback (`127.0.0.1`, `::1`, `localhost`). The only way in from
  outside is the tunnel, which connects to loopback. A non-loopback address is refused at start.
- **Host allowlist.** The SDK's DNS-rebinding guard rejects a loopback connection whose Host is not
  localhost, which is exactly what a tunnel delivers, so that guard is turned off and replaced by
  an explicit list: `allowed_hosts` in the config plus the loopback listen address. Any other Host
  gets 403 before auth runs.
- Request bodies are capped at 1 MiB (the trial bridge's limit).

## 2. Auth: one token, one seat

- Every request needs `Authorization: Bearer <token>`. Missing or wrong: 401 with
  `WWW-Authenticate: Bearer`, an empty body, and a log line that says `401` and nothing else.
- `remote.json` maps seats to where their token lives:

  ```json
  {
    "allowed_hosts": ["mcp.example.com"],
    "seats": [{ "seat": "Rook", "credential": "nolan-mcp/Rook" }]
  }
  ```

  `credential` is a generic credential's target name in **Windows Credential Manager**; the token
  is its password blob, read once at start through `CredReadW`. `token_file` is accepted instead
  for macOS and Linux (and tests); it is the weaker option and the docs say so.
- Tokens must be at least 32 characters and unique across seats. Only their SHA-256 is kept in
  memory. Each request's token is hashed and compared against every seat's hash in constant time,
  so the match does not leak through timing.
- A token is never logged, never echoed in an error, never written to disk by the server.
- `overmind-mcp --issue-token nolan-mcp/Rook` (Windows) makes a 256-bit random token, stores it in
  Credential Manager under that target, and prints it once so the human can paste it into the AI's
  connector header. Re-running it rotates the token; restart the server to pick it up.

## 3. Seat scoping (no mirror folder)

The token decides the seat. The server built for a request is locked to it:

| Tool | Remote behaviour |
|---|---|
| `boot` | Only this seat. `@` imports load only from inside the seat's own folder; anything else (for example `../WORKING_WITH_TUCKER.md`) is replaced by a "not loaded" marker. |
| `roster` | Only this seat's own row. Other seat names and folders are not disclosed. |
| `board` | Only rows this seat owns or is assigned, always. |
| `handoff`, `inbox` | Only this seat. |
| `firmware` | Unchanged (public doctrine shipped in the binary). |
| resource, prompt | Only this seat. |

Naming any other seat, a folder name, or an `_`-prefixed folder is an error that says the
connection is scoped. The team root's path never appears in output (the existing redaction).
Everything else in the team root, including `_Family/` and the other seats' folders, is never
opened in remote mode, because every read goes through a seat-scoped call.

- **Confined to the seat folder.** In remote mode every path the seat's tools touch (BOOT.md, its
  imports, INBOX.md, both HANDOFF.md copies, the inbox write) must resolve, through links and
  junctions, inside the seat's own folder, not just inside the team root. A link from the seat's
  folder to another seat's INBOX.md or into `_Family/` is refused. The seat folder itself must be
  a real folder, not a link. The board is the one root file read, through the seat's own rows.
- **Re-resolved on every call.** The seat is looked up again by its folder on each request. If it
  has been retired, renamed or made ambiguous since start, every call is refused until the server
  is reconfigured.
- On a scoped connection, tool and prompt descriptions suggest no seat names.

The server instructions in remote mode name only the scoped seat and tell the model to boot as it.

## 4. Write tools (remote mode only)

| Tool | What it does | Goes through |
|---|---|---|
| `board_note(id, text)` | Appends a dated note to one of this seat's rows (owner or assignee) and stamps Last Touched. | `team.py board note <ID> <text> --as <seat>` |
| `gopher_set(challenge, response)` | Refreshes this seat's own Gopher row. | `team.py gopher set <seat> --challenge=... --response=... --as <seat>` |
| `inbox_mark_read(header)` | Marks this seat's inbox entries with that exact header READ. | The server itself (see below) |

- Ownership is checked in the server, before team.py runs: the row must be in this seat's own
  board rows. A seat cannot note another seat's mission, set another seat's Gopher row, or touch
  another inbox; there is no argument that names a seat.
- team.py is run as `python <root>/_Team/team.py ...` with an argument list, never a shell, under
  a 45 second timeout, longer than team.py's own 30 second SQLite busy timeout, so the deadline
  cannot fire while team.py is only waiting for the lock. The script path is resolved inside the
  team root. A batch-file interpreter (`.bat`, `.cmd`) is refused in the config, because cmd.exe
  would reparse the arguments. A team without `_Team/team.py` gets no `board_note` or
  `gopher_set`.
- Text is cleaned before it is passed on: newlines, tabs and control characters become spaces,
  `|` and `*` are removed (they would break the board's Markdown table and team.py's bold stamp),
  leading `-` is trimmed so no value can parse as a flag, and length is capped (note 500,
  challenge and response 200 characters each).
- **Inbox READ is the one write that does not go through team.py**, because team.py has no inbox
  command (INBOX.md files are plain Markdown that seats edit directly). The server rewrites only
  the matching `## ` header lines, using the same parse and A-8 status rule as the `inbox` read
  tool (an `UNREAD` token becomes `READ`; an untagged header gets ` — READ` appended), writes a
  temp file beside INBOX.md and renames it into place. It re-reads the file just before the
  rename and retries if a seat edited it meanwhile. If team.py gains an `inbox read` command, this
  should move to it.
- **Accepted risk: a narrow lost-append window.** An entry appended by hand in the instant between
  that re-read and the rename is lost. A lock file would not close it, because the seats that
  append to INBOX.md edit it directly and take no lock. The window is microseconds, the writer is
  one remote seat marking its own mail, and the sender still has the entry in its own session. If
  team.py ever owns inbox writes, the lock moves there and this goes away.
- Status changes, new rows, archive, handoffs and ledger rows are deliberately not exposed. A
  remote seat reports; the Overmind decides.

The remote runtime note at the end of every boot lists these writes and what is still unavailable.

## 5. Stable address

A quick tunnel's URL changes on every restart, and every change means re-pasting the connector.
Recommended: a **named Cloudflare tunnel** on a hostname the human owns.

1. Once, by the human (account steps): `cloudflared tunnel login`, then
   `cloudflared tunnel create nolan-mcp` and
   `cloudflared tunnel route dns nolan-mcp mcp.<their-domain>`.
2. `~/.cloudflared/config.yml` (template in `mcp/remote/cloudflared.yml`):
   ```yaml
   tunnel: nolan-mcp
   credentials-file: C:\Users\<you>\.cloudflared\<tunnel-id>.json
   ingress:
     - hostname: mcp.<their-domain>
       path: ^/mcp$
       service: http://127.0.0.1:8765
     - service: http_status:404
   ```
   Only `/mcp` is forwarded; every other path is a 404 at Cloudflare's edge.
3. `cloudflared service install` runs the tunnel as a Windows service, so it survives reboots.
   overmind-mcp itself runs at logon (Task Scheduler), with `allowed_hosts: ["mcp.<their-domain>"]`.

The connector URL is then `https://mcp.<their-domain>/mcp`, fixed for good. No domain on
Cloudflare? **Tailscale Funnel** gives a fixed `https://<machine>.<tailnet>.ts.net` for free
(`tailscale funnel --bg 8765`); same allowlist rule. Either way the server listens on loopback and
the tunnel is the only door. Optional extra layer for a named tunnel: a Cloudflare Access service
token as a second header; Grok's connector accepts extra headers.

## Threat notes

- **Token leak** = that one seat's view and three narrow writes, nothing more. Rotate with
  `--issue-token`, restart.
- **Log forging**: caller-supplied method and tool names are quoted in the log; arguments are
  never logged.
- **Brute force**: 256-bit tokens; not feasible. No rate limit in v1; Cloudflare's edge limits
  apply in front.
- **Prompt injection through the remote AI**: it can only do what its token allows. Writes are
  append-a-note, mark-read and its own Gopher row; nothing pushes, merges, spends or sends.
- **Seat folder content is the seat's to see.** Anything placed in a remote seat's folder is
  readable by that AI. Keep private material out of it.
- The read-path gaps already accepted in README (hard links, resolve-then-open race) still need
  local write access to exploit, which a remote seat does not have.

## Out of scope

OAuth (Grok takes a bearer header), multi-machine hosting, write tools in stdio mode, and the
OPS-212 rename of the binary (this change keeps the `overmind-mcp` name so the rename stays a
pure rename).

## Retiring the trial bridge

After this ships: stop `bridge.mjs` and the quick tunnel, delete `~/.nolan/grok-mirror`, move the
token into Credential Manager (`--issue-token`, which rotates it), update Rook's connector URL once
to the stable hostname, and update Rook's BOOT.md, which still says the connector is read-only.
