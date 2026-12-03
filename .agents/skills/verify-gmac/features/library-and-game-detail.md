# Library and game detail

The Library view presents all detected games with search, sort modes, list or grid layout, filter pills, Space filtering, favorite toggles, and a per-game detail page.

## Sub-features

- `library-sort` switches between `A-Z`, `Recent`, and `Hours` sorting and persists across reloads.
- `library-layout` toggles between `List` and `Grid` layouts and persists across reloads.
- `library-filters` filters by `All`, `Favorites`, or `Running`, and by Space when multiple Spaces exist.
- `library-favorites` toggles a game's favorite status inline and updates `Pinned & Recent Games` on Overview.
- `game-detail-tabs` opens a game's detail view with `Overview`, `Settings`, and `Space Details` tabs.

## How to get to it (user POV)

- Click `Library` in the sidebar, click `View All` on Overview, or press `Cmd+2`.
- Click any game row or card to open its detail page.

## Driving it with cua-driver

Preconditions:

- Gmac is running on the `Home` shell with `pid` and `window_id`.

- **Open Library.** Run `cua-driver call hotkey '{"pid":<pid>,"window_id":<wid>,"keys":["cmd","2"],"delivery_mode":"foreground"}'` or click `Library` in the sidebar. Confirm breadcrumb reads `Library`.
- **Toggle Grid and List.** Snapshot with `get_window_state`, click the `Grid` button token, and capture `.build/verify-evidence/<run-id>/library-grid.png`. Click `List` to restore list mode.
- **Filter favorites and search.** Click the `Favorites` filter pill token, verify matching count or empty-search state, then click `All`.
- **Inspect Game Detail.** If at least one game exists, click its row button token to open `Library / <Game>`, switch to the `Settings` tab, and verify controls render cleanly.

## Gotchas

- When zero games are installed, Library renders the empty-library card with `Create a Space` instead of sort/filter controls.
- Running badges on Steam games only match when a game's own executable or non-infrastructure game process is active in that Space.
