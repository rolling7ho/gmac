# Command palette and navigation

Navigation provides a `Cmd+K` Command Palette, header Back and Forward history buttons, clickable breadcrumbs, sidebar collapse, keyboard shortcuts, and a header theme switcher.

## Sub-features

- `palette-open` opens the Command Palette dialog via `Cmd+K` or the header `Search` button.
- `palette-filter` ranks matching games, Spaces, launchers, navigation targets, and quick actions as the user types.
- `palette-execute` activates the selected item on `Enter` or click and closes the dialog.
- `history-back-forward` steps backward (`Cmd+[`) and forward (`Cmd+]`) through visited destinations.
- `breadcrumb-nav` returns to `Overview` or `Library` when clicking a parent breadcrumb segment.
- `theme-toggle` switches between light and dark themes from the header button and updates `document.documentElement.classList`.

## How to get to it (user POV)

- Click the `Search` (`⌘K`) button in the top header or press `Cmd+K`.
- Click the `<` and `>` history buttons in the top header or press `Cmd+[` and `Cmd+]`.
- Click the parent segment of a multi-part header breadcrumb such as `Library / <Game>`.
- Click the Light/Dark toggle button in the top header.

## Driving it with cua-driver

Preconditions:

- Gmac is open at any main screen (`Home` shell) with `pid` and `window_id`.

- **Open Command Palette.** Run `cua-driver call hotkey '{"pid":<pid>,"window_id":<wid>,"keys":["cmd","k"],"delivery_mode":"foreground"}'` or click the header `Search` button token. Snapshot with `get_window_state` and capture `.build/verify-evidence/<run-id>/command-palette.png`. The dialog `Command Palette` and search input appear.
- **Filter and execute.** Run `cua-driver call type_text '{"pid":<pid>,"window_id":<wid>,"text":"Diagnostics","delivery_mode":"foreground"}'`, confirm `Tools: Diagnostics` appears in `get_window_state`, and press `Return` via `cua-driver call press_key '{"pid":<pid>,"window_id":<wid>,"key":"return","delivery_mode":"foreground"}'`. The view navigates to `Tools & Support` with the `Diagnostics` tab active.
- **Step Back and Forward.** Click the `Go back` button token (or press `Cmd+[`), verify the breadcrumb returns to the prior page, then click `Go forward` (or press `Cmd+]`) to return to `Tools & Support`.
- **Toggle Dark Theme.** Click the header theme toggle button token and capture `.build/verify-evidence/<run-id>/dark-theme.png`. Inspect the PNG to verify dark background `#121010` and readable foreground text. Click the toggle again to restore light or system appearance.

## Gotchas

- Electron renderers sometimes ignore background `hotkey` chords when the window is not active; pass `"delivery_mode":"foreground"` when sending `Cmd+K`, `Cmd+[`, or `Cmd+]`.
- `Cmd+1`, `Cmd+2`, `Cmd+3`, and `Cmd+,` are suppressed while focus is inside an `INPUT`, `TEXTAREA`, `SELECT`, or open modal.
