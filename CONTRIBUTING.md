# Contributing to Gmac

Contributions are welcome, including bug reports, code fixes, documentation updates, and game compatibility presets.

## Reporting a bug

[Open an issue](https://github.com/rolling7ho/gmac/issues/new/choose) and select the matching template. In the application, open **Tools › Diagnostics** to analyze a program's latest run log and export a Markdown summary or ZIP bundle. Review any exported logs and remove sensitive details before attaching them.

## Building

An Apple Silicon Mac running macOS 15 or later with Swift 6 and Node.js 22 or later is required. Swift dependencies are resolved by the Swift Package Manager, and Electron dependencies are managed in `app/`.

```sh
git clone https://github.com/rolling7ho/gmac.git
cd gmac
cd app && npm install && cd ..
app/scripts/install-local.sh   # Release build, ad-hoc signed, installed to /Applications/Gmac.app
```

The project comprises four parts:

| Part | Responsibility |
|---|---|
| `app/` | Electron and React desktop application shell |
| `GmacKit/Sources/GmacKit/` | Swift package containing core logic: Wine, bottles (presented as Spaces in the UI), Steam, library, diagnostics, and playtime |
| `GmacKit/Sources/GmacBridge/` | JSON-RPC bridge process (`gmac-bridge`) invoked by Electron |
| `GmacKit/Sources/GmacCmd/` | Command-line tool (`GmacCmd`) embedded in the application and used by Dock shortcuts to start games |

## Before you open a pull request

Run the local checks that match CI:

```sh
swift build --package-path GmacKit                    # build GmacKit, GmacBridge, and GmacCmd
swift test --package-path GmacKit                     # unit tests
cd app && npm run typecheck && npm test && npm run build
swiftformat --lint .                                  # formatting (CI pins SwiftFormat 0.58.7)
swiftlint --strict                                    # style lint
./scripts/scan-secrets.sh                             # TruffleHog verified-secret scan
```

If you edit any Markdown file mirrored to the static site (listed in `scripts/build-docs-site.py`), regenerate the HTML mirror and sitemap before committing:

```sh
python3 scripts/build-docs-site.py
```

Every Swift file must begin with the GPL v3 license header reading "This file is part of Gmac, a fork of Whisky." Copy the header from an existing Swift file; the `file_header` SwiftLint rule enforces this at error level.

## Guidelines

- **Every change lands through a pull request.** Direct pushes to `main` are not accepted.
- **Keep pull requests focused.** Limit each pull request to one fix or feature.
- **SwiftPM discovery.** `GmacKit/` discovers new Swift files automatically under `Sources/GmacKit/`, `Sources/GmacBridge/`, `Sources/GmacCmd/`, and `Tests/GmacKitTests/`.
- **Changelog.** Describe user-facing changes under `[Unreleased]` in [CHANGELOG.md](CHANGELOG.md).
- **Game fixes.** A fix that only changes Windows settings or environment variables for one game belongs in `GmacKit/Sources/GmacKit/GameDatabase/Resources/GameDB.json`, with a provenance reference to the origin of the fix.
- **Secrets.** CI scans every push with TruffleHog. Run `scripts/scan-secrets.sh` locally before pushing.

## License

By contributing, you agree that your work is released under the [GNU GPL v3](LICENSE), the same license as the rest of Gmac.
