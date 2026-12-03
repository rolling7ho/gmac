# Release workflow

This document describes how to package the local Electron desktop application, assemble a Wine runtime archive, and publish documentation updates.

## Artifacts

| Artifact | Tag | Contents | Produced by |
|---|---|---|---|
| Local application bundle | none (local install) | `/Applications/Gmac.app` (`Electron`, `gmac-bridge`, `GmacCmd`, `Libraries/`) | [`app/scripts/install-local.sh`](../app/scripts/install-local.sh) |
| Gaming Wine runtime | `vX.Y.Z-gaming.N` | `Libraries.tar.gz` | [`runtime/local-build.rb`](../runtime/local-build.rb) and `gh release create` |
| Legacy runtime assembly | `vX.Y.Z` | `Libraries.tar.gz` | [`scripts/assemble-runtime.sh`](../scripts/assemble-runtime.sh) |
| Documentation site and feeds | none (`gh-pages`) | `dist/pages/`, `appcast.xml`, `WhiskyWineVersion.plist` | [`.github/workflows/Pages.yml`](../.github/workflows/Pages.yml) |

The documentation mirror under `dist/pages/docs/` and `dist/pages/sitemap.xml` is built by [`scripts/build-docs-site.py`](../scripts/build-docs-site.py) and synced automatically to `gh-pages` by [`.github/workflows/Pages.yml`](../.github/workflows/Pages.yml) on pushes to `main`.

## Local application packaging

[`app/scripts/install-local.sh`](../app/scripts/install-local.sh) builds the release Swift binaries (`gmac-bridge` and `GmacCmd`), runs `npm run typecheck` and `npm run build` in `app/`, embeds `GmacKit_GmacKit.bundle` and `Libraries/` (`winetricks`, `cabextract`, `verbs.txt`), optionally copies `build/gmac-d3d12/` when `unix/gmacmetal.so` exists, ad-hoc signs the bundle, and installs it to `/Applications/Gmac.app` (or `$GMAC_INSTALL_PATH`).

```sh
cd app && npm install && cd ..
app/scripts/install-local.sh
```

If the build must embed Gmac's DirectX 12 layer (`GmacD3D12` / `gmacmetal`), run [`scripts/build-gmac-d3d12.sh`](../scripts/build-gmac-d3d12.sh) first so `build/gmac-d3d12/` is present.

## Wine runtime release

### Gaming runtime (`vX.Y.Z-gaming.N`)

The active Gmac runtime is built from `rolling7ho/winecx` using [`runtime/local-build.rb`](../runtime/local-build.rb) (see [`runtime/README.md`](../runtime/README.md)).

1. Run the build driver from `runtime/` (set `WINECX_COMMIT` and `RUNTIME_VERSION_OVERRIDE` as needed) and verify the output archive passes all gates (relocatable tree, window creation, Media Foundation decoders, and library loading).
2. Name the release asset exactly `Libraries.tar.gz` and compute its digest:

   ```sh
   shasum -a 256 Libraries.tar.gz
   ```

3. Publish the GitHub release under tag `vX.Y.Z-gaming.N`:

   ```sh
   gh release create vX.Y.Z-gaming.N --repo rolling7ho/gmac --title "Engine X.Y.Z (gaming)" Libraries.tar.gz
   ```

4. Update `DistributionConfig.gamingRuntime` (`version`, `tag`, `sha256`) in [`GmacKit/Sources/GmacKit/Utils/DistributionConfig.swift`](../GmacKit/Sources/GmacKit/Utils/DistributionConfig.swift) and record the version, commit hash, and SHA-256 in [`docs/DEPENDENCIES.md`](DEPENDENCIES.md).
5. Open a pull request targeting `main` so installations receive the updated `DistributionConfig.gamingRuntime` pin.

### Legacy upstream-assembled runtime (`vX.Y.Z`)

For assembling an archive from prebuilt upstream binaries (`Gcenx/macOS_Wine_builds`, `DXVK-macOS`, `DXMT`), [`scripts/assemble-runtime.sh`](../scripts/assemble-runtime.sh) downloads and verifies the base runtime, strips the builtin marker from the DXMT D3D11 trio, pairs `winemetal`, updates the inner `WhiskyWineVersion.plist`, and repacks `Libraries.tar.gz`. When updating that channel, update `dist/pages/WhiskyWineVersion.plist`, `.github/workflows/RuntimeTrack.yml`, and [`docs/DEPENDENCIES.md`](DEPENDENCIES.md).

## URLs the application depends on

- `https://frankea.github.io/Whisky/WhiskyWineVersion.plist`: legacy channel version plist checked before falling back to `DistributionConfig.gamingRuntime`.
- `https://github.com/rolling7ho/gmac/releases/download/v<gamingRuntime.tag>/Libraries.tar.gz`: active gaming Wine runtime archive (`DistributionConfig.gamingRuntimeURL`).
- `https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe`: official Windows Steam installer downloaded on demand by `SteamInstaller`.

## Pitfalls

- **Stage `build/gmac-d3d12/` before running `app/scripts/install-local.sh`.** The script embeds `GmacD3D12` only when `build/gmac-d3d12/unix/gmacmetal.so` exists; omitting this step silently produces a bundle without the `gmacmetal` backend.
- **Copy `GmacKit_GmacKit.bundle` beside `gmac-bridge`.** `GmacKit` loads `GameDB.json`, crash patterns, troubleshooting flows, `GmacDiscordBridge.exe`, and `GmacAudioTest.exe` from `Bundle.module`.
- **Drain pipes before `waitUntilExit()` in `Tar`.** Verbose `tar` output on a multi-hundred-megabyte archive overflows the OS pipe buffer and deadlocks if `waitUntilExit()` runs before draining stdout/stderr.
