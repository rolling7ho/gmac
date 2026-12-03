# Gmac verification map

This directory is the maintained source for verifying user-facing behavior in Gmac. Read this index before driving the application, then follow the matching feature recipe.

## Baseline preconditions

- Build and install `/Applications/Gmac.app` via `cd app && bash scripts/install-local.sh`.
- Confirm `~/.local/bin/cua-driver` is on `PATH` and `.agents/skills/verify-gmac/scripts/verify-gmac.sh doctor` exits `0`.
- Launch Gmac with `.agents/skills/verify-gmac/scripts/verify-gmac.sh launch` and record the returned `pid` and `window_id`.
- Never terminate or modify an existing Space or running Windows process that belongs to a user session.

## Driving conventions

- Prefer accessible labels and `element_token` clicks from `get_window_state` over pixel coordinates.
- Capture a fresh `get_window_state` snapshot after every navigation or modal transition before reusing an `element_token`.
- Store all screenshots under `.build/verify-evidence/<run-id>/` and inspect each PNG visually with `read_file`.
- Restore theme or temporary search state before running `.agents/skills/verify-gmac/scripts/verify-gmac.sh cleanup`.

## Feature entry contract

Each feature file begins with an H1 title and a one-paragraph summary, followed by four H2 sections in order: `Sub-features`, `How to get to it (user POV)`, `Driving it with cua-driver`, and `Gotchas`.

## Features

- [Overview dashboard](./overview-dashboard.md): Runtime KPI strip, live Space activity, downloads, launchers, and quick game actions.
- [Command palette and navigation](./command-palette-and-navigation.md): `Cmd+K` search palette, Back and Forward history, interactive breadcrumbs, keyboard shortcuts, and header theme toggle.
- [Library and game detail](./library-and-game-detail.md): Library sorting, layout toggle, filter pills, favorites, and per-game settings.
- [Spaces management](./spaces-management.md): Sidebar Space list, creation modal, Space detail tabs, processes, pins, and winetricks.
- [Tools and settings](./tools-and-settings.md): Console Logs filter and copy, Diagnostics, Troubleshooter, Game Database, and Settings tabs.
