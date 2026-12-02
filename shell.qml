// Dynamic Island for Hyprland on Quickshell  (single file)
//
// Click the pill to expand it. Everything else lives inside the island:
//   launcher, Android-style control center (right-click tiles for menus),
//   wallpaper picker, media preview, power menu, volume/brightness OSD,
//   notifications (on the pill or in the top-right corner).
//
// IPC (called by qs.lua or other Hyprland shortcuts):
//   qs ipc call launcher      toggle | open | close
//   qs ipc call controlcenter toggle
//   qs ipc call notifications toggle    (notification history in the control center)
//   qs ipc call media         toggle | playpause | next | prev
//   qs ipc call powermenu     toggle
//   qs ipc call wallpaper     picker | next | prev | random | set <path>
//   qs ipc call audio         up | down | mute
//   qs ipc call brightness    up | down
//   qs ipc call island        toggle | toggleReserve | reserveOn | reserveOff |
//                             toggleNotifCorner | toggleDnd | dismissNotifs | closeAll
//   qs ipc call settings      toggle | open | close   (full settings panel)
//   qs ipc call screenshot    area | full   (hyprshot; area uses --freeze)
//   qs ipc call lockscreen    lock          (native WlSessionLock + PAM)
//
// Install: ~/.config/quickshell/shell.qml   then run: qs
// Shortcut bindings are provided separately in qs.lua.
// Install the packages listed in requirements.txt, then run install.sh to
// copy the files. NOTE: this shell is the notification daemon.
// Stop mako/dunst/swaync first.
// Settings are saved to ~/.local/state/quickshell-island/settings.json

import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Bluetooth
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Services.Pam
import Quickshell.Widgets

