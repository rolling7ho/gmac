---
name: verify-gmac
description: "Drive and verify the live Gmac macOS Electron application using cua-driver. Use when proving UI behavior, layout, dark mode, or navigation changes in Gmac."
---

# Verify Gmac

This skill defines the live desktop verification workflow for the Gmac Electron application (`com.rolling7ho.Gmac`) on macOS using `cua-driver`.

## Isolation Rules

Gmac manages Windows Wine containers ("Spaces") and launches Windows executables on disk. Before launching or driving Gmac:

1. Check whether `/Applications/Gmac.app` is already running (`pgrep -x Gmac`).
2. Never stop, delete, or mutate user Spaces or running Windows games during automated verification.
3. If an existing Gmac session is running active Windows processes, pause and confirm before restarting `/Applications/Gmac.app`.
4. Never call `pkill -x Gmac` blindly in cleanup; terminate only the PID recorded by `scripts/verify-gmac.sh launch`.

## Doctor

Run the read-only health check before driving the app:

```sh
.agents/skills/verify-gmac/scripts/verify-gmac.sh doctor
```

This checks:

- `cua-driver` binary presence (`~/.local/bin/cua-driver` or on `PATH`) and `cua-driver doctor` status.
- macOS TCC permission grants via `cua-driver permissions status` (both Accessibility and Screen Recording must be enabled).
- `/Applications/Gmac.app/Contents/MacOS/Gmac` presence and bundle identifier `com.rolling7ho.Gmac`.
- Current running `Gmac` processes and visible windows via `cua-driver call list_windows '{"app":"Gmac"}'`.

## Launch

Build, ad-hoc sign, and install `/Applications/Gmac.app` after code changes:

```sh
cd app && bash scripts/install-local.sh
```

Then launch Gmac for verification and wait until its main window appears in `list_windows`:

```sh
.agents/skills/verify-gmac/scripts/verify-gmac.sh launch
```

To verify that a window is ready, run:

```sh
cua-driver call list_windows '{"app":"Gmac"}'
```

Confirm a layer-0 window with title `Gmac` and a valid integer `pid` and `window_id` is returned (skip any record whose `kind` is `window_sharing_indicator`).

## Drive

Use `cua-driver call` with the `pid` and `window_id` returned by `launch` or `list_windows`:

- **Snapshot accessibility tree and capture screenshot:**

  ```sh
  cua-driver call get_window_state '{"pid":<pid>,"window_id":<wid>,"tree_format":"markdown"}' --screenshot-out-file .build/verify-evidence/<run-id>/01-state.png
  ```

- **Filter accessibility tree by label or text:**

  ```sh
  cua-driver call get_window_state '{"pid":<pid>,"window_id":<wid>,"query":"Library|Settings|Tools"}'
  ```

- **Click an accessible element token (`<snapshot_id>:<row>`):**

  ```sh
  cua-driver call click '{"pid":<pid>,"element_token":"s00000001:12"}'
  ```

- **Send a keyboard shortcut (use `delivery_mode: "foreground"` for Electron renderers if background key events are dropped):**

  ```sh
  cua-driver call hotkey '{"pid":<pid>,"window_id":<wid>,"keys":["cmd","k"],"delivery_mode":"foreground"}'
  ```

- **Type into a focused field or pixel coordinates:**

  ```sh
  cua-driver call type_text '{"pid":<pid>,"window_id":<wid>,"text":"Steam","delivery_mode":"foreground"}'
  ```

- **Verify structured element predicates:**

  ```sh
  cua-driver call verify_state '{"pid":<pid>,"window_id":<wid>,"expect":[{"element":{"selector":{"label_contains":"Library"},"exists":true}}]}'
  ```

- **Quick screenshot capture via helper:**

  ```sh
  .agents/skills/verify-gmac/scripts/verify-gmac.sh screenshot .build/verify-evidence/<run-id>/view.png
  ```

## Evidence

Store all verification screenshots and logs under `gmac/.build/verify-evidence/<run-id>/` (ignored by Git via `.build/`).

Proof requirements:

1. Exercise real user controls (buttons, shortcuts, tabs, inputs), not internal IPC shortcuts.
2. Capture both the intermediate action state (for example, an open Command Palette or modal) and the resulting screen state.
3. Inspect every captured PNG visually with `read_file` to check alignment, contrast, truncation, and dark-mode styling.
4. Restore temporary UI state (such as theme overrides) before cleanup.

## Cleanup

Terminate only the process launched by this verification run while keeping all evidence files intact:

```sh
.agents/skills/verify-gmac/scripts/verify-gmac.sh cleanup
```

Confirm after cleanup that `.build/verify-evidence/<run-id>/` still contains every captured PNG.

## Helpers

The executable helper script [verify-gmac.sh](./scripts/verify-gmac.sh) provides four subcommands:

- `doctor`: validates `cua-driver`, macOS TCC permissions, `/Applications/Gmac.app`, and active Gmac windows.
- `launch`: opens `/Applications/Gmac.app` if not already running, waits up to 15 seconds for its layer-0 window, records the launched PID in `.build/verify-evidence/.launched.pid`, and prints `pid` and `window_id`.
- `screenshot <out-path>`: captures the current Gmac main window to `<out-path>` and prints the `snapshot_id`.
- `cleanup`: terminates the PID recorded in `.build/verify-evidence/.launched.pid` if still alive and removes the PID file without deleting evidence artifacts.

## Feature Map

Read [features/README.md](./features/README.md) before driving specific workflows.
