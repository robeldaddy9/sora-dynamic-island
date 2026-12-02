# Quickshell Dynamic Island for Hyprland

A single-file Quickshell shell for Hyprland with a compact pill/notch, configurable widgets, a control center, notification popups, media controls, OSDs, clipboard history and Hyprshot screenshots.

## Screenshots

<p align="center">
  <img src="assets/1.png" alt="Screenshot 1" width="49%">
  <img src="assets/2.png" alt="Screenshot 2" width="49%">
  <img src="assets/3.png" alt="Screenshot 3" width="49%">
  <img src="assets/4.png" alt="Screenshot 4" width="49%">
  <img src="assets/5.png" alt="Screenshot 5" width="49%">
  <img src="assets/6.png" alt="Screenshot 6" width="49%">
  <img src="assets/7.png" alt="Screenshot 7" width="49%">
</p>

To add or replace these images, copy the PNGs into `assets/` and push the changes:

```bash
mkdir -p assets
cp ~/Downloads/assets/*.png assets/
git add README.md assets/
git commit -m "Add project screenshots"
git push
```

## Features

- **Dynamic Island:** compact pill and notch modes, clock, hover-revealed widgets, workspace wheel navigation and smooth resizing.
- **Control Center:** editable tiles for Wi-Fi, Bluetooth, night light, caffeine, Do Not Disturb, notification placement, reserve-space and wallpaper controls.
- **Notifications:** Quickshell's notification server, clickable popups, notification history and DND. Popup lifetime is adjustable from 1–15 seconds in Settings (3 seconds by default); entries remain in history until cleared.
- **Media:** MPRIS player display and playback controls, with optional pill widget.
- **System OSDs:** volume and brightness feedback, including changes made by external shortcuts and device changes.
- **Clipboard history:** `cliphist` text and image history, image previews and click-to-restore.
- **Screenshots:** Hyprshot region capture with `--freeze`, full output capture, automatic clipboard copy and save to `~/Pictures/Screenshots`.
  Full-screen success notifications are shown only after the screenshot file is verified; popup lifetime follows the notification-duration setting.
- **Wallpaper:** native Quickshell wallpaper surface using files from `~/Pictures/Wallpapers`.
- **Native Quickshell lock screen:** compositor-enforced Wayland session lock using `WlSessionLock` and Quickshell's `PamContext`. It uses the current wallpaper with blur, a centered rounded clock and a top Dynamic Island-style password pill that appears while typing. No Hyprlock or external password helper is used.

## Requirements

### Required

| App / package | Used for |
|---|---|
| **Hyprland** | Wayland compositor, `hyprctl`, Lua shortcut configuration |
| **Quickshell** | Runs `shell.qml` and provides QtQuick / Hyprland / PipeWire / MPRIS / Notifications / Bluetooth / UPower integrations |
| **NetworkManager** (`nmcli`) | Wi-Fi status, scanning and connection |
| **PipeWire + WirePlumber** | Audio devices, volume and media routing |
| **`pactl`** (commonly `pulseaudio-utils`) | Moving per-app audio streams between devices |
| **`brightnessctl`** | Brightness reading and adjustment |
| **BlueZ** | Bluetooth service used by Quickshell |
| **UPower** | Battery information |
| **Python 3** | Clipboard list parsing and image thumbnail generation |
| **`cliphist`** | Clipboard history storage and decoding |
| **`wl-clipboard`** (`wl-copy`, `wl-paste`) | Wayland clipboard integration and clipboard restore |
| **`hyprshot`** | Full and region screenshots |
| **`hyprpicker`** | Required by this setup for Hyprshot's frozen region selection (`--freeze`) |
| **`grim`, `slurp`, `jq`** | Hyprshot screenshot and region-selection dependencies |
| **`libnotify`** (`notify-send`) | Screenshot/helper error notifications and clipboard feedback |
| **Bash + standard utilities** | `find`, `sort`, `awk`, `grep`, `sed`, `sha256sum`, `mktemp`, `flock`, `free`, `head`, `cut`, `tr` |

The notification server is built into this shell. Stop other notification daemons such as **mako**, **dunst** or **swaync** before running it, otherwise two daemons may compete for D-Bus notifications.

### Optional integrations