ShellRoot {
    id: root

    // =====================================================================
    // SETTINGS (defaults; toggles you change are saved and override these)
    // =====================================================================
    property bool reserveSpace: true               // reserve space for the island
    property bool notifCorner: false               // false = notifications on the pill, true = top right
    property bool dnd: false                       // do not disturb
    property int notificationDuration: 3           // popup lifetime in seconds (1-15)
    property bool nightWanted: false
    property int nightTemp: 4000
    property bool caffeineWanted: false

    readonly property int reserveGap: 0            // extra gap below the island when reserving
    readonly property string wallpaperDir: Quickshell.env("HOME") + "/Pictures/Wallpapers"
    readonly property string fontFamily: "SF Pro Display"

    readonly property color cBg: "#000000"
    readonly property color cFg: "#ffffff"
    readonly property color cDim: "#8e8e93"
    readonly property color cTrack: "#29292c"
    readonly property color cCard: "#101012"
    readonly property color cChip: "#202024"

    // Clipboard history is provided by cliphist; wl-copy restores a selection.
    property var clipboardItems: []
    property string clipboardStatus: ""

    // Screenshot selection is launched detached so slurp never blocks the
    // Quickshell UI/event loop. A completion IPC releases the busy guard.
    property bool screenshotBusy: false

    // Native Quickshell lock screen state. Password text stays in memory only
    // and is sent directly to the PAM conversation; it is never persisted.
    property string lockEntry: ""
    property string lockStatus: ""
    property bool lockBusy: false
    property bool lockShowDate: true          // show date below the lock-screen clock

    // =====================================================================
    // STATE
    // =====================================================================
    property string mode: ""              // media, launcher, control, wallpaper, power, clipboard
    property string controlSub: ""        // "", wifi, bt, night, audio, notifications
    property string activeScreenName: ""
    property bool pinned: false           // island expanded (toggled by clicking the pill)

    property bool osdVisible: false
    property string osdKind: "volume"
    property int brightness: 50
    property string lastObservedBrightnessRaw: ""

    property var wallpapers: []
    property int wallpaperIndex: -1
    property string currentWallpaper: ""

    property bool wifiOn: false
    property string wifiSsid: ""
    // Connected network strength as arc count for the wifi widget (1-3)
    readonly property int wifiArcs: {
        for (let i = 0; i < wifiNets.length; i++)
            if (wifiNets[i].inUse)
                return wifiNets[i].signal >= 75 ? 3 : wifiNets[i].signal >= 45 ? 2 : 1;
        return 3;   // nothing known yet: draw the full icon
    }
    property bool nightOn: false
    property bool caffeineOn: false

    // ---------- pill widgets ----------
    property string pillStyle: "pill"   // "pill" (compact) | "notch" (wide bar)
    property bool time24: true               // 24h vs 12h clock format
    property var pillWidgets: []        // pill chip ids, in order
    property var pillSides: ({})        // id -> "left" | "right"
    property bool hoverRevealPillWidgets: true // show extra pill widgets only while hovered

    // ---------- control center tiles ----------
    property var ccList: ["wifi", "bt", "night", "caffeine", "dnd", "notif", "reserve", "wallpaper"]
    property bool ccEdit: false

    // ---------- ram display ----------
    property string ramDisp: "pct"      // pct | gb | both
    property real ramUsedGB: 0
    property real ramTotalGB: 0
    property bool ramMenuOpen: false

    // ---------- device pickers (slider mini buttons) ----------
    property bool audioMenuOpen: false
    property bool brightMenuOpen: false
    property string brightDevice: ""        // "" = brightnessctl default
    property var brightDevices: []          // device names from `brightnessctl -l`
    readonly property string brightDevArg: brightnessDeviceArg()
    readonly property var sourceList: {
        const all = Array.from(Pipewire.nodes.values);
        return all.filter(n => !n.isSink && !n.isStream
            && (n.type & PwNodeType.Audio)
            && String(n.name || "").indexOf(".monitor") < 0);
    }
    readonly property var outputStreams: {
        const all = Array.from(Pipewire.nodes.values);
        return all.filter(n => n.isStream
            && String(n.properties && n.properties["media.class"] || "").indexOf("Source") < 0);
    }
    readonly property var inputStreams: {
        const all = Array.from(Pipewire.nodes.values);
        return all.filter(n => n.isStream
            && String(n.properties && n.properties["media.class"] || "").indexOf("Source") >= 0);
    }

    property var wifiNets: []
    property string wifiPrompt: ""
    property string wifiMsg: ""

    property var toasts: []               // [{ n: Notification, until: ms (0 = sticky) }]
    property var notifHistory: []         // [{ app, summary, body, icon, at }] (newest first)
    property bool settingsLoaded: false

    property int cpuUsage: 0
    property int ramUsage: 0

    property string wifiConnecting: ""    // ssid currently being connected to

    property var fullscreenMonitors: []   // names of monitors with a fullscreen window

    SystemClock {
        id: clock
        precision: SystemClock.Seconds
    }

    // Quickshell's PAM integration. The "login" service uses the system PAM
    // authentication stack; no external locker or password helper is involved.
    PamContext {
        id: lockPam
        config: "login"
        user: Quickshell.env("USER")

        onPamMessage: {
            if (lockPam.responseRequired)
                lockPam.respond(root.lockEntry);
            else if (lockPam.message !== "")
                root.lockStatus = lockPam.message;
        }

        onCompleted: result => {
            root.lockBusy = false;
            if (result === PamResult.Success) {
                root.lockEntry = "";
                root.lockStatus = "";
                lockSession.locked = false;
            } else {
                root.lockEntry = "";
                root.lockStatus = result === PamResult.Failed
                    ? "Incorrect password" : "Authentication failed";
            }
        }

        onError: error => {
            root.lockBusy = false;
            root.lockEntry = "";
            root.lockStatus = "Authentication error";
        }
    }

    onLockEntryChanged: {
        if (lockEntry.length > 0) lockStatus = "";
    }

    // ---------- Media ----------
    readonly property var player: {
        const list = Mpris.players.values;
        for (let i = 0; i < list.length; i++) {
            if (list[i].playbackState === MprisPlaybackState.Playing)
                return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }
    readonly property bool hasPlayer: player !== null
    readonly property bool isPlaying: hasPlayer && player.playbackState === MprisPlaybackState.Playing

    // ---------- Audio ----------
    PwObjectTracker { objects: [Pipewire.defaultAudioSink] }
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property real volume: sink && sink.audio ? sink.audio.volume : 0
    readonly property bool muted: sink && sink.audio ? sink.audio.muted : false

    readonly property var sinkList: {
        const all = Array.from(Pipewire.nodes.values);
        return all.filter(n => n.isSink && !n.isStream);
    }

    // ---------- Bluetooth ----------
    readonly property var btAdapter: Bluetooth.defaultAdapter
    readonly property bool btOn: btAdapter ? btAdapter.enabled : false
    readonly property string btConnectedName: {
        const arr = Array.from(Bluetooth.devices.values);
        for (let i = 0; i < arr.length; i++) {
            if (arr[i].connected) return arr[i].name || arr[i].deviceName || arr[i].address;
        }
        return "";
    }
    readonly property var btList: {
        const arr = Array.from(Bluetooth.devices.values);
        const scanning = btAdapter ? btAdapter.discovering : false;
        return arr
            .filter(d => d.paired || d.connected || scanning)
            .sort((a, b) => (b.connected - a.connected) || (b.paired - a.paired)
                || String(a.name).localeCompare(String(b.name)));
    }

    // =====================================================================
    // HELPERS
    // =====================================================================
    function fmtTime(s) {
        if (!isFinite(s) || s < 0) s = 0;
        const m = Math.floor(s / 60);
        const sec = Math.floor(s % 60);
        return m + ":" + (sec < 10 ? "0" : "") + sec;
    }

    function focusedScreenName() {
        return Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "";
    }

    function openMode(m) {
        activeScreenName = focusedScreenName();
        controlSub = "";
        wifiPrompt = "";
        mode = m;
        if (m === "wallpaper") wpList.running = true;
        if (m === "control") {
            stateProc.running = true;
            brightGet.running = true;
            usageProc.running = true;
        }
        if (m === "clipboard") {
            clipboardItems = [];
            clipboardStatus = "Loading clipboard history…";
            refreshClipboardHistory();
        }
    }

    function toggleMode(m) {
        if (mode === m) mode = "";
        else openMode(m);
    }

    onModeChanged: {
        ramMenuOpen = false;
        audioMenuOpen = false;
        brightMenuOpen = false;
        if (mode !== "control") {
            controlSub = "";
            wifiPrompt = "";
        }
    }

    function openSub(name) {
        controlSub = name;
        wifiPrompt = "";
        ramMenuOpen = false;
        audioMenuOpen = false;
        brightMenuOpen = false;
        if (name === "wifi") refreshWifi();
    }

    function showOsd(kind) {
        osdKind = kind;
        osdVisible = true;
        osdTimer.restart();
    }

    Timer {
        id: osdTimer
        interval: 1600
        onTriggered: root.osdVisible = false
    }

    function escapeMenus() {
        if (controlSub !== "") {
            controlSub = "";
            return;
        }
        mode = "";
        pinned = false;
    }

    function closeAllMenus() {
        mode = "";
        controlSub = "";
        wifiPrompt = "";
        pinned = false;
    }

    // =====================================================================
    // FULLSCREEN DETECTION
    // Timers keep this fresh; Hyprland events nudge it for responsiveness.
    // =====================================================================
    Process {
        id: fsPoll
        command: ["sh", "-c", "hyprctl -j monitors; echo ---; hyprctl -j clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parts = text.split("---");
                    const mons = JSON.parse(parts[0]);
                    const nameById = {};
                    mons.forEach(m => { nameById[m.id] = m.name; });
                    // Only treat a monitor as fullscreen when the fullscreen
                    // client belongs to that monitor's *currently active*
                    // workspace. A fullscreen window left on another workspace
                    // must not hide the island after switching away from it.
                    const activeWorkspaceByMonitor = {};
                    mons.forEach(m => {
                        activeWorkspaceByMonitor[m.id] = m.activeWorkspace
                            ? m.activeWorkspace.id : null;
                    });
                    const clients = JSON.parse(parts[1]);
                    const fs = [];
                    clients.forEach(c => {
                        const activeWs = activeWorkspaceByMonitor[c.monitor];
                        const clientWs = c.workspace ? c.workspace.id : null;
                        // Hyprland's internal fullscreen values are: 0 none,
                        // 1 maximized, 2 fullscreen, 3 maximized + fullscreen.
                        // Only states 2/3 cover the monitor edge-to-edge.
                        const fullscreenState = Number(c.fullscreen || 0);
                        if ((fullscreenState === 2 || fullscreenState === 3)
                                && activeWs !== null && clientWs === activeWs
                                && fs.indexOf(c.monitor) < 0) {
                            fs.push(c.monitor);
                        }
                    });
                    root.fullscreenMonitors = fs.map(id => nameById[id]).filter(n => !!n);
                } catch (e) {
                    console.warn("island: could not read hyprctl clients: " + e);
                }
            }
        }
    }

    Timer {
        interval: 2500
        repeat: true
        running: true
        onTriggered: if (!fsPoll.running) fsPoll.running = true
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            // Menus do NOT close on focus / workspace changes. Clicking
            // anywhere outside the island (the click-catcher windows) or
            // pressing Esc closes them. Fullscreen state is refreshed here.
            if (event.name === "fullscreen" || event.name === "workspace" || event.name === "workspacev2" || event.name === "focusedmon" || event.name === "openwindow" || event.name === "closewindow" || event.name === "movewindow" || event.name === "movewindowv2")
                fsPoll.running = true;
        }
    }

    // =====================================================================
    // PERSISTENCE
    // =====================================================================
    function persist() {
        if (settingsLoaded) persistTimer.restart();
    }

    onReserveSpaceChanged: persist()
    onNotifCornerChanged: persist()
    onDndChanged: persist()
    onNotificationDurationChanged: persist()
    onNightWantedChanged: persist()
    onNightTempChanged: persist()
    onCaffeineWantedChanged: persist()
    onPillStyleChanged: persist()
    onPillWidgetsChanged: persist()
    onPillSidesChanged: persist()
    onHoverRevealPillWidgetsChanged: persist()
    onCcListChanged: persist()
    onRamDispChanged: persist()
    onLockShowDateChanged: persist()
    onBrightDeviceChanged: {
        persist();
        lastObservedBrightnessRaw = "";
        brightGet.running = true;
        brightnessWatch.running = false;
        brightnessWatch.running = true;
    }

    Timer {
        id: persistTimer
        interval: 300
        onTriggered: {
            const data = JSON.stringify({
                reserveSpace: root.reserveSpace,
                notifCorner: root.notifCorner,
                dnd: root.dnd,
                notificationDuration: root.notificationDuration,
                nightWanted: root.nightWanted,
                nightTemp: root.nightTemp,
                caffeineWanted: root.caffeineWanted,
                pillStyle: root.pillStyle,
                pillWidgets: root.pillWidgets,
                pillSides: root.pillSides,
                hoverRevealPillWidgets: root.hoverRevealPillWidgets,
                ccList: root.ccList,
                ramDisp: root.ramDisp,
                brightDevice: root.brightDevice,
                time24: root.time24,
                lockShowDate: root.lockShowDate
            });
            Quickshell.execDetached(["sh", "-c",
                "mkdir -p \"$HOME/.local/state/quickshell-island\" && printf '%s' \"$1\" > \"$HOME/.local/state/quickshell-island/settings.json\"",
                "_", data]);
        }
    }

    function loadSettings(txt) {
        try {
            if (txt.trim().length > 0) {
                const o = JSON.parse(txt);
                if (o.reserveSpace !== undefined) reserveSpace = o.reserveSpace;
                if (o.notifCorner !== undefined) notifCorner = o.notifCorner;
                if (o.dnd !== undefined) dnd = o.dnd;
                if (o.notificationDuration !== undefined) {
                    const savedDuration = Number(o.notificationDuration);
                    if (Number.isFinite(savedDuration))
                        notificationDuration = Math.max(1, Math.min(15, Math.round(savedDuration)));
                }
                if (o.nightWanted !== undefined) nightWanted = o.nightWanted;
                if (o.nightTemp !== undefined) nightTemp = o.nightTemp;
                if (o.caffeineWanted !== undefined) caffeineWanted = o.caffeineWanted;
                if (o.pillStyle !== undefined && (o.pillStyle === "pill" || o.pillStyle === "notch")) pillStyle = o.pillStyle;
                if (o.pillWidgets !== undefined && Array.isArray(o.pillWidgets)) pillWidgets = o.pillWidgets;
                if (o.pillSides !== undefined) pillSides = o.pillSides;
                if (o.hoverRevealPillWidgets !== undefined) hoverRevealPillWidgets = !!o.hoverRevealPillWidgets;
                if (o.ccList !== undefined && Array.isArray(o.ccList)) ccList = o.ccList;
                if (o.ramDisp !== undefined) ramDisp = o.ramDisp;
                if (o.brightDevice !== undefined) brightDevice = String(o.brightDevice);
                if (o.time24 !== undefined) time24 = !!o.time24;
                if (o.lockShowDate !== undefined) lockShowDate = !!o.lockShowDate;
            }
        } catch (e) {
            console.warn("island: could not read settings: " + e);
        }
        settingsLoaded = true;
        applyWanted();
    }

    function applyWanted() {
        if (nightWanted)
            Quickshell.execDetached(["sh", "-c", "pgrep -x hyprsunset >/dev/null || hyprsunset -t " + nightTemp]);
        if (caffeineWanted)
            Quickshell.execDetached(["sh", "-c", "pkill -x hypridle"]);
        refreshTimer.restart();
    }

    Process {
        id: settingsLoad
        running: true
        command: ["sh", "-c", "cat \"$HOME/.local/state/quickshell-island/settings.json\" 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: root.loadSettings(text)
        }
    }

    // =====================================================================
    // VOLUME / BRIGHTNESS
    // =====================================================================
    function adjustVolume(d) {
        if (!sink || !sink.audio) return;
        sink.audio.muted = false;
        sink.audio.volume = Math.max(0, Math.min(1, sink.audio.volume + d));
        showOsd("volume");
    }

    function toggleMute() {
        if (!sink || !sink.audio) return;
        sink.audio.muted = !sink.audio.muted;
        showOsd("volume");
    }

    function setVolume(frac) {
        if (!sink || !sink.audio) return;
        sink.audio.muted = false;
        sink.audio.volume = Math.max(0, Math.min(1, frac));
        showOsd("volume");
    }


    // Keep the volume OSD in sync with external controls too (wpctl, pactl,
    // keyboard media keys, Bluetooth output changes). PipeWire notifies us
    // when the default sink's channel volumes or mute state changes.
    Connections {
        target: root.sink && root.sink.audio ? root.sink.audio : null
        // PipeWire's scalar volume property changes for wpctl/pactl and
        // hardware/media-key adjustments, not only changes made by this UI.
        function onVolumesChanged() { root.showOsd("volume"); }
        function onMutedChanged() { root.showOsd("volume"); }
    }

    Connections {
        target: Pipewire
        function onDefaultAudioSinkChanged() {
            root.showOsd("volume");
        }
    }

    function volumeWheel(event) {
        const delta = event.angleDelta.y !== 0
            ? event.angleDelta.y / 120
            : event.pixelDelta.y / 160;
        if (delta === 0) return;
        const steps = Math.max(1, Math.min(4, Math.round(Math.abs(delta))));
        root.adjustVolume((delta > 0 ? 1 : -1) * steps * 0.05);
        event.accepted = true;
    }

    Process {
        id: brightGet
        running: true
        command: ["sh", "-c", "brightnessctl " + root.brightDevArg + "-m 2>/dev/null | head -n1 | cut -d, -f4 | tr -d %"]
        stdout: StdioCollector {
            onStreamFinished: {
                const v = parseInt(text.trim());
                if (!isNaN(v)) root.brightness = v;
            }
        }
    }


    // A single persistent shell reads sysfs directly. It catches brightness
    // changes made outside this shell (Hyprland keybinds, brightnessctl, etc.)
    // without spawning a new process on every polling interval.
    Process {
        id: brightnessWatch
        running: true
        command: ["sh", "-c",
            "device=\"$1\"\n" +
            "find_path() {\n" +
            "  if [ -n \"$device\" ]; then\n" +
            "    for cls in backlight leds; do\n" +
            "      for p in /sys/class/\"$cls\"/$device/brightness; do\n" +
            "        [ -r \"$p\" ] && { printf '%s\\n' \"$p\"; return; }\n" +
            "      done\n" +
            "    done\n" +
            "  else\n" +
            "    for cls in backlight leds; do\n" +
            "      for p in /sys/class/\"$cls\"/*/brightness; do\n" +
            "        [ -r \"$p\" ] && { printf '%s\\n' \"$p\"; return; }\n" +
            "      done\n" +
            "    done\n" +
            "  fi\n" +
            "}\n" +
            "path=\"$(find_path)\"; last=\"\"\n" +
            "while :; do\n" +
            "  if [ -z \"$path\" ] || [ ! -r \"$path\" ]; then path=\"$(find_path)\"; sleep 0.4; continue; fi\n" +
            "  cur=\"\"; max=\"\"\n" +
            "  IFS= read -r cur < \"$path\" 2>/dev/null || cur=\"\"\n" +
            "  IFS= read -r max < \"${path%/*}/max_brightness\" 2>/dev/null || max=\"\"\n" +
            "  case \"$cur:$max\" in *[!0-9:]*|:*) ;; *) if [ \"$max\" -gt 0 ]; then pair=\"$cur:$max\"; if [ \"$pair\" != \"$last\" ]; then printf '%s\\n' \"$pair\"; last=\"$pair\"; fi; fi ;; esac\n" +
            "  sleep 0.25\n" +
            "done",
            "_", root.brightDevice]
        stdout: SplitParser {
            onRead: data => {
                const raw = String(data).trim();
                const parts = raw.split(":");
                if (parts.length !== 2) return;
                const current = Number(parts[0]);
                const maximum = Number(parts[1]);
                if (!Number.isFinite(current) || !Number.isFinite(maximum) || maximum <= 0) return;
                if (root.lastObservedBrightnessRaw !== "" && raw !== root.lastObservedBrightnessRaw)
                    root.showOsd("brightness");
                root.lastObservedBrightnessRaw = raw;
                root.brightness = Math.max(0, Math.min(100, Math.round(current * 100 / maximum)));
            }
        }
    }

    Process {
        id: brightStep
        property string arg: "5%+"
        command: ["sh", "-c",
            "brightnessctl " + root.brightDevArg + "-n2 set \"$1\" >/dev/null 2>&1; brightnessctl " + root.brightDevArg + "-m 2>/dev/null | head -n1 | cut -d, -f4 | tr -d %",
            "_", brightStep.arg]
        stdout: StdioCollector {
            onStreamFinished: {
                const v = parseInt(text.trim());
                if (!isNaN(v)) {
                    root.brightness = v;
                    root.showOsd("brightness");
                }
            }
        }
    }

    function stepBrightness(arg) {
        brightStep.arg = arg;
        brightStep.running = true;
    }

    function setBrightness(frac) {
        brightness = Math.max(1, Math.min(100, Math.round(frac * 100)));
        brightTimer.restart();
        showOsd("brightness");
    }

    Timer {
        id: brightTimer
        interval: 80
        onTriggered: Quickshell.execDetached(["sh", "-c",
            "brightnessctl " + root.brightDevArg + "-n2 set \"$1\" >/dev/null 2>&1",
            "_", root.brightness + "%"])
    }

    // Devices for the brightness slider's picker (`brightnessctl -l`)
    Process {
        id: brightDevList
        command: ["sh", "-c", "brightnessctl -l 2>/dev/null | grep -o \"'[^']*'\" | tr -d \"'\""]
        stdout: StdioCollector {
            onStreamFinished: {
                root.brightDevices = text.split("\n")
                    .map(l => l.trim()).filter(l => l.length > 0);
            }
        }
    }

    // ---------- per-app audio routing helpers ----------
    function brightDeviceArg() {
        return brightDevice !== "" ? "--device=" + brightDevice + " " : "";
    }

    // Which output device an app stream currently plays to (best effort)
    function appCurrentSink(node) {
        const t = node.properties ? String(node.properties["target.node"] || "") : "";
        const list = sinkList;
        for (let i = 0; i < list.length; i++)
            if (String(list[i].id) === t || list[i].name === t) return list[i];
        return Pipewire.defaultAudioSink;
    }

    // Cycle an app's playback to the next output device via pactl
    // (PipeWire node ids match PulseAudio stream indexes).
    function cycleAppOutput(node) {
        const list = sinkList;
        if (list.length < 2) return;
        const cur = appCurrentSink(node);
        let i = list.indexOf(cur);
        i = (Math.max(0, i) + 1) % list.length;
        Quickshell.execDetached(["pactl", "move-sink-input", String(node.id), list[i].name]);
    }

    function appCurrentSource(node) {
        const t = node.properties ? String(node.properties["target.node"] || "") : "";
        const list = sourceList;
        for (let i = 0; i < list.length; i++)
            if (String(list[i].id) === t || list[i].name === t) return list[i];
        return Pipewire.defaultAudioSource;
    }

    function cycleAppInput(node) {
        const list = sourceList;
        if (list.length < 2) return;
        const cur = appCurrentSource(node);
        let i = list.indexOf(cur);
        i = (Math.max(0, i) + 1) % list.length;
        Quickshell.execDetached(["pactl", "move-source-output", String(node.id), list[i].name]);
    }

    // =====================================================================
    // WALLPAPERS
    // Rendered natively by Quickshell: a full-screen surface on the Wayland
    // bottom layer (above the background, below every window). No external
    // wallpaper daemon is needed.
    // =====================================================================
    function applyWallpaper(path) {
        if (!path) return;
        currentWallpaper = path;
        syncWallpaperIndex();
        Quickshell.execDetached(["sh", "-c",
            "mkdir -p \"$HOME/.cache\"; printf '%s' \"$1\" > \"$HOME/.cache/quickshell-island-wallpaper\"",
            "_", path]);
    }

    function syncWallpaperIndex() {
        wallpaperIndex = wallpapers.indexOf(currentWallpaper);
    }

    function stepWallpaper(d) {
        const n = wallpapers.length;
        if (n === 0) {
            wpList.running = true;
            return;
        }
        const i = wallpaperIndex < 0 ? 0 : wallpaperIndex;
        applyWallpaper(wallpapers[(i + d + n) % n]);
    }

    function randomWallpaper() {
        const n = wallpapers.length;
        if (n === 0) {
            wpList.running = true;
            return;
        }
        let i = Math.floor(Math.random() * n);
        if (n > 1 && i === wallpaperIndex) i = (i + 1) % n;
        applyWallpaper(wallpapers[i]);
    }

    function fileUrl(path) {
        return "file://" + path.split("/").map(encodeURIComponent).join("/");
    }

    Process {
        id: wpList
        running: true
        command: ["sh", "-c",
            "find -L \"$1\" -maxdepth 2 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' -o -iname '*.gif' \\) 2>/dev/null | sort",
            "_", root.wallpaperDir]
        stdout: StdioCollector {
            onStreamFinished: {
                root.wallpapers = text.split("\n").filter(s => s.length > 0);
                root.syncWallpaperIndex();
            }
        }
    }

    Process {
        id: wpRestore
        running: true
        command: ["sh", "-c", "cat \"$HOME/.cache/quickshell-island-wallpaper\" 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                const p = text.trim();
                if (p.length > 0) root.applyWallpaper(p);
            }
        }
    }

    // =====================================================================
    // QUICK TOGGLES
    // =====================================================================
    readonly property string stateScript: [
        "echo wifi=$(nmcli radio wifi 2>/dev/null)",
        "echo ssid=$(nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1==\"yes\"{print $2; exit}')",
        "echo night=$(pgrep -x hyprsunset >/dev/null && echo yes || echo no)",
        "echo caffeine=$(pgrep -x hypridle >/dev/null && echo no || echo yes)"
    ].join("\n")

    Process {
        id: stateProc
        running: true
        command: ["sh", "-c", root.stateScript]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = {};
                text.split("\n").forEach(l => {
                    const i = l.indexOf("=");
                    if (i > 0) m[l.slice(0, i)] = l.slice(i + 1).trim();
                });
                root.wifiOn = m.wifi === "enabled";
                root.wifiSsid = m.ssid || "";
                root.nightOn = m.night === "yes";
                root.caffeineOn = m.caffeine === "yes";
            }
        }
    }

    Timer {
        id: refreshTimer
        interval: 700
        onTriggered: stateProc.running = true
    }

    // ---------- CPU / RAM usage for the control center ----------
    Process {
        id: usageProc
        command: ["sh", "-c", [
            "R1=$(awk '/^cpu /{print $2+$3+$4, $5}' /proc/stat)",
            "B1=${R1%% *}; I1=${R1##* }",
            "sleep 0.35",
            "R2=$(awk '/^cpu /{print $2+$3+$4, $5}' /proc/stat)",
            "B2=${R2%% *}; I2=${R2##* }",
            "T=$(( (B2 - B1) + (I2 - I1) ))",
            "[ \"$T\" -gt 0 ] && echo \"cpu=$(( (B2 - B1) * 100 / T ))\" || echo cpu=0",
            "free | awk '/^Mem:/{printf \"mem=%d\\nmemused=%.2f\\nmemtotal=%.2f\\n\", $3 * 100 / $2, $3 / 1048576, $2 / 1048576}'"
        ].join("\n")]
        stdout: StdioCollector {
            onStreamFinished: {
                text.split("\n").forEach(l => {
                    const i = l.indexOf("=");
                    if (i <= 0) return;
                    const k = l.slice(0, i);
                    const v = parseFloat(l.slice(i + 1));
                    if (isNaN(v)) return;
                    if (k === "cpu") root.cpuUsage = Math.max(0, Math.min(100, Math.round(v)));
                    else if (k === "mem") root.ramUsage = Math.max(0, Math.min(100, Math.round(v)));
                    else if (k === "memused") root.ramUsedGB = v;
                    else if (k === "memtotal") root.ramTotalGB = v;
                });
            }
        }
    }

    Timer {
        interval: 5000
        repeat: true
        running: root.mode === "control"
        onTriggered: if (!usageProc.running) usageProc.running = true
    }

    function setNight(on) {
        nightWanted = on;
        nightOn = on;
        if (on)
            Quickshell.execDetached(["sh", "-c", "pkill -x hyprsunset; hyprsunset -t " + nightTemp]);
        else
            Quickshell.execDetached(["sh", "-c", "pkill -x hyprsunset"]);
        refreshTimer.restart();
    }

    function setNightTemp(k) {
        nightTemp = k;
        setNight(true);
    }

    function setCaffeine(on) {
        caffeineWanted = on;
        caffeineOn = on;
        if (on)
            Quickshell.execDetached(["sh", "-c", "pkill -x hypridle"]);
        else
            Quickshell.execDetached(["sh", "-c", "pgrep -x hypridle >/dev/null || hypridle"]);
        refreshTimer.restart();
    }

    function setWifiRadio(on) {
        wifiOn = on;
        Quickshell.execDetached(["nmcli", "radio", "wifi", on ? "on" : "off"]);
        refreshTimer.restart();
        wifiListTimer.restart();
    }

    function setBluetooth(on) {
        if (btAdapter) btAdapter.enabled = on;
    }

    // =====================================================================
    // TILE + PILL WIDGET REGISTRIES
    // =====================================================================
    readonly property var allCcTiles: ["wifi", "bt", "night", "caffeine", "dnd", "notif", "reserve", "wallpaper", "power", "launcher", "screenshot", "playpause"]

    function ccDef(id) {
        switch (id) {
        case "wifi":
            return { icon: "wifi", label: "Wi-Fi",
                sub: !root.wifiOn ? "Off" : (root.wifiSsid !== "" ? root.wifiSsid : "On"),
                on: root.wifiOn,
                click: () => root.setWifiRadio(!root.wifiOn),
                right: () => root.openSub("wifi") };
        case "bt":
            return { icon: "bluetooth", label: "Bluetooth",
                sub: !root.btOn ? "Off" : (root.btConnectedName !== "" ? root.btConnectedName : "On"),
                on: root.btOn,
                click: () => root.setBluetooth(!root.btOn),
                right: () => root.openSub("bt") };
        case "night":
            return { icon: "moon", label: "Night light",
                sub: root.nightOn ? (root.nightTemp + " K") : "Off",
                on: root.nightOn,
                click: () => root.setNight(!root.nightOn),
                right: () => root.openSub("night") };
        case "caffeine":
            return { icon: "coffee", label: "Caffeine",
                sub: root.caffeineOn ? "On" : "Off",
                on: root.caffeineOn,
                click: () => root.setCaffeine(!root.caffeineOn),
                right: () => {} };
        case "dnd":
            return { icon: "dnd", label: "Do not disturb",
                sub: root.dnd ? "On" : "Off",
                on: root.dnd,
                click: () => { root.dnd = !root.dnd; },
                right: () => {} };
        case "notif":
            return { icon: "bell", label: "Notifications",
                sub: root.notifCorner ? "Top right" : "On pill",
                on: root.notifCorner,
                click: () => { root.notifCorner = !root.notifCorner; },
                right: () => root.openSub("notifications") };
        case "reserve":
            return { icon: "window", label: "Reserve space",
                sub: root.reserveSpace ? "On" : "Off",
                on: root.reserveSpace,
                click: () => { root.reserveSpace = !root.reserveSpace; },
                right: () => {} };
        case "wallpaper":
            return { icon: "image", label: "Wallpaper",
                sub: "Choose",
                on: false,
                click: () => root.openMode("wallpaper"),
                right: () => {} };
        case "power":
            return { icon: "power", label: "Power",
                sub: "",
                on: false,
                click: () => root.openMode("power"),
                right: () => {} };
        case "launcher":
            return { icon: "grid", label: "Apps",
                sub: "",
                on: false,
                click: () => root.openMode("launcher"),
                right: () => {} };
        case "screenshot":
            return { icon: "camera", label: "Screenshot",
                sub: "",
                on: false,
                click: () => root.shoot("area"),
                right: () => root.shoot("full") };
        case "playpause":
            return { icon: root.isPlaying ? "back" : "volume", label: root.isPlaying ? "Pause" : "Play",
                sub: "",
                on: false,
                click: () => { if (root.hasPlayer) root.player.togglePlaying(); },
                right: () => root.openMode("media") };
        }
        return { icon: "window", label: id, sub: "", on: false, click: () => {}, right: () => {} };
    }

    function moveCcTile(i, d) {
        const list = ccList.slice();
        const j = i + d;
        if (j < 0 || j >= list.length) return;
        const t = list[i]; list[i] = list[j]; list[j] = t;
        ccList = list;
    }

    function addCcTile(id) {
        if (ccList.indexOf(id) >= 0) return;
        ccList = ccList.concat([id]);
    }

    function removeCcTile(id) {
        ccList = ccList.filter(x => x !== id);
    }

    // Media is an optional pill widget; enable it from Settings > Pill widgets.
    readonly property var allPillWidgets: ["cpu", "ram", "wifi", "bt", "battery", "notifs", "launcher", "workspaces", "media"]

    function pwDef(id) {
        switch (id) {
        case "cpu":
            // Icon chip with the live usage next to it; tone goes red under
            // load. Tap opens the control center, right-click is spare.
            return { label: "CPU", icon: "cpu", text: root.cpuUsage + "%",
                tone: root.cpuUsage > 85 ? "#ff453a" : "#ffffff",
                click: () => root.openMode("control"),
                right: () => {} };
        case "ram":
            // Number follows the display format chosen for RAM in settings.
            const ramTxt = root.ramDisp === "pct" ? root.ramUsage + "%"
                : root.ramDisp === "gb"
                    ? root.ramUsedGB.toFixed(1) + "GB"
                    : root.ramUsage + "% " + root.ramUsedGB.toFixed(1) + "GB";
            return { label: "RAM", icon: "ram", text: ramTxt,
                tone: root.ramUsage > 85 ? "#ff453a" : "#ffffff",
                click: () => root.openMode("control"),
                right: () => {
                    root.controlSub = "";
                    root.openMode("control");
                    root.ramMenuOpen = true;
                } };
        case "wifi":
            return { label: "Wi-Fi", icon: "wifi", arcs: root.wifiOn ? root.wifiArcs : 0,
                slashed: !root.wifiOn, on: root.wifiOn, tone: "#ffffff",
                click: () => { root.openMode("control"); root.openSub("wifi"); },
                right: () => root.setWifiRadio(!root.wifiOn) };
        case "bt":
            return { label: "Bluetooth", icon: "bluetooth", on: root.btOn, tone: "#ffffff",
                click: () => { root.openMode("control"); root.openSub("bt"); },
                right: () => root.setBluetooth(!root.btOn) };
        case "battery": {
            // The percentage is drawn inside the battery icon itself, so the
            // chip carries no side text unless there is no battery at all.
            const b = UPower.displayDevice;
            const has = !!(b && b.isPresent);
            return { label: "Battery", icon: has ? "battery" : "", text: has ? "" : "AC",
                on: root.pwBatteryCharging(), tone: "#ffffff",
                click: () => root.openMode("control"),
                right: () => {} };
        }
        case "notifs":
            return { label: "Notifications", icon: "bell", badge: root.notifHistory.length, tone: "#ffffff",
                click: () => { root.openMode("control"); root.openSub("notifications"); },
                right: () => root.clearNotifHistory() };
        case "launcher":
            return { label: "Apps", icon: "grid", tone: "#ffffff",
                click: () => root.openMode("launcher"),
                right: () => {} };
        case "workspaces":
            return { label: "Workspaces", text: root.pwWorkspaceText(),
                click: () => root.dispatchWorkspace("r+1"),
                right: () => root.dispatchWorkspace("r-1") };
        case "media": {
            const title = root.hasPlayer && root.player.trackTitle
                ? String(root.player.trackTitle) : "Media";
            const shortTitle = title.length > 13 ? title.slice(0, 12) + "…" : title;
            return { label: "Media", icon: root.isPlaying ? "music" : "pause", text: shortTitle,
                tone: "#ffffff",
                click: () => root.openMode("media"),
                right: () => { if (root.player) root.player.togglePlaying(); } };
        }
        }
        return { label: id, text: "" };
    }

    readonly property string clockFmt: root.time24 ? "HH:mm" : "h:mm AP"

    function pwSide(id) { return pillSides[id] === "right" ? "right" : "left"; }

    function pwToggleSide(id) {
        const map = Object.assign({}, pillSides);
        map[id] = pwSide(id) === "right" ? "left" : "right";
        pillSides = map;
    }

    function pwAddRemove(id) {
        if (pillWidgets.indexOf(id) >= 0)
            pillWidgets = pillWidgets.filter(x => x !== id);
        else
            pillWidgets = pillWidgets.concat([id]);
    }

    function movePillWidget(i, d) {
        const list = pillWidgets.slice();
        const j = i + d;
        if (j < 0 || j >= list.length) return;
        const t = list[i]; list[i] = list[j]; list[j] = t;
        pillWidgets = list;
    }

    function pwBatteryCharging() {
        // Plugged in counts as charging: UPower reports "fully-charged"
        // (not "charging") once the battery tops off on AC.
        const b = UPower.displayDevice;
        if (!b || !b.isPresent) return false;
        return b.state === UPowerDeviceState.Charging
            || b.state === UPowerDeviceState.FullyCharged
            || b.state === UPowerDeviceState.PendingCharge;
    }

    function pwWorkspaceText() {
        return Hyprland.focusedWorkspace ? String(Hyprland.focusedWorkspace.id) : "–";
    }

    // Hyprland 0.55+ evaluates dispatcher requests as Lua when hyprland.lua
    // is active. Never send bare strings such as "workspace 1" in that mode.
    function dispatchWorkspace(workspace) {
        const target = String(workspace);
        if (Hyprland.usingLua !== false) {
            Hyprland.dispatch('hl.dsp.focus({ workspace = ' + JSON.stringify(target) + ' })');
        } else {
            Hyprland.dispatch("workspace " + target);
        }
    }

    function dispatchWindowFocus(address) {
        const target = "address:" + String(address);
        if (Hyprland.usingLua !== false) {
            Hyprland.dispatch('hl.dsp.focus({ window = ' + JSON.stringify(target) + ' })');
        } else {
            Hyprland.dispatch("focuswindow " + target);
        }
    }

    // Scroll-wheel workspace cycling uses Hyprland's relative r+1/r-1
    // targets, so it works through empty workspace IDs too.
    function cycleWorkspace(direction) {
        dispatchWorkspace(direction < 0 ? "r-1" : "r+1");
    }

    function focusNotificationApp(item) {
        if (!item) return false;

        const desktopId = String(item.desktopEntry || "").replace(/\.desktop$/i, "").toLowerCase();
        const appName = String(item.appName || item.app || "").toLowerCase();
        const appKeys = [];
        if (desktopId) {
            appKeys.push(desktopId);
            const tail = desktopId.split(".").pop();
            if (tail && tail !== desktopId) appKeys.push(tail);
        }
        if (appName) appKeys.push(appName);

        const normalize = value => String(value || "").toLowerCase().replace(/[^a-z0-9]/g, "");
        const keys = appKeys.map(normalize).filter(k => k.length >= 3);
        if (keys.length === 0) return false;

        const windows = Hyprland.toplevels && Hyprland.toplevels.values
            ? Array.from(Hyprland.toplevels.values) : [];
        const match = windows.find(window => {
            const info = window.lastIpcObject || {};
            const candidates = [info.class, info.initialClass, info.appid, info.appId]
                .map(normalize).filter(Boolean);
            return candidates.some(candidate => keys.some(key =>
                candidate === key || (key.length >= 4 && candidate.includes(key))
                || (candidate.length >= 4 && key.includes(candidate))));
        });

        if (match && match.address) {
            dispatchWindowFocus(match.address);
            return true;
        }
        return false;
    }

    function openNotification(item) {
        if (!item) return;

        const actions = item.actions ? Array.from(item.actions) : [];
        const defaultAction = actions.find(a => a.identifier === "default");
        if (defaultAction) {
            defaultAction.invoke();
        } else {
            const focused = focusNotificationApp(item);
            if (!focused) {
                const desktopId = String(item.desktopEntry || "");
                const appName = String(item.appName || item.app || "");
                let app = desktopId !== "" ? DesktopEntries.byId(desktopId) : null;
                if (!app && desktopId.endsWith(".desktop"))
                    app = DesktopEntries.byId(desktopId.slice(0, -8));
                if (!app && appName !== "" && typeof DesktopEntries.heuristicLookup === "function")
                    app = DesktopEntries.heuristicLookup(appName);
                if (app) app.execute();
            }

            // A non-default activation has no notification action to close it.
            if (typeof item.dismiss === "function") item.dismiss();
        }
        root.mode = "";
        root.pinned = false;
    }

    readonly property var leftPillWidgets: pillWidgets.filter(id => pwSide(id) === "left")
    readonly property var rightPillWidgets: pillWidgets.filter(id => pwSide(id) === "right")

    // ---------- bluetooth device options ----------
    property var btSel: null              // BluetoothDevice currently managed
    property bool btAuto: false           // auto-connect wish for the selected device

    function openBtDevice(d) { btSel = d; openSub("btdev"); }


    function startLock() {
        if (lockSession.locked) return;
        closeAllMenus();
        mode = "";
        pinned = false;
        lockEntry = "";
        lockStatus = "";
        lockBusy = false;
        lockSession.locked = true;
    }

    function submitLockPassword() {
        if (lockBusy || lockEntry.length === 0) return;
        lockStatus = "";
        lockBusy = true;
        if (!lockPam.start()) {
            lockBusy = false;
            lockEntry = "";
            lockStatus = "Unable to start authentication";
        }
    }

    function runPower(kind) {
        // Use the native Quickshell WlSessionLock + PamContext implementation.
        if (kind === "lock") {
            startLock();
            return;
        }

        let cmd = "";
        if (kind === "logout")
            cmd = "command -v hyprshutdown >/dev/null 2>&1 && hyprshutdown || loginctl terminate-user \"$USER\"";
        else if (kind === "reboot") cmd = "systemctl reboot";
        else if (kind === "shutdown") cmd = "systemctl poweroff";
        if (cmd === "") return;
        mode = "";
        Quickshell.execDetached(["sh", "-c", cmd]);
    }

    // ---------- clipboard history ----------
    function refreshClipboardHistory() {
        clipboardStatus = "Loading clipboard history…";
        // Restart even if a previous list request is still in flight.
        clipboardListProc.running = false;
        clipboardListProc.running = true;
    }

    function parseClipboardItems(output) {
        const raw = String(output || "").trim();
        let payload;
        try {
            payload = JSON.parse(raw || "{}");
        } catch (error) {
            clipboardItems = [];
            clipboardStatus = "Clipboard history returned invalid data. Try refreshing.";
            return;
        }

        if (payload.error) {
            clipboardItems = [];
            clipboardStatus = String(payload.error);
            return;
        }

        const rows = Array.isArray(payload.items) ? payload.items : [];
        const result = [];
        for (let i = 0; i < rows.length && result.length < 40; i++) {
            const row = rows[i] || {};
            const id = String(row.id || "");
            if (!/^\d+$/.test(id)) continue;

            const isImage = row.isImage === true;
            const mime = String(row.mime || (isImage && row.format ? "image/" + row.format : ""));
            const format = String(row.format || "").toLowerCase();
            const imagePath = String(row.imagePath || "");
            const imageUrl = imagePath
                ? "file://" + imagePath.split("/").map(part => encodeURIComponent(part)).join("/")
                : "";
            let preview = String(row.preview || "");
            if (!isImage && !preview.trim()) preview = "(whitespace-only item)";
            if (isImage && !preview.trim()) preview = format ? format.toUpperCase() : "Image";

            result.push({
                id: id,
                mime: mime,
                format: format,
                preview: preview.slice(0, 180),
                isImage: isImage,
                imageUrl: imageUrl
            });
        }

        clipboardItems = result;
        clipboardStatus = result.length
            ? "Select an item to restore it to your clipboard"
            : (String(payload.status || "") || "No clipboard history yet. Copy something, then refresh.");
    }

    function copyClipboardItem(itemId) {
        const safeId = String(itemId || "");
        if (!/^\d+$/.test(safeId)) return;

        let mime = "";
        for (let i = 0; i < clipboardItems.length; i++) {
            if (String(clipboardItems[i].id) === safeId) {
                mime = String(clipboardItems[i].mime || "");
                if (!mime && clipboardItems[i].isImage && clipboardItems[i].format)
                    mime = "image/" + String(clipboardItems[i].format);
                break;
            }
        }
        if (!/^[A-Za-z0-9.+_-]+\/[A-Za-z0-9.+_-]+$/.test(mime)) mime = "";
        const typeArg = mime ? " --type '" + mime + "'" : "";
        const script = [
            "set -eu",
            "state=\"${XDG_STATE_HOME:-$HOME/.local/state}/quickshell-island\"",
            "mkdir -p \"$state\"",
            "tmp=$(mktemp) || exit 1",
            "trap 'rm -f \"$tmp\"' EXIT",
            "cliphist decode " + safeId + " > \"$tmp\"",
            "hash=$(sha256sum \"$tmp\" | cut -d' ' -f1)",
            "marker=\"$state/cliphist-ignore-$hash\"",
            "last=\"$state/cliphist-last-text\"",
            "case \"" + mime + "\" in image/*) last=\"$state/cliphist-last-image\" ;; esac",
            "printf \"%s\" \"$hash\" > \"$last\"",
            ": > \"$marker\"",
            "(sleep 3; rm -f \"$marker\") >/dev/null 2>&1 &",
            "wl-copy" + typeArg + " < \"$tmp\"",
            "notify-send -t 900 'Clipboard' 'Copied to clipboard' >/dev/null 2>&1 || true"
        ].join("\n");
        Quickshell.execDetached(["sh", "-c", script]);
        mode = "";
    }

    // ---------- screenshots ----------
    function shoot(kind) {
        if (screenshotBusy) return;

        // Hyprshot performs the capture and clipboard copy. For full-screen
        // captures, success is confirmed from the saved file, not only its exit
        // code, because optional notification delivery can fail after saving.
        // The output folder is always explicit.
        const finishHook = "qs ipc call screenshot finished >/dev/null 2>&1 || true";
        const script = [
            "set -u",
            "dir=\"$HOME/Pictures/Screenshots\"",
            "finish() { " + finishHook + "; }",
            "trap finish EXIT",
            "notify_error() { command -v notify-send >/dev/null 2>&1 && notify-send -a Quickshell 'Screenshot' \"$1\" >/dev/null 2>&1 || true; }",
            "mkdir -p \"$dir\" || { notify_error 'Could not create ~/Pictures/Screenshots'; exit 1; }",
            "command -v hyprshot >/dev/null 2>&1 || { notify_error 'hyprshot is not installed'; exit 127; }",
            "filename=\"shot-$(date +%Y%m%d-%H%M%S-%N).png\"",
            kind === "full"
                ? [
                    "status=0",
                    // Hyprshot starts its grab worker in the background. Its
                    // monitor loop can return non-zero after capture, so wait
                    // for the output file and trust the completed file instead.
                    "hyprshot --silent --mode output --mode active --output-folder \"$dir\" --filename \"$filename\" || status=$?",
                    "file=\"$dir/$filename\"",
                    "attempt=0",
                    "last_size=0",
                    "size=0",
                    "while [ \"$attempt\" -lt 50 ]; do",
                    "  if [ -s \"$file\" ]; then",
                    "    size=$(wc -c < \"$file\" 2>/dev/null || echo 0)",
                    "    if [ \"$size\" -gt 0 ] && [ \"$size\" -eq \"$last_size\" ]; then break; fi",
                    "    last_size=$size",
                    "  fi",
                    "  sleep 0.1",
                    "  attempt=$((attempt + 1))",
                    "done",
                    "if [ -s \"$file\" ] && [ \"$size\" -gt 0 ] && [ \"$size\" -eq \"$last_size\" ]; then",
                    "  notify-send -a Hyprshot -i \"$file\" 'Screenshot saved' \"Saved to $file\" >/dev/null 2>&1 || true",
                    "else",
                    "  notify_error \"Full-screen capture failed (exit $status)\"",
                    "  exit \"${status:-1}\"",
                    "fi"
                ].join("\n")
                : "command -v hyprpicker >/dev/null 2>&1 || { notify_error 'Install hyprpicker to enable Hyprshot frozen selection'; exit 127; }\nhyprshot --mode region --freeze --output-folder \"$dir\" --filename \"$filename\" || { notify_error 'Area screenshot failed'; exit 1; }"
        ].join("\n");

        mode = "";
        screenshotBusy = true;
        // Detached: Hyprshot freezes the desktop with hyprpicker, then lets
        // slurp select from that frozen view. Quickshell remains responsive.
        Quickshell.execDetached(["sh", "-c", script]);
    }

    Process {
        id: clipboardListProc
        // Parse cliphist's documented `id<TAB>preview` output directly.
        // Python handles TSV and image thumbnail decoding without awk/IFS column loss.
        command: ["python3", "-c", [
            "import json, os, re, subprocess, tempfile",
            "try:",
            "    result = subprocess.run(['cliphist', 'list'], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)",
            "except FileNotFoundError:",
            "    print(json.dumps({'error': 'cliphist is not installed.'}))",
            "    raise SystemExit(0)",
            "except subprocess.CalledProcessError as exc:",
            "    message = (exc.stderr or '').strip()",
            "    if 'please store something first' in message.lower() or 'no such file' in message.lower():",
            "        print(json.dumps({'items': [], 'status': 'No clipboard history yet. Copy something, then refresh.'}))",
            "    else:",
            "        print(json.dumps({'error': message or 'Could not read clipboard history.'}))",
            "    raise SystemExit(0)",
            "cache = os.path.join(os.environ.get('XDG_CACHE_HOME', os.path.expanduser('~/.cache')), 'quickshell', 'cliphist-previews')",
            "os.makedirs(cache, exist_ok=True)",
            "items = []",
            "for line in result.stdout.splitlines():",
            "    if len(items) >= 40:",
            "        break",
            "    item_id, sep, preview = line.partition('\\t')",
            "    item_id = item_id.strip()",
            "    if not item_id.isdigit():",
            "        continue",
            "    if not sep:",
            "        preview = ''",
            "    match = re.search(r'\\b([A-Za-z0-9]+)\\s+(\\d+)x(\\d+)\\s+\\]\\]$', preview)",
            "    is_image = preview.startswith('[[ binary data ')",
            "    fmt = match.group(1).lower() if match else ''",
            "    image_path = ''",
            "    if is_image:",
            "        ext = re.sub(r'[^a-z0-9]', '', fmt) or 'img'",
            "        image_path = os.path.join(cache, item_id + '.' + ext)",
            "        if not os.path.isfile(image_path) or os.path.getsize(image_path) == 0:",
            "            fd, temp_path = tempfile.mkstemp(prefix=item_id + '.', suffix='.tmp', dir=cache)",
            "            try:",
            "                with os.fdopen(fd, 'wb') as target:",
            "                    subprocess.run(['cliphist', 'decode', item_id], stdout=target, stderr=subprocess.DEVNULL, check=True)",
            "                os.replace(temp_path, image_path)",
            "            except Exception:",
            "                try: os.unlink(temp_path)",
            "                except OSError: pass",
            "                image_path = ''",
            "        width = match.group(2) if match else ''",
            "        height = match.group(3) if match else ''",
            "        label = (fmt.upper() if fmt else 'IMAGE') + ((' · ' + width + '×' + height) if width and height else '')",
            "    else:",
            "        image_path = ''",
            "        label = preview.strip()",
            "        if not label:",
            "            try:",
            "                decoded = subprocess.run(['cliphist', 'decode', item_id], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout",
            "            except subprocess.CalledProcessError:",
            "                decoded = b''",
            "            if not decoded:",
            "                continue",
            "            decoded_text = decoded.decode('utf-8', errors='replace')",
            "            visible_text = ''.join(ch if ch.isprintable() else ' ' for ch in decoded_text)",
            "            label = ' '.join(visible_text.split()) or ('Whitespace text · ' + str(len(decoded)) + ' bytes')",
            "    items.append({'id': item_id, 'preview': label, 'mime': ('image/' + fmt) if is_image and fmt else '', 'format': fmt, 'isImage': is_image, 'imagePath': image_path})",
            "print(json.dumps({'items': items}, ensure_ascii=False))"
        ].join("\n")]
        stdout: StdioCollector {
            onStreamFinished: root.parseClipboardItems(text)
        }
    }

    // Separate text/image watchers. Each stores its payload to a temporary
    // file first, hashes it, and skips consecutive duplicate notifications.
    // Restoring a history item writes a one-shot ignore marker in copyClipboardItem().
    Process {
        id: clipboardTextWatcher
        running: true
        command: ["sh", "-c", [
            "command -v cliphist >/dev/null 2>&1 && command -v wl-paste >/dev/null 2>&1 || exit 0",
            "exec wl-paste --type text --watch sh -c '",
            "  state=\"${XDG_STATE_HOME:-$HOME/.local/state}/quickshell-island\"; mkdir -p \"$state\" || exit 0;",
            "  tmp=$(mktemp) || exit 0; cat > \"$tmp\" || { rm -f \"$tmp\"; exit 0; };",
            "  [ -s \"$tmp\" ] || { rm -f \"$tmp\"; exit 0; };",
            "  hash=$(sha256sum \"$tmp\" | cut -d\" \" -f1) || { rm -f \"$tmp\"; exit 0; };",
            "  last=\"$state/cliphist-last-text\"; lock=\"$state/cliphist-last-text.lock\";",
            "  exec 9>\"$lock\"; flock 9 || { rm -f \"$tmp\"; exit 0; };",
            "  marker=\"$state/cliphist-ignore-$hash\";",
            "  if [ -e \"$marker\" ]; then printf \"%s\" \"$hash\" > \"$last\"; rm -f \"$marker\" \"$tmp\"; exit 0; fi;",
            "  prev=$(cat \"$last\" 2>/dev/null || true);",
            "  if [ \"$hash\" = \"$prev\" ]; then rm -f \"$tmp\"; exit 0; fi;",
            "  mime=$(wl-paste --list-types 2>/dev/null | grep -m1 \"^text/plain\") || true; [ -n \"$mime\" ] || mime=text/plain;",
            "  if CLIPBOARD_TYPE=\"$mime\" cliphist store < \"$tmp\"; then printf \"%s\" \"$hash\" > \"$last.tmp.$$\" && mv -f \"$last.tmp.$$\" \"$last\"; qs ipc call clipboard refresh >/dev/null 2>&1 || true; fi;",
            "  rm -f \"$tmp\"",
            "'"
        ].join("\n")]
    }
    Process {
        id: clipboardImageWatcher
        running: true
        command: ["sh", "-c", [
            "command -v cliphist >/dev/null 2>&1 && command -v wl-paste >/dev/null 2>&1 || exit 0",
            "exec wl-paste --type image --watch sh -c '",
            "  state=\"${XDG_STATE_HOME:-$HOME/.local/state}/quickshell-island\"; mkdir -p \"$state\" || exit 0;",
            "  tmp=$(mktemp) || exit 0; cat > \"$tmp\" || { rm -f \"$tmp\"; exit 0; };",
            "  [ -s \"$tmp\" ] || { rm -f \"$tmp\"; exit 0; };",
            "  hash=$(sha256sum \"$tmp\" | cut -d\" \" -f1) || { rm -f \"$tmp\"; exit 0; };",
            "  last=\"$state/cliphist-last-image\"; lock=\"$state/cliphist-last-image.lock\";",
            "  exec 9>\"$lock\"; flock 9 || { rm -f \"$tmp\"; exit 0; };",
            "  marker=\"$state/cliphist-ignore-$hash\";",
            "  if [ -e \"$marker\" ]; then printf \"%s\" \"$hash\" > \"$last\"; rm -f \"$marker\" \"$tmp\"; exit 0; fi;",
            "  prev=$(cat \"$last\" 2>/dev/null || true);",
            "  if [ \"$hash\" = \"$prev\" ]; then rm -f \"$tmp\"; exit 0; fi;",
            "  mime=$(wl-paste --list-types 2>/dev/null | grep -m1 \"^image/\") || true; [ -n \"$mime\" ] || mime=image/png;",
            "  if CLIPBOARD_TYPE=\"$mime\" cliphist store < \"$tmp\"; then printf \"%s\" \"$hash\" > \"$last.tmp.$$\" && mv -f \"$last.tmp.$$\" \"$last\"; qs ipc call clipboard refresh >/dev/null 2>&1 || true; fi;",
            "  rm -f \"$tmp\"",
            "'"
        ].join("\n")]
    }

    // ---------- Wi-Fi menu ----------
    readonly property string wifiListScript: [
        "nmcli -t -f NAME,TYPE connection show | awk -F: '$2==\"802-11-wireless\"{print \"S:\"$1}'",
        "nmcli -t -f IN-USE,SIGNAL,SECURITY,SSID device wifi list | sed 's/^/N:/'"
    ].join("\n")

    Process {
        id: wifiList
        command: ["sh", "-c", root.wifiListScript]
        stdout: StdioCollector {
            onStreamFinished: root.parseWifi(text)
        }
    }

    Timer {
        id: wifiListTimer
        interval: 2200
        onTriggered: wifiList.running = true
    }

    function refreshWifi() {
        wifiList.running = true;
        Quickshell.execDetached(["nmcli", "device", "wifi", "rescan"]);
        wifiListTimer.restart();
    }

    function parseWifi(text) {
        const saved = {};
        const map = {};
        const lines = text.split("\n");
        for (let li = 0; li < lines.length; li++) {
            const line = lines[li];
            if (line.startsWith("S:")) {
                saved[line.slice(2)] = true;
            } else if (line.startsWith("N:")) {
                let r = line.slice(2);
                const p = [];
                for (let k = 0; k < 3; k++) {
                    const i = r.indexOf(":");
                    if (i < 0) { r = null; break; }
                    p.push(r.slice(0, i));
                    r = r.slice(i + 1);
                }
                if (r === null) continue;
                const ssid = r.replace(/\\:/g, ":").replace(/\\\\/g, "\\");
                if (!ssid) continue;
                const net = {
                    ssid: ssid,
                    inUse: p[0] === "*",
                    signal: parseInt(p[1]) || 0,
                    secure: p[2] !== "" && p[2] !== "--",
                    saved: false
                };
                const old = map[ssid];
                if (!old || net.inUse || (!old.inUse && net.signal > old.signal))
                    map[ssid] = net;
            }
        }
        const list = Object.keys(map).map(k => {
            const n = map[k];
            n.saved = !!saved[k];
            return n;
        });
        list.sort((a, b) => (b.inUse - a.inUse) || (b.signal - a.signal));
        wifiNets = list;
    }

    Process {
        id: wifiConn
        property string ssid: ""
        property string pw: ""
        command: pw === ""
            ? ["nmcli", "device", "wifi", "connect", ssid]
            : ["nmcli", "device", "wifi", "connect", ssid, "password", pw]
        stdout: StdioCollector {
            onStreamFinished: if (text.trim().length > 0) root.wifiMsg = text.trim()
        }
        stderr: StdioCollector {
            onStreamFinished: if (text.trim().length > 0) root.wifiMsg = text.trim()
        }
        onExited: (exitCode, exitStatus) => {
            root.wifiConnecting = "";
            root.refreshWifi();
            stateProc.running = true;
        }
    }

    function connectWifi(ssid, pw) {
        wifiConn.ssid = ssid;
        wifiConn.pw = pw || "";
        wifiConnecting = ssid;
        wifiMsg = "";              // shown in the row itself while connecting
        wifiPrompt = "";
        wifiConn.running = true;
    }

    function wifiTap(net) {
        if (net.inUse) {
            Quickshell.execDetached(["nmcli", "connection", "down", "id", net.ssid]);
            wifiMsg = "Disconnecting…";
            refreshTimer.restart();
            wifiListTimer.restart();
        } else if (net.secure && !net.saved) {
            wifiPrompt = net.ssid;
        } else {
            connectWifi(net.ssid, "");
        }
    }

    // =====================================================================
    // NOTIFICATIONS
    // =====================================================================
    NotificationServer {
        id: notifServer
        keepOnReload: true
        bodySupported: true
        imageSupported: true
        actionsSupported: true
        onNotification: n => {
            root.rememberNotif(n);
            if (root.dnd) return;       // untracked notifications are discarded
            n.tracked = true;
            root.pushToast(n);
        }
    }

    function rememberNotif(n) {
        notifHistory = [{
            app: n.appName || "",
            summary: n.summary || "",
            body: n.body || "",
            icon: root.notifIcon(n),
            desktopEntry: n.desktopEntry || "",
            at: Date.now()
        }].concat(notifHistory).slice(0, 100);
    }

    function clearNotifHistory() {
        notifHistory = [];
    }

    function pushToast(n) {
        // Every popup uses the user-configured lifetime, including screenshot
        // notifications and critical notifications. The history entry remains
        // available after the temporary toast disappears.
        const ms = root.notificationDuration * 1000;
        const entry = { n: n, until: Date.now() + ms };
        let list = toasts.concat([entry]);
        if (list.length > 5) {
            const dropped = list.slice(0, list.length - 5);
            list = list.slice(list.length - 5);
            dropped.forEach(e => { try { e.n.expire(); } catch (x) {} });
        }
        toasts = list;
        n.closed.connect(function () { root.removeToast(n); });
    }

    function removeToast(n) {
        toasts = toasts.filter(e => e.n !== n);
    }

    function dismissAllToasts() {
        const list = toasts;
        toasts = [];
        list.forEach(e => { try { e.n.dismiss(); } catch (x) {} });
    }

    Timer {
        // Check often enough that a toast does not visibly overstay its timer.
        interval: 250
        repeat: true
        running: root.toasts.length > 0
        onTriggered: {
            const now = Date.now();
            const keep = [];
            const gone = [];
            root.toasts.forEach(e => {
                if (e.until !== 0 && e.until <= now) gone.push(e);
                else keep.push(e);
            });
            if (gone.length > 0) {
                root.toasts = keep;
                gone.forEach(e => { try { e.n.expire(); } catch (x) {} });
            }
        }
    }

    function notifIcon(n) {
        if (!n) return "";
        if (n.image) return n.image;
        if (n.appIcon) {
            if (n.appIcon.startsWith("/")) return "file://" + n.appIcon;
            return Quickshell.iconPath(n.appIcon, true);
        }
        return "";
    }

    // =====================================================================
    // IPC
    // =====================================================================
    IpcHandler {
        target: "lockscreen"
        // Intentionally one-way: locking is allowed over IPC; unlocking is
        // possible only after a successful PAM authentication conversation.
        function lock(): void { root.startLock(); }
    }

    IpcHandler {
        target: "launcher"
        function toggle(): void { root.toggleMode("launcher"); }
        function open(): void { root.openMode("launcher"); }
        function close(): void { if (root.mode === "launcher") root.mode = ""; }
    }

    IpcHandler {
        target: "controlcenter"
        function toggle(): void { root.toggleMode("control"); }
    }

    IpcHandler {
        target: "notifications"
        function toggle(): void {
            if (root.mode === "control" && root.controlSub === "notifications") {
                root.mode = "";
            } else {
                root.openMode("control");
                root.controlSub = "notifications";
            }
        }
    }

    IpcHandler {
        target: "media"
        function toggle(): void { root.toggleMode("media"); }
        function playpause(): void { if (root.player) root.player.togglePlaying(); }
        function next(): void { if (root.player && root.player.canGoNext) root.player.next(); }
        function prev(): void { if (root.player && root.player.canGoPrevious) root.player.previous(); }
    }

    IpcHandler {
        target: "powermenu"
        function toggle(): void { root.toggleMode("power"); }
    }

    IpcHandler {
        target: "wallpaper"
        function picker(): void { root.toggleMode("wallpaper"); }
        function next(): void { root.stepWallpaper(1); }
        function prev(): void { root.stepWallpaper(-1); }
        function random(): void { root.randomWallpaper(); }
        function set(path: string): void { root.applyWallpaper(path); }
    }

    IpcHandler {
        target: "audio"
        function up(): void { root.adjustVolume(0.05); }
        function down(): void { root.adjustVolume(-0.05); }
        function mute(): void { root.toggleMute(); }
    }

    IpcHandler {
        target: "brightness"
        function up(): void { root.stepBrightness("5%+"); }
        function down(): void { root.stepBrightness("5%-"); }
    }

    IpcHandler {
        target: "island"
        function state(): string { return "mode=" + root.mode + " pinned=" + root.pinned + " sub=" + root.controlSub; }
        function toggle(): void { root.pinned = !root.pinned; }
        function toggleReserve(): void { root.reserveSpace = !root.reserveSpace; }
        function reserveOn(): void { root.reserveSpace = true; }
        function reserveOff(): void { root.reserveSpace = false; }
        function toggleNotifCorner(): void { root.notifCorner = !root.notifCorner; }
        function toggleDnd(): void { root.dnd = !root.dnd; }
        function dismissNotifs(): void { root.dismissAllToasts(); }
        function closeAll(): void { root.closeAllMenus(); }
    }

    IpcHandler {
        target: "settings"
        function toggle(): void { root.toggleMode("settings"); }
        function open(): void { root.openMode("settings"); }
        function close(): void { if (root.mode === "settings") root.mode = ""; }
    }

    IpcHandler {
        target: "screenshot"
        function area(): void { root.shoot("area"); }
        function full(): void { root.shoot("full"); }
        function finished(): void { root.screenshotBusy = false; }
    }

    IpcHandler {
        target: "clipboard"
        function toggle(): void { root.toggleMode("clipboard"); }
        function open(): void { root.openMode("clipboard"); }
        function refresh(): void { root.refreshClipboardHistory(); }
    }

    // =====================================================================
    // REUSABLE PIECES
    // =====================================================================

    // Vector icons drawn on a canvas (no icon font needed)
    component Icon: Canvas {
        id: ic
        property string name: ""
        property color color: "#ffffff"
        property real size: 24
        property bool slashed: false
        property int arcs: -1        // wifi strength: -1 = all, 1..3 = level

        width: size
        height: size

        onNameChanged: requestPaint()
        onColorChanged: requestPaint()
        onSlashedChanged: requestPaint()
        onArcsChanged: requestPaint()
        onWidthChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            const s = width / 24;
            ctx.scale(s, s);
            ctx.strokeStyle = ic.color;
            ctx.fillStyle = ic.color;
            ctx.lineWidth = 2;
            ctx.lineCap = "round";
            ctx.lineJoin = "round";
            const PI = Math.PI;

            switch (ic.name) {
            case "wifi":
                // Smooth, compact three-arc Wi-Fi glyph inspired by iOS.
                ctx.lineWidth = 3.0;
                if (ic.arcs < 0 || ic.arcs >= 3) {
                    ctx.beginPath(); ctx.moveTo(1.7, 8.7);
                    ctx.quadraticCurveTo(12, 0.0, 22.3, 8.7); ctx.stroke();
                }
                if (ic.arcs < 0 || ic.arcs >= 2) {
                    ctx.beginPath(); ctx.moveTo(5.4, 12.5);
                    ctx.quadraticCurveTo(12, 6.8, 18.6, 12.5); ctx.stroke();
                }
                if (ic.arcs < 0 || ic.arcs >= 1) {
                    ctx.beginPath(); ctx.moveTo(8.9, 16.1);
                    ctx.quadraticCurveTo(12, 13.0, 15.1, 16.1); ctx.stroke();
                }
                ctx.beginPath(); ctx.arc(12, 19.6, 1.8, 0, 2 * PI); ctx.fill();
                break;
            case "music":
                ctx.lineWidth = 2.3;
                ctx.beginPath();
                ctx.moveTo(14.5, 5.5);
                ctx.lineTo(14.5, 17.2);
                ctx.quadraticCurveTo(14.5, 20.2, 10.5, 21);
                ctx.quadraticCurveTo(7.1, 21.5, 7.1, 18.7);
                ctx.quadraticCurveTo(7.1, 16, 11.2, 15.3);
                ctx.quadraticCurveTo(12.8, 15.0, 14.5, 15.7);
                ctx.moveTo(14.5, 5.5);
                ctx.lineTo(20.5, 4);
                ctx.lineTo(20.5, 15.7);
                ctx.stroke();
                break;
            case "bluetooth":
                ctx.beginPath();
                ctx.moveTo(7, 7); ctx.lineTo(17, 17); ctx.lineTo(12, 22);
                ctx.lineTo(12, 2); ctx.lineTo(17, 7); ctx.lineTo(7, 17);
                ctx.stroke();
                break;
            case "mic":
                ctx.beginPath(); ctx.roundRect ? ctx.roundRect(9, 3, 6, 11, 3) : ctx.rect(9, 3, 6, 11); ctx.fill();
                ctx.beginPath(); ctx.arc(12, 14.5, 5, 0, PI); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(12, 19.5); ctx.lineTo(12, 22);
                ctx.moveTo(8, 22); ctx.lineTo(16, 22); ctx.stroke();
                break;
            case "screen":
                ctx.beginPath();
                ctx.roundRect ? ctx.roundRect(3, 5, 18, 12, 2) : ctx.rect(3, 5, 18, 12);
                ctx.closePath(); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(9, 21); ctx.lineTo(15, 21);
                ctx.moveTo(12, 17.5); ctx.lineTo(12, 21); ctx.stroke();
                break;
            case "moon":
                ctx.beginPath(); ctx.arc(11, 12, 8, 0, 2 * PI); ctx.fill();
                ctx.globalCompositeOperation = "destination-out";
                ctx.beginPath(); ctx.arc(16, 8.5, 7, 0, 2 * PI); ctx.fill();
                ctx.globalCompositeOperation = "source-over";
                break;
            case "coffee":
                ctx.beginPath();
                ctx.moveTo(4, 10); ctx.lineTo(15, 10); ctx.lineTo(15, 15);
                ctx.quadraticCurveTo(15, 19, 11, 19); ctx.lineTo(8, 19);
                ctx.quadraticCurveTo(4, 19, 4, 15); ctx.closePath(); ctx.stroke();
                ctx.beginPath(); ctx.arc(15.5, 13, 3, -PI / 2, PI / 2); ctx.stroke();
                ctx.beginPath();
                ctx.moveTo(7, 3.5); ctx.lineTo(7, 7);
                ctx.moveTo(11, 3.5); ctx.lineTo(11, 7);
                ctx.stroke();
                break;
            case "bell":
                ctx.beginPath();
                ctx.arc(12, 10, 5.5, PI, 2 * PI);
                ctx.lineTo(17.5, 15); ctx.lineTo(19, 17); ctx.lineTo(5, 17); ctx.lineTo(6.5, 15);
                ctx.closePath(); ctx.stroke();
                ctx.beginPath(); ctx.arc(12, 19.5, 1.8, 0, PI); ctx.stroke();
                break;
            case "dnd":
                ctx.beginPath(); ctx.arc(12, 12, 9, 0, 2 * PI); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(7.5, 12); ctx.lineTo(16.5, 12); ctx.stroke();
                break;
            case "window":
                ctx.strokeRect(3.5, 4.5, 17, 15);
                ctx.fillRect(3.5, 4.5, 17, 4.5);
                break;
            case "image":
                ctx.strokeRect(3.5, 4.5, 17, 15);
                ctx.beginPath();
                ctx.moveTo(3.5, 17); ctx.lineTo(9, 11.5); ctx.lineTo(13, 15.5);
                ctx.lineTo(15.5, 13); ctx.lineTo(20.5, 18);
                ctx.stroke();
                ctx.beginPath(); ctx.arc(16, 9, 1.6, 0, 2 * PI); ctx.fill();
                break;
            case "power":
                ctx.beginPath(); ctx.arc(12, 13, 7.5, -PI / 2 + 0.7, 1.5 * PI - 0.7); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(12, 3.5); ctx.lineTo(12, 12); ctx.stroke();
                break;
            case "volume":
                ctx.beginPath();
                ctx.moveTo(4, 9.5); ctx.lineTo(8, 9.5); ctx.lineTo(13, 5.5);
                ctx.lineTo(13, 18.5); ctx.lineTo(8, 14.5); ctx.lineTo(4, 14.5);
                ctx.closePath(); ctx.fill();
                if (!ic.slashed) {
                    ctx.beginPath(); ctx.arc(13, 12, 5, -0.9, 0.9); ctx.stroke();
                    ctx.beginPath(); ctx.arc(13, 12, 8.5, -0.9, 0.9); ctx.stroke();
                } else {
                    ctx.beginPath();
                    ctx.moveTo(16, 9.5); ctx.lineTo(21, 14.5);
                    ctx.moveTo(21, 9.5); ctx.lineTo(16, 14.5);
                    ctx.stroke();
                }
                break;
            case "brightness":
                ctx.beginPath(); ctx.arc(12, 12, 4, 0, 2 * PI); ctx.stroke();
                ctx.beginPath();
                for (let k = 0; k < 8; k++) {
                    const a = k * PI / 4;
                    ctx.moveTo(12 + 7 * Math.cos(a), 12 + 7 * Math.sin(a));
                    ctx.lineTo(12 + 9.5 * Math.cos(a), 12 + 9.5 * Math.sin(a));
                }
                ctx.stroke();
                break;
            case "bolt":
                ctx.beginPath();
                ctx.moveTo(13.5, 2); ctx.lineTo(5.5, 13.5); ctx.lineTo(11, 13.5);
                ctx.lineTo(10, 22); ctx.lineTo(18.5, 10); ctx.lineTo(13, 10);
                ctx.closePath(); ctx.fill();
                break;
            case "back":
                ctx.beginPath(); ctx.moveTo(15, 5); ctx.lineTo(8, 12); ctx.lineTo(15, 19); ctx.stroke();
                break;
            case "check":
                ctx.beginPath(); ctx.moveTo(5, 12.5); ctx.lineTo(10, 17.5); ctx.lineTo(19, 7); ctx.stroke();
                break;
            case "lock":
                ctx.strokeRect(6, 11, 12, 9);
                ctx.beginPath(); ctx.arc(12, 11, 4, PI, 2 * PI); ctx.stroke();
                break;
            case "refresh":
                ctx.beginPath(); ctx.arc(12, 12, 7, 0.3, 2 * PI - 0.8); ctx.stroke();
                ctx.beginPath();
                ctx.moveTo(17.5, 4.5); ctx.lineTo(17.5, 9.5); ctx.lineTo(12.5, 9.5);
                ctx.stroke();
                break;
            case "scan":
                ctx.beginPath(); ctx.arc(12, 12, 2, 0, 2 * PI); ctx.fill();
                ctx.beginPath(); ctx.arc(12, 12, 6, 0, 2 * PI); ctx.stroke();
                ctx.beginPath(); ctx.arc(12, 12, 10, 0, 2 * PI); ctx.stroke();
                break;
            case "speaker":
                ctx.strokeRect(6.5, 3.5, 11, 17);
                ctx.beginPath(); ctx.arc(12, 14, 3, 0, 2 * PI); ctx.stroke();
                ctx.beginPath(); ctx.arc(12, 7.5, 1, 0, 2 * PI); ctx.fill();
                break;
            case "grid":
                ctx.strokeRect(4, 4, 7, 7);
                ctx.strokeRect(13, 4, 7, 7);
                ctx.strokeRect(4, 13, 7, 7);
                ctx.strokeRect(13, 13, 7, 7);
                break;
            case "clipboard":
                ctx.beginPath();
                ctx.roundRect ? ctx.roundRect(5, 5, 14, 17, 2) : ctx.rect(5, 5, 14, 17);
                ctx.stroke();
                ctx.beginPath();
                ctx.roundRect ? ctx.roundRect(9, 2.5, 6, 5, 1.5) : ctx.rect(9, 2.5, 6, 5);
                ctx.stroke();
                ctx.beginPath();
                ctx.moveTo(8, 12); ctx.lineTo(16, 12);
                ctx.moveTo(8, 16); ctx.lineTo(16, 16);
                ctx.stroke();
                break;
            case "close":
                ctx.beginPath();
                ctx.moveTo(6, 6); ctx.lineTo(18, 18);
                ctx.moveTo(18, 6); ctx.lineTo(6, 18);
                ctx.stroke();
                break;
            case "camera":
                ctx.beginPath();
                ctx.moveTo(3, 8); ctx.lineTo(7, 8); ctx.lineTo(9, 5); ctx.lineTo(15, 5);
                ctx.lineTo(17, 8); ctx.lineTo(21, 8); ctx.lineTo(21, 19); ctx.lineTo(3, 19);
                ctx.closePath(); ctx.stroke();
                ctx.beginPath(); ctx.arc(12, 13, 4, 0, 2 * PI); ctx.stroke();
                break;
            case "gear":
                ctx.beginPath(); ctx.arc(12, 12, 3.5, 0, 2 * PI); ctx.stroke();
                ctx.beginPath(); ctx.arc(12, 12, 8, 0, 2 * PI); ctx.stroke();
                ctx.beginPath();
                for (let t = 0; t < 8; t++) {
                    const a = t * PI / 4;
                    ctx.moveTo(12 + 8 * Math.cos(a), 12 + 8 * Math.sin(a));
                    ctx.lineTo(12 + 10.5 * Math.cos(a), 12 + 10.5 * Math.sin(a));
                }
                ctx.stroke();
                break;
            case "pencil":
                ctx.beginPath();
                ctx.moveTo(5, 18.2); ctx.lineTo(16.8, 6.4);
                ctx.lineTo(19.5, 9.1); ctx.lineTo(7.7, 20.9);
                ctx.lineTo(4, 22); ctx.closePath(); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(14.8, 8.4); ctx.lineTo(17.6, 11.2); ctx.stroke();
                break;
            case "cpu":
                ctx.strokeRect(6, 6, 12, 12);
                ctx.strokeRect(9.5, 9.5, 5, 5);
                ctx.beginPath();
                ctx.moveTo(9, 3); ctx.lineTo(9, 6);
                ctx.moveTo(15, 3); ctx.lineTo(15, 6);
                ctx.moveTo(9, 18); ctx.lineTo(9, 21);
                ctx.moveTo(15, 18); ctx.lineTo(15, 21);
                ctx.moveTo(3, 9); ctx.lineTo(6, 9);
                ctx.moveTo(3, 15); ctx.lineTo(6, 15);
                ctx.moveTo(18, 9); ctx.lineTo(21, 9);
                ctx.moveTo(18, 15); ctx.lineTo(21, 15);
                ctx.stroke();
                break;
            case "ram":
                ctx.strokeRect(3, 7, 18, 10);
                ctx.beginPath();
                ctx.moveTo(3, 17); ctx.lineTo(3, 20);
                ctx.moveTo(9, 17); ctx.lineTo(9, 20);
                ctx.moveTo(15, 17); ctx.lineTo(15, 20);
                ctx.moveTo(21, 17); ctx.lineTo(21, 20);
                ctx.stroke();
                ctx.beginPath();
                ctx.moveTo(7, 10); ctx.lineTo(7, 14);
                ctx.moveTo(12, 10); ctx.lineTo(12, 14);
                ctx.moveTo(17, 10); ctx.lineTo(17, 14);
                ctx.stroke();
                break;
            }

            if (ic.slashed && ic.name !== "volume") {
                ctx.beginPath(); ctx.moveTo(4, 4); ctx.lineTo(20, 20); ctx.stroke();
            }
        }
    }

    component PillSlider: Item {
        id: s
        property real value: 0
        property string icon: ""
        property bool slashed: false
        property bool showMini: false   // device-picker button on the right end
        property string miniIcon: "gear"
        signal moved(real v)
        signal rightClicked()
        signal miniTapped()

        implicitHeight: 44

        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: "#2c2c2e"

            Rectangle {
                height: parent.height
                width: Math.max(parent.height, parent.width * Math.min(1, Math.max(0, s.value)))
                radius: height / 2
                color: "#ffffff"

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 11
                    size: 22
                    name: s.icon
                    slashed: s.slashed
                    color: "#000000"
                }
            }
        }

        Rectangle {
            visible: s.showMini
            z: 2
            width: 26
            height: 26
            radius: 13
            color: s.miniHover ? "#5a5a5e" : "#3a3a3c"
            anchors.right: parent.right
            anchors.rightMargin: 9
            anchors.verticalCenter: parent.verticalCenter

            Icon {
                anchors.centerIn: parent
                size: 14
                name: s.miniIcon
                color: "#ffffff"
            }

            MouseArea {
                id: miniMa
                property bool miniHover: false
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: miniMa.miniHover = true
                onExited: miniMa.miniHover = false
                onClicked: s.miniTapped()
            }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onPressed: mouse => {
                if (mouse.button === Qt.RightButton) s.rightClicked();
                else s.moved(Math.min(1, Math.max(0, mouse.x / width)));
            }
            onPositionChanged: mouse => {
                if (pressed && (pressedButtons & Qt.LeftButton))
                    s.moved(Math.min(1, Math.max(0, mouse.x / width)));
            }
        }

        WheelHandler {
            target: null
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const raw = event.angleDelta.y !== 0
                    ? event.angleDelta.y / 120
                    : event.pixelDelta.y / 160;
                const change = Math.max(-1, Math.min(1, raw)) * 0.05;
                if (change !== 0) {
                    s.moved(Math.max(0, Math.min(1, s.value + change)));
                    event.accepted = true;
                }
            }
        }
    }

    // Android-style quick tile: round icon button with label + status
    component QsTile: Item {
        id: t
        property string icon: ""
        property string label: ""
        property string sub: ""
        property bool on: false
        property bool slashed: false
        signal clicked()
        signal rightClicked()

        implicitHeight: 90

        ColumnLayout {
            anchors.fill: parent
            spacing: 3

            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 52
                Layout.preferredHeight: 52
                radius: 26
                color: t.on ? "#ffffff" : "#2c2c2e"
                Behavior on color { ColorAnimation { duration: 120 } }

                Icon {
                    anchors.centerIn: parent
                    size: 24
                    name: t.icon
                    slashed: t.slashed
                    color: t.on ? "#000000" : "#ffffff"
                }
            }

            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: t.label
                color: "#ffffff"
                elide: Text.ElideRight
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }

            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: t.sub
                color: "#8e8e93"
                elide: Text.ElideRight
                font.pixelSize: 10
            }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton) t.rightClicked();
                else t.clicked();
            }
        }
    }

    component PillSwitch: Rectangle {
        id: sw
        property bool checked: false
        signal toggled()

        implicitWidth: 46
        implicitHeight: 26
        radius: 13
        color: checked ? "#34c759" : "#3a3a3c"
        Behavior on color { ColorAnimation { duration: 120 } }

        Rectangle {
            width: 20
            height: 20
            radius: 10
            y: 3
            x: sw.checked ? parent.width - width - 3 : 3
            color: "#ffffff"
            Behavior on x { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: sw.toggled()
        }
    }

    component RoundButton: Rectangle {
        id: rb
        property string icon: ""
        property bool on: false
        signal clicked()

        implicitWidth: 34
        implicitHeight: 34
        radius: 17
        color: on ? "#ffffff" : "#2c2c2e"

        Icon {
            anchors.centerIn: parent
            size: 18
            name: rb.icon
            color: rb.on ? "#000000" : "#ffffff"
        }

        MouseArea {
            anchors.fill: parent
            onClicked: rb.clicked()
        }
    }

    component MenuRow: Rectangle {
        id: mr
        property string icon: ""
        property real iconOpacity: 1
        property string title: ""
        property string sub: ""
        property bool checked: false
        property bool locked: false
        signal clicked()
        signal rightClicked()

        implicitHeight: 44
        radius: 16
        color: ma.containsMouse ? "#1c1c1e" : "transparent"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 12
            spacing: 12

            Rectangle {
                Layout.preferredWidth: 30
                Layout.preferredHeight: 30
                radius: 15
                color: "#2c2c2e"
                Icon {
                    anchors.centerIn: parent
                    size: 16
                    name: mr.icon
                    color: "#ffffff"
                    opacity: mr.iconOpacity
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                    Layout.fillWidth: true
                    text: mr.title
                    color: "#ffffff"
                    elide: Text.ElideRight
                    font.pixelSize: 14
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    visible: mr.sub.length > 0
                    text: mr.sub
                    color: "#8e8e93"
                    elide: Text.ElideRight
                    font.pixelSize: 11
                }
            }

            Icon {
                visible: mr.locked && !mr.checked
                size: 14
                name: "lock"
                color: "#8e8e93"
            }
            Icon {
                visible: mr.checked
                size: 18
                name: "check"
                color: "#34c759"
            }
        }

        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton) mr.rightClicked();
                else mr.clicked();
            }
        }
    }

    component Equalizer: Row {
        id: eq
        property bool running: false
        property int barCount: 4
        spacing: 3

        Repeater {
            model: eq.barCount
            Rectangle {
                id: bar
                required property int index
                width: 3
                radius: 1.5
                color: "#ffffff"
                anchors.verticalCenter: parent.verticalCenter
                height: 4
                SequentialAnimation on height {
                    running: eq.running
                    loops: Animation.Infinite
                    NumberAnimation { to: 7 + (bar.index * 5) % 15; duration: 85 + bar.index * 20; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 4; duration: 75 + bar.index * 15; easing.type: Easing.InOutSine }
                }
            }
        }
    }

    // Battery icon with the percentage living inside the body, and a bolt
    // in front of the number while charging (the bolt replaces the "%").
    // Green when plugged in, plain white otherwise; the fill eases behind
    // the number.
    component BatteryGauge: Item {
        id: bg
        property real pct: 0             // 0..100
        property bool charging: false
        readonly property color tone: charging ? "#34c759" : "#ffffff"
        readonly property string label: Math.round(Math.min(100, Math.max(0, pct)))
            + (charging ? "" : "%")

        width: 35
        height: 17

        Item {
            anchors.centerIn: parent
            width: 30
            height: 15

            Rectangle {
                x: 2
                y: 2
                width: Math.max(0, (parent.width - 4) * Math.min(100, Math.max(0, bg.pct)) / 100)
                height: parent.height - 4
                radius: 2.5
                color: bg.tone
                opacity: 0.28
                Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.InOutCubic } }
                Behavior on color { ColorAnimation { duration: 150 } }
            }

            Rectangle {
                anchors.fill: parent
                radius: 4
                color: "transparent"
                border.width: 1.5
                border.color: bg.tone
                Behavior on border.color { ColorAnimation { duration: 150 } }
            }

            Rectangle {
                x: parent.width + 1.5
                y: parent.height / 2 - 2.5
                width: 2.5
                height: 5
                radius: 1
                color: bg.tone
                Behavior on color { ColorAnimation { duration: 150 } }
            }

            Row {
                anchors.centerIn: parent
                spacing: 1.5

                Icon {
                    visible: bg.charging
                    anchors.verticalCenter: parent.verticalCenter
                    size: 7
                    name: "bolt"
                    color: bg.tone
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: bg.label
                    color: bg.tone
                    font.family: root.fontFamily
                    font.pixelSize: 9
                    font.weight: Font.DemiBold
                }
            }
        }
    }

    // Android-style battery chip
    component BatteryChip: Rectangle {
        id: bc
        property real pct: 0
        property bool charging: false
        Behavior on pct { NumberAnimation { duration: 220; easing.type: Easing.InOutCubic } }

        implicitWidth: 57
        implicitHeight: 30
        radius: 15
        color: "#2c2c2e"

        BatteryGauge {
            anchors.centerIn: parent
            pct: bc.pct
            charging: bc.charging
        }
    }

    // Resource usage chip (CPU / RAM) for the control center
    component UsageChip: Rectangle {
        id: uc
        property string label: ""
        property int value: 0
        property string textOverride: ""
        signal rightClicked()

        implicitWidth: ucRow.implicitWidth + 20
        implicitHeight: 30
        radius: 15
        color: "#2c2c2e"

        Row {
            id: ucRow
            anchors.centerIn: parent
            spacing: 6

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: uc.label
                color: "#8e8e93"
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: uc.textOverride !== "" ? uc.textOverride : uc.value + "%"
                color: uc.value > 85 && uc.textOverride === "" ? "#ff453a" : "#ffffff"
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.RightButton
            onClicked: uc.rightClicked()
        }
    }

    // Small circular / pill chip used for the extra collapsed-pill widgets
    component PillChip: Rectangle {
        id: pc
        property string icon: ""
        property string text: ""
        property bool slashed: false
        property bool on: false
        property int badge: -1
        property color tone: "#8e8e93"
        property bool flat: false        // transparent bg, floating icon look
        property int arcs: -1            // wifi strength for icon === "wifi"
        property real gaugePct: -1       // battery fill for icon === "battery"
        property int wsNumber: -1        // >= 0: render the sliding workspace number
        signal tapped()
        signal rightTapped()

        readonly property bool hovered: chipMa.containsMouse

        implicitWidth: pc.icon === "battery" ? 46
            : pc.wsNumber >= 0 ? wsSlide.width + 18
            : icon !== "" ? (text !== "" ? chipMini.implicitWidth + 26 : 28)
            : Math.max(28, chipLabel.implicitWidth + 14)
        implicitHeight: 26
        radius: 13
        color: flat
            ? (hovered ? "#3a3a3c" : "transparent")
            : (hovered ? "#3a3a3c" : (on ? "#3a3a3c" : "#2c2c2e"))
        Behavior on color { ColorAnimation { duration: 120 } }

        // Workspace number on the pill: the old value drifts up and fades
        // while the new one settles in — slow and liquid.
        property string wsCur: wsNumber >= 0 ? String(wsNumber) : ""
        property string wsOldTxt: ""
        property string wsLast: ""
        onWsCurChanged: {
            if (wsLast !== "") wsOldTxt = wsLast;
            wsLast = wsCur;
            if (wsNumber >= 0) wsSwap.restart();
        }

        Item {
            id: wsSlide
            visible: pc.wsNumber >= 0
            anchors.centerIn: parent
            width: Math.max(wsNumRow.width, wsStrip.implicitWidth) + 2
            height: wsNumRow.height + wsStrip.implicitHeight + 3

            // ids of the workspaces that actually exist right now
            readonly property var wsIds: {
                const wss = Hyprland.workspaces;
                const vals = wss && wss.values ? wss.values : [];
                const ids = [];
                for (let i = 0; i < vals.length; i++) {
                    const id = Number(vals[i] && vals[i].id);
                    if (id > 0) ids.push(id);
                }
                ids.sort((a, b) => a - b);
                return ids;
            }

            // sliding number
            Item {
                id: wsNumRow
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                width: Math.max(wsIn.implicitWidth, wsOut.implicitWidth)
                height: wsIn.implicitHeight

                Text {
                    id: wsOut
                    anchors.centerIn: parent
                    text: pc.wsOldTxt
                    color: "#ffffff"
                    font.family: root.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    opacity: 0
                }

                Text {
                    id: wsIn
                    anchors.centerIn: parent
                    text: pc.wsCur
                    color: "#ffffff"
                    font.family: root.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }

            // micro capsule strip mirroring the Hyprland workspaces
            Row {
                id: wsStrip
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                spacing: 2
                Repeater {
                    model: wsSlide.wsIds
                    Rectangle {
                        required property int index
                        required property int modelData
                        readonly property bool on: Hyprland.focusedWorkspace
                            && Hyprland.focusedWorkspace.id === modelData
                        width: on ? 9 : 3.5
                        height: 3
                        radius: 1.5
                        color: on ? "#ffffff" : "#55555a"
                        Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.InOutCubic } }
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                }
            }

            SequentialAnimation {
                id: wsSwap
                ParallelAnimation {
                    NumberAnimation { target: wsIn; property: "opacity"; from: 0; to: 1; duration: 180; easing.type: Easing.InOutCubic }
                    NumberAnimation { target: wsIn; property: "scale"; from: 0.7; to: 1; duration: 190; easing.type: Easing.OutBack }
                    NumberAnimation { target: wsOut; property: "opacity"; from: 1; to: 0; duration: 110; easing.type: Easing.InCubic }
                    NumberAnimation { target: wsOut; property: "scale"; from: 1; to: 1.25; duration: 150; easing.type: Easing.InCubic }
                }
            }
        }

        BatteryGauge {
            visible: pc.icon === "battery"
            anchors.centerIn: parent
            pct: pc.gaugePct < 0 ? 100 : pc.gaugePct
            charging: pc.on
        }

        Icon {
            visible: pc.icon !== "" && pc.icon !== "battery"
            anchors.centerIn: parent
            // With a value label, nudge the icon left so the pair centers.
            anchors.horizontalCenterOffset: pc.text !== "" ? -(chipMini.implicitWidth + 4) / 2 : 0
            size: pc.icon === "wifi" ? 19 : 15
            name: pc.icon
            slashed: pc.slashed
            arcs: pc.arcs
            color: pc.on ? "#ffffff" : pc.tone
        }

        Text {
            id: chipMini
            visible: pc.icon !== "" && pc.text !== ""
            anchors.centerIn: parent
            anchors.horizontalCenterOffset: pc.icon !== "" ? 11.5 : 0
            text: pc.text
            color: pc.on ? "#34c759" : pc.tone
            font.family: root.fontFamily
            font.pixelSize: 10
            font.weight: Font.DemiBold
        }

        Text {
            id: chipLabel
            visible: pc.icon === "" && pc.wsNumber < 0
            anchors.centerIn: parent
            text: pc.text
            color: pc.on ? "#34c759" : pc.tone
            font.pixelSize: 10
            font.weight: Font.DemiBold
        }

        Rectangle {
            visible: pc.badge > 0
            anchors.top: parent.top
            anchors.topMargin: -4
            anchors.right: parent.right
            anchors.rightMargin: -4
            width: badgeLbl.implicitWidth + 8
            height: 13
            radius: 6.5
            color: "#ff453a"
            Text {
                id: badgeLbl
                anchors.centerIn: parent
                text: pc.badge > 9 ? "9+" : String(pc.badge)
                color: "#ffffff"
                font.pixelSize: 8
                font.weight: Font.DemiBold
            }
        }

        MouseArea {
            id: chipMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton) pc.rightTapped();
                else pc.tapped();
            }
        }
    }

    // Horizontally scrolling text for long titles
    component Marquee: Item {
        id: mq
        property alias text: mtext.text
        property int fontPx: 13
        property bool running: false
        property color color: "#ffffff"

        clip: true
        implicitWidth: mtext.implicitWidth
        implicitHeight: mtext.implicitHeight

        onOverflowChanged: if (!overflow) mtext.x = 0
        readonly property bool overflow: mtext.implicitWidth > width

        Text {
            id: mtext
            anchors.verticalCenter: parent.verticalCenter
            x: 0
            text: mq.text
            color: mq.color
            elide: Text.ElideNone
            font.family: root.fontFamily
            font.pixelSize: mq.fontPx
            font.weight: Font.DemiBold
        }

        SequentialAnimation {
            running: mq.running && mq.overflow
            loops: Animation.Infinite
            PauseAnimation { duration: 2000 }
            NumberAnimation {
                target: mtext; property: "x"; to: -(mtext.implicitWidth - mq.width)
                duration: Math.max(2200, (mtext.implicitWidth - mq.width) * 40)
                easing.type: Easing.InOutSine
            }
            PauseAnimation { duration: 2000 }
            NumberAnimation {
                target: mtext; property: "x"; to: 0
                duration: Math.max(2200, (mtext.implicitWidth - mq.width) * 40)
                easing.type: Easing.InOutSine
            }
        }
    }

    // Control-center tile with an edit-mode overlay (remove / move buttons)
    component CcTile: Item {
        id: ct
        property string tid: ""
        property int tileIndex: 0
        property bool editMode: false
        readonly property var def: root.ccDef(tid)

        implicitHeight: 90

        QsTile {
            anchors.fill: parent
            icon: ct.def.icon
            label: ct.def.label
            sub: ct.def.sub
            on: ct.def.on
            onClicked: ct.def.click()
            onRightClicked: ct.def.right()
        }

        Rectangle {
            visible: ct.editMode
            anchors.fill: parent
            anchors.margins: 8
            radius: 18
            color: root.cChip
            border.width: 1
            border.color: root.cFg

            Text {
                anchors.centerIn: parent
                text: ct.def.label
                color: root.cFg
                font.pixelSize: 11
                font.weight: Font.DemiBold
            }

            Rectangle {
                width: 18
                height: 18
                radius: 9
                color: "#ff453a"
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.topMargin: -6
                anchors.rightMargin: -6
                Text { anchors.centerIn: parent; text: "–"; color: "#ffffff"; font.pixelSize: 12; font.weight: Font.DemiBold }
                MouseArea { anchors.fill: parent; onClicked: root.removeCcTile(ct.tid) }
            }

            Rectangle {
                width: 22; height: 22; radius: 11
                color: root.cChip
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: -6
                Icon { anchors.centerIn: parent; size: 12; name: "back"; color: root.cFg }
                MouseArea { anchors.fill: parent; onClicked: root.moveCcTile(ct.tileIndex, -1) }
            }

            Rectangle {
                width: 22; height: 22; radius: 11
                color: root.cChip
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: -6
                Icon { anchors.centerIn: parent; size: 12; name: "back"; color: root.cFg; rotation: 180 }
                MouseArea { anchors.fill: parent; onClicked: root.moveCcTile(ct.tileIndex, 1) }
            }
        }
    }

    // Row used inside the settings panel
    component SettingsRow: Rectangle {
        id: sr
        property string title: ""
        property string sub: ""
        property bool showSwitch: false
        property bool checkState: false
        property bool showRemove: false
        property bool showArrows: false
        property bool showLR: false
        property string lrLabel: ""
        signal toggledS()
        signal moveBack()
        signal moveFwd()
        signal flipLR()
        signal removeMe()

        implicitHeight: 44
        radius: 14
        color: "transparent"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 8

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Text {
                    Layout.fillWidth: true
                    text: sr.title
                    color: root.cFg
                    elide: Text.ElideRight
                    font.pixelSize: 13
                    font.weight: Font.Medium
                }
                Text {
                    Layout.fillWidth: true
                    visible: sr.sub.length > 0
                    text: sr.sub
                    color: root.cDim
                    elide: Text.ElideRight
                    font.pixelSize: 11
                }
            }

            Row {
                visible: sr.showArrows
                spacing: 4
                Item {
                    width: 24; height: 24
                    Rectangle { anchors.fill: parent; radius: 12; color: root.cChip }
                    Icon { anchors.centerIn: parent; size: 12; name: "back"; color: root.cFg }
                    MouseArea { anchors.fill: parent; onClicked: sr.moveBack() }
                }
                Item {
                    width: 24; height: 24
                    Rectangle { anchors.fill: parent; radius: 12; color: root.cChip }
                    Icon { anchors.centerIn: parent; size: 12; name: "back"; color: root.cFg; rotation: 180 }
                    MouseArea { anchors.fill: parent; onClicked: sr.moveFwd() }
                }
            }

            Item {
                visible: sr.showLR
                Layout.preferredWidth: Math.max(34, srLR.implicitWidth + 14)
                Layout.preferredHeight: 24
                Rectangle {
                    anchors.fill: parent
                    radius: 12
                    color: root.cChip
                    Text { id: srLR; anchors.centerIn: parent; text: sr.lrLabel; color: root.cFg; font.pixelSize: 10; font.weight: Font.DemiBold }
                    MouseArea { anchors.fill: parent; onClicked: sr.flipLR() }
                }
            }

            Item {
                visible: sr.showRemove
                Layout.preferredWidth: 24
                Layout.preferredHeight: 24
                Rectangle { anchors.fill: parent; radius: 12; color: "#ff453a" }
                Text { anchors.centerIn: parent; text: "–"; color: "#ffffff"; font.pixelSize: 13; font.weight: Font.DemiBold }
                MouseArea { anchors.fill: parent; onClicked: sr.removeMe() }
            }

            PillSwitch {
                visible: sr.showSwitch
                checked: sr.checkState
                onToggled: sr.toggledS()
            }
        }
    }

    // =====================================================================
    // ISLAND WINDOWS (one per screen)
    // =====================================================================
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData

            anchors.top: true
            // The notch style must sit flush against the screen edge so its
            // ears can taper into it; the pill keeps the usual 6px gap.
            margins.top: root.pillStyle === "notch" ? 0 : 6
            implicitWidth: 700
            // The control center grows to fit its tile grid and editor chips.
            // The mask still limits input to the island itself.
            implicitHeight: 1000
            color: "transparent"

            // Reserve space: Normal respects exclusiveZone, Ignore overlays windows.
            // The 6px top margin is counted by the compositor, so island height is enough.
            exclusionMode: root.reserveSpace ? ExclusionMode.Normal : ExclusionMode.Ignore
            exclusiveZone: (root.reserveSpace && island.view !== "hidden")
                ? island.collapsedH + root.reserveGap : 0

            WlrLayershell.namespace: "dynamic-island"
            WlrLayershell.layer: WlrLayer.Overlay
            // Any open menu owns the keyboard while it is up (Esc closes it).
            WlrLayershell.keyboardFocus: (island.isActive && root.mode !== "")
                ? WlrKeyboardFocus.Exclusive
                : WlrKeyboardFocus.None

            mask: Region { item: island }

            Rectangle {
                id: island

                readonly property bool isActive: root.activeScreenName === "" || root.activeScreenName === win.modelData.name
                // Hide the pill (but not menus) on monitors with a fullscreen window.
                readonly property bool fullscreenHere: root.fullscreenMonitors.indexOf(win.modelData.name) >= 0

                readonly property var topToast: root.toasts.length > 0 ? root.toasts[root.toasts.length - 1].n : null

                function syncMenuKeys() {
                    if (root.mode !== "" && root.mode !== "launcher" && root.mode !== "wallpaper" && root.wifiPrompt === "")
                        menuKeys.forceActiveFocus();
                    else
                        menuKeys.focus = false;
                }

                readonly property string view: {
                    if (root.mode !== "" && isActive) return root.mode;
                    if (fullscreenHere && root.mode === "") return "hidden";
                    if (!root.notifCorner && root.toasts.length > 0) return "notif";
                    if (root.osdVisible) return "osd";
                    if (root.pinned) return "expanded";
                    return "collapsed";
                }

                // The pill keeps the clock minimal and only reveals configured
                // widget chips on hover. Width measures the real rows so it always
                // wraps the clock and configured widgets naturally.
                // Notch mode while collapsed: painted as a top bar that
                // tapers into the screen edges (see the Canvas below).
                readonly property bool notchCollapsed: root.pillStyle === "notch" && view === "collapsed"

                readonly property real collapsedW: {
                    const notch = root.pillStyle === "notch";
                    // Give the clock a visible breathing room on both sides.
                    // Keep the notch content-sized so it never becomes a
                    // stray full-width black strip.
                    const pad = notch ? 48 : 36;
                    return Math.max(notch ? 84 : 88,
                                    Math.ceil(pillContentRow.implicitWidth + pad));
                }

                readonly property real collapsedH: root.pillStyle === "notch" ? 36 : 34

                readonly property var topToastActions: {
                    const t = root.toasts.length > 0 ? root.toasts[root.toasts.length - 1].n : null;
                    if (!t || !t.actions) return [];
                    return Array.from(t.actions).slice(0, 3);
                }

                readonly property real targetW: {
                    switch (view) {
                    case "expanded": return 400;
                    case "media": return 460;
                    case "launcher": return 560;
                    case "control": return 440;
                    case "wallpaper": return 660;
                    case "power": return 420;
                    case "osd": return 270;
                    case "notif": return 380;
                    case "settings": return 620;
                    case "clipboard": return 480;
                    case "hidden": return 0;
                    }
                    return collapsedW;
                }

                readonly property real targetH: {
                    switch (view) {
                    case "expanded": return root.hasPlayer ? 178 : 112;
                    case "media": return 172;
                    case "launcher": return 18 + 44 + (launcherView.panelRows > 0 ? 10 + launcherView.panelRows * 46 : 0) + 18;
                    case "control": return Math.max(450, Math.min(940, Math.ceil(ccMainCol.implicitHeight + 36)));
                    case "wallpaper": return 200;
                    case "power": return 112;
                    case "osd": return 46;
                    case "notif": return topToastActions.length > 0 ? 88 : 64;
                    case "settings": return 470;
                    case "clipboard": return 430;
                    case "hidden": return 0;
                    }
                    return collapsedH;
                }

                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top

                width: targetW
                height: targetH
                radius: (view === "collapsed" || view === "osd" || view === "notif") ? height / 2 : 30
                color: island.notchCollapsed ? "transparent" : root.cBg
                clip: true
                layer.enabled: true
                layer.effect: MultiEffect {
                    shadowEnabled: true
                    shadowColor: "#000000"
                    shadowOpacity: 0.32
                    shadowBlur: 0.82
                    shadowHorizontalOffset: 0
                    shadowVerticalOffset: 0
                    blurMax: 24
                }

                Behavior on width {
                    NumberAnimation { duration: 200; easing.type: Easing.InOutCubic }
                }
                Behavior on height {
                    NumberAnimation { duration: 200; easing.type: Easing.InOutCubic }
                }
                Behavior on radius {
                    NumberAnimation { duration: 170; easing.type: Easing.OutCubic }
                }
                Behavior on opacity {
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }

                // Notch silhouette: a bar flush with the screen top whose
                // ends curve concavely into the wallpaper (MacBook style).
                Canvas {
                    id: notchShape
                    anchors.fill: parent
                    visible: island.notchCollapsed
                    antialiasing: true
                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.reset();
                        const w = width, h = height;
                        const e = Math.min(12, h * 0.44);  // soft notch shoulder
                        const rb = Math.min(16, h * 0.46); // rounded lower corners
                        ctx.beginPath();
                        ctx.moveTo(0, 0);
                        ctx.quadraticCurveTo(e, 0, e, e);
                        ctx.lineTo(e, h - rb);
                        ctx.quadraticCurveTo(e, h, e + rb, h);
                        ctx.lineTo(w - e - rb, h);
                        ctx.quadraticCurveTo(w - e, h, w - e, h - rb);
                        ctx.lineTo(w - e, e);
                        ctx.quadraticCurveTo(w - e, 0, w, 0);
                        ctx.closePath();
                        ctx.fillStyle = root.cBg.toString();
                        ctx.fill();
                    }
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onVisibleChanged: requestPaint()
                    Connections {
                        target: root
                        function onCBgChanged() { notchShape.requestPaint(); }
                    }
                }

                // ----- hover tracking (used for auto-close of passive menus) -----
                property bool hoverSeen: false

                HoverHandler {
                    id: hover
                    onHoveredChanged: {
                        if (hovered) {
                            island.hoverSeen = true;
                            leaveTimer.stop();
                        } else if (island.hoverSeen) {
                            leaveTimer.restart();
                        }
                    }
                }

                Timer {
                    id: leaveTimer
                    interval: 1400
                    onTriggered: {
                        if (!hover.hovered && ["media", "control", "power", "settings"].indexOf(root.mode) >= 0)
                            root.mode = "";
                    }
                }

                Rectangle {
                    z: 0
                    visible: root.pillStyle === "notch" && island.view !== "collapsed"
                        && island.view !== "hidden"
                    x: 0
                    y: 0
                    width: parent.width
                    height: Math.min(36, parent.height)
                    color: root.cBg
                }

                Connections {
                    target: root
                    function onModeChanged() {
                        island.hoverSeen = hover.hovered;
                        leaveTimer.stop();
                        island.syncMenuKeys();
                    }
                    function onControlSubChanged() {
                        island.syncMenuKeys();
                    }
                    function onWifiPromptChanged() {
                        island.syncMenuKeys();
                    }
                    function onPinnedChanged() {
                        if (!root.pinned) island.syncMenuKeys();
                    }
                }

                // Invisible focus holder: closes the open menu on Esc for
                // views that have no text input of their own.
                Item {
                    id: menuKeys
                    focus: false
                    Keys.priority: Keys.BeforeItem
                    Keys.onEscapePressed: root.escapeMenus()
                    Keys.onPressed: event => {
                        // Media shortcuts are active only while the media island
                        // owns keyboard focus. They never steal keys from other
                        // panels or normal desktop typing.
                        if (root.mode !== "media")
                            return;

                        // Ignore key-repeat for all transport shortcuts so a
                        // held key cannot rapidly toggle or skip tracks.
                        if (event.key === Qt.Key_Space) {
                            if (!event.isAutoRepeat && root.player)
                                root.player.togglePlaying();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Left) {
                            if (!event.isAutoRepeat && root.player && root.player.canGoPrevious)
                                root.player.previous();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Right) {
                            if (!event.isAutoRepeat && root.player && root.player.canGoNext)
                                root.player.next();
                            event.accepted = true;
                        }
                    }
                }

                // Left-click expands/collapses; middle-click play/pause;
                // right-click toggles hover-only pill widgets.
                MouseArea {
                    id: pillMouse
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton

                    onWheel: wheel => {
                        if (island.view !== "collapsed" || !hover.hovered) return;
                        const delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.pixelDelta.y;
                        if (delta !== 0) {
                            root.cycleWorkspace(delta > 0 ? -1 : 1);
                            wheel.accepted = true;
                        }
                    }

                    onClicked: mouse => {
                        if (mouse.button === Qt.MiddleButton) {
                            if (root.hasPlayer) root.player.togglePlaying();
                            return;
                        }
                        if (island.view === "notif") {
                            root.openNotification(island.topToast);
                        } else if (island.view === "collapsed" || island.view === "expanded") {
                            root.pinned = !root.pinned;
                        }
                    }
                }

                Timer {
                    interval: 1000
                    repeat: true
                    running: root.isPlaying && (island.view === "expanded" || island.view === "media")
                    onTriggered: if (root.player) root.player.positionChanged()
                }

                // =========================================================
                // COLLAPSED  (clock + configured widget chips on either side)
                // =========================================================
                Item {
                    id: collapsedView
                    anchors.fill: parent
                    opacity: island.view === "collapsed" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "collapsed" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                    readonly property bool revealOthers: !root.hoverRevealPillWidgets || hover.hovered
                    readonly property bool showClock: true

                    Row {
                        id: pillContentRow
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10

                        // Left widget chips live inside the same row, so they
                        // only take their natural width and push the content.
                        Repeater {
                            model: collapsedView.revealOthers ? root.leftPillWidgets : []
                            PillChip {
                                required property var modelData
                                flat: true
                                icon: root.pwDef(modelData).icon ?? ""
                                text: root.pwDef(modelData).text ?? ""
                                slashed: !!root.pwDef(modelData).slashed
                                on: !!root.pwDef(modelData).on
                                badge: root.pwDef(modelData).badge !== undefined ? root.pwDef(modelData).badge : -1
                                tone: root.pwDef(modelData).tone !== undefined ? root.pwDef(modelData).tone : "#ffffff"
                                arcs: root.pwDef(modelData).arcs !== undefined ? root.pwDef(modelData).arcs : -1
                                gaugePct: modelData === "battery"
                                    ? (UPower.displayDevice && UPower.displayDevice.isPresent
                                        ? UPower.displayDevice.percentage * 100 : 100)
                                    : -1
                                wsNumber: modelData === "workspaces"
                                    ? (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0)
                                    : -1
                                onTapped: root.pwDef(modelData).click()
                                onRightTapped: root.pwDef(modelData).right()
                            }
                        }

                        Text {
                            id: collapsedClock
                            visible: collapsedView.showClock
                            anchors.verticalCenter: parent.verticalCenter
                            text: Qt.formatDateTime(clock.date, root.clockFmt)
                            color: root.cFg
                            font.family: root.fontFamily
                            font.pixelSize: 14
                            font.weight: Font.DemiBold

                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => {
                                    if (mouse.button === Qt.RightButton) {
                                        root.hoverRevealPillWidgets = !root.hoverRevealPillWidgets;
                                    } else if (mouse.button === Qt.LeftButton) {
                                        root.toggleMode("media");
                                    }
                                }
                            }
                        }

                        // Right widget chips, same row so they push content
                        // from the right side only when they exist.
                        Repeater {
                            model: collapsedView.revealOthers ? root.rightPillWidgets : []
                            PillChip {
                                required property var modelData
                                flat: true
                                icon: root.pwDef(modelData).icon ?? ""
                                text: root.pwDef(modelData).text ?? ""
                                slashed: !!root.pwDef(modelData).slashed
                                on: !!root.pwDef(modelData).on
                                badge: root.pwDef(modelData).badge !== undefined ? root.pwDef(modelData).badge : -1
                                tone: root.pwDef(modelData).tone !== undefined ? root.pwDef(modelData).tone : "#ffffff"
                                arcs: root.pwDef(modelData).arcs !== undefined ? root.pwDef(modelData).arcs : -1
                                gaugePct: modelData === "battery"
                                    ? (UPower.displayDevice && UPower.displayDevice.isPresent
                                        ? UPower.displayDevice.percentage * 100 : 100)
                                    : -1
                                wsNumber: modelData === "workspaces"
                                    ? (Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 0)
                                    : -1
                                onTapped: root.pwDef(modelData).click()
                                onRightTapped: root.pwDef(modelData).right()
                            }
                        }
                    }
                }

                // =========================================================
                // NOTIFICATION (on the pill)
                // =========================================================
                Item {
                    id: notifView
                    anchors.fill: parent
                    anchors.leftMargin: 18
                    anchors.rightMargin: 18
                    opacity: island.view === "notif" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "notif" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                    readonly property string iconSrc: root.notifIcon(island.topToast)

                    RowLayout {
                        id: pillNotifRow
                        anchors.fill: parent
                        anchors.leftMargin: 2
                        anchors.rightMargin: 2
                        spacing: 12

                        ClippingRectangle {
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 34
                            Layout.alignment: Qt.AlignVCenter
                            radius: 10
                            color: root.cChip

                            Image {
                                id: nIcon
                                anchors.fill: parent
                                source: notifView.iconSrc
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                sourceSize.width: 96
                                sourceSize.height: 96
                                visible: status === Image.Ready
                            }
                            Icon {
                                anchors.centerIn: parent
                                visible: nIcon.status !== Image.Ready
                                size: 18
                                name: "bell"
                                color: root.cFg
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 1
                            Text {
                                Layout.fillWidth: true
                                text: island.topToast ? (island.topToast.summary || island.topToast.appName || "") : ""
                                color: root.cFg
                                elide: Text.ElideRight
                                font.family: root.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: island.topToast ? (island.topToast.body || island.topToast.appName || "") : ""
                                color: root.cDim
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                wrapMode: Text.NoWrap
                                font.family: root.fontFamily
                                font.pixelSize: 12
                            }
                        }

                        Text {
                            visible: root.toasts.length > 1
                            text: "+" + (root.toasts.length - 1)
                            color: root.cDim
                            font.family: root.fontFamily
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }

                        Row {
                            id: pillNotifActions
                            spacing: 5
                            Repeater {
                                model: island.topToastActions
                                Rectangle {
                                    id: pillAct
                                    required property var modelData
                                    width: Math.min(88, pillActLbl.implicitWidth + 16)
                                    height: 24
                                    radius: 12
                                    color: root.cChip
                                    border.width: 1
                                    border.color: root.cTrack
                                    Text {
                                        id: pillActLbl
                                        anchors.centerIn: parent
                                        width: Math.min(pillAct.width - 12, implicitWidth)
                                        text: pillAct.modelData.text || pillAct.modelData.identifier
                                        color: root.cFg
                                        elide: Text.ElideRight
                                        font.family: root.fontFamily
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: pillAct.modelData.invoke()
                                    }
                                }
                            }
                        }
                    }

                    MouseArea {
                        z: 5
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        width: Math.max(0, parent.width - (pillNotifActions.visible ? pillNotifActions.width + 14 : 0))
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openNotification(island.topToast)
                    }
                }

                // =========================================================
                // OSD
                // =========================================================
                Item {
                    id: osdView
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    opacity: island.view === "osd" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "osd" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                    readonly property real level: root.osdKind === "volume"
                        ? (root.muted ? 0 : root.volume)
                        : root.brightness / 100

                    RowLayout {
                        anchors.fill: parent
                        spacing: 12

                        Icon {
                            size: 20
                            name: root.osdKind === "volume" ? "volume" : "brightness"
                            slashed: root.osdKind === "volume" && root.muted
                            color: root.cFg
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 6
                            radius: 3
                            color: root.cTrack
                            Rectangle {
                                height: parent.height
                                radius: 3
                                color: root.cFg
                                width: parent.width * Math.max(0, Math.min(1, osdView.level))
                                Behavior on width { NumberAnimation { duration: 120 } }
                            }
                        }

                        Text {
                            text: Math.round(osdView.level * 100)
                            color: root.cFg
                            font.family: root.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            Layout.preferredWidth: 26
                            horizontalAlignment: Text.AlignRight
                        }
                    }
                }

                // =========================================================
                // EXPANDED (click the pill)
                // =========================================================
                Item {
                    id: expandedView
                    anchors.fill: parent
                    anchors.margins: 18
                    opacity: island.view === "expanded" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "expanded" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        SequentialAnimation {
                            PauseAnimation { duration: island.view === "expanded" ? 35 : 0 }
                            NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }
                    }

                    WheelHandler {
                        target: null
                        enabled: root.hasPlayer
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: event => root.volumeWheel(event)
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: root.hasPlayer
                            spacing: 10

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 12

                                ClippingRectangle {
                                    Layout.preferredWidth: 54
                                    Layout.preferredHeight: 54
                                    radius: 12
                                    color: root.cTrack
                                    Image {
                                        anchors.fill: parent
                                        source: root.hasPlayer ? root.player.trackArtUrl : ""
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.hasPlayer && root.player.trackTitle ? root.player.trackTitle : "Not playing"
                                        color: root.cFg
                                        elide: Text.ElideRight
                                        font.family: root.fontFamily
                                        font.pixelSize: 15
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.hasPlayer ? (root.player.trackArtist || "") : ""
                                        color: root.cDim
                                        elide: Text.ElideRight
                                        font.family: root.fontFamily
                                        font.pixelSize: 13
                                    }
                                }

                                Equalizer {
                                    Layout.alignment: Qt.AlignVCenter
                                    visible: root.isPlaying
                                    running: root.isPlaying && expandedView.visible
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: root.fmtTime(root.hasPlayer ? root.player.position : 0)
                                    color: root.cDim
                                    font.family: root.fontFamily
                                    font.pixelSize: 11
                                    Layout.preferredWidth: 32
                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 14

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        height: 4
                                        radius: 2
                                        color: root.cTrack

                                        Rectangle {
                                            height: parent.height
                                            radius: 2
                                            color: root.cFg
                                            width: root.hasPlayer && root.player.length > 0
                                                ? Math.max(0, Math.min(1, root.player.position / root.player.length)) * parent.width
                                                : 0
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: root.hasPlayer && root.player.canSeek && root.player.length > 0
                                        onClicked: mouse => {
                                            root.player.position = (mouse.x / width) * root.player.length;
                                        }
                                    }
                                }

                                Text {
                                    text: root.fmtTime(root.hasPlayer ? root.player.length : 0)
                                    color: root.cDim
                                    font.family: root.fontFamily
                                    font.pixelSize: 11
                                    Layout.preferredWidth: 32
                                    horizontalAlignment: Text.AlignRight
                                }
                            }

                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 28

                                Text {
                                    text: "⏮"
                                    color: root.cFg
                                    font.pixelSize: 20
                                    opacity: root.hasPlayer && root.player.canGoPrevious ? 1 : 0.35
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        onClicked: if (root.player && root.player.canGoPrevious) root.player.previous()
                                    }
                                }
                                Text {
                                    text: root.isPlaying ? "⏸" : "▶"
                                    color: root.cFg
                                    font.pixelSize: 24
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        onClicked: if (root.player) root.player.togglePlaying()
                                    }
                                }
                                Text {
                                    text: "⏭"
                                    color: root.cFg
                                    font.pixelSize: 20
                                    opacity: root.hasPlayer && root.player.canGoNext ? 1 : 0.35
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        onClicked: if (root.player && root.player.canGoNext) root.player.next()
                                    }
                                }
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: !root.hasPlayer
                            spacing: 0
                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: Qt.formatDateTime(clock.date, root.clockFmt)
                                color: root.cFg
                                font.family: root.fontFamily
                                font.pixelSize: 34
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: Qt.formatDateTime(clock.date, "dddd, d MMMM")
                                color: root.cDim
                                font.family: root.fontFamily
                                font.pixelSize: 13
                            }
                        }

                        Item { Layout.fillHeight: true }

                        Row {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 8
                            Repeater {
                                model: 5
                                Rectangle {
                                    id: wsDot
                                    required property int index
                                    readonly property bool active: Hyprland.focusedWorkspace
                                        && Hyprland.focusedWorkspace.id === index + 1
                                    height: 6
                                    width: active ? 20 : 6
                                    radius: 3
                                    color: active ? root.cFg : root.cTrack
                                    Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                    Behavior on color { ColorAnimation { duration: 120 } }

                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -4
                                        // Hyprland 0.55+ (Lua) dispatch syntax
                                        onClicked: root.dispatchWorkspace(wsDot.index + 1)
                                    }
                                }
                            }
                        }
                    }
                }

                // =========================================================
                // MEDIA PREVIEW
                // =========================================================
                Item {
                    id: mediaView
                    anchors.fill: parent
                    anchors.margins: 20
                    opacity: island.view === "media" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "media" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                    }

                    WheelHandler {
                        target: null
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: event => root.volumeWheel(event)
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !root.hasPlayer
                        text: "Nothing is playing"
                        color: root.cDim
                        font.family: root.fontFamily
                        font.pixelSize: 15
                    }

                    RowLayout {
                        anchors.fill: parent
                        visible: root.hasPlayer
                        spacing: 18

                        ClippingRectangle {
                            Layout.preferredWidth: 132
                            Layout.preferredHeight: 132
                            Layout.alignment: Qt.AlignVCenter
                            radius: 20
                            color: root.cTrack
                            Image {
                                anchors.fill: parent
                                source: root.hasPlayer ? root.player.trackArtUrl : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                text: root.hasPlayer && root.player.trackTitle ? root.player.trackTitle : "Unknown title"
                                color: root.cFg
                                elide: Text.ElideRight
                                font.family: root.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.Bold
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.hasPlayer ? (root.player.trackArtist || "") : ""
                                color: root.cDim
                                elide: Text.ElideRight
                                font.family: root.fontFamily
                                font.pixelSize: 14
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.hasPlayer ? (root.player.trackAlbum || "") : ""
                                color: root.cDim
                                opacity: 0.7
                                elide: Text.ElideRight
                                font.family: root.fontFamily
                                font.pixelSize: 12
                            }

                            Item { Layout.fillHeight: true }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: root.fmtTime(root.hasPlayer ? root.player.position : 0)
                                    color: root.cDim
                                    font.family: root.fontFamily
                                    font.pixelSize: 11
                                    Layout.preferredWidth: 32
                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 14

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        height: 5
                                        radius: 2.5
                                        color: root.cTrack

                                        Rectangle {
                                            height: parent.height
                                            radius: 2.5
                                            color: root.cFg
                                            width: root.hasPlayer && root.player.length > 0
                                                ? Math.max(0, Math.min(1, root.player.position / root.player.length)) * parent.width
                                                : 0
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: root.hasPlayer && root.player.canSeek && root.player.length > 0
                                        onClicked: mouse => {
                                            root.player.position = (mouse.x / width) * root.player.length;
                                        }
                                    }
                                }

                                Text {
                                    text: root.fmtTime(root.hasPlayer ? root.player.length : 0)
                                    color: root.cDim
                                    font.family: root.fontFamily
                                    font.pixelSize: 11
                                    Layout.preferredWidth: 32
                                    horizontalAlignment: Text.AlignRight
                                }
                            }

                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 44

                                Text {
                                    text: "⏮"
                                    color: root.cFg
                                    font.pixelSize: 22
                                    opacity: root.hasPlayer && root.player.canGoPrevious ? 1 : 0.35
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        onClicked: if (root.player && root.player.canGoPrevious) root.player.previous()
                                    }
                                }
                                Text {
                                    text: root.isPlaying ? "⏸" : "▶"
                                    color: root.cFg
                                    font.pixelSize: 28
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        onClicked: if (root.player) root.player.togglePlaying()
                                    }
                                }
                                Text {
                                    text: "⏭"
                                    color: root.cFg
                                    font.pixelSize: 22
                                    opacity: root.hasPlayer && root.player.canGoNext ? 1 : 0.35
                                    MouseArea {
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        onClicked: if (root.player && root.player.canGoNext) root.player.next()
                                    }
                                }
                            }
                        }
                    }
                }

                // =========================================================
                // APP LAUNCHER
                // =========================================================
                Item {
                    id: launcherView
                    anchors.fill: parent
                    anchors.margins: 18
                    opacity: island.view === "launcher" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "launcher" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        SequentialAnimation {
                            PauseAnimation { duration: island.view === "launcher" ? 35 : 0 }
                            NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }
                    }

                    // Result selection spans the optional calculator row
                    // (index 0) followed by the application rows.
                    property int sel: 0
                    property bool calcSel: calcActive && sel === 0

                    readonly property string calcResult: {
                        const q = input.text.trim();
                        if (q.length === 0) return "";
                        // "x" and the multiplication sign act like "*"
                        const expr = q.replace(/[\u00d7x]/g, "*");
                        if (!/^[0-9+\-*/(). %^]+$/.test(expr) || !/[0-9]/.test(expr)) return "";
                        try {
                            const v = Function('"use strict"; return (' + expr.replace(/\^/g, "**").replace(/%/g, "/100") + ')')();
                            if (typeof v !== "number" || !isFinite(v)) return "";
                            return String(Math.round(v * 1e10) / 1e10);
                        } catch (e) {
                            return "";
                        }
                    }

                    readonly property bool calcActive: calcResult !== ""
                    readonly property int totalRows: results.length + (calcActive ? 1 : 0)
                    // Rows actually painted; the rest of the list scrolls.
                    readonly property int visibleRows: Math.min(7, results.length)
                    readonly property int panelRows: (calcActive ? 1 : 0) + visibleRows

                    readonly property var results: {
                        const q = input.text.trim().toLowerCase();
                        const all = Array.from(DesktopEntries.applications.values).filter(a => !a.noDisplay);
                        if (q === "") {
                            return all.sort((a, b) => a.name.localeCompare(b.name));
                        }
                        const scored = [];
                        for (const a of all) {
                            const n = a.name.toLowerCase();
                            let s = -1;
                            if (n.startsWith(q)) s = 3;
                            else if (n.includes(" " + q)) s = 2;
                            else if (n.includes(q)) s = 1;
                            else if ((a.genericName || "").toLowerCase().includes(q)
                                  || (a.comment || "").toLowerCase().includes(q)) s = 0;
                            if (s >= 0) scored.push({ a: a, s: s });
                        }
                        scored.sort((x, y) => (y.s - x.s) || x.a.name.localeCompare(y.a.name));
                        return scored.map(x => x.a);
                    }

                    function nav(d) {
                        if (totalRows === 0) return;
                        sel = Math.max(0, Math.min(totalRows - 1, sel + d));
                    }

                    onSelChanged: {
                        const appIdx = sel - (calcActive ? 1 : 0);
                        if (appIdx >= 0 && list.visible)
                            list.positionViewAtIndex(appIdx, ListView.Contain);
                    }

                    function copyCalc() {
                        Quickshell.execDetached(["sh", "-c",
                            "printf %s \"$1\" | wl-copy", "_", calcResult]);
                        root.mode = "";
                    }

                    function launch() {
                        if (calcActive && sel === 0) {
                            copyCalc();
                            return;
                        }
                        const e = results[sel - (calcActive ? 1 : 0)];
                        if (e) {
                            e.execute();
                            root.mode = "";
                        }
                    }

                    onVisibleChanged: {
                        if (visible) {
                            input.text = "";
                            sel = 0;
                            input.forceActiveFocus();
                        }
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 44
                            radius: 22
                            color: root.cCard

                            Text {
                                id: searchIcon
                                anchors.left: parent.left
                                anchors.leftMargin: 16
                                anchors.verticalCenter: parent.verticalCenter
                                text: "⌕"
                                color: root.cDim
                                font.pixelSize: 20
                            }

                            TextInput {
                                id: input
                                anchors.left: searchIcon.right
                                anchors.leftMargin: 10
                                anchors.right: parent.right
                                anchors.rightMargin: 16
                                anchors.verticalCenter: parent.verticalCenter
                                color: root.cFg
                                selectionColor: "#555555"
                                font.family: root.fontFamily
                                font.pixelSize: 16
                                clip: true
                                focus: true

                                onTextChanged: launcherView.sel = 0

                                Keys.onEscapePressed: root.mode = ""
                                Keys.onDownPressed: launcherView.nav(1)
                                Keys.onUpPressed: launcherView.nav(-1)
                                Keys.onTabPressed: launcherView.nav(1)
                                Keys.onReturnPressed: launcherView.launch()
                                Keys.onEnterPressed: launcherView.launch()

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: input.text.length === 0
                                    text: "Search applications"
                                    color: root.cDim
                                    font: input.font
                                }
                            }
                        }

                        // Calculator result row (typed an arithmetic expression)
                        Rectangle {
                            visible: launcherView.calcActive
                            Layout.fillWidth: true
                            Layout.preferredHeight: 46
                            radius: 16
                            color: launcherView.calcSel ? root.cCard : "transparent"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 12
                                spacing: 12

                                Rectangle {
                                    Layout.preferredWidth: 30
                                    Layout.preferredHeight: 30
                                    radius: 15
                                    color: root.cTrack
                                    Text {
                                        anchors.centerIn: parent
                                        text: "="
                                        color: root.cFg
                                        font.pixelSize: 15
                                        font.weight: Font.DemiBold
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 0
                                    Text {
                                        Layout.fillWidth: true
                                        text: launcherView.calcResult
                                        color: root.cFg
                                        elide: Text.ElideRight
                                        font.family: root.fontFamily
                                        font.pixelSize: 14
                                        font.weight: Font.Medium
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: "Enter to copy"
                                        color: root.cDim
                                        font.family: root.fontFamily
                                        font.pixelSize: 11
                                    }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                onEntered: launcherView.sel = 0
                                onClicked: launcherView.copyCalc()
                            }
                        }

                        ListView {
                            id: list
                            Layout.fillWidth: true
                            Layout.preferredHeight: launcherView.visibleRows * 46
                            visible: launcherView.visibleRows > 0
                            interactive: true
                            clip: true
                            model: launcherView.results
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: Rectangle {
                                id: row
                                required property var modelData
                                required property int index
                                readonly property bool current: launcherView.calcActive
                                    ? launcherView.sel === index + 1
                                    : launcherView.sel === index

                                width: ListView.view.width
                                height: 46
                                radius: 16
                                color: current ? root.cCard : "transparent"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 12
                                    spacing: 12

                                    Item {
                                        Layout.preferredWidth: 30
                                        Layout.preferredHeight: 30

                                        Image {
                                            id: appIcon
                                            anchors.fill: parent
                                            source: row.modelData.icon ? Quickshell.iconPath(row.modelData.icon, true) : ""
                                            sourceSize.width: 60
                                            sourceSize.height: 60
                                            asynchronous: true
                                            fillMode: Image.PreserveAspectFit
                                            visible: status === Image.Ready
                                        }

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 8
                                            color: root.cTrack
                                            visible: appIcon.status !== Image.Ready
                                            Text {
                                                anchors.centerIn: parent
                                                text: row.modelData.name.charAt(0).toUpperCase()
                                                color: root.cFg
                                                font.pixelSize: 15
                                                font.weight: Font.DemiBold
                                            }
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        Text {
                                            Layout.fillWidth: true
                                            text: row.modelData.name
                                            color: root.cFg
                                            elide: Text.ElideRight
                                            font.family: root.fontFamily
                                            font.pixelSize: 14
                                            font.weight: Font.Medium
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: row.modelData.genericName || row.modelData.comment || ""
                                            visible: text.length > 0
                                            color: root.cDim
                                            elide: Text.ElideRight
                                            font.family: root.fontFamily
                                            font.pixelSize: 11
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onEntered: launcherView.sel = row.index + (launcherView.calcActive ? 1 : 0)
                                    onClicked: {
                                        launcherView.sel = row.index + (launcherView.calcActive ? 1 : 0);
                                        launcherView.launch();
                                    }
                                }
                            }
                        }
                    }
                }

                // =========================================================
                // CONTROL CENTER (Android style)
                // =========================================================
                Item {
                    id: controlView
                    anchors.fill: parent
                    anchors.margins: 18
                    opacity: island.view === "control" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "control" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        SequentialAnimation {
                            PauseAnimation { duration: island.view === "control" ? 35 : 0 }
                            NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }
                    }

                    readonly property var battery: UPower.displayDevice
                    readonly property bool hasBattery: battery && battery.isPresent

                    // ---------------- MAIN PAGE ----------------
                    ColumnLayout {
                        id: ccMainCol
                        anchors.fill: parent
                        visible: root.controlSub === ""
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            ColumnLayout {
                                spacing: 0
                                Text {
                                    text: Qt.formatDateTime(clock.date, root.clockFmt)
                                    color: root.cFg
                                    font.family: root.fontFamily
                                    font.pixelSize: 22
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    text: Qt.formatDateTime(clock.date, "dddd, d MMMM")
                                    color: root.cDim
                                    font.family: root.fontFamily
                                    font.pixelSize: 12
                                }
                            }

                            Item { Layout.fillWidth: true }

                            BatteryChip {
                                visible: controlView.hasBattery
                                pct: controlView.hasBattery ? controlView.battery.percentage * 100 : 0
                                charging: root.pwBatteryCharging()
                            }

                            RoundButton {
                                icon: "bell"
                                onClicked: root.openSub("notifications")
                            }

                            RoundButton {
                                icon: "pencil"
                                on: root.ccEdit
                                onClicked: root.ccEdit = !root.ccEdit
                            }

                            RoundButton {
                                icon: "power"
                                onClicked: root.openMode("power")
                            }
                        }

                        PillSlider {
                            Layout.fillWidth: true
                            icon: "volume"
                            slashed: root.muted
                            value: root.muted ? 0 : root.volume
                            onMoved: v => root.setVolume(v)
                            onRightClicked: root.openSub("audio")
                            showMini: root.controlSub === ""
                            miniIcon: "speaker"
                            onMiniTapped: {
                                root.audioMenuOpen = false;
                                root.openSub("audio");
                            }
                        }

                        PillSlider {
                            Layout.fillWidth: true
                            icon: "brightness"
                            value: root.brightness / 100
                            onMoved: v => root.setBrightness(v)
                            showMini: root.controlSub === ""
                            miniIcon: "screen"
                            onMiniTapped: {
                                root.audioMenuOpen = false;
                                root.brightMenuOpen = !root.brightMenuOpen;
                                if (root.brightMenuOpen) brightDevList.running = true;
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            UsageChip {
                                label: "CPU"
                                value: root.cpuUsage
                            }
                            UsageChip {
                                id: ramChip
                                label: "RAM"
                                value: root.ramUsage
                                textOverride: root.ramDisp === "pct" ? ""
                                    : (root.ramUsedGB.toFixed(1)
                                        + (root.ramDisp === "gb" ? " / " + root.ramTotalGB.toFixed(1) + " GB" : "G"))
                                onRightClicked: root.ramMenuOpen = !root.ramMenuOpen
                            }
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 4
                            rowSpacing: 8
                            columnSpacing: 4

                            Repeater {
                                model: root.ccList

                                CcTile {
                                    required property string modelData
                                    required property int index
                                    Layout.fillWidth: true
                                    tid: modelData
                                    tileIndex: index
                                    editMode: root.ccEdit && root.controlSub === ""
                                }
                            }
                        }

                        // in edit mode: tiles that can be added
                        Flow {
                            Layout.fillWidth: true
                            visible: root.ccEdit && root.controlSub === ""
                            spacing: 6

                            Repeater {
                                model: root.allCcTiles.filter(id => root.ccList.indexOf(id) < 0)

                                Rectangle {
                                    id: addChip
                                    required property var modelData
                                    width: addChipLbl.implicitWidth + 26
                                    height: 26
                                    radius: 13
                                    color: "#2c2c2e"

                                    Row {
                                        anchors.centerIn: parent
                                        spacing: 5
                                        Icon { anchors.verticalCenter: parent.verticalCenter; size: 13; name: root.ccDef(addChip.modelData).icon; color: root.cDim }
                                        Text {
                                            id: addChipLbl
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "+ " + root.ccDef(addChip.modelData).label
                                            color: root.cDim
                                            font.pixelSize: 11
                                        }
                                    }
                                    MouseArea { anchors.fill: parent; onClicked: root.addCcTile(addChip.modelData) }
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }

                        // RAM display-style chooser (right-click the RAM chip)
                        Item {
                            Layout.fillWidth: true
                            visible: root.ramMenuOpen
                            readonly property real menuH: ramMenuCard.implicitHeight + 18
                            Layout.preferredHeight: visible ? menuH : 0

                            Rectangle {
                                id: ramMenuCard
                                implicitWidth: 240
                                implicitHeight: ramMenuCol.implicitHeight + 18
                                width: implicitWidth
                                height: implicitHeight
                                radius: 16
                                color: root.cCard
                                anchors.centerIn: parent

                                ColumnLayout {
                                    id: ramMenuCol
                                    anchors.fill: parent
                                    anchors.margins: 9
                                    spacing: 0

                                    MenuRow {
                                        Layout.fillWidth: true
                                        title: "Show RAM as"
                                        icon: "ram"
                                        onClicked: {}
                                    }
                                    MenuRow {
                                        Layout.fillWidth: true
                                        title: "Percent (37%)"
                                        icon: "check"
                                        checked: root.ramDisp === "pct"
                                        onClicked: { root.ramDisp = "pct"; root.ramMenuOpen = false; }
                                    }
                                    MenuRow {
                                        Layout.fillWidth: true
                                        title: "Gigabytes (3.1 / 8.0 GB)"
                                        icon: "check"
                                        checked: root.ramDisp === "gb"
                                        onClicked: { root.ramDisp = "gb"; root.ramMenuOpen = false; }
                                    }
                                    MenuRow {
                                        Layout.fillWidth: true
                                        title: "Both"
                                        icon: "check"
                                        checked: root.ramDisp === "both"
                                        onClicked: { root.ramDisp = "both"; root.ramMenuOpen = false; }
                                    }
                                }
                            }
                        }

                        // Sound routing chooser (mini button at the end of the
                        // volume slider): default output/input devices for the
                        // system, plus per-app routing (tapping an app cycles
                        // it to the next device via pactl).
                        Item {
                            Layout.fillWidth: true
                            visible: root.audioMenuOpen
                            readonly property real menuH: audioMenuCard.implicitHeight + 18
                            Layout.preferredHeight: visible ? menuH : 0

                            Rectangle {
                                id: audioMenuCard
                                implicitWidth: 330
                                implicitHeight: Math.min(audioMenuCol.implicitHeight + 18, 252)
                                width: implicitWidth
                                height: implicitHeight
                                radius: 16
                                color: root.cCard
                                anchors.centerIn: parent

                                Flickable {
                                    anchors.fill: parent
                                    anchors.margins: 9
                                    clip: true
                                    contentHeight: audioMenuCol.implicitHeight
                                    boundsBehavior: Flickable.StopAtBounds

                                    ColumnLayout {
                                        id: audioMenuCol
                                        width: parent.width
                                        spacing: 0

                                        MenuRow {
                                            Layout.fillWidth: true
                                            title: "Default output"
                                            icon: "speaker"
                                            onClicked: {}
                                        }
                                        Repeater {
                                            model: root.sinkList
                                            MenuRow {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                icon: "check"
                                                title: modelData.description || modelData.nickname || modelData.name
                                                checked: Pipewire.defaultAudioSink === modelData
                                                onClicked: Pipewire.preferredDefaultAudioSink = modelData
                                            }
                                        }

                                        MenuRow {
                                            Layout.fillWidth: true
                                            title: "Apps (tap to switch output)"
                                            icon: "grid"
                                            visible: root.outputStreams.length > 0
                                            onClicked: {}
                                        }
                                        Repeater {
                                            model: root.outputStreams
                                            MenuRow {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                icon: "volume"
                                                title: modelData.description || modelData.nickname || modelData.name
                                                sub: soundRoute
                                                readonly property string soundRoute: {
                                                    const cur = root.appCurrentSink(modelData);
                                                    const list = root.sinkList;
                                                    if (list.length < 2 || !cur) return "";
                                                    const i = (Math.max(0, list.indexOf(cur)) + 1) % list.length;
                                                    return "→ " + (list[i].description || list[i].name);
                                                }
                                                onClicked: root.cycleAppOutput(modelData)
                                            }
                                        }

                                        MenuRow {
                                            Layout.fillWidth: true
                                            title: "Default input"
                                            icon: "mic"
                                            onClicked: {}
                                        }
                                        Repeater {
                                            model: root.sourceList
                                            MenuRow {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                icon: "check"
                                                title: modelData.description || modelData.nickname || modelData.name
                                                checked: Pipewire.defaultAudioSource === modelData
                                                onClicked: Pipewire.preferredDefaultAudioSource = modelData
                                            }
                                        }

                                        MenuRow {
                                            Layout.fillWidth: true
                                            title: "Apps (tap to switch input)"
                                            icon: "grid"
                                            visible: root.inputStreams.length > 0
                                            onClicked: {}
                                        }
                                        Repeater {
                                            model: root.inputStreams
                                            MenuRow {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                icon: "mic"
                                                title: modelData.description || modelData.nickname || modelData.name
                                                sub: {
                                                    const cur = root.appCurrentSource(modelData);
                                                    const list = root.sourceList;
                                                    if (list.length < 2 || !cur) return "";
                                                    const i = (Math.max(0, list.indexOf(cur)) + 1) % list.length;
                                                    return "→ " + (list[i].description || list[i].name);
                                                }
                                                onClicked: root.cycleAppInput(modelData)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Screen chooser (mini button at the end of the
                        // brightness slider)
                        Item {
                            Layout.fillWidth: true
                            visible: root.brightMenuOpen
                            readonly property real menuH: brightMenuCard.implicitHeight + 18
                            Layout.preferredHeight: visible ? menuH : 0

                            Rectangle {
                                id: brightMenuCard
                                implicitWidth: 300
                                implicitHeight: brightMenuCol.implicitHeight + 18
                                width: implicitWidth
                                height: implicitHeight
                                radius: 16
                                color: root.cCard
                                anchors.centerIn: parent

                                ColumnLayout {
                                    id: brightMenuCol
                                    anchors.fill: parent
                                    anchors.margins: 9
                                    spacing: 0

                                    MenuRow {
                                        Layout.fillWidth: true
                                        title: "All screens (default)"
                                        icon: "screen"
                                        checked: root.brightDevice === ""
                                        onClicked: { root.brightDevice = ""; root.brightMenuOpen = false; }
                                    }
                                    Repeater {
                                        model: root.brightDevices
                                        MenuRow {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            icon: "check"
                                            title: modelData
                                            checked: root.brightDevice === modelData
                                            onClicked: { root.brightDevice = modelData; root.brightMenuOpen = false; }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ---------------- WI-FI MENU ----------------
                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10
                        visible: root.controlSub === "wifi"

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            RoundButton { icon: "back"; onClicked: root.controlSub = "" }
                            Text {
                                text: "Wi-Fi"
                                color: root.cFg
                                font.family: root.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                            RoundButton { icon: "refresh"; onClicked: root.refreshWifi() }
                            PillSwitch {
                                checked: root.wifiOn
                                onToggled: root.setWifiRadio(!root.wifiOn)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 220
                            visible: !root.wifiOn
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: "Wi-Fi is off"
                            color: root.cDim
                            font.pixelSize: 14
                        }

                        // Password prompt
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 220
                            visible: root.wifiOn && root.wifiPrompt !== ""
                            spacing: 10

                            Item { Layout.fillHeight: true }

                            Text {
                                Layout.fillWidth: true
                                text: "Password for " + root.wifiPrompt
                                color: root.cFg
                                elide: Text.ElideRight
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 44
                                radius: 22
                                color: root.cCard

                                TextInput {
                                    id: pwInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 18
                                    anchors.rightMargin: 18
                                    verticalAlignment: TextInput.AlignVCenter
                                    echoMode: TextInput.Password
                                    color: root.cFg
                                    font.pixelSize: 15
                                    clip: true

                                    onVisibleChanged: {
                                        if (visible) {
                                            text = "";
                                            forceActiveFocus();
                                        }
                                    }
                                    Keys.onEscapePressed: root.wifiPrompt = ""
                                    Keys.onReturnPressed: root.connectWifi(root.wifiPrompt, pwInput.text)
                                    Keys.onEnterPressed: root.connectWifi(root.wifiPrompt, pwInput.text)
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 40
                                    radius: 20
                                    color: root.cChip
                                    Text { anchors.centerIn: parent; text: "Cancel"; color: root.cFg; font.pixelSize: 13; font.weight: Font.DemiBold }
                                    MouseArea { anchors.fill: parent; onClicked: root.wifiPrompt = "" }
                                }
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 40
                                    radius: 20
                                    color: root.cFg
                                    Text { anchors.centerIn: parent; text: "Connect"; color: "#000000"; font.pixelSize: 13; font.weight: Font.DemiBold }
                                    MouseArea { anchors.fill: parent; onClicked: root.connectWifi(root.wifiPrompt, pwInput.text) }
                                }
                            }

                            Item { Layout.fillHeight: true }
                        }

                        // Network list
                        ListView {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 220
                            visible: root.wifiOn && root.wifiPrompt === ""
                            clip: true
                            spacing: 2
                            model: root.wifiNets
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: MenuRow {
                                required property var modelData
                                width: ListView.view.width
                                icon: "wifi"
                                iconOpacity: 0.35 + 0.65 * Math.min(1, modelData.signal / 100)
                                title: modelData.ssid
                                // The connecting status lives on this row, not
                                // in the global message line below the list.
                                sub: root.wifiConnecting === modelData.ssid
                                    ? "Connecting…"
                                    : (modelData.inUse ? "Connected" : (modelData.saved ? "Saved" : (modelData.secure ? "Secured" : "Open")))
                                checked: modelData.inUse
                                locked: modelData.secure
                                enabled: root.wifiConnecting === ""
                                opacity: root.wifiConnecting === "" || root.wifiConnecting === modelData.ssid ? 1 : 0.45
                                onClicked: root.wifiTap(modelData)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: root.wifiConnecting === "" && root.wifiMsg.length > 0
                            text: root.wifiMsg
                            color: root.cDim
                            elide: Text.ElideRight
                            font.pixelSize: 11
                        }

                        Item { Layout.fillHeight: true }
                    }

                    // ---------------- NOTIFICATIONS HISTORY ----------------
                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10
                        visible: root.controlSub === "notifications"

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            RoundButton { icon: "back"; onClicked: root.controlSub = "" }
                            Text {
                                text: "Notifications"
                                color: root.cFg
                                font.family: root.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                            }
                            Text {
                                text: root.notifHistory.length > 0 ? root.notifHistory.length + "" : ""
                                color: root.cDim
                                font.pixelSize: 12
                            }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                Layout.preferredHeight: 34
                                Layout.preferredWidth: clearLabel.implicitWidth + 24
                                radius: 17
                                color: root.cChip
                                visible: root.notifHistory.length > 0
                                Text {
                                    id: clearLabel
                                    anchors.centerIn: parent
                                    text: "Clear all"
                                    color: root.cFg
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }
                                MouseArea { anchors.fill: parent; onClicked: root.clearNotifHistory() }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.notifHistory.length === 0
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: "No notifications received yet."
                            color: root.cDim
                            font.pixelSize: 14
                        }

                        ListView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.notifHistory.length > 0
                            clip: true
                            spacing: 2
                            model: root.notifHistory
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: Rectangle {
                                id: hn
                                required property var modelData
                                required property int index

                                width: ListView.view.width
                                height: 56
                                radius: 12
                                color: root.cCard

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 12
                                    spacing: 12

                                    ClippingRectangle {
                                        Layout.preferredWidth: 34
                                        Layout.preferredHeight: 34
                                        radius: 10
                                        color: root.cChip

                                        Image {
                                            id: hnIcon
                                            anchors.fill: parent
                                            source: hn.modelData.icon
                                            fillMode: Image.PreserveAspectFit
                                            sourceSize.width: 96
                                            sourceSize.height: 96
                                            asynchronous: true
                                            visible: status === Image.Ready
                                        }
                                        Icon {
                                            anchors.centerIn: parent
                                            visible: hnIcon.status !== Image.Ready
                                            size: 16
                                            name: "bell"
                                            color: root.cFg
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        Text {
                                            Layout.fillWidth: true
                                            text: hn.modelData.summary
                                            color: root.cFg
                                            elide: Text.ElideRight
                                            font.pixelSize: 13
                                            font.weight: Font.Medium
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            visible: hn.modelData.body.length > 0
                                            text: (hn.modelData.app.length > 0 ? hn.modelData.app + " — " : "") + hn.modelData.body
                                            color: root.cDim
                                            elide: Text.ElideRight
                                            font.pixelSize: 11
                                        }
                                    }

                                    Text {
                                        text: Qt.formatDateTime(new Date(hn.modelData.at), root.clockFmt)
                                        color: root.cDim
                                        font.pixelSize: 10
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: root.openNotification(hn.modelData)
                                }
                            }
                        }
                    }

                    // ---------------- BLUETOOTH MENU ----------------
                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10
                        visible: root.controlSub === "bt"

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            RoundButton { icon: "back"; onClicked: root.controlSub = "" }
                            Text {
                                text: "Bluetooth"
                                color: root.cFg
                                font.family: root.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                            RoundButton {
                                icon: "scan"
                                on: root.btAdapter ? root.btAdapter.discovering : false
                                onClicked: if (root.btAdapter) root.btAdapter.discovering = !root.btAdapter.discovering
                            }
                            PillSwitch {
                                checked: root.btOn
                                onToggled: root.setBluetooth(!root.btOn)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 220
                            visible: !root.btAdapter || !root.btOn
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: root.btAdapter ? "Bluetooth is off" : "No Bluetooth adapter"
                            color: root.cDim
                            font.pixelSize: 14
                        }

                        ListView {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 220
                            visible: root.btAdapter && root.btOn
                            clip: true
                            spacing: 2
                            model: root.btList
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: MenuRow {
                                required property var modelData
                                width: ListView.view.width
                                icon: "bluetooth"
                                title: modelData.name || modelData.deviceName || modelData.address
                                sub: modelData.connected ? "Connected" : (modelData.paired ? "Paired" : "Available")
                                checked: modelData.connected
                                onClicked: {
                                    if (modelData.connected) modelData.disconnect();
                                    else if (modelData.paired) modelData.connect();
                                    else modelData.pair();
                                }
                                onRightClicked: root.openBtDevice(modelData)
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: root.btAdapter && root.btOn
                            text: root.btList.length === 0 ? "No devices. Tap the scan button to search." : ""
                            color: root.cDim
                            font.pixelSize: 11
                        }

                        Item { Layout.fillHeight: true }
                    }

                    // ---------------- BLUETOOTH DEVICE OPTIONS ----------------
                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10
                        visible: root.controlSub === "btdev"

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            RoundButton { icon: "back"; onClicked: root.openSub("bt") }
                            ColumnLayout {
                                spacing: 0
                                Text {
                                    text: root.btSel ? (root.btSel.name || root.btSel.deviceName || "Device") : "Device"
                                    color: root.cFg
                                    font.family: root.fontFamily
                                    font.pixelSize: 15
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                                Text {
                                    text: root.btSel ? root.btSel.address : ""
                                    color: root.cDim
                                    font.pixelSize: 11
                                    elide: Text.ElideMiddle
                                }
                            }
                            Item { Layout.fillWidth: true }
                            RoundButton {
                                icon: "scan"
                                on: root.btAdapter ? root.btAdapter.discovering : false
                                onClicked: if (root.btAdapter) root.btAdapter.discovering = !root.btAdapter.discovering
                            }
                        }

                        ListView {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 220
                            clip: true
                            spacing: 2
                            interactive: false
                            boundsBehavior: Flickable.StopAtBounds

                            model: [
                                { i: "bluetooth", t: root.btSel && root.btSel.connected ? "Disconnect" : "Connect", s: root.btSel ? (root.btSel.paired ? "Paired" : "Needs pairing first") : "" },
                                { i: "grid", t: root.btSel && root.btSel.trusted ? "Auto-connect: On" : "Auto-connect: Off", s: "Trusted devices reconnect automatically" },
                                { i: "refresh", t: "Forget device", s: "" },
                                { i: "power", t: root.btSel && root.btSel.blocked ? "Unblock device" : "Block device", s: "Block incoming connections" }
                            ]

                            delegate: MenuRow {
                                required property var modelData
                                width: ListView.view.width
                                icon: modelData.i
                                title: modelData.t
                                sub: modelData.s
                                checked: modelData.i === "grid" && root.btSel && root.btSel.trusted
                                onClicked: {
                                    if (!root.btSel) return;
                                    const d = root.btSel;
                                    if (modelData.i === "bluetooth") {
                                        if (d.connected) d.disconnect();
                                        else if (d.paired) d.connect();
                                        else d.pair();
                                    } else if (modelData.i === "grid") {
                                        d.trusted = !d.trusted;
                                    } else if (modelData.i === "refresh") {
                                        d.forget();
                                        root.btSel = null;
                                        root.openSub("bt");
                                    } else if (modelData.i === "power") {
                                        d.blocked = !d.blocked;
                                    }
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: root.btSel
                            text: root.btSel
                                ? "Battery: " + (root.btSel.battery >= 0 ? Math.round(root.btSel.battery * 100) + "%" : "n/a")
                                  + "   State: " + (root.btSel.connected ? "connected" : (root.btSel.paired ? "paired" : "available"))
                                : ""
                            color: root.cDim
                            font.pixelSize: 11
                        }

                        Item { Layout.fillHeight: true }
                    }

                    // ---------------- NIGHT LIGHT MENU ----------------
                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10
                        visible: root.controlSub === "night"

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            RoundButton { icon: "back"; onClicked: root.controlSub = "" }
                            Text {
                                text: "Night light"
                                color: root.cFg
                                font.family: root.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                            PillSwitch {
                                checked: root.nightOn
                                onToggled: root.setNight(!root.nightOn)
                            }
                        }

                        ListView {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 220
                            clip: true
                            spacing: 2
                            interactive: false
                            model: [
                                { k: 5500, n: "Mild" },
                                { k: 4500, n: "Warm" },
                                { k: 4000, n: "Warmer" },
                                { k: 3300, n: "Very warm" },
                                { k: 2500, n: "Candlelight" }
                            ]

                            delegate: MenuRow {
                                required property var modelData
                                width: ListView.view.width
                                icon: "moon"
                                title: modelData.n
                                sub: modelData.k + " K"
                                checked: root.nightOn && root.nightTemp === modelData.k
                                onClicked: root.setNightTemp(modelData.k)
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }

                    // ---------------- AUDIO OUTPUT MENU ----------------
                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10
                        visible: root.controlSub === "audio"

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            RoundButton { icon: "back"; onClicked: root.controlSub = "" }
                            Text {
                                text: "Sound output"
                                color: root.cFg
                                font.family: root.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                        }

                        ListView {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 220
                            clip: true
                            spacing: 2
                            model: root.sinkList
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: MenuRow {
                                required property var modelData
                                width: ListView.view.width
                                icon: "speaker"
                                title: modelData.description || modelData.nickname || modelData.name
                                checked: Pipewire.defaultAudioSink === modelData
                                onClicked: Pipewire.preferredDefaultAudioSink = modelData
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }
                }

                // =========================================================
                // WALLPAPER PICKER
                // =========================================================
                Item {
                    id: wallpaperView
                    anchors.fill: parent
                    anchors.margins: 18
                    opacity: island.view === "wallpaper" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "wallpaper" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        SequentialAnimation {
                            PauseAnimation { duration: island.view === "wallpaper" ? 35 : 0 }
                            NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }
                    }

                    property int cursor: 0

                    function move(d) {
                        const n = root.wallpapers.length;
                        if (n === 0) return;
                        cursor = Math.max(0, Math.min(n - 1, cursor + d));
                        wpView.positionViewAtIndex(cursor, ListView.Contain);
                    }

                    onVisibleChanged: {
                        if (visible) {
                            cursor = Math.max(0, root.wallpaperIndex);
                            wpView.positionViewAtIndex(cursor, ListView.Contain);
                            keys.forceActiveFocus();
                        }
                    }

                    Item {
                        id: keys
                        focus: true
                        Keys.onEscapePressed: root.mode = ""
                        Keys.onLeftPressed: wallpaperView.move(-1)
                        Keys.onRightPressed: wallpaperView.move(1)
                        Keys.onReturnPressed: root.applyWallpaper(root.wallpapers[wallpaperView.cursor])
                        Keys.onEnterPressed: root.applyWallpaper(root.wallpapers[wallpaperView.cursor])
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: "Wallpapers"
                                color: root.cFg
                                font.family: root.fontFamily
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                Layout.maximumWidth: 380
                                text: root.wallpapers.length > 0
                                    ? (wallpaperView.cursor + 1) + " / " + root.wallpapers.length : ""
                                color: root.cDim
                                elide: Text.ElideRight
                                font.family: root.fontFamily
                                font.pixelSize: 12
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.wallpapers.length === 0
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            wrapMode: Text.Wrap
                            text: "No images found in " + root.wallpaperDir
                            color: root.cDim
                            font.family: root.fontFamily
                            font.pixelSize: 13
                        }

                        ListView {
                            id: wpView
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: root.wallpapers.length > 0
                            orientation: ListView.Horizontal
                            spacing: 12
                            clip: true
                            model: root.wallpapers
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: Item {
                                id: thumb
                                required property var modelData
                                required property int index
                                width: 160
                                height: wpView.height

                                ClippingRectangle {
                                    id: thumbBox
                                    width: parent.width
                                    height: 90
                                    radius: 14
                                    color: root.cTrack

                                    Image {
                                        anchors.fill: parent
                                        source: root.fileUrl(thumb.modelData)
                                        sourceSize.width: 320
                                        sourceSize.height: 180
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                    }
                                }

                                Rectangle {
                                    anchors.fill: thumbBox
                                    radius: 14
                                    color: "transparent"
                                    border.width: thumb.index === wallpaperView.cursor ? 2 : 0
                                    border.color: root.cFg
                                }

                                Rectangle {
                                    visible: thumb.index === root.wallpaperIndex
                                    width: 10
                                    height: 10
                                    radius: 5
                                    color: root.cFg
                                    anchors.top: thumbBox.top
                                    anchors.right: thumbBox.right
                                    anchors.margins: 8
                                }

                                Text {
                                    anchors.top: thumbBox.bottom
                                    anchors.topMargin: 6
                                    width: parent.width
                                    text: thumb.modelData.split("/").pop()
                                    color: thumb.index === wallpaperView.cursor ? root.cFg : root.cDim
                                    elide: Text.ElideMiddle
                                    font.family: root.fontFamily
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        wallpaperView.cursor = thumb.index;
                                        root.applyWallpaper(thumb.modelData);
                                    }
                                }
                            }
                        }
                    }
                }

                // =========================================================
                // CLIPBOARD HISTORY (Win + Shift + V)
                // =========================================================
                Item {
                    id: clipboardView
                    anchors.fill: parent
                    anchors.margins: 18
                    opacity: island.view === "clipboard" ? 1 : 0
                    visible: opacity > 0.01
                    scale: island.view === "clipboard" ? 1 : 0.97
                    transformOrigin: Item.Center
                    Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            RoundButton { icon: "close"; onClicked: root.mode = "" }
                            Text {
                                text: "Clipboard history"
                                color: root.cFg
                                font.family: root.fontFamily
                                font.pixelSize: 17
                                font.weight: Font.DemiBold
                            }
                            Item { Layout.fillWidth: true }
                            Text {
                                text: String(root.clipboardItems.length)
                                color: root.cDim
                                font.pixelSize: 12
                            }
                            RoundButton { icon: "refresh"; onClicked: root.refreshClipboardHistory() }
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.clipboardStatus
                            color: root.cDim
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }

                        ListView {
                            id: clipboardHistoryList
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 6
                            model: root.clipboardItems
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: Rectangle {
                                required property var modelData
                                width: clipboardHistoryList.width
                                height: modelData.isImage ? 96 : 54
                                radius: 13
                                color: clipboardRowMouse.containsMouse ? root.cTrack : root.cCard
                                border.width: 1
                                border.color: root.cChip

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 12
                                    spacing: 11

                                    Item {
                                        Layout.preferredWidth: modelData.isImage ? 72 : 22
                                        Layout.preferredHeight: modelData.isImage ? 72 : 22
                                        Layout.alignment: Qt.AlignVCenter

                                        Image {
                                            id: clipboardImagePreview
                                            anchors.fill: parent
                                            visible: modelData.isImage
                                            source: modelData.imageUrl || ""
                                            sourceSize.width: 132
                                            sourceSize.height: 132
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            cache: true
                                            smooth: true
                                        }
                                        Rectangle {
                                            anchors.fill: parent
                                            visible: modelData.isImage
                                            color: "transparent"
                                            radius: 9
                                            border.width: 1
                                            border.color: root.cChip
                                        }
                                        Icon {
                                            anchors.centerIn: parent
                                            visible: !modelData.isImage || clipboardImagePreview.status !== Image.Ready
                                            name: modelData.isImage ? "image" : "clipboard"
                                            size: 19
                                            color: root.cDim
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 3
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.isImage ? "Image" : modelData.preview
                                            color: root.cFg
                                            font.pixelSize: 12
                                            font.weight: modelData.isImage ? Font.DemiBold : Font.Normal
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            visible: modelData.isImage
                                            text: modelData.preview
                                            color: root.cDim
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                        }
                                    }
                                    Icon { name: "check"; size: 14; color: root.cDim }
                                }

                                MouseArea {
                                    id: clipboardRowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.copyClipboardItem(modelData.id)
                                }
                            }
                        }
                    }
                }

                // =========================================================
                // SETTINGS PANEL (Win + Shift + I) — every switch in one place
                // =========================================================
                Item {
                    id: settingsView
                    anchors.fill: parent
                    anchors.margins: 18
                    opacity: island.view === "settings" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "settings" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        SequentialAnimation {
                            PauseAnimation { duration: island.view === "settings" ? 35 : 0 }
                            NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }
                    }

                    Flickable {
                        id: settingsScroll
                        anchors.fill: parent
                        contentHeight: settingsCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: settingsCol
                            width: settingsScroll.width
                            spacing: 8

                            // ----- header -----
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                RoundButton { icon: "back"; onClicked: root.mode = "" }
                                Text {
                                    text: "Settings"
                                    color: root.cFg
                                    font.family: root.fontFamily
                                    font.pixelSize: 17
                                    font.weight: Font.DemiBold
                                }
                                Item { Layout.fillWidth: true }
                            }

                            Text { text: "Pill style"; color: root.cDim; font.pixelSize: 12; font.weight: Font.DemiBold; Layout.topMargin: 4 }
                            Row {
                                spacing: 6
                                Repeater {
                                    model: [{ s: "pill", n: "Pill" }, { s: "notch", n: "Notch" }]
                                    Rectangle {
                                        required property var modelData
                                        width: pillStLbl.implicitWidth + 22
                                        height: 28
                                        radius: 14
                                        color: root.pillStyle === modelData.s ? root.cFg : root.cChip
                                        Text {
                                            id: pillStLbl
                                            anchors.centerIn: parent
                                            text: modelData.n
                                            color: root.pillStyle === modelData.s ? "#000000" : root.cFg
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                        }
                                        MouseArea { anchors.fill: parent; onClicked: root.pillStyle = modelData.s }
                                    }
                                }
                            }

                            Text {
                                text: root.hoverRevealPillWidgets
                                    ? "Right-click the clock to turn off hover-only widgets"
                                    : "Right-click the clock to enable hover-only widgets"
                                color: root.cDim
                                font.pixelSize: 11
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                            }

                            Text { text: "Pill widgets"; color: root.cDim; font.pixelSize: 12; font.weight: Font.DemiBold; Layout.topMargin: 4 }
                            Repeater {
                                model: root.allPillWidgets
                                SettingsRow {
                                    required property string modelData
                                    Layout.fillWidth: true
                                    title: root.pwDef(modelData).label
                                    sub: root.pillWidgets.indexOf(modelData) >= 0 ? "On the pill" : "Not on the pill"
                                    showSwitch: true
                                    checkState: root.pillWidgets.indexOf(modelData) >= 0
                                    showLR: checkState
                                    lrLabel: root.pwSide(modelData) === "right" ? "Right" : "Left"
                                    showArrows: checkState && root.pillWidgets.length > 1
                                    onToggledS: root.pwAddRemove(modelData)
                                    onFlipLR: root.pwToggleSide(modelData)
                                    onMoveBack: root.movePillWidget(root.pillWidgets.indexOf(modelData), -1)
                                    onMoveFwd: root.movePillWidget(root.pillWidgets.indexOf(modelData), 1)
                                }
                            }

                            Text { text: "Lock screen"; color: root.cDim; font.pixelSize: 12; font.weight: Font.DemiBold; Layout.topMargin: 4 }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "Show date below clock"
                                sub: root.lockShowDate ? "Date is visible on the lock screen" : "Only the clock is shown"
                                showSwitch: true
                                checkState: root.lockShowDate
                                onToggledS: root.lockShowDate = !root.lockShowDate
                            }

                            Text { text: "Notifications"; color: root.cDim; font.pixelSize: 12; font.weight: Font.DemiBold; Layout.topMargin: 4 }
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 48
                                spacing: 8

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 0
                                    Text {
                                        text: "Popup duration"
                                        color: root.cFg
                                        font.pixelSize: 13
                                        font.weight: Font.Medium
                                    }
                                    Text {
                                        text: "How long notifications stay visible (1–15 seconds)"
                                        color: root.cDim
                                        font.pixelSize: 11
                                    }
                                }

                                Row {
                                    spacing: 6
                                    Rectangle {
                                        width: 28; height: 28; radius: 14
                                        color: root.notificationDuration > 1 ? root.cChip : "#151515"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "−"
                                            color: root.notificationDuration > 1 ? root.cFg : root.cDim
                                            font.pixelSize: 17
                                            font.weight: Font.Medium
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: root.notificationDuration > 1
                                            onClicked: root.notificationDuration = Math.max(1, root.notificationDuration - 1)
                                        }
                                    }
                                    Rectangle {
                                        width: 44; height: 28; radius: 14
                                        color: root.cChip
                                        Text {
                                            anchors.centerIn: parent
                                            text: root.notificationDuration + "s"
                                            color: root.cFg
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                        }
                                    }
                                    Rectangle {
                                        width: 28; height: 28; radius: 14
                                        color: root.notificationDuration < 15 ? root.cChip : "#151515"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "+"
                                            color: root.notificationDuration < 15 ? root.cFg : root.cDim
                                            font.pixelSize: 17
                                            font.weight: Font.Medium
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: root.notificationDuration < 15
                                            onClicked: root.notificationDuration = Math.min(15, root.notificationDuration + 1)
                                        }
                                    }
                                }
                            }

                            Text { text: "Toggles"; color: root.cDim; font.pixelSize: 12; font.weight: Font.DemiBold; Layout.topMargin: 4 }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "Reserve space above windows"
                                sub: reserveSpace ? "Top edge is kept free" : "Windows go under the island"
                                showSwitch: true
                                checkState: root.reserveSpace
                                onToggledS: root.reserveSpace = !root.reserveSpace
                            }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "Notifications in the top-right corner"
                                sub: notifCorner ? "Corner cards" : "Shown on the pill"
                                showSwitch: true
                                checkState: root.notifCorner
                                onToggledS: root.notifCorner = !root.notifCorner
                            }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "Do not disturb"
                                sub: dnd ? "Silent — only saved to history" : "Toasts are shown"
                                showSwitch: true
                                checkState: root.dnd
                                onToggledS: root.dnd = !root.dnd
                            }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "Night light"
                                sub: nightOn ? nightTemp + " K" : "Off"
                                showSwitch: true
                                checkState: root.nightOn
                                onToggledS: root.setNight(!root.nightOn)
                            }
                            Row {
                                spacing: 6
                                Repeater {
                                    model: [5500, 4500, 4000, 3300, 2500]
                                    Rectangle {
                                        required property int modelData
                                        width: nightLbl.implicitWidth + 20
                                        height: 26
                                        radius: 13
                                        color: root.nightOn && root.nightTemp === modelData ? root.cFg : root.cChip
                                        Text {
                                            id: nightLbl
                                            anchors.centerIn: parent
                                            text: modelData + " K"
                                            color: root.nightOn && root.nightTemp === modelData ? "#000000" : root.cFg
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                        }
                                        MouseArea { anchors.fill: parent; onClicked: root.setNightTemp(modelData) }
                                    }
                                }
                            }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "Caffeine (block idle)"
                                sub: caffeineOn ? "hypridle is paused" : "hypridle is running"
                                showSwitch: true
                                checkState: root.caffeineOn
                                onToggledS: root.setCaffeine(!root.caffeineOn)
                            }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "RAM display style"
                                sub: ramDisp === "pct" ? "Percent" : (ramDisp === "gb" ? "Gigabytes" : "Both")
                                showLR: true
                                lrLabel: "Change"
                                onFlipLR: root.ramDisp = ramDisp === "pct" ? "gb" : (ramDisp === "gb" ? "both" : "pct")
                            }

                            Text { text: "Screenshots"; color: root.cDim; font.pixelSize: 12; font.weight: Font.DemiBold; Layout.topMargin: 4 }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "Select an area"
                                sub: "PrintScreen / Win + Shift + S — select an area and save it"
                                showLR: true
                                lrLabel: "Take"
                                onFlipLR: root.shoot("area")
                            }
                            SettingsRow {
                                Layout.fillWidth: true
                                title: "Full screen (manual)"
                                sub: "Capture the entire display from this button"
                                showLR: true
                                lrLabel: "Take"
                                onFlipLR: root.shoot("full")
                            }

                            Text { text: "Shortcuts"; color: root.cDim; font.pixelSize: 12; font.weight: Font.DemiBold; Layout.topMargin: 4 }
                            Text {
                                Layout.fillWidth: true
                                color: root.cDim
                                font.pixelSize: 11
                                text: "Super+S launcher · Super+D media · Super+A control center · Super+W wallpapers\n"
                                    + "Super+N notifications · Super+P power · Super+I island · Super+Shift+I settings\n"
                                    + "Super+Shift+V clipboard · Print / Super+Shift+S area screenshot"
                            }

                            Item { Layout.fillHeight: true }
                        }
                    }
                }

                // =========================================================
                // POWER MENU
                // =========================================================
                Item {
                    id: powerView
                    anchors.fill: parent
                    anchors.margins: 18
                    opacity: island.view === "power" ? 1 : 0
                    visible: opacity > 0.01
                    // settle-in swell on open
                    scale: island.view === "power" ? 1 : 0.95
                    transformOrigin: Item.Center
                    Behavior on scale {
                        NumberAnimation { duration: 155; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        SequentialAnimation {
                            PauseAnimation { duration: island.view === "power" ? 35 : 0 }
                            NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        spacing: 10

                        Repeater {
                            model: [
                                { k: "lock", n: "Lock" },
                                { k: "logout", n: "Log out" },
                                { k: "reboot", n: "Reboot" },
                                { k: "shutdown", n: "Shut down" }
                            ]

                            Rectangle {
                                id: pbtn
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 20
                                color: pma.containsMouse ? root.cTrack : root.cChip

                                Text {
                                    anchors.centerIn: parent
                                    text: pbtn.modelData.n
                                    color: root.cFg
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: pma
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: root.runPower(pbtn.modelData.k)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // =====================================================================
    // NOTIFICATIONS IN THE TOP-RIGHT CORNER (when the toggle is on)
    // =====================================================================
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: cwin
            required property var modelData
            screen: modelData

            readonly property bool onFocused: Hyprland.focusedMonitor
                ? Hyprland.focusedMonitor.name === modelData.name
                : modelData === Quickshell.screens[0]

            // Don't draw over fullscreen windows; menus stay available.
            readonly property bool fsHere: root.fullscreenMonitors.indexOf(modelData.name) >= 0

            visible: root.notifCorner && root.toasts.length > 0 && onFocused && !fsHere

            anchors.top: true
            anchors.right: true
            margins.top: root.pillStyle === "notch" ? 0 : 52
            margins.right: root.pillStyle === "notch" ? 0 : 12
            implicitWidth: 380
            implicitHeight: Math.max(1, cards.implicitHeight)
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            WlrLayershell.namespace: "island-notifications"
            WlrLayershell.layer: WlrLayer.Overlay

            Column {
                id: cards
                width: 380
                spacing: 6

                Repeater {
                    model: root.toasts

                    Rectangle {
                        id: card
                        required property var modelData
                        readonly property var notif: modelData.n
                        readonly property string iconSrc: root.notifIcon(notif)

                        width: 380
                        height: Math.max(64, cardText.implicitHeight + 24)
                        radius: 18
                        color: root.cBg
                        border.width: 1
                        border.color: root.cChip
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            shadowEnabled: true
                            shadowColor: "#000000"
                            shadowOpacity: 0.32
                            shadowBlur: 0.68
                            shadowHorizontalOffset: 0
                            shadowVerticalOffset: 1
                            blurMax: 22
                        }

                        NumberAnimation on opacity { from: 0; to: 1; duration: 220; easing.type: Easing.OutCubic }

                        RowLayout {
                            z: 1
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 12

                            ClippingRectangle {
                                Layout.preferredWidth: 34
                                Layout.preferredHeight: 34
                                Layout.alignment: Qt.AlignVCenter
                                radius: 10
                                color: root.cChip

                                Image {
                                    id: cIcon
                                    anchors.fill: parent
                                    source: card.iconSrc
                                    fillMode: Image.PreserveAspectFit
                                    sourceSize.width: 96
                                    sourceSize.height: 96
                                    asynchronous: true
                                    visible: status === Image.Ready
                                }
                                Icon {
                                    anchors.centerIn: parent
                                    visible: cIcon.status !== Image.Ready
                                    size: 18
                                    name: "bell"
                                    color: root.cFg
                                }
                            }

                            ColumnLayout {
                                id: cardText
                                Layout.fillWidth: true
                                spacing: 2
                                Text {
                                    Layout.fillWidth: true
                                    text: card.notif ? card.notif.appName : ""
                                    visible: text.length > 0
                                    color: root.cDim
                                    elide: Text.ElideRight
                                    font.family: root.fontFamily
                                    font.pixelSize: 11
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: card.notif ? card.notif.summary : ""
                                    color: root.cFg
                                    elide: Text.ElideRight
                                    font.family: root.fontFamily
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: card.notif ? card.notif.body : ""
                                    visible: text.length > 0
                                    color: root.cDim
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 3
                                    elide: Text.ElideRight
                                    font.family: root.fontFamily
                                    font.pixelSize: 12
                                }
                                Row {
                                    id: cardActions
                                    Layout.fillWidth: true
                                    height: visible ? 24 : 0
                                    spacing: 6
                                    visible: card.notif && Array.from(card.notif.actions).length > 0
                                    Repeater {
                                        model: card.notif ? Array.from(card.notif.actions).slice(0, 3) : []
                                        Rectangle {
                                            required property var modelData
                                            width: Math.min(110, cardActLbl.implicitWidth + 16)
                                            height: 24
                                            radius: 12
                                            color: root.cChip
                                            border.width: 1
                                            border.color: root.cTrack
                                            Text {
                                                id: cardActLbl
                                                anchors.centerIn: parent
                                                text: modelData.text || modelData.identifier
                                                color: root.cFg
                                                elide: Text.ElideRight
                                                font.family: root.fontFamily
                                                font.pixelSize: 10
                                                font.weight: Font.DemiBold
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                onClicked: modelData.invoke()
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        MouseArea {
                            z: 3
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            height: Math.max(0, parent.height - (cardActions.visible ? 34 : 0))
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openNotification(card.notif)
                        }
                    }
                }
            }
        }
    }

    // =====================================================================
    // NATIVE QUICKShell LOCK SCREEN
    // WlSessionLock uses Wayland ext-session-lock-v1, so the compositor
    // prevents access to the desktop while locked. Every output receives a
    // lock surface; PAM state is shared above so any surface can authenticate.
    // =====================================================================
    WlSessionLock {
        id: lockSession
        locked: false

        WlSessionLockSurface {
            id: lockSurface
            color: "#000000"

            Item {
                id: lockFace
                anchors.fill: parent

                readonly property bool inputShown: root.lockEntry.length > 0
                    || root.lockBusy || root.lockStatus !== ""

                Image {
                    id: lockWallpaper
                    anchors.fill: parent
                    source: root.currentWallpaper !== "" ? root.fileUrl(root.currentWallpaper) : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    smooth: true
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blur: 0.86
                        blurMax: 64
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    color: "#65000000"
                }

                // A subtle vignette keeps the centered clock readable without
                // turning the wallpaper into a flat opaque background.
                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "#26000000" }
                        GradientStop { position: 0.5; color: "#08000000" }
                        GradientStop { position: 1.0; color: "#40000000" }
                    }
                }

                Column {
                    anchors.centerIn: parent
                    spacing: 14
                    // Give the large clock enough horizontal room on laptop
                    // and desktop outputs, while keeping it responsive on small screens.
                    width: Math.min(parent.width - 48, 1100)

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: Qt.formatDateTime(clock.date, "HH:mm")
                        color: "#ffffff"
                        font.family: "SF Pro Rounded"
                        // Deliberately oversized: roughly twice the previous maximum.
                        // The width-based limit prevents clipping on narrow outputs.
                        font.pixelSize: Math.max(64, Math.min(300, lockFace.height * 0.29, parent.width * 0.29))
                        font.weight: Font.Bold
                        font.letterSpacing: -5.0
                        renderType: Text.QtRendering
                    }

                    Text {
                        width: parent.width
                        height: root.lockShowDate ? implicitHeight : 0
                        visible: root.lockShowDate
                        horizontalAlignment: Text.AlignHCenter
                        text: Qt.formatDateTime(clock.date, "dddd, d MMMM")
                        color: "#e7e7ec"
                        opacity: 0.9
                        font.family: "SF Pro Rounded"
                        font.pixelSize: 22
                        font.weight: Font.DemiBold
                    }
                }

                // The password input is focused while visually hidden. As soon
                // as typing begins, this top-center island fades and expands
                // into the password bar. Password data is never written to disk.
                Rectangle {
                    id: lockPill
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 28
                    width: 380
                    height: 62
                    radius: 31
                    color: "#f0000000"
                    border.width: 1
                    border.color: "#28ffffff"
                    opacity: lockFace.inputShown ? 1 : 0
                    scale: lockFace.inputShown ? 1 : 0.94
                    visible: true
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        shadowEnabled: true
                        shadowColor: "#000000"
                        shadowOpacity: 0.42
                        shadowBlur: 0.8
                        shadowHorizontalOffset: 0
                        shadowVerticalOffset: 0
                        blurMax: 28
                    }
                    Behavior on opacity {
                        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                    }
                    Behavior on scale {
                        NumberAnimation { duration: 220; easing.type: Easing.OutBack }
                    }

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 22
                        anchors.rightMargin: 22
                        spacing: 12

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "lock"
                            color: "#b8b8be"
                            size: 17
                        }

                        TextInput {
                            id: lockPasswordInput
                            width: parent.width - 44
                            height: parent.height
                            verticalAlignment: TextInput.AlignVCenter
                            horizontalAlignment: TextInput.AlignHCenter
                            text: root.lockEntry
                            echoMode: TextInput.Password
                            passwordCharacter: "•"
                            color: "#ffffff"
                            selectionColor: "#668bc5ff"
                            selectedTextColor: "#ffffff"
                            font.family: "SF Pro Rounded"
                            font.pixelSize: 19
                            font.letterSpacing: 3
                            clip: true
                            focus: true
                            enabled: !root.lockBusy
                            selectByMouse: false
                            cursorVisible: root.lockEntry.length > 0 && !root.lockBusy
                            onTextChanged: {
                                if (text !== root.lockEntry) root.lockEntry = text;
                            }
                            onAccepted: root.submitLockPassword()
                            Keys.onEscapePressed: event => {
                                root.lockEntry = "";
                                root.lockStatus = "";
                                event.accepted = true;
                            }
                            Component.onCompleted: forceActiveFocus()
                        }
                    }
                }

                // Session-lock surfaces can be recreated after output changes.
                // Reclaim keyboard focus while locked, but never while PAM is
                // processing a submitted password.
                Timer {
                    interval: 250
                    repeat: true
                    running: lockSession.locked && !root.lockBusy
                    onTriggered: {
                        if (!lockPasswordInput.activeFocus)
                            lockPasswordInput.forceActiveFocus();
                    }
                }

                Text {
                    anchors.top: lockPill.bottom
                    anchors.topMargin: 12
                    anchors.horizontalCenter: lockPill.horizontalCenter
                    width: 380
                    horizontalAlignment: Text.AlignHCenter
                    text: root.lockBusy ? "Unlocking…" : root.lockStatus
                    visible: root.lockBusy || root.lockStatus !== ""
                    color: root.lockStatus !== "" ? "#ffb4ab" : "#eeeeee"
                    font.family: "SF Pro Rounded"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                }

            }
        }
    }

    // =====================================================================
    // WALLPAPER (native Quickshell surface on the bottom layer)
    // Sits above the background layer and below every window; fully
    // click-through. Replaces external wallpaper daemons.
    // =====================================================================
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: wwin
            required property var modelData
            screen: modelData

            anchors.top: true
            anchors.bottom: true
            anchors.left: true
            anchors.right: true
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            WlrLayershell.layer: WlrLayer.Bottom
            WlrLayershell.namespace: "island-wallpaper"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            // Click-through: the wallpaper is decoration.
            mask: Region {}

            Image {
                anchors.fill: parent
                source: root.currentWallpaper === "" ? "" : root.fileUrl(root.currentWallpaper)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: true
            }
        }
    }

    // =====================================================================
    // OUTSIDE-CLICK CATCHER
    // While any menu is open, an invisible surface on the top layer grabs
    // clicks anywhere else; the click closes the menus instead of reaching
    // a window. Menus never close on focus changes.
    // =====================================================================
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: catcherWin
            required property var modelData
            screen: modelData

            visible: root.mode !== "" || root.pinned
            anchors.top: true
            anchors.bottom: true
            anchors.left: true
            anchors.right: true
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "island-click-catcher"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            MouseArea {
                anchors.fill: parent
                onPressed: root.closeAllMenus()
            }
        }
    }
}
