# Roadmap

## 0.1.x stability

- Add automatic cleanup or archival for old registry entries.
- Add repeated same-directory concurrent launch tests.
- Add a visible service diagnostics panel to the dashboard.
- Add configurable polling interval and session cache limits.
- Improve graceful shutdown behavior when HTTP clients disconnect early.

## 0.2 dashboard improvements

- Group multiple sessions from the same directory under a secondary selector.
- Add session rename and pinning stored only in browser local storage.
- Add export of a sanitized event timeline.
- Add optional session inactivity and parse-error indicators.
- Add keyboard shortcuts for session switching and event filtering.

## 0.3 packaging

- Evaluate a signed PowerShell module distribution.
- Evaluate a lightweight .NET executable for lower idle memory usage.
- Add release artifacts and checksums through GitHub Actions.
- Add an optional Windows startup registration command.

## Non-goals unless the security model changes

- Exposing the dashboard to a LAN or public network.
- Displaying API keys, authorization headers, or raw TLS traffic.
- Executing arbitrary filesystem paths requested by the browser.
- Showing hidden reasoning that Codex does not save in rollout files.
