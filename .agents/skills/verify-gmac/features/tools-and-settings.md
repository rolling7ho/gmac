# Tools and settings

Tools and Settings provide Wine log viewing, crash diagnostics, guided troubleshooting, GameDB presets, and global Gmac configuration.

## Sub-features

- `tools-tabs` switches among `Console Logs`, `Diagnostics`, `Troubleshooter`, and `Game Database`.
- `logs-filter-copy` filters log lines in `Console Logs` and copies the displayed log output to the clipboard.
- `diagnostics-analyze` analyzes a selected or pasted Wine log without re-fetching the log list on every selection.
- `gamedb-apply` applies a GameDB preset with loading feedback and error handling.
- `settings-tabs` switches among `General`, `Gaming`, `Graphics & Engine`, `Storage`, and `Updates & About`.

## How to get to it (user POV)

- Click `Tools` in the sidebar or press `Cmd+3`.
- Click `Settings` in the sidebar or press `Cmd+,`.

## Driving it with cua-driver

Preconditions:

- Gmac is running on the `Home` shell with `pid` and `window_id`.

- **Open Tools.** Run `cua-driver call hotkey '{"pid":<pid>,"window_id":<wid>,"keys":["cmd","3"],"delivery_mode":"foreground"}'` or click the `Tools` sidebar button token. Capture `.build/verify-evidence/<run-id>/tools-logs.png`.
- **Switch Tools tabs.** Click `Diagnostics`, `Troubleshooter`, and `Game Database` tab tokens and verify each panel renders cleanly.
- **Open Settings.** Run `cua-driver call hotkey '{"pid":<pid>,"window_id":<wid>,"keys":["cmd",","],"delivery_mode":"foreground"}'` or click the `Settings` sidebar button token. Switch between `General`, `Gaming`, `Graphics & Engine`, `Storage`, and `Updates & About`.

## Gotchas

- Never commit or export personal system reports outside `.build/` during automated checks.
- Clicking `Install Engine` or `Clear Shader Caches` mutates user runtime files on disk; inspect those controls without triggering destructive actions unless explicitly testing them.
