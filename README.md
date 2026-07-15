# CodexVision

CodexVision is a local, persistent, multi-session monitor for the Codex CLI on Windows.

Run `codexvision` from different project directories and view every Codex session in a dedicated browser tab. A single background service incrementally reads Codex rollout JSONL files, so active sessions remain isolated and continue updating independently.

## Features

- One persistent background service for all Codex terminals
- Automatic `cwd` and `session_id` binding
- Separate browser tabs for sessions from different folders
- Incremental JSONL reading instead of full-file reparsing
- User, assistant, developer, reasoning, tool-call, and tool-output views
- Per-session search, filters, unread counts, collapsed state, and scroll position
- Local-only HTTP service bound to `127.0.0.1`
- No Python, Node.js, browser extension, or online CDN dependency
- Windows PowerShell 5.1 compatible

## Requirements

- Windows 10 or later
- Windows PowerShell 5.1 or PowerShell 7
- Codex CLI available as the `codex` command
- A browser

## Installation

Clone or download this repository, then run:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\install-codexvision.ps1
```

The installer creates a small command shim in `%APPDATA%\npm`, which is commonly already on PATH when Codex was installed with npm.

Open a new terminal and verify:

```powershell
codexvision status
```

If `%APPDATA%\npm` is not on PATH, either add it or pass another PATH directory:

```powershell
.\install-codexvision.ps1 -InstallDirectory C:\Your\Path\Directory
```

## Usage

From the first project:

```powershell
cd E:\projects\alpha
codexvision
```

From another terminal:

```powershell
cd E:\projects\beta
codexvision
```

CodexVision opens the dashboard and starts the official Codex CLI in the current terminal. The dashboard adds one session tab for `alpha` and another for `beta`. New events continue to update in their corresponding tabs.

Pass arguments to Codex after `--`:

```powershell
codexvision -- --model your-model-name
```

The original `codex` command is not replaced.

## Service commands

```powershell
codexvision status
codexvision open
codexvision sessions
codexvision restart
codexvision stop
```

The preferred dashboard address is:

```text
http://127.0.0.1:8765/
```

If port 8765 is occupied by another program, CodexVision selects an available port and stores it in its local state.

## How it works

```text
codexvision command
      |
      +-- starts or reuses one local server
      +-- registers launchId + cwd + timestamp
      +-- opens the dashboard
      +-- runs the official codex command
                    |
                    v
           Codex creates rollout JSONL
                    |
                    v
       server reads session_meta.session_id + cwd
                    |
                    v
       launch is permanently bound to the session
                    |
                    v
       dashboard receives incremental session events
```

CodexVision does not select the globally newest rollout file after a session is bound. Every dashboard tab requests events by `session_id`, preventing newer terminals from taking over older tabs.

See [docs/architecture.md](docs/architecture.md) for the detailed design.

## Local state

CodexVision stores runtime data under:

```text
%LOCALAPPDATA%\CodexVision\
```

Files include:

- `server-state.json`: PID, port, service version, and local control token
- `registry.json`: persisted launch/session/file bindings
- `server.log`: lifecycle, binding, and error messages
- `server.previous.log`: rotated previous log

The service log does not intentionally duplicate conversation bodies or tool output.

## Resource usage

CodexVision uses one Windows PowerShell process. The PowerShell runtime accounts for most of its memory usage. Idle CPU usage should remain low because unchanged rollout files are not reparsed.

For each session, the server remembers a byte offset and reads only complete JSONL lines appended after that offset. Multiple dashboard tabs reuse the same server-side cache.

## Project structure

```text
codexvision.ps1                 Command entry and service lifecycle
codexvision-server.ps1          Local HTTP service and event parser
codexvision-dashboard.html      Multi-session dashboard
install-codexvision.ps1         Command installer
uninstall-codexvision.ps1       Command uninstaller
docs/                           Architecture and maintenance documentation
tests/                          PowerShell integration tests and fixtures
.github/workflows/              Windows CI
```

## Development

Run the integration test:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-CodexVision.ps1
```

The test checks:

- PowerShell syntax for all scripts
- Local server startup and health
- Launch-to-session binding by `cwd`
- Initial event parsing
- Incremental append parsing
- Event delta responses
- Authenticated shutdown

## Uninstall

From the repository directory:

```powershell
.\uninstall-codexvision.ps1
```

This stops the service and removes the installed command shim. It does not delete Codex session files.

## Security

Codex rollout files can contain local paths, prompts, source code, tool arguments, and command output. Treat dashboard screenshots and JSONL files as sensitive.

CodexVision binds only to `127.0.0.1`, escapes rendered event content, and requires a local random token for mutating API calls. See [SECURITY.md](SECURITY.md).

## Known limitations

- The dashboard is read-only and cannot send messages to Codex.
- Closing the browser does not stop the service; this is intentional for persistent use.
- Near-simultaneous Codex launches from the exact same directory are matched primarily by creation time order.
- Old registry entries are persisted and are not automatically archived yet.
- Codex JSONL schema changes may require updates to `Convert-Event`.

## Documentation

- [Architecture](docs/architecture.md)
- [Maintenance guide](docs/maintenance.md)
- [Roadmap](docs/roadmap.md)
- [Security policy](SECURITY.md)
- [Changelog](CHANGELOG.md)

## License

No license has been selected yet. Add a license before publishing if you want others to use, modify, or redistribute the project.
