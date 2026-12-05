# SpanWallpaper

A native macOS wallpaper manager with three display modes: **Span** (one image across all monitors), **Fit** (letterboxed per screen), and **Fill** (cropped per screen). Supports folder-based rotation, image filtering, and wallpaper cache management.

## Install

**From .pkg (no Xcode needed):**

Download `SpanWallpaper-<version>.pkg` from Releases and double-click to install.

**From source:**

```bash
./setup.sh
```

Compiles the app, generates an icon, code-signs it, installs to `/Applications/SpanWallpaper.app`, and creates a Desktop alias.

**Build the .pkg yourself:**

```bash
./build-pkg.sh            # -> dist/SpanWallpaper-<version>-test.pkg (unsigned)
./build-pkg.sh --sign     # -> dist/SpanWallpaper-<version>.pkg (signed + notarized)
```

## Usage

- **Double-click** the app to open the preferences window
- **Drag and drop** an image onto the preferences window
- **CLI**: `open /Applications/SpanWallpaper.app --args /path/to/image.png`

### Preferences window

Double-click the app (or click **Preferences** in the menu bar icon) to open the preferences window:

- **Drop zone** -- drag an image or folder onto it
- **Choose...** -- browse for an image file or folder
- **Rotate / Order / Display** -- interval (30 min to 1 week), shuffle or sequential, and Span/Fit/Fill mode
- **Theme** -- System, Dark, or Light appearance
- **Filters** -- collapsible section for recursive scanning, exclude patterns (glob), and min/max size constraints
- **Cache** -- collapsible section to manage macOS wallpaper cache; auto-clear on rotation or clear manually (requires Full Disk Access)
- **Displays** -- collapsible section to assign different folders per display layout (1/2/3/3 wide) and offline images; auto-switches on dock/undock
- **Debug** (test builds only) -- collapsible section with debug log toggle and "View Log" button
- **Apply** -- apply the current selection
- **Next / Back** -- step forward or backward through images (rotation mode)
- **Retire** -- move current wallpaper to a `retired/` subfolder and advance
- **Stop Rotation** -- stop rotating and uninstall the schedule

### Instant changes: turn off "Displays have separate Spaces"

On macOS 27, setting the system wallpaper takes about 16 seconds per screen and can briefly flash the default wallpaper. For instant changes, turn off **System Settings → Desktop & Dock → Mission Control → Displays have separate Spaces** and log out and back in. SpanWallpaper then draws the wallpaper itself in windows behind the desktop icons and sets the real wallpaper to plain black underneath (shown in Mission Control and on the lock screen).

With separate Spaces on, SpanWallpaper sets the system wallpaper as before and shows a warning on launch (with "Don't show again").

### Folder rotation

Drop or choose a folder of images to rotate the wallpaper automatically. Choose shuffle or sequential play order. A launchd agent is installed so rotation survives reboots: with separate Spaces off it starts the menu bar app at login (the app does the rotating); otherwise it runs a rotation tick at each interval.

### Per-display folder switching

In the collapsible **Displays** section, assign different folders to 1, 2 and 3-display layouts, plus **3 wide** for three screens in a row (a combined shape wider than 3:1, e.g. two monitors and a laptop side by side). Three screens with one above the others use the **3** folder. When you dock, undock, or open/close the laptop lid, the app detects the new layout and switches to the matching folder automatically. Unset layouts keep using the current folder; 3 wide falls back to 3.

### Offline images

If the image folder is unavailable (e.g. on an external drive that isn't mounted), the app shows an offline image instead, picked per layout in **Displays → Offline 1/2/3/3 wide** (separate Spaces off only). Picked images are copied into the app's own storage. Without a pick for the current layout it uses another pick only if its shape is close, otherwise black. The real image comes back when the drive is mounted again.

### Image sizes

The app fills the screens and crops the middle, so images don't have to match exactly. For a sharp result, aim for the shape of the combined screens at native resolution, e.g. 7680×2160 (32:9) for two 4K monitors side by side and about 11520×2160 (16:3) for three in a row.

The app runs as a **menu bar icon** (no Dock icon). Click it to access:
- **Next / Back / Retire** -- navigate or curate images
- **Preferences** -- open the full preferences window
- **About SpanWallpaper** -- version and build date
- **Quit** -- stop the app

The icon turns into a spinner while a system wallpaper change is waiting for macOS.

## Storage

App data is stored in `~/Library/Application Support/SpanWallpaper/`: settings (`config.json`), offline images (`offline/`), the black underlay (`black.png`) and, with separate Spaces on, two slice files per display (`A_<id>.jpg` / `B_<id>.jpg`, reused; never deleted, because macOS keeps referring to them).

Keep this folder on the internal disk if you use offline images: they're meant for when an external drive is unavailable.

To move storage to an external volume:

```bash
# Option 1: symlink (zero config)
rm -rf ~/Library/Application\ Support/SpanWallpaper
ln -s /Volumes/SSD/SpanWallpaper ~/Library/Application\ Support/SpanWallpaper

# Option 2: env var
export SPAN_WALLPAPER_DIR=/Volumes/SSD/SpanWallpaper
```

## Supported Formats

JPEG, PNG, HEIC, HEIF, TIFF, BMP, and WebP.

## Requirements

- macOS 11+
- Xcode Command Line Tools (`xcode-select --install`)

## Docs

- [Changelog](CHANGELOG.md)
- [License (MIT)](LICENSE)
