# Spaces management

Spaces are isolated Windows containers managed from the sidebar, Overview, and the Space detail page.

## Sub-features

- `space-create-modal` opens the `Create Space` dialog from the sidebar `+` button, Overview, or `Cmd+N`.
- `space-tabs` switches between `Overview`, `Configuration`, `Processes`, `Winetricks`, `Pins`, and `Games` on a Space page.
- `space-config-save` persists configuration edits through `gmac-bridge` and shows `Saved` only after persistence succeeds.
- `space-context-menu` opens rename, icon picker, and delete actions on right-click in the sidebar.

## How to get to it (user POV)

- Click a Space entry in the left sidebar or click `Open` on a Space row in Overview.
- Click `+` next to `Spaces` in the sidebar or press `Cmd+N` to open `Create Space`.

## Driving it with cua-driver

Preconditions:

- Gmac is running on the `Home` shell with `pid` and `window_id`.

- **Inspect Create Space modal.** Click the `Create Space` button token (`aria-label="Create Space"`). Snapshot with `get_window_state` to confirm the `Create Space` dialog opens with focus in `Space Name`, then click `Cancel` or press `Escape` so no stray bottle is written to disk.
- **Open a Space page.** If a Space is listed in the sidebar or Overview, click its `Open` button token. Snapshot `Overview` and capture `.build/verify-evidence/<run-id>/space-detail.png`.
- **Inspect Space tabs.** Click `Configuration`, `Processes`, `Winetricks`, and `Pins` tab tokens in sequence and verify each panel renders without error alerts.

## Gotchas

- Creating or deleting a Space mutates files under `~/Library/Containers/com.rolling7ho.Gmac/Bottles`. Cancel the `Create Space` modal during read-only verification runs unless testing bottle lifecycle intentionally.
- Do not click `Delete Space` or `Stop Space` on an active user bottle.