| App | Used for |
|---|---|
| **`hyprsunset`** | Night-light toggle |
| **`hypridle`** | Caffeine toggle (stops/restarts the idle daemon) |
| **`hyprshutdown`** | Optional graceful logout UI; otherwise `loginctl` is used |
| **SF Pro Rounded** | Rounded lock-screen clock and password field font; falls back to the system sans-serif if absent |
| **MPRIS-capable media player** | Track metadata and playback controls |

See [`requirements.txt`](requirements.txt) for the package checklist. Package names and availability vary by distribution and repository. Fedora 44 provides Quickshell as a package; Hypr ecosystem utilities may come from the repositories/COPR you already use.

## Install

1. Install the required packages listed above.
2. Copy the files into the expected locations:

```bash
mkdir -p ~/.config/quickshell ~/.config/hypr

cp shell.qml ~/.config/quickshell/shell.qml
cp qs.lua ~/.config/hypr/qs.lua
```

3. Load the shortcuts file from `~/.config/hypr/hyprland.lua`:

```lua
dofile(os.getenv("HOME") .. "/.config/hypr/qs.lua")
```

4. Make sure your wallpaper directory exists:

```bash
mkdir -p ~/Pictures/Wallpapers ~/Pictures/Screenshots
```

5. Start or reload Quickshell using your normal Quickshell session command:

```bash
qs
```

The wallpaper picker scans `~/Pictures/Wallpapers`. When you choose a wallpaper, this shell stores its path in `~/.cache/quickshell-island-wallpaper`; the native Quickshell lock surface uses the same wallpaper and applies its own blur.

## Shortcuts

These are the bindings in the included `qs.lua`:

| Shortcut | Action |
|---|---|
| `SUPER + S` | Launcher |
| `SUPER + A` | Control Center |
| `SUPER + N` | Notifications panel |
| `SUPER + D` | Media panel |
| `←` / `→` (while Media Island is open) | Previous / next track |
| `Space` (while Media Island is open) | Play / pause |
| `SUPER + P` | Power menu |
| `SUPER + L` | Lock the session with the native Quickshell soft lock screen (Hyprland stays running) |
| `SUPER + W` | Wallpaper picker |
| `SUPER + I` | Toggle Dynamic Island |
| `SUPER + SHIFT + I` | Settings |
| `SUPER + SHIFT + V` | Clipboard history |
| `Print` | Full-screen output screenshot |
| `SUPER + SHIFT + S` | Frozen region screenshot |

Screenshots are saved under `~/Pictures/Screenshots` and copied to the Wayland clipboard by Hyprshot.

## Native Quickshell lock screen

The lock screen is part of `shell.qml`; it is not an external app or a normal fullscreen window. `WlSessionLock` uses Wayland's `ext-session-lock-v1` protocol so the compositor blocks access to the desktop while the session is locked. `PamContext` authenticates the current user through the system PAM `login` service. The password is kept in memory only and is sent directly to PAM; it is not written to disk or passed through a shell command.

The surface displays the current wallpaper with a blur, a centered SF Pro Rounded clock and a top-centered Dynamic Island-style password pill. The pill fades in when typing begins. A successful PAM result releases the Wayland session lock; a failed result clears the field and leaves the session locked.

No Hyprlock package, Hyprlock config, lock helper script or root-owned custom PAM file is required. Quickshell must be built with **Wayland session-lock** and **PAM** support, and the system `/etc/pam.d/login` policy must allow authentication for your user. Do not replace the native lock with a plain `PanelWindow` overlay: an ordinary overlay is not a secure session lock.

## Notes

- Settings persist in `~/.local/state/quickshell-island/settings.json`.
- Notification popup duration is adjustable in Settings → Notifications → Popup duration; the default is 3 seconds.
- Clipboard thumbnails are cached in `~/.cache/quickshell/cliphist-previews`.
- Clipboard history is stored by `cliphist`, not by the QML file.
- If notifications do not appear, check that another notification daemon is not running and that the Quickshell notification server started successfully.
- Area screenshots require `hyprpicker`; this setup deliberately reports an error rather than silently taking an unfrozen selection if it is missing.

## Upstream documentation

- [Quickshell](https://quickshell.org/docs/)
- [Hyprland](https://wiki.hypr.land/)
- [Hyprshot](https://github.com/Gustash/Hyprshot)
- [cliphist](https://github.com/sentriz/cliphist)

## Lock-screen options

- The date below the lock-screen clock can be toggled in Settings → Lock screen → Show date below clock.
