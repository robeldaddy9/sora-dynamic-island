#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$HOME/.config/quickshell" "$HOME/.config/hypr"
install -m 0644 "$repo_dir/shell.qml" "$HOME/.config/quickshell/shell.qml"
install -m 0644 "$repo_dir/qs.lua" "$HOME/.config/hypr/qs.lua"
printf '\nInstalled. Load qs.lua from hyprland.lua with:\n  dofile(os.getenv("HOME") .. "/.config/hypr/qs.lua")\n'
printf 'Then restart/reload Quickshell using your normal session method.\n'
