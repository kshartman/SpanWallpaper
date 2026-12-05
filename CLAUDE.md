# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Test

```bash
swift build -c release                             # compile only
swift test                                         # 68 unit tests
swift test list                                    # test IDs (class names != file names)
swift test --filter PickNextTests                  # one test class
swift test --filter AppConfigTests/testRoundTrip   # one test method
./setup.sh                                         # build + install to /Applications (dev, DEBUG_UI)
./build-pkg.sh                                     # unsigned test pkg (DEBUG_UI)
./build-pkg.sh --sign                              # signed + notarized release pkg (no DEBUG_UI)
```

No linter is configured.

## Architecture

SwiftPM package, macOS 11+, no external dependencies. Three targets:

- **SpanWallpaperLib** — pure, AppKit-free logic: `AppConfig` (JSON at `AppPaths.configURL`), image picking (`pickNextImage`/`pickPreviousImage`), folder scanning and filters, fill-rect and aspect-match math (`ImageMath`), layout keys (`DisplayLayout`), temp-file matching, macOS wallpaper-cache probing/purge. **Only this target is unit tested**; put new testable logic here.
- **SpanWallpaper** (executable, AppKit) — `AppDelegate`, `RotationManager` (singleton; owns rotation state and installs/removes the launchd agent plist), `ImagePipeline` (load/crop/slice/JPEG), `DesktopOverlay` (desktop-level windows, overlay-mode switch), `ScreenLayout` (screen geometry + fingerprint), `WallpaperSetter` (`NSWorkspace` apply + confirmation/resend, black system wallpaper, flock, skip marker, error file), `PreferencesUI` (core window; each collapsible section — Filters, Cache, Displays, Debug — is a `CollapsibleSection` subclass in its own file), `StatusBarController`.
- **SpanWallpaperTests** — depends on Lib only.

**Two display paths**, chosen by `DesktopOverlay.isEnabled` (read once at launch from `com.apple.spaces` `spans-displays`; the setting only applies after logout):

- **Overlay mode** ("Displays have separate Spaces" off): `processImage` renders slices in memory into one borderless window per screen at `kCGDesktopWindowLevel` (below desktop icons, `.canJoinAllSpaces`, ignores mouse). Changes are instant. The system wallpaper is set once to `black.png`. The app must stay running: the launchd agent launches it at login with `--background` (no Preferences window) and `KeepAlive` on crash; rotation runs on the app's timer; a second instance exits.
- **Legacy mode** (separate Spaces on): slices are written as JPEG and applied with `setDesktopImageURL` (slow on macOS 27, see below); the launchd agent runs `--rotate` every interval. Interactive launches show a warning alert (suppressible via `UserDefaults` `suppressSeparateSpacesWarning`).

The same binary runs in three modes, chosen in `AppDelegate.applicationDidFinishLaunching`:

1. `--rotate` — legacy launchd tick: consume skip marker, load config, pick per-display-count folder, apply next image, exit. A no-op in overlay mode (old agent files).
2. Path arguments — CLI apply: a folder starts rotation; a file stops rotation and applies once (`RotationManager.applySingleImage`). Legacy mode then exits; overlay mode continues as the menu-bar app.
3. No arguments (or `--background`) — menu-bar app (`LSUIElement`, set in the Info.plist that `setup.sh`/`build-pkg.sh` generate). Observes `didChangeScreenParametersNotification` (debounced, compared by layout fingerprint) to reapply and switch folders on dock/undock.

Support dir is `~/Library/Application Support/SpanWallpaper/`, overridable via `SPAN_WALLPAPER_DIR`.

## Key Design Decisions

These are non-obvious constraints. Getting them wrong causes bugs.

