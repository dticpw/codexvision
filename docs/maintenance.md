# Maintenance Guide

## Before changing the code

1. Read `README.md` and `docs/architecture.md`.
2. Inspect a recent Codex rollout file to confirm the current schema.
3. Run `tests/Test-CodexVision.ps1` before and after changes.
4. Keep the listener bound to `127.0.0.1`.

## PowerShell compatibility

The server and command scripts are launched with Windows `powershell.exe`. Keep them compatible with Windows PowerShell 5.1.

- Avoid PowerShell 7-only syntax.
- Keep executable PowerShell source ASCII where practical.
- HTML and Markdown can use UTF-8.
- Test paths containing spaces.

## Adding an event type

1. Inspect the rollout record `type`, `payload.type`, and relevant fields.
2. Add one branch to `Convert-Event` in `codexvision-server.ps1`.
3. Return the normalized event fields documented in `architecture.md`.
4. If it needs a new visual category, update `definitions`, `label`, and role CSS in the dashboard.
5. Add a fixture and assertion to the integration test.

## Changing the API

If the API becomes incompatible:

1. Increment the service version written to `server-state.json`.
2. Update the version check in `Test-State`.
3. Update the dashboard and documentation together.
4. Test restart recovery from an older state file.

## Debugging

Check service status:

```powershell
codexvision status
codexvision sessions
```

Open runtime files:

```powershell
Get-ChildItem "$env:LOCALAPPDATA\CodexVision"
Get-Content "$env:LOCALAPPDATA\CodexVision\server.log" -Tail 100
```

Restart after code changes:

```powershell
codexvision restart
```

The installed command shim points to the repository path used during installation. If the repository is moved, run `install-codexvision.ps1` again.

## Release checklist

1. Update `VERSION`.
2. Add a `CHANGELOG.md` entry.
3. Run the PowerShell integration test.
4. Verify two real Codex sessions from different folders.
5. Check browser console errors.
6. Check desktop and 375px layouts.
7. Review logs and fixtures for sensitive content.
8. Choose or update the repository license.
