-- Dynamic Island / Quickshell shortcuts for Hyprland's Lua configuration.
-- Load this file from ~/.config/hypr/hyprland.lua.

-- Clear previous registrations so reloading this file cannot leave stale
-- handlers or competing bindings active.
for _, key in ipairs({
    "SUPER + I",
    "SUPER + L",
    "SUPER + SHIFT + I",
    "SUPER + SHIFT + V",
    "SUPER + SHIFT + S",
    "Print"
}) do
    hl.unbind(key)
end

-- Main panels
hl.bind("SUPER + S", hl.dsp.exec_cmd("qs ipc call launcher toggle"))
hl.bind("SUPER + A", hl.dsp.exec_cmd("qs ipc call controlcenter toggle"))
hl.bind("SUPER + N", hl.dsp.exec_cmd("qs ipc call notifications toggle"))
hl.bind("SUPER + D", hl.dsp.exec_cmd("qs ipc call media toggle"))
hl.bind("SUPER + P", hl.dsp.exec_cmd("qs ipc call powermenu toggle"))
-- Lock using Quickshell WlSessionLock + PamContext (native, compositor-enforced).
hl.bind("SUPER + L", hl.dsp.exec_cmd("qs ipc call lockscreen lock"))
hl.bind("SUPER + W", hl.dsp.exec_cmd("qs ipc call wallpaper picker"))
hl.bind("SUPER + I", hl.dsp.exec_cmd("qs ipc call island toggle"))
hl.bind("SUPER + SHIFT + I", hl.dsp.exec_cmd("qs ipc call settings toggle"))

-- Screenshot shortcuts
hl.bind("Print", hl.dsp.exec_cmd("qs ipc call screenshot full"))
hl.bind("SUPER + SHIFT + S", hl.dsp.exec_cmd("qs ipc call screenshot area"))

-- Clipboard history
hl.bind("SUPER + SHIFT + V", hl.dsp.exec_cmd("qs ipc call clipboard toggle"))