- Layout math uses AppKit **points** (DPI-independent); output slices use **native pixels** (`pointSize * backingScaleFactor`). Critical for mixed-DPI multi-monitor setups.
- Wallpaper apply must happen on the **main thread** (`NSWorkspace.setDesktopImageURL` requirement).
- **Span mode** uses the full pipeline (load, crop, slice, then overlay or write JPEG + apply). **Fit/Fill** skip slicing: the overlay scales the original with layer `contentsGravity`; legacy mode passes the original image to `NSWorkspace`.
- **Layout keys** (`DisplayLayout` in Lib): per-layout settings are keyed by display count ("1", "2", "3"), except three screens whose bounding box is wider than 3:1 (in a row) use "3w" first, falling back to "3". A screen above two others is ~16:9 and stays "3". Used for `monitorFolders` (Preferences → Displays → "3 wide") and offline images.
- **Offline images** (overlay mode): when the image source is unavailable (e.g. an external SSD behind a Thunderbolt dock that drops on lid open), the overlay shows a user-picked image copied into `<support>/offline/<key>-<name>` (Preferences → Displays → Offline 1/2/3/3 wide; a pick replaces the previous one for that key). The pick for the current layout key is used whatever its shape; without one, another pick only if its aspect ratio is within ~22% of the canvas (`ImageMath.bestAspectMatch`); otherwise black. A missing rotation folder at launch keeps rotation configured, and `NSWorkspace.didMountNotification` triggers a redraw when the drive returns.
- **Screen changes are queued, not dropped**: a change arriving during a re-apply runs again afterwards (lid open can report a transient one-display layout first). Overlay windows are re-synced to the screens immediately on every change. Launch also switches to the folder for the current display count.
- **Overlay launch agent**: installing it from a running app fires `RunAtLoad`, which starts a duplicate that exits (exit 0, so `KeepAlive.SuccessfulExit=false` doesn't relaunch it). A process started by the agent (`XPC_SERVICE_NAME` == label) never runs `launchctl bootout`, which would kill itself; it only rewrites the plist.
- **Cross-process locking** (legacy mode) via `flock` on all wallpaper-apply paths prevents the UI process and launchd agent from interleaving `NSWorkspace` calls.
- **Skip marker** (legacy mode, `.skip-next-tick`): written before installing the launchd agent so `RunAtLoad` exits without double-applying. Consumed on read. On reboot, no marker exists, so `RunAtLoad` works normally.
- **Start order** (legacy mode): `RotationManager.start()` calls `applyNext()` before `installLaunchAgent()` — first image must be applied and `lastImagePath` persisted before the agent fires.
- **Shuffle state is in-memory only**. Resets on rescan, retire, play mode change, or app restart. LaunchD ticks (legacy mode, separate process) degrade to random.
- `NSWorkspace.setDesktopImageURL(_:for:options:)` is deprecated in macOS 14+. No replacement API exists yet.
- **macOS 27 applies are asynchronous and lossy** (the reason overlay mode exists): `setDesktopImageURL` only queues a request to WallpaperAgent and returns success. The picture appears ~16 s per screen later (~37 s for two), and requests are sometimes dropped silently. Measured: wiping the agent's `Index.plist`, Reduce Transparency, scaling options and TIFF vs JPEG made no difference. `WallpaperSetter` therefore polls `desktopImageURL(for:)` until each screen confirms, resends unconfirmed screens (60 s timeout, 2 resends), and posts `WallpaperSetter.stateDidChange` for the UI spinner.
- **Slice files are never deleted** (legacy mode; overlay mode writes none). Each display alternates between fixed `A_<displayID>.jpg` / `B_<displayID>.jpg` (whichever the screen isn't showing), so the URL changes on every apply but files persist. WallpaperAgent copies applied URLs into its `SystemDefault`, per-Display and per-Space entries in `Index.plist` and doesn't update all of them on every change; a missing file makes it fall back to the built-in default (Golden Gate aerial). Cleanup only removes `writeJPEG` temp files older than 2 minutes. The `--rotate` tick and CLI apply wait for confirmation (up to 200 s) before exiting.
- **Residual bridge flash** (legacy mode): WallpaperAgent sometimes times out waiting on its image extension (`NSCocoaErrorDomain 4099`, ⏳ in the log) and draws the built-in default until a later attempt succeeds. That default lives on the sealed system volume and can't be replaced; this is a macOS 27.2 bug, not app behavior.
- **BuildInfo.swift** is generated by build scripts before compiling. The checked-in copy has placeholders so bare `swift build` works.
- **DEBUG_UI compile flag**: test builds pass `-Xswiftc -DDEBUG_UI`; signed releases do not. The Debug section in preferences is wrapped in `#if DEBUG_UI`.
- **Cache management** requires Full Disk Access (FDA). FDA is checked via `TCC.db` readability probe — auto-purge only runs from the launchd `--rotate` tick (legacy mode), never during interactive use. Overlay mode barely feeds the agent's cache (only `black.png`), so it never purges.