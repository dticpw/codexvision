# Architecture

## Components

CodexVision contains three runtime components:

1. `codexvision.ps1`: command entry, singleton discovery, launch registration, browser opening, and Codex argument forwarding.
2. `codexvision-server.ps1`: persistent local HTTP server, registry, session discovery, binding, JSONL parsing, and API.
3. `codexvision-dashboard.html`: browser UI, session tabs, incremental event fetching, filters, search, unread state, and local persistence.

## Singleton lifecycle

Runtime state is stored in `%LOCALAPPDATA%\CodexVision\server-state.json`.

The command considers a service valid only if:

- the state file can be parsed;
- the recorded PID exists;
- `GET /api/health` succeeds;
- the service API version matches the command version.

Invalid stale state is removed before starting a new hidden PowerShell service. Port 8765 is preferred, with an automatically selected fallback.

## Launch registration

Before the official Codex process starts, the command registers:

```json
{
  "launchId": "random UUID",
  "cwd": "current directory",
  "startedAt": "ISO timestamp",
  "launcherPid": 1234
}
```

The dashboard initially opens with `?launch=<launchId>` and waits for the server to resolve that launch to a session.

## Session discovery and binding

For pending launches, the server scans rollout files created after the earliest pending launch. It reads the first JSONL record and requires a `session_meta` record with:

- `session_id`;
- `cwd`;
- `timestamp`.

Candidate launches must have the same normalized Windows path and a compatible creation timestamp. The closest launch timestamp wins. The completed mapping is persisted in `registry.json`.

After binding, a session is addressed only by its `session_id` and exact server-side file path.

## Incremental JSONL parsing

Each session tracks:

```text
SessionId
Cwd
FilePath
Offset
Events
LastWriteTime
ParseErrors
```

When the file grows, the service seeks to `Offset`, reads new bytes, finds the final newline byte, and decodes only complete UTF-8 JSONL records. An unfinished final line remains unread until the next update.

If the file length becomes smaller than `Offset`, the cache resets because the file was truncated or replaced.

## Event normalization

`Convert-Event` maps current Codex response items into a stable frontend structure:

```json
{
  "index": 1,
  "timestamp": "...",
  "kind": "message | reasoning | tool-call | tool-output",
  "role": "user | assistant | developer | reasoning | tool",
  "title": "...",
  "body": "...",
  "meta": "..."
}
```

Unknown rollout record types are ignored without blocking the session.

## API

Read-only endpoints:

```text
GET /api/health
GET /api/status
GET /api/launch/<launchId>
GET /api/sessions
GET /api/sessions/<sessionId>/events?after=<index>
```

Token-protected endpoints:

```text
POST /api/launch/register
POST /api/shutdown
```

## Dashboard state

The browser polls session summaries once per second. Event requests use the last received event index, so only deltas are transferred.

Per-session UI state is stored in `localStorage` under `codexvision:<sessionId>`.

## Trust boundary

The HTTP listener is local-only. Rollout content is treated as untrusted and escaped before display. Filesystem paths are never accepted directly from browser requests.
