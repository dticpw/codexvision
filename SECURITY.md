# Security Policy

## Supported versions

The latest version on the default branch receives security fixes.

## Data sensitivity

Codex session rollout files may contain:

- prompts and assistant messages;
- developer instructions;
- local file paths;
- source code and document contents;
- tool arguments and command output.

Do not publish rollout JSONL files, runtime registries, service logs, or dashboard screenshots without reviewing them.

## Local service boundary

CodexVision must remain bound to `127.0.0.1`. Do not change the listener prefix to `0.0.0.0`, `+`, a LAN address, or a public interface without adding authentication and a full threat review.

Mutating endpoints require the random token stored in `%LOCALAPPDATA%\CodexVision\server-state.json`. The dashboard does not receive this token.

## Rendering safety

Session content is untrusted. The dashboard must continue escaping all event content before inserting it into HTML. Do not replace the existing escaped rendering with raw `innerHTML` content derived from rollout files.

## File access safety

API routes must resolve sessions through the server-side session index. Never accept an arbitrary filesystem path from a query parameter and read it directly.

## Reporting a vulnerability

Before publishing the repository, replace this section with a private contact method or enable GitHub private vulnerability reporting.
