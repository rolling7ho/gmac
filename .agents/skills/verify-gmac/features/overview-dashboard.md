# Overview dashboard

The Overview dashboard displays live Space activity, active Steam downloads, runtime summary metrics, configured Spaces, Windows launchers, and pinned or recent games.

## Sub-features

- `overview-kpis` renders counts for Spaces, Running Spaces and processes, Games Installed, and Playtime.
- `overview-spaces` lists each configured Space with status badge (`Running` or `Idle`), `Open`, `Finder`, and `Stop` controls.
- `overview-launchers` lists supported launchers with `Open`, `Show`, or `Set Up` actions.
- `overview-games` displays up to eight favorite or recent games with `Play` or `Stop` actions and `View All`.
- `overview-refresh` updates summary and live status from the header `Refresh` button.

## How to get to it (user POV)

- Click `Home` in the left sidebar.
- Press `Cmd+1` while focus is outside a text input.
- Open the Command Palette (`Cmd+K`) and select `Go to Overview`.

## Driving it with cua-driver

Preconditions:

- Gmac is running with `pid` and `window_id` from `.agents/skills/verify-gmac/scripts/verify-gmac.sh launch`.

- **Navigate to Overview.** Press `Cmd+1` using `cua-driver call hotkey '{"pid":<pid>,"window_id":<wid>,"keys":["cmd","1"],"delivery_mode":"foreground"}'` or click the `Home` sidebar button token. The header breadcrumb reads `Overview`.
- **Inspect KPI strip and sections.** Run `cua-driver call get_window_state '{"pid":<pid>,"window_id":<wid>,"query":"Spaces|Running|Games Installed|Playtime|Launchers|Refresh"}' --screenshot-out-file .build/verify-evidence/<run-id>/overview.png`. All four summary cells and section headings appear.
- **Trigger live refresh.** Click the `Refresh` button token returned by `get_window_state`. Run `cua-driver call get_window_state '{"pid":<pid>,"window_id":<wid>,"since":"latest"}'` to confirm the header settles back to `Refresh` without an alert banner.

## Gotchas

- If no Wine engine or Space exists on the host, Gmac boots into the Onboarding flow unless `GMAC_SCREEN=home` is set.
- Clicking `Play` or `Open` on a live Space starts real Wine processes; inspect non-mutating UI controls during automated runs unless testing launch behavior explicitly.
