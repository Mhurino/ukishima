pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.Pipewire
import Quickshell.Hyprland
import "Singletons"
import "components"
import "surfaces"
import "themes/waybar" as WaybarTheme

/**
 * The pill body. One element carries every state. Width/height driven by `state`
 * (rest, hover/pinned, mixer, calendar) with a no-overshoot easing so surfaces
 * grow out of the pill in place. Surfaces are stacked absolutely and cross-fade.
 *
 * Hover comes from a passive HoverHandler, pin from a passive TapHandler, so
 * neither swallows pointer events from the surfaces stacked above: workspace
 * dots, the clock target, tray icons and the mixer faders get their own clicks
 * and drags.
 */
Item {
    id: pill

    property real s: 1
    property string screenName: ""
    property bool preloadSurfaces: false
    property var barWindow
    property string surface: ""
    readonly property var waybarClock: clock

    // Il timer resta visibile sia durante il conteggio sia in pausa.
    readonly property bool countdownEngaged: Countdown.running || Countdown.paused

    function countdownText(sec) {
        const minutes = Math.floor(sec / 60);
        const seconds = sec % 60;
        return minutes + ":" + (seconds < 10 ? "0" : "") + seconds;
    }

    // Memory Saver: conserva temporaneamente le superfici chiuse,
    // poi scarica i Loader inattivi per liberare risorse.
    property string prevSurface: ""
    readonly property real unloadS:
        (Flags.memorySaver ? Math.max(10, Flags.unloadSec) : 1e12)

    readonly property var unloadIdleMs: ({
        // Superfici più pesanti: scaricamento prioritario.
        wallpaper: unloadS * 1000,
        mixer: unloadS * 1000,

        // Superfici usate spesso: finestra più lunga per riaprirle.
        clipboard: unloadS * 2 * 1000,
        media: unloadS * 2 * 1000,
        recorder: unloadS * 2 * 1000,
        calendar: unloadS * 2 * 1000,

        // Impostazioni e altre superfici.
        default: unloadS * 1000
    })

    readonly property int unloadKeepMax: 4
    // Solo superfici statiche, senza delegate o processi interni.
    // Le superfici complesse restano in cache per evitare crash Qt Quick.
    readonly property var unloadSafeSurfaces: ({
        battery: true,
        appearance: true,
        display: true,
        surfacestyles: true,
        dock: true,
        interface: true,
        rightclick: true
    })
    property var closedAt: ({})

    onSurfaceChanged: {
        if (pill.prevSurface.length > 0
                && pill.prevSurface !== pill.surface) {
            pill.scheduleUnload(pill.prevSurface);
        }
        pill.prevSurface = pill.surface;
        if (pill.waybar && pill.surface.length > 0) {
            if (!pill.waybarAnchorPending) {
                pill.waybarPopupAnchor = null;
                pill.waybarPopupAlign = "center";
            }
            const ld = pill.loaders[pill.surface] ? pill.loaders[pill.surface]() : null;
            pill.surfaceItem(ld);
            pill.hoverLatch = false;
            pill.expandLatch = false;
        }
        pill.waybarAnchorPending = false;
        if (pill.surface.length > 0)
            pill.waybarPopupName = pill.surface;
    }
    property bool monFullscreen: false

    property bool hovered: false
    /**
     * True while a reveal interaction is in flight: the pointer touched the
     * reveal strip and is still over it or the collapsed pill it pulled in.
     * The strip sits in the input mask even when the pill is hidden, so this
     * persists across the strip -> pill transition until the pointer leaves,
     * keeping the mask covering both and the pill collapsed until it is
     * clicked.
     */
    property bool revealSession: false
    property bool pinned: false
    property bool forcePinned: false

    readonly property bool held: pinned || forcePinned
    readonly property bool mixerOpen: surface === "mixer"
    readonly property bool calendarOpen: surface === "calendar"
    property bool calendarSidePanelLatch: false
    readonly property real calendarCollapsedWidth: ldCalendar.item
        ? (ldCalendar.item.gridW + 36 * s) : 318 * s
    readonly property bool calendarSidePanelExpanded: calendarOpen && !waybar && calendarSidePanelLatch
    onCalendarOpenChanged: if (!calendarOpen) calendarSidePanelLatch = false
    onWidthChanged: if (calendarSidePanelLatch && ldCalendar.item
        && ldCalendar.item.editorShown !== true && width <= calendarCollapsedWidth + 1 * s)
            calendarSidePanelLatch = false

    Connections {
        target: ldCalendar.item
        function onEditorShownChanged() {
            if (ldCalendar.item && ldCalendar.item.editorShown === true)
                pill.calendarSidePanelLatch = true;
        }
    }
    // Keep calendar reminders alive even when the Calendar surface is closed.
    readonly property int calendarEventsAlive: Events.events.length
    readonly property bool weatherOpen: surface === "weather"
    readonly property bool launcherOpen: surface === "launcher"
    readonly property bool clipboardOpen: surface === "clipboard"
    readonly property bool scratchOpen: surface === "scratch"
    readonly property bool wallpaperOpen: surface === "wallpaper"
    readonly property bool powerOpen: surface === "power"
    readonly property bool mediaOpen: surface === "media"
    readonly property bool timerOpen: surface === "timer"
    readonly property bool beatsOpen: surface === "beats"
    readonly property bool linkOpen: surface === "link"
    readonly property bool wifiOpen: surface === "wifi"
    readonly property bool btOpen: surface === "bt"
    readonly property bool batteryOpen: surface === "battery"
    readonly property bool recorderOpen: surface === "recorder"
    readonly property bool sysmonOpen: surface === "sysmon"
    readonly property bool appearanceOpen: surface === "appearance"
    readonly property bool displayOpen: surface === "display"
    readonly property bool themeOpen: surface === "theme"
    readonly property bool interfaceOpen: surface === "interface"
    readonly property bool rightclickOpen: surface === "rightclick"
    readonly property bool surfacestylesOpen: surface === "surfacestyles"
    readonly property bool fontpickerOpen: surface === "fontpicker"
    readonly property bool wallpaperSettingsOpen: surface === "wallpapersettings"
    readonly property bool profileOpen: surface === "profile"
    readonly property bool calendarSettingsOpen: surface === "calendarsettings"
    readonly property bool dockOpen: surface === "dock"
    readonly property bool modulesOpen: surface === "modules"
    readonly property bool settingsLike:
        appearanceOpen || displayOpen || themeOpen || interfaceOpen
        || rightclickOpen || surfacestylesOpen
        || fontpickerOpen || wallpaperSettingsOpen || profileOpen || calendarSettingsOpen
        || dockOpen || modulesOpen
    readonly property bool hasMedia: Players.list.length > 0

    readonly property var netDevices: (typeof Networking !== "undefined" && Networking && Networking.devices) ? Networking.devices.values : []
    readonly property var wifiDev: netDevices.find(function(d) { return d && d.type === DeviceType.Wifi }) || null
    readonly property bool wifiOn: (typeof Networking !== "undefined" && Networking) ? Networking.wifiEnabled : false
    readonly property var wifiNets: (wifiDev && wifiDev.networks) ? wifiDev.networks.values : []
    readonly property var wifiActive: wifiNets.find(function(n) { return n && n.connected }) || null
    readonly property real wifiLevel: (wifiActive && wifiActive.signalStrength) || 0

    // Segnala quando il Wi-Fi e' collegato ma Internet non e' disponibile.
    // Unknown e controlli disabilitati non generano falsi allarmi.
    readonly property bool wifiInternetUnavailable: {
        if (!wifiOn || wifiActive === null
                || typeof Networking === "undefined" || !Networking
                || !Networking.canCheckConnectivity
                || !Networking.connectivityCheckEnabled) {
            return false;
        }

        const state = Networking.connectivity;
        return state === NetworkConnectivity.None
            || state === NetworkConnectivity.Limited
            || state === NetworkConnectivity.Portal;
    }

    readonly property color wifiSignalColor:
        wifiInternetUnavailable ? Theme.vermLit : Theme.iconDim
    readonly property var btAdapter: (typeof Bluetooth !== "undefined" && Bluetooth) ? Bluetooth.defaultAdapter : null
    readonly property bool btOn: btAdapter ? btAdapter.enabled === true : false

    readonly property var audioSink: {
        try {
            return Pipewire.defaultAudioSink;
        } catch (e) {
            return null;
        }
    }

    readonly property var btDevices:
        (typeof Bluetooth !== "undefined" && Bluetooth && Bluetooth.devices)
        ? Bluetooth.devices.values : []

    readonly property bool headphonesConnected: {
        for (var i = 0; i < btDevices.length; i++) {
            var d = btDevices[i];
            if (!d || !d.connected)
                continue;

            var icon = String(d.icon || "").toLowerCase();
            var name = String(d.deviceName || d.name || "").toLowerCase();

            if (icon === "audio-headset"
                || icon === "audio-headphones"
                || icon === "audio-headset-mic"
                || name.indexOf("earbud") >= 0
                || name.indexOf("buds") >= 0
                || name.indexOf("headphone") >= 0
                || name.indexOf("headset") >= 0
                || name.indexOf("zen hybrid") >= 0) {
                return true;
            }
        }
        return false;
    }
    readonly property bool surfaceOpen: surface.length > 0
    property bool hoverLatch: false
    property bool expandLatch: false
    property bool clipboardToastActive: false

    /**
     * False for the first seconds after the shell maps. Hyprland hands pointer
     * focus to a freshly mapped layer surface at the cursor's position, which
     * the window-level HoverHandler reads as a pill hover and latches the pill
     * open (issue #20). Latching only after boot settles filters that spurious
     * enter; a real hover during the window just expands late, harmlessly.
     */
    property bool bootSettled: false

    Timer {
        interval: 3000
        running: true
        onTriggered: pill.bootSettled = true
    }

    // Clipboard feedback is a small in-bar toast, not a desktop notification.
    Timer {
        id: clipboardToastTimer
        interval: 1900
        repeat: false
        onTriggered: pill.clipboardToastActive = false
    }

    Connections {
        target: Cliphist
        function onClipboardChanged() {
            if (pill.monFocused && (Flags.mainDisplay === "custom" || Flags.mainDisplay === "minimal" || Flags.mainDisplay === "classic" || Flags.mainDisplay === "system" || Flags.mainDisplay === "strip")) {
                pill.clipboardToastActive = true;
                clipboardToastTimer.restart();
            }
        }
    }

    readonly property bool expanded: surfaceOpen || held || hoverLatch || expandLatch
    /**
     * True when this pill sits on the monitor Hyprland currently has focused.
     * Only used to drop the cursor latch on focus loss: `hidden` itself is
     * central and does not key off monitor focus, so transient (OSD/toast)
     * appearances retract on their own even on the focused monitor.
     */
    readonly property bool stripBar: Flags.mainDisplay === "strip"

    readonly property bool waybar: Flags.mainDisplay === "waybar"
    readonly property string waybarStyle: Flags.styleWaybar || "islands"
    readonly property bool waybarRail: waybarStyle === "rail"
    readonly property bool waybarIslands: waybarStyle === "islands"
    readonly property bool waybarCapsule: waybarStyle === "capsule"
    readonly property bool waybarBare: waybarStyle === "minimal"
    readonly property real waybarCapsuleH: 34 * s
    readonly property real waybarCapsuleTop: (restH - waybarCapsuleH) / 2
    readonly property real waybarCapsuleMinShare: 0.62
    readonly property bool waybarDrawer: waybar && mode === "hover"

    property var waybarPopupAnchor: null
    property string waybarPopupAlign: "right"
    property bool waybarAnchorPending: false
    property string waybarPopupName: ""

    // Waybar panels are deliberately opaque: no Glass/pillOpacity alpha.
    readonly property color waybarPanel: Theme.tileBg
    readonly property color waybarChipBg: Qt.darker(Theme.tileBg, 1.12)
    readonly property real barWidth: Math.max(restW, barWindow ? barWindow.width : 0)

    readonly property var waybarPopupSize: (waybar && waybarPopupName && surfaces[waybarPopupName]
            && surfaceLoaderActive(waybarPopupName))
        ? surfaces[waybarPopupName].size()
        : Qt.size(0, 0)
    readonly property real waybarPopupW: Math.min(waybarPopupSize.width, barWidth - 16 * s)
    readonly property real waybarPopupH: waybarPopupSize.height
    readonly property real waybarPopupY: {
        if (waybar && waybarCapsule && !waybarPopupAnchor)
            return waybarTheme.capsuleItem.mapToItem(pill, 0, waybarTheme.capsuleItem.height).y + 6 * s;
        return restH + 8 * s;
    }
    readonly property real waybarPopupX: {
        if (!waybar || !waybarPopupName)
            return 0;
        const w = waybarPopupW;
        let x = pill.width - w - 10 * s;
        const a = pill.waybarPopupAnchor;
        if (a) {
            void a.x;
            void a.width;
            const p = a.mapToItem(pill, 0, 0);
            if (pill.waybarPopupAlign === "center")
                x = p.x + (a.width - w) / 2;
            else if (pill.waybarPopupAlign === "left")
                x = p.x;
            else
                x = p.x + a.width - w;
        } else if (pill.settingsLike) {
            x = pill.waybarCapsule
                ? waybarTheme.capsuleItem.mapToItem(pill, waybarTheme.capsuleItem.width, 0).x - w
                : pill.width - w - 10 * s;
        } else if (pill.waybarCapsule && pill.waybarPopupAlign !== "center") {
            x = waybarTheme.capsuleItem.mapToItem(pill, waybarTheme.capsuleItem.width, 0).x - w;
        } else if (pill.waybarPopupAlign === "center") {
            x = (pill.width - w) / 2;
        }
        return Math.max(8 * s, Math.min(x, pill.width - w - 8 * s));
    }

    readonly property bool monFocused: {
        const m = Hyprland.focusedMonitor;
        return m ? m.name === pill.screenName : false;
    }

    /**
     * Auto-hide mode retracts as soon as this monitor loses focus, even if the
     * cursor is still over the strip or pill: a click only expands the pill
     * temporarily, so focus loss (or cursor exit, via graceTimer) is what
     * releases the latch. Outside auto-hide the pill's pin still holds.
     */
    onMonFocusedChanged: if (!monFocused && (Flags.autoHide || waybarDrawer)) {
        revealSession = false;
        hoverLatch = false;
        expandLatch = false;
    }

    /**
     * True when a transient overlay owns the pill: an OSD flash (workspace,
     * volume, track, brightness, battery, record), a notification toast, or a
     * quick-record overlay. These pop the pill open without the cursor ever
     * getting involved, so the pill must let them finish and then retract on
     * its own — transients hold the pill up, but they leave no latch behind.
     */
    readonly property bool transientLive: toastActive || quickChoosing || quickCounting

    /**
     * True when the pill should retract off the top edge: auto-hide is on and
     * nothing is holding the pill open — no reveal session under the cursor, no
     * expansion (pin, latch or open surface), no in-flight file drop, no game
     * bar, and no live transient overlay. This is the single central gate for
     * auto-hide: it deliberately does not key off monitor focus, so any
     * cursor-less appearance (a workspace switch, an OSD flash, a toast, a
     * quick-record overlay) retracts by itself once it is done. The reveal
     * strip above it still catches the pointer, so a hidden pill slides back in
     * on reach. Deliberately ignores raw `hovered`: the reveal session flag
     * (with its 350ms grace) is what keeps the pill up while the cursor is near
     * it, so a cursor sitting on the strip's edge cannot bounce it.
     */
    readonly property bool hidden: (monFullscreen && !osdActive && !clipboardToastActive)
        || (Flags.autoHide && !waybar && !revealSession && !expanded && !dragActive
        && !transientLive && !clipboardToastActive && mode !== "game")

    /**
     * The special workspace shown on this pill's monitor, surfaced as a plain word
     * in place of the clock so it is obvious you are looking at the minimized stash
     * or the private space rather than your real desktop. Empty in the normal case.
     */
    readonly property string specialView: {
        var ms = Hyprland.monitors.values;
        for (var i = 0; i < ms.length; i++) {
            if (ms[i] && ms[i].name === pill.screenName) {
                var o = ms[i].lastIpcObject;
                var sw = (o && o.specialWorkspace) ? o.specialWorkspace.name : "";
                if (sw && sw.indexOf("special:") === 0) {
                    var id = sw.slice("special:".length);
                    var sl = Spaces.list;
                    for (var j = 0; j < sl.length; j++)
                        if (sl[j] && sl[j].id === id)
                            return sl[j].name;
                    if (id === "minimized") return "Minimized";
                    if (id === "private") return "Private";
                    if (id === "stash") return "Stash";
                    return id.charAt(0).toUpperCase() + id.slice(1);
                }
                return "";
            }
        }
        return "";
    }
    readonly property bool toastActive: Notifs.popups.length > 0
    readonly property bool osdActive: osd.flashing

    onOsdActiveChanged: {
        if (osdActive && toastActive && !Notifs.toastCritical)
            Notifs.clearPopups();
    }
    /**
     * Quick-record overlays belong only to the focused monitor the keybind
     * targeted, so a single chooser and a single countdown toast appear. The
     * standalone chooser is suppressed while the morphing recorder surface owns the
     * pill; the countdown toast yields to the surface too (the surface shows its
     * own in-bar countdown there).
     */
    readonly property bool quickHere: ScreenRec.quickMon === screenName
    readonly property bool quickChoosing: quickHere && ScreenRec.quickChoosing && !surfaceOpen
    readonly property bool quickCounting: quickHere && ScreenRec.counting && !recorderOpen

    readonly property real restW: 160 * s
    readonly property real restH: 38 * s
    readonly property real hoverPad: 20 * s
    readonly property real hoverW: hoverRow.implicitWidth + 2 * hoverPad
    readonly property real hoverH: 58 * s
    readonly property real mixerH: {
        var streams = ldMixer.item ? ldMixer.item.activeAudioStreams.length : 0;
        var extra = streams > 0
            ? (31 + streams * 29) * s
            : 0;
        return 222 * s + extra;
    }
    readonly property real launcherW: 360 * s
    readonly property real launcherH: 332 * s
    readonly property real clipboardW: 360 * s
    readonly property real clipboardH: 332 * s
    readonly property real scratchW: 556 * s
    readonly property real scratchH: 348 * s
    readonly property real wallpaperW: 720 * s
    readonly property real wallpaperH: 172 * s
    readonly property real powerW: 330 * s
    readonly property real beatsW: 390 * s
    readonly property real beatsH: {
        var it = ldBeats.item;

        if (it && it.page === "manage")
            return 680 * s;

        if (it && it.page === "online")
            return 520 * s;

        if (it && it.page === "local")
            return 520 * s;

        return 244 * s;
    }
    readonly property real powerH: 150 * s
    readonly property bool chaldeaMedia:
        ["matrix", "cassette"].indexOf(Flags.styleMedia) >= 0

    readonly property real mediaW: Flags.styleMedia === "cassette" ? 560 * s : ((chaldeaMedia ? 520 : 500) * s)
    readonly property real mediaH: Flags.styleMedia === "cassette" ? 184 * s : ((chaldeaMedia ? 168 : 148) * s)
    readonly property real batteryW: 316 * s
    readonly property real wifiW: 272 * s
    readonly property real btW: 286 * s
    readonly property real recorderW: 384 * s
    readonly property real sysmonW: 420 * s
    readonly property real appearanceW: 392 * s
    readonly property real profileW: 560 * s
    readonly property real fontpickerW: 360 * s
    readonly property real toastW: 342 * s
    readonly property real quickChooseW: 344 * s
    readonly property real quickChooseH: 76 * s
    readonly property real quickCountW: 150 * s
    readonly property real quickCountH: 64 * s
    readonly property real dragOverW: 300 * s
    readonly property real dragOverH: 126 * s
    readonly property real gameH: 34 * s
    readonly property real gameW: barWindow ? barWindow.width : 1920
    readonly property real restCorner: 18 * s
    readonly property real openCorner: 22 * s

    /**
     * Latch-once lazy load. Every surface sleeps in an inactive Loader until its
     * first open; the size and ame thunks below resolve items through here. The
     * ordering is the trick: flip `active` before any read of the loader, so the
     * calling binding never has the loader registered as a dep when the flip
     * fires mid-evaluation (that read-then-write would be a binding loop). The
     * write is idempotent and the Loader loads synchronously, so a first open
     * reads the real implicitHeight in the same evaluation and the morph target
     * is exact. Nothing ever deactivates a loaded surface.
     */
    function surfaceItem(ld) {
        if (!ld)
            return null;

        ld.active = true;

        // Una riapertura annulla il conto alla rovescia della superficie.
        const name = pill.surfaceName(ld);
        if (name)
            pill.cancelUnload(name);

        return ld.item;
    }


    /**
     * Single source of truth for every morphing surface, keyed by its `surface`
     * string. Each entry owns the surface's target size (a thunk so the geometry
     * it reads registers as a live dep of targetSize) and a thunk resolving the
     * surface item Ame anchors to while it is open (null = Ame falls back to the
     * pill's own hover or wake anchor). `mode`, `targetSize` and `ameSurface` all
     * derive from this, so adding a surface is one entry here plus its Loader —
     * no parallel ternary chains to keep in lockstep.
     */
    readonly property var surfaces: ({
        calendar:  { size: () => { const it = surfaceItem(ldCalendar); return Qt.size((it.implicitWidth > 0 ? it.implicitWidth : 282 * s) + 36 * s, it.implicitHeight + 32 * s); }, ame: () => surfaceItem(ldCalendar) },
        weather:   { size: () => { const it = surfaceItem(ldWeather); return Qt.size((it.implicitWidth > 0 ? it.implicitWidth : 282 * s) + 36 * s, it.implicitHeight + 32 * s); }, ame: () => surfaceItem(ldWeather) },
        launcher:  { size: () => { surfaceItem(ldLauncher); return Qt.size(launcherW, launcherH); }, ame: () => surfaceItem(ldLauncher) },
        clipboard: { size: () => { surfaceItem(ldClip); return Qt.size(clipboardW, clipboardH); }, ame: () => surfaceItem(ldClip) },
        scratch:   { size: () => { surfaceItem(ldScratch); return Qt.size(scratchW, scratchH); }, ame: () => surfaceItem(ldScratch) },
        wallpaper: { size: () => { surfaceItem(ldWall); return Qt.size(wallpaperW, wallpaperH); }, ame: () => null },
        power:     { size: () => { surfaceItem(ldPower); return Qt.size(powerW, powerH); }, ame: () => surfaceItem(ldPower) },
        media:     { size: () => { surfaceItem(ldMedia); return Qt.size(mediaW, mediaH); }, ame: () => surfaceItem(ldMedia) },
        timer:     { size: () => { const it = surfaceItem(ldTimer); return Qt.size((it.implicitWidth > 0 ? it.implicitWidth : 282 * s) + 36 * s, it.implicitHeight + 32 * s); }, ame: () => surfaceItem(ldTimer) },
        beats:     { size: () => Qt.size(beatsW, beatsH), ame: () => surfaceItem(ldBeats) },
        mixer:     { size: () => Qt.size(93 * Math.max(4, surfaceItem(ldMixer).faderCount) * s, mixerH), ame: () => surfaceItem(ldMixer) },
        link:      { size: () => { const it = surfaceItem(ldLink); return Qt.size(it.desiredW, it.implicitHeight + 26 * s); }, ame: () => surfaceItem(ldLink) },
        wifi:      { size: () => Qt.size(wifiW, surfaceItem(ldWifi).implicitHeight + 26 * s), ame: () => surfaceItem(ldWifi) },
        bt:        { size: () => Qt.size(btW, surfaceItem(ldBt).implicitHeight + 26 * s), ame: () => surfaceItem(ldBt) },
        battery:   { size: () => Qt.size(batteryW, surfaceItem(ldBattery).implicitHeight + 26 * s), ame: () => surfaceItem(ldBattery) },
        recorder:  { size: () => Qt.size(recorderW, surfaceItem(ldRecorder).implicitHeight + 33 * s), ame: () => surfaceItem(ldRecorder) },
        sysmon:    { size: () => Qt.size(sysmonW, surfaceItem(ldSysmon).implicitHeight + 33 * s), ame: () => surfaceItem(ldSysmon) },
        appearance: { size: () => Qt.size(appearanceW, surfaceItem(ldAppearance).implicitHeight + 29 * s), ame: () => surfaceItem(ldAppearance) },
        display:    { size: () => Qt.size(appearanceW, surfaceItem(ldDisplay).implicitHeight + 29 * s), ame: () => surfaceItem(ldDisplay) },
        theme:      { size: () => Qt.size(appearanceW, surfaceItem(ldTheme).implicitHeight + 29 * s), ame: () => surfaceItem(ldTheme) },
        interface:  { size: () => Qt.size(appearanceW, surfaceItem(ldInterface).implicitHeight + 29 * s), ame: () => surfaceItem(ldInterface) },
        rightclick: { size: () => Qt.size(appearanceW, surfaceItem(ldRightClick).implicitHeight + 29 * s), ame: () => surfaceItem(ldRightClick) },
        surfacestyles: { size: () => Qt.size(appearanceW, surfaceItem(ldStyles).implicitHeight + 29 * s), ame: () => surfaceItem(ldStyles) },
        dock:       { size: () => Qt.size(appearanceW, surfaceItem(ldDock).implicitHeight + 29 * s), ame: () => surfaceItem(ldDock) },
        modules:    { size: () => Qt.size(appearanceW, surfaceItem(ldModules).implicitHeight + 29 * s), ame: () => surfaceItem(ldModules) },
        fontpicker: { size: () => Qt.size(fontpickerW, surfaceItem(ldFontpicker).implicitHeight + 29 * s), ame: () => surfaceItem(ldFontpicker) },
        wallpapersettings: { size: () => Qt.size(appearanceW, surfaceItem(ldWallpaperSettings).implicitHeight + 29 * s), ame: () => surfaceItem(ldWallpaperSettings) },
        calendarsettings: { size: () => Qt.size(appearanceW, surfaceItem(ldCalendarSettings).implicitHeight + 29 * s), ame: () => surfaceItem(ldCalendarSettings) },
        profile:   { size: () => { const it = surfaceItem(ldProfile); return Qt.size(profileW, it.implicitHeight + 29 * s); }, ame: () => surfaceItem(ldProfile) }
    })

    // Mappa superficie -> Loader. Le funzioni differite evitano di
    // conservare riferimenti anticipati ai Loader nel modello delle superfici.
    readonly property var loaders: ({
        calendar: () => ldCalendar,
        weather: () => ldWeather,
        launcher: () => ldLauncher,
        clipboard: () => ldClip,
        scratch: () => ldScratch,
        wallpaper: () => ldWall,
        power: () => ldPower,
        media: () => ldMedia,
        timer: () => ldTimer,
        beats: () => ldBeats,
        mixer: () => ldMixer,
        link: () => ldLink,
        wifi: () => ldWifi,
        bt: () => ldBt,
        battery: () => ldBattery,
        recorder: () => ldRecorder,
        sysmon: () => ldSysmon,
        appearance: () => ldAppearance,
        display: () => ldDisplay,
        theme: () => ldTheme,
        interface: () => ldInterface,
        rightclick: () => ldRightClick,
        surfacestyles: () => ldStyles,
        dock: () => ldDock,
        modules: () => ldModules,
        fontpicker: () => ldFontpicker,
        wallpapersettings: () => ldWallpaperSettings,
        calendarsettings: () => ldCalendarSettings,
        profile: () => ldProfile
    })

    function surfaceName(ld) {
        const names = Object.keys(pill.loaders);
        for (var i = 0; i < names.length; i++) {
            const name = names[i];
            if (pill.loaders[name]() === ld)
                return name;
        }
        return "";
    }

    function scheduleUnload(name) {
        if (!Flags.memorySaver || !name || name === pill.surface
                || !pill.loaders[name]) {
            return;
        }

        const ld = pill.loaders[name]();
        if (!ld || !ld.active)
            return;

        pill.closedAt[name] = Date.now();
        sweepTimer.start();
    }

    function cancelUnload(name) {
        if (!name)
            return;

        delete pill.closedAt[name];

        if (Object.keys(pill.closedAt).length === 0)
            sweepTimer.stop();
    }

    function idleFor(name) {
        var duration = pill.unloadIdleMs[name];
        if (duration === undefined)
            duration = pill.unloadIdleMs.default;
        return duration;
    }

    function dropClosed(name) {
        // Non scaricare mai la superficie attualmente aperta.
        if (name === pill.surface) {
            delete pill.closedAt[name];
            return false;
        }

        // Le superfici con Repeater/ListView/Process/Timer restano residenti:
        // in passato il loro scaricamento ha provocato crash nativi.
        if (!Flags.memorySaver || !pill.unloadSafeSurfaces[name]) {
            delete pill.closedAt[name];
            return false;
        }

        const factory = pill.loaders[name];
        const ld = factory ? factory() : null;
        if (!ld || !ld.active) {
            delete pill.closedAt[name];
            return false;
        }

        delete pill.closedAt[name];

        // Esegui la modifica fuori dal ciclo di valutazione dei binding.
        // Se la superficie viene riaperta o richiusa nel frattempo, annulla.
        Qt.callLater(function() {
            if (!Flags.memorySaver || name === pill.surface
                    || pill.closedAt[name] !== undefined)
                return;

            const currentFactory = pill.loaders[name];
            const target = currentFactory ? currentFactory() : null;
            if (!target || !target.active)
                return;

            target.active = false;
            Qt.callLater(pill.reapJs);
        });

        return true;
    }

    Timer {
        id: sweepTimer
        interval: 5000
        repeat: true
        running: false

        onTriggered: {
            if (!Flags.memorySaver) {
                pill.closedAt = ({});
                sweepTimer.stop();
                return;
            }

            var now = Date.now();
            var names = Object.keys(pill.closedAt);
            names.sort(function(a, b) {
                return pill.closedAt[b] - pill.closedAt[a];
            });

            var keeps = false;
            var dropped = false;

            for (var i = 0; i < names.length; i++) {
                const name = names[i];
                const expired = now - pill.closedAt[name]
                    >= pill.idleFor(name);
                const overLimit = i >= pill.unloadKeepMax;

                if (overLimit || expired) {
                    if (pill.dropClosed(name))
                        dropped = true;
                } else {
                    keeps = true;
                }
            }

            if (dropped)
                Qt.callLater(pill.reapJs);

            if (!keeps)
                sweepTimer.stop();
        }
    }

    function reapJs() {
        // La raccolta esplicita è opzionale nell'ambiente QML.
        if (typeof gc === "function")
            gc();
    }

    Connections {
        target: Flags

        function onMemorySaverChanged() {
            if (!Flags.memorySaver) {
                pill.closedAt = ({});
                sweepTimer.stop();
                return;
            }

            // Se il saver viene riattivato, riprende a tracciare tutti
            // i Loader già caricati che non corrispondono alla superficie aperta.
            const names = Object.keys(pill.loaders);
            for (var i = 0; i < names.length; i++) {
                const name = names[i];
                const ld = pill.loaders[name]();

                if (ld && ld.active && name !== pill.surface)
                    pill.scheduleUnload(name);
            }
        }
    }

    readonly property string mode: {
        if (dragActive)
            return "dragOver";
        if (surfaceOpen && surfaces[surface] !== undefined)
            return surface;
        if (Flags.gameMode)
            return "game";
        if (quickChoosing)
            return "quickChoose";
        if (quickCounting)
            return "quickCount";
        if (toastActive && !waybar && Notifs.toastCritical && !held)
            return "toast";
        if (osdActive && !held)
            return "osd";
        if (clipboardToastActive && !held && Flags.mainDisplay === "strip")
            return "copyToast";
        if (toastActive && !waybar && !held)
            return "toast";
        if (expanded)
            return "hover";
        return "rest";
    }


    /**
     * AppImage drag-install state, live only while a file hovers the resting pill.
     * `dragStage` walks hover -> installing -> done, or bad for a non-AppImage drop.
     */
    property bool dragActive: false
    property string dragName: ""
    property string dragStage: ""

    signal requestSurface(string name)
    signal requestClose()


    function closeWaybarDrawer() {
        hoverLatch = false;
        expandLatch = false;
        pinned = false;
    }

    function requestWaybarSurface(name, anchor, align) {
        waybarPopupAnchor = anchor || null;
        waybarPopupAlign = align || "right";
        waybarAnchorPending = true;
        requestSurface(name);
    }

    function surfaceLoaderActive(name) {
        const ld = name && pill.loaders[name] ? pill.loaders[name]() : null;
        return !!ld && ld.active === true;
    }

    /**
     * Forward an arrow-key nudge to the open mixer's targeted fader. Returns true
     * when the mixer is open and a fader consumed the step.
     */
    function mixerStep(deltaPct) {
        return (pill.mixerOpen && ldMixer.item) ? ldMixer.item.stepFocused(deltaPct) : false;
    }

    /**
     * Move the open mixer's keyboard focus across the fader row; `dir` is +1
     * (right) or -1 (left). No-op unless the mixer is open.
     */
    function mixerFocusMove(dir) {
        if (pill.mixerOpen && ldMixer.item)
            ldMixer.item.moveFocus(dir);
    }

    /**
     * Forward an arrow-key nudge to the open recorder's focused audio fader.
     * Returns true when the recorder is open and a revealed fader consumed it.
     */
    function recorderStep(deltaPct) {
        return (pill.recorderOpen && ldRecorder.item) ? ldRecorder.item.stepFocused(deltaPct) : false;
    }

    /**
     * Resolve which settings-family surface owns keyboard row navigation right
     * now: the category index or one of its morphing sub-surfaces. Returns null
     * when none of them is open.
     */
    function rowNavSurface() {
        if (pill.appearanceOpen)
            return ldAppearance.item;
        if (pill.displayOpen)
            return ldDisplay.item;
        if (pill.themeOpen)
            return ldTheme.item;
        if (pill.modulesOpen)
            return ldModules.item;
        if (pill.interfaceOpen)
            return ldInterface.item;
        if (pill.dockOpen)
            return ldDock.item;
        if (pill.fontpickerOpen)
            return ldFontpicker.item;
        if (pill.wallpaperSettingsOpen)
            return ldWallpaperSettings.item;
        if (pill.calendarSettingsOpen)
            return ldCalendarSettings.item;
        if (pill.profileOpen)
            return ldProfile.item;
        return null;
    }

    /**
     * Move the focused settings row by `dir` (+1 down, -1 up), carrying the soul
     * seam. Returns true when a settings-family surface is open and consumed it.
     */
    function settingsMove(dir) {
        var nav = pill.rowNavSurface();
        if (!nav)
            return false;
        nav.kbMove(dir);
        return true;
    }

    /**
     * Step the focused settings row's control: a segmented choice cycles by
     * `dir`, a toggle is set on (dir > 0) or off. Returns true when consumed.
     */
    function settingsAdjust(dir) {
        var nav = pill.rowNavSurface();
        if (!nav)
            return false;
        nav.kbAdjust(dir);
        return true;
    }

    /**
     * Activate the focused settings row: a toggle flips, a nav row opens its
     * sub-surface. Returns true when a settings-family surface is open.
     */
    function settingsActivate() {
        var nav = pill.rowNavSurface();
        if (!nav)
            return false;
        nav.kbActivate();
        return true;
    }

    /**
     * A tile was picked in the standalone quick-record chooser. Screen with several
     * monitors flips to the inline sub-choice; otherwise each source kicks off its
     * resolver (which counts down once the target is ready) and the chooser closes.
     */
    function quickChooseSource(kind) {
        if (kind === "screen") {
            if (ScreenRec.monitors.length > 1) {
                ScreenRec.quickScreenChoosing = true;
                return;
            }
            ScreenRec.prepareScreen(pill.screenName);
        } else if (kind === "window") {
            ScreenRec.prepareWindow();
        }
        ScreenRec.quickChoosing = false;
        ScreenRec.quickScreenChoosing = false;
    }

    function quickPickMonitor(name) {
        ScreenRec.quickChoosing = false;
        ScreenRec.quickScreenChoosing = false;
        ScreenRec.prepareScreen(name);
    }

    /**
     * Step the open surface back one level when its header bar is clicked: the
     * Font and Wallpaper settings return to Theme; the other settings
     * surfaces return to Appearance. Empty space never triggers this.
     */
    function surfaceBack() {
        if (pill.rightclickOpen) {
            pill.requestSurface("interface");
            return;
        }
        if (pill.surfacestylesOpen) {
            pill.requestSurface("appearance");
            return;
        }
        if (pill.modulesOpen) {
            pill.requestSurface("theme");
            return;
        }
        if (pill.fontpickerOpen || pill.wallpaperSettingsOpen) {
            pill.requestSurface("theme");
            return;
        }
        if (pill.displayOpen || pill.themeOpen || pill.interfaceOpen
                || pill.profileOpen || pill.calendarSettingsOpen) {
            pill.requestSurface("appearance");
            return;
        }
        pill.requestClose();
    }

    /**
     * Slide the open wallpaper strip's focus by `dir` thumbs; +1 is right (older)
     * and -1 is left (newer). No-op unless the wallpaper surface is open.
     */
    function wallpaperMove(dir) {
        if (pill.wallpaperOpen && ldWall.item)
            ldWall.item.move(dir);
    }

    /**
     * Apply the wallpaper strip's focused thumb through wallpaper.sh. The
     * surface stays open so the pick can be iterated. No-op unless the
     * wallpaper surface is open.
     */
    function wallpaperActivate() {
        if (pill.wallpaperOpen && ldWall.item)
            ldWall.item.activate();
    }

    readonly property bool wallpaperSearching: pill.wallpaperOpen && ldWall.item !== null && ldWall.item.searching

    /**
     * Route the first printable keystroke over the open wallpaper strip into a
     * DuckDuckGo search seeded with that character. No-op unless the wallpaper
     * surface is open.
     */
    function wallpaperType(ch) {
        if (pill.wallpaperOpen && ldWall.item)
            ldWall.item.startSearch(ch);
    }

    /**
     * Slide the open power surface's keyboard focus by `dir` tiles; +1 is right
     * and -1 is left. No-op unless the power surface is open.
     */
    function powerMove(dir) {
        if (pill.powerOpen && ldPower.item)
            ldPower.item.move(dir);
    }

    /**
     * Enter pressed on the open power surface's focused tile: fires a safe tile
     * at once, latches a destructive tile's heat hold. Returns true when a tile
     * consumed the key. No-op (false) unless the power surface is open.
     */
    function powerPress() {
        return (pill.powerOpen && ldPower.item) ? ldPower.item.pressFocused() : false;
    }

    /**
     * Enter released on the open power surface: drains an unfinished destructive
     * hold so a key let go before the fill completes never confirms.
     */
    function powerRelease() {
        if (pill.powerOpen && ldPower.item)
            ldPower.item.releaseFocused();
    }

    onSurfaceOpenChanged: if (surfaceOpen) {
        pinned = false;
        revealSession = false;
        hoverLatch = false;
        revealTimer.stop();
        if (quickHere && ScreenRec.quickChoosing) {
            ScreenRec.quickChoosing = false;
            ScreenRec.quickScreenChoosing = false;
        }
    }

    QtObject {
        id: clock
        readonly property var loc: Qt.locale("en_US")
        readonly property var now: sysClock.date
        readonly property string timeFormat: (Flags.time12h ? "h:mm" : "HH:mm")
            + (Flags.clockSeconds ? ":ss" : "")
            + (Flags.time12h ? " AP" : "")
        readonly property string hhmm: Qt.formatTime(now, timeFormat)
        readonly property string date: loc.toString(now, "ddd d MMM")
    }

    KbLayout { id: kbLayout }

    SystemClock {
        id: sysClock
        precision: Flags.clockSeconds ? SystemClock.Seconds : SystemClock.Minutes
    }

    /**
     * Re-sync the clock when the machine wakes from sleep or lid close.
     * SystemClock's internal timer is monotonic, so it does not advance while
     * suspended and the displayed time stays frozen at the pre-sleep minute
     * until that timer drains. systemd-logind broadcasts PrepareForSleep(true)
     * before suspending and PrepareForSleep(false) on wake; on the wake signal
     * we re-enable the clock to force it to re-read the wall clock immediately.
     */
    Timer {
        id: sleepRestart
        interval: 5000
        repeat: false
        onTriggered: sleepWatcher.running = true
    }

    Process {
        id: sleepWatcher
        running: true
        command: ["dbus-monitor", "--system",
            "type='signal',sender='org.freedesktop.login1',member='PrepareForSleep'"]
        stdout: SplitParser {
            onRead: (line) => {
                if (line.indexOf("boolean false") >= 0) {
                    sysClock.enabled = false;
                    sysClock.enabled = true;
                }
            }
        }
        onExited: () => sleepRestart.start()
    }

    property real morphRadius: (mode === "rest" || mode === "hover" || mode === "game") ? restCorner : openCorner

    /**
     * Target geometry for the non-surface morph modes. Surface sizes come from
     * the `surfaces` descriptor; these three are the pill's own modes that have no
     * surface item. Thunks so the properties they read register as live deps of
     * targetSize.
     */
    readonly property var modeSize: ({
        osd:   () => Qt.size(osd.desiredW, osd.desiredH),
        copyToast: () => Qt.size(Math.max(150 * s, stripCopyToast.implicitWidth + 36 * s), restH - 6 * s),
        toast: () => Qt.size(toastW, toastLoader.item ? toastLoader.item.implicitHeight + 24 * s : restH),
        hover: () => pill.waybar
            ? Qt.size(pill.barWidth, restH)
            : Qt.size(hoverW, hoverH),
        quickChoose: () => Qt.size(quickChooseW, quickChooseH),
        quickCount:  () => Qt.size(quickCountW, quickCountH),
        dragOver:    () => Qt.size(dragOverW, dragOverH),
        game:        () => Qt.size(gameW, gameH)
    })

    readonly property size targetSize: {
        if (pill.waybar && ((pill.surfaceOpen && surfaces[mode]) || pill.mode === "toast"))
            return Qt.size(pill.barWidth, restH);
        const sf = surfaces[mode];
        if (sf)
            return sf.size();

        const f = modeSize[mode];
        if (f)
            return f();

        /*
         * I preset restanti mantengono una geometria dedicata; Custom è gestito
         * sopra perché si allarga solo durante la riproduzione o il toast clipboard.
         */
        if (Flags.mainDisplay === "custom"
                || ((Flags.mainDisplay === "minimal" || Flags.mainDisplay === "classic" || Flags.mainDisplay === "system")
                    && (clipboardToastActive || Players.playing))) {
            if (clipboardToastActive)
                return Qt.size(Math.max(150 * s, customCopyToast.implicitWidth + 36 * s), restH);
            if (Players.playing)
                return Qt.size(Math.max(150 * s, customDynamicFace.implicitWidth + 36 * s), restH);
            return Qt.size(150 * s, restH);
        }

        if (Flags.mainDisplay === "minimal")
            return Qt.size(Math.max(150 * s, minimalFace.implicitWidth + 32 * s), restH);

        if (Flags.mainDisplay === "classic")
            return Qt.size(Math.max(restW, classicFace.implicitWidth + 36 * s), restH);

        if (Flags.mainDisplay === "system")
            return Qt.size(Math.max(restW, systemFace.implicitWidth + 36 * s), restH);

        if (Flags.mainDisplay === "strip")
            return Qt.size(barWindow ? Math.max(0, barWindow.width - 10 * s) : 1920 * s, restH - 6 * s);

        if (Flags.mainDisplay === "waybar")
            return Qt.size(pill.barWidth, restH);

        return Qt.size(
            Math.max(restW, restRow.implicitWidth + 36 * s),
            restH
        );
    }

    readonly property real targetW: targetSize.width
    readonly property real targetH: targetSize.height

    width: targetW
    height: targetH

    /**
     * How settled the pill is into its target geometry: 0 while the morph is far
     * away, 1 once it arrives. Content opacities key off this, not their own
     * timers, so a surface fades in as the pill reaches full size, never over a
     * half-grown pill.
     */
    readonly property real morphCloseness: {
        const d = Math.max(Math.abs(width - targetW), Math.abs(height - targetH));
        return 1 - Math.min(1, d / (110 * s));
    }

    /**
     * Gate the soul bead until the hover morph has arrived and its icons exist.
     * Fire it earlier and the bead aims at anchors that aren't laid out yet.
     * Latched so small width changes inside hover (workspace dot growing, tray
     * icons appearing) don't flicker the bead off.
     */
    property bool hoverSoulGate: false
    readonly property bool hoverArrived: mode === "hover" && morphCloseness > 0.55
    onHoverArrivedChanged: if (hoverArrived) hoverSoulGate = true

    /**
     * Rest and hover sit a few dozen pixels apart, so the 420ms morph is nearly
     * all settle tail on that hop and reads sluggish. Both endpoints in the
     * rest/hover pair get the shorter glide; every real surface morph keeps the
     * full duration.
     */
    property string lastMode: "rest"
    property bool hoverHop: false

    onModeChanged: {
        hoverHop = (mode === "hover" || mode === "rest") && (lastMode === "hover" || lastMode === "rest");
        lastMode = mode;
        if (mode !== "hover") {
            hoverSoulGate = false;
            soulTarget = "";
            soulWsIndex = -1;
        }
    }
    onHoverSoulGateChanged: if (hoverSoulGate) kanjiFlashAnim.restart()

    property string soulTarget: ""
    property int soulWsIndex: -1

    property real kanjiFlash: 0

    SequentialAnimation {
        id: kanjiFlashAnim
        NumberAnimation { target: pill; property: "kanjiFlash"; to: 1; duration: 90; easing.type: Easing.OutCubic }
        NumberAnimation { target: pill; property: "kanjiFlash"; to: 0; duration: 320; easing.type: Easing.OutCubic }
    }

    Behavior on width { NumberAnimation { id: morphAnimW; duration: pill.hoverHop ? Motion.glide : Motion.morph; easing.type: Motion.easeMorph; easing.bezierCurve: Motion.morphCurve } }
    Behavior on height { NumberAnimation { id: morphAnimH; duration: pill.hoverHop ? Motion.glide : Motion.morph; easing.type: Motion.easeMorph; easing.bezierCurve: Motion.morphCurve } }
    Behavior on morphRadius { NumberAnimation { id: morphAnimR; duration: pill.hoverHop ? Motion.glide : Motion.morph; easing.type: Motion.easeMorph; easing.bezierCurve: Motion.morphCurve } }

    /**
     * True while any morph axis animates. The body's effect layer (live drop
     * shadow) re-renders its offscreen buffer at every size step, on every
     * monitor, so it is the top per-frame cost of a morph; dropping the shadow
     * mid-flight and restoring it on settle keeps the morph cheap (issue #20).
     */
    readonly property bool morphing: morphAnimW.running || morphAnimH.running || morphAnimR.running

    LiquidGlass {
        id: bud
        readonly property bool shown: pill.mode === "hover" && pill.hasMedia && !pill.waybar
        property real budR: (budArea.containsMouse ? 15 : 12) * pill.s
        width: budR * 2
        height: budR * 2
        radius: budR
        x: pill.width - budR
        anchors.verticalCenter: parent.verticalCenter
        visible: opacity > 0.01
        opacity: shown ? 1 : 0
        style: "regular"
        legacyOpacity: Theme.oled ? 1 : Flags.pillOpacity
        accent: 0.05
        sheenScale: budArea.containsMouse ? 1.3 : 1
        hovered: budArea.containsMouse
        Behavior on budR { NumberAnimation { duration: Motion.fast; easing.type: Motion.easeStandard } }
        Behavior on opacity { NumberAnimation { duration: Motion.standard } }

        Canvas {
            id: budBead
            anchors.centerIn: parent
            anchors.horizontalCenterOffset: 3 * pill.s
            width: 18 * pill.s
            height: 18 * pill.s
            onPaint: {
                const ctx = getContext("2d");
                ctx.reset();
                const c = width / 2;
                const R = (budArea.containsMouse ? 5.2 : 4) * pill.s;
                const hg = ctx.createRadialGradient(c - R * 0.32, c - R * 0.38, 0, c, c, R);
                hg.addColorStop(0, Theme.flameInk);
                hg.addColorStop(0.55, Theme.vermLit);
                hg.addColorStop(0.92, Theme.verm);
                hg.addColorStop(1, Theme.flameEmber);
                ctx.beginPath();
                ctx.arc(c, c, R, 0, 7);
                ctx.fillStyle = hg;
                ctx.fill();
                ctx.beginPath();
                ctx.ellipse(c - R * 0.62, c - R * 0.66, R * 0.6, R * 0.36);
                ctx.fillStyle = "rgba(255,246,240,0.6)";
                ctx.fill();
            }
        }

        MouseArea {
            id: budArea
            anchors.fill: parent
            enabled: bud.shown
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.requestSurface("media")
            onContainsMouseChanged: budBead.requestPaint()
        }
    }

    LiquidGlass {
        id: body
        anchors.fill: parent
        visible: !pill.waybar || pill.mode === "game" || (pill.toastActive && pill.mode === "toast")

        /**
         * Corner flatness rides the morph curve so docking into the game bar
         * squares the corners as one continuous shape change instead of a snap.
         */
        property real gameFlat: pill.mode === "game" ? 1 : 0
        Behavior on gameFlat { NumberAnimation { duration: Motion.morph; easing.type: Motion.easeMorph; easing.bezierCurve: Motion.morphCurve } }

        radius: pill.morphRadius
        topLeftRadius: pill.morphRadius * (1 - gameFlat)
        topRightRadius: pill.morphRadius * (1 - gameFlat)
        bottomLeftRadius: pill.morphRadius * (1 - gameFlat)
        bottomRightRadius: pill.morphRadius * (1 - gameFlat)
        style: "regular"
        legacyOpacity: Theme.oled ? 1 : Flags.pillOpacity
        accent: 0.05
        veil: 0.06
        sheenScale: pill.mode === "hover" ? 1.35 : 1
        hovered: pill.mode === "hover"
        pressed: pill.dragActive
        active: pill.surfaceOpen

        layer.enabled: !pill.morphing
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Qt.rgba(0, 0, 0, Theme.shadowOpacity)
            shadowBlur: 0.7
            shadowVerticalOffset: 3 * pill.s
        }

    }
    Rectangle {
        id: gameBarBackdrop
        anchors.fill: body
        visible: pill.waybar && pill.mode === "game"
        color: Theme.tileBg
    }


    /**
     * Rest anchor for Ame: the 時 kanji centre. The idle outline condenses into
     * the bead here before it moves.
     */
    readonly property point wakePoint: {
        void pill.width;
        void pill.height;
        return restKanji.mapToItem(pill, restKanji.width / 2, restKanji.height / 2);
    }

    /**
     * Bead target while hovered. soulTarget is a sticky key written by the hover
     * sources: the bead parks on the last focused dot or icon and glides to the
     * next, so crossing a gap between targets doesn't snap it back to the active
     * workspace. Pill geometry is voided so the anchor follows the hover morph,
     * the point stays live.
     */
    readonly property point soulPoint: {
        void pill.width;
        void pill.height;
        const drop = 12 * pill.s;
        if (soulTarget === "wifi")
            return wifiIcon.mapToItem(pill, wifiIcon.width / 2, wifiIcon.height + drop * 0.55);
        if (soulTarget === "bt")
            return btIcon.mapToItem(pill, btIcon.width / 2, btIcon.height + drop * 0.55);
        if (soulTarget === "battery")
            return batteryIcon.mapToItem(pill, batteryIcon.width / 2, batteryIcon.height + drop * 0.55);
        if (soulTarget === "inbox")
            return inboxIcon.mapToItem(pill, inboxIcon.width / 2, inboxIcon.height + drop * 0.55);
        if (soulTarget === "beats")
            return beatsIcon.mapToItem(pill, beatsIcon.width / 2, beatsIcon.height + drop * 0.55);
        if (soulTarget === "mixer")
            return mixerIcon.mapToItem(pill, mixerIcon.width / 2, mixerIcon.height + drop * 0.55);
        if (soulTarget === "power")
            return powerIcon.mapToItem(pill, powerIcon.width / 2, powerIcon.height + drop * 0.55);
        if (soulTarget === "recorder")
            return recorderIcon.mapToItem(pill, recorderIcon.width / 2, recorderIcon.height + drop * 0.55);
        if (soulTarget === "sysmon")
            return sysmonIcon.mapToItem(pill, sysmonIcon.width / 2, sysmonIcon.height + drop * 0.55);
        if (soulTarget === "wallpaper")
            return wallpaperIcon.mapToItem(pill, wallpaperIcon.width / 2, wallpaperIcon.height + drop * 0.55);
        if (soulTarget === "clipboard")
            return clipboardIcon.mapToItem(pill, clipboardIcon.width / 2, clipboardIcon.height + drop * 0.55);
        if (soulTarget === "launcher")
            return launcherIcon.mapToItem(pill, launcherIcon.width / 2, launcherIcon.height + drop * 0.55);
        if (soulTarget === "appearance")
            return appearanceIcon.mapToItem(pill, appearanceIcon.width / 2, appearanceIcon.height + drop * 0.55);
        if (soulTarget === "profile")
            return profileIcon.mapToItem(pill, profileIcon.width / 2, profileIcon.height + drop * 0.55);
        if (soulTarget === "ws" && soulWsIndex >= 0) {
            void ws.activeName;
            void ws.width;
            const p = ws.mapToItem(pill, ws.slotCenterX(soulWsIndex), ws.height / 2);
            return Qt.point(p.x, p.y + drop);
        }
        return ws.mapToItem(pill, ws.activeDotPoint.x, ws.activeDotPoint.y + drop);
    }

    /**
     * Which open surface owns Ame's anchor. Each surface exports its own
     * `ameForm`/`amePoint`; the pill picks the open surface's `ame` from the
     * descriptor and maps it. Null = nothing open (or a surface with no anchor,
     * e.g. wallpaper), so Ame falls back to the pill's own hover/wake anchor.
     */
    readonly property var ameSurface: (surfaceOpen && surfaces[surface] !== undefined)
        ? surfaces[surface].ame() : null

    Ame {
        id: ame
        anchors.fill: parent
        s: pill.s
        heat: (pill.powerOpen && ldPower.item) ? ldPower.item.holdProgress : 0
        wake: pill.wakePoint
        wickDir: pill.powerOpen ? 1 : -1
        form: pill.waybar ? "off"
            : (pill.ameSurface ? pill.ameSurface.ameForm
                : (pill.mode === "hover" && pill.hoverSoulGate ? "soul" : "off"))
        point: pill.ameSurface
            ? Qt.point(pill.ameSurface.x + pill.ameSurface.amePoint.x,
                       pill.ameSurface.y + pill.ameSurface.amePoint.y)
            : (pill.mode === "hover" ? pill.soulPoint : pill.wakePoint)
    }

    /**
     * Extra input width past the pill's right edge while the media bud sticks
     * out there, so the window mask covers the bud's outer half. pill.hovered is
     * fed by a window-level HoverHandler in shell.qml: pointer events only exist
     * inside the input mask, so "window hovered" means "pointer over the pill (or
     * bud)". That sidesteps the per-item hover flicker the child MouseAreas and
     * the centred width morph would otherwise cause.
     */
    readonly property real inputPadRight: bud.shown ? bud.budR + 2 * s : 0

    onHoveredChanged: {
        if (hovered && pill.mode !== "game") {
            if (Flags.autoHide && !revealSession && !expanded && !surfaceOpen
                && !quickChoosing && !quickCounting) {
                revealSession = true;
                revealTimer.stop();
            } else if (bootSettled && !revealSession && !toastActive) {
                hoverLatch = true;
                graceTimer.stop();
            }
        } else {
            if (!pinned && !surfaceOpen && !revealSession)
                hoverLatch = false;
            graceTimer.restart();
            revealTimer.start();
        }
    }

    Timer {
        id: graceTimer
        interval: 300
        onTriggered: {
            if (pill.morphCloseness < 0.95) {
                graceTimer.restart();
                return;
            }
            pill.hoverLatch = false;
        }
    }

    /**
     * Ends a reveal session once the pointer has left the reveal strip and the
     * collapsed pill (and nothing else holds the pill open). The interval is a
     * grace window so the strip -> pill handoff never drops the session mid-move.
     */
    Timer {
        id: revealTimer
        interval: 350
        onTriggered: {
            if (!pill.hovered && !pill.pinned && !pill.surfaceOpen)
                pill.revealSession = false;
        }
    }

    TapHandler {
        enabled: !pill.surfaceOpen && pill.mode !== "game"
        gesturePolicy: TapHandler.WithinBounds
        onTapped: {
            if (Flags.expandTo === "media" && pill.hasMedia) {
                pill.requestSurface("media");
            } else if (Flags.autoHide) {
                pill.hoverLatch = !pill.hoverLatch;
            } else {
                pill.pinned = !pill.pinned;
            }
        }
    }

    // Right-click: Media and Timer stay fixed; slots 4 and 5 are configurable.
    readonly property var cycleSurfaces: {
        const out = ["media", "timer"];
        const allowed = [
            "calendar", "weather", "launcher", "clipboard",
            "scratch", "wallpaper", "power", "beats", "mixer",
            "link", "wifi", "bt", "battery", "recorder",
            "sysmon", "appearance", "profile"
        ];
        const selected = [Flags.cycleSlot4, Flags.cycleSlot5];

        for (let i = 0; i < selected.length; i++) {
            const value = String(selected[i] || "");
            if (value.length > 0
                    && allowed.indexOf(value) >= 0
                    && out.indexOf(value) < 0) {
                out.push(value);
            }
        }
        return out;
    }

    function cycleNext() {
        const index = pill.cycleSurfaces.indexOf(pill.surface);
        if (index < 0)
            return pill.cycleSurfaces[0];
        return index + 1 < pill.cycleSurfaces.length
            ? pill.cycleSurfaces[index + 1] : "";
    }

    TapHandler {
        acceptedButtons: Qt.RightButton
        enabled: (!pill.surfaceOpen || pill.cycleSurfaces.indexOf(pill.surface) >= 0)
            && pill.mode !== "game"
        gesturePolicy: TapHandler.WithinBounds
        onTapped: {
            const next = pill.cycleNext();
            if (next.length === 0)
                pill.requestClose();
            else
                pill.requestSurface(next);
        }
    }

    property var installQueue: []

    function localPath(url) {
        var s = String(url);
        if (s.indexOf("file://") === 0)
            s = s.substring(7);
        return decodeURIComponent(s);
    }

    readonly property var dropExt: /\.(appimage|deb|rpm|flatpakref|zip|tgz|txz|tbz2|ttf|otf|png|jpe?g|webp)$|\.(pkg\.)?tar\.(gz|xz|bz2|zst)$/i

    function droppablePaths(urls) {
        var out = [];
        for (var i = 0; i < urls.length; i++)
            if (pill.dropExt.test(String(urls[i])))
                out.push(pill.localPath(urls[i]));
        return out;
    }

    function dropLabel(urls) {
        var p = pill.localPath(urls.length ? urls[0] : "");
        return p.substring(p.lastIndexOf("/") + 1).replace(pill.dropExt, "");
    }

    property bool installedAny: false
    property bool installedApp: false
    property bool installFailed: false
    property string installKind: "app"
    property string installAction: "new"
    property string installLine: ""
    property string installProto: ""
    property string installPct: ""
    property int installSeconds: 0

    function runNextInstall() {
        if (pill.installQueue.length === 0) {
            pill.dragStage = pill.installedAny ? "done" : "fail";
            (pill.installedAny ? dropDoneTimer : dropBadTimer).restart();
            return;
        }
        var next = pill.installQueue.shift();
        pill.dragName = next.substring(next.lastIndexOf("/") + 1).replace(pill.dropExt, "");
        pill.installLine = "";
        pill.installProto = "";
        pill.installPct = "";
        installProc.command = ["bash", Config.hyprPath("scripts", "app-install.sh"), "install", next];
        installProc.running = true;
    }

    /**
     * Streams installer stdout instead of collecting it: slow backends (flatpak
     * runtime pulls, pacman) narrate their steps, and the drop face mirrors the
     * newest line live. The machine-readable result is the one tab-separated
     * kind-prefixed line, fished out of the stream as it passes.
     */
    Process {
        id: installProc
        stdout: SplitParser {
            onRead: (data) => {
                var seg = data.split("\r").pop().replace(/\x1b\[[0-9;]*[a-zA-Z]/g, "").trim();
                if (seg.length === 0)
                    return;
                if (/^(app|native|font|wallpaper)\t/.test(seg)) {
                    pill.installProto = seg;
                } else {
                    pill.installLine = seg;
                    var pct = seg.match(/(\d{1,3})\s*%/);
                    if (pct && Number(pct[1]) <= 100)
                        pill.installPct = pct[1] + "%";
                }
            }
        }
        onExited: (exitCode) => {
            if (exitCode === 0 && pill.installProto.length > 0) {
                pill.installedAny = true;
                var parts = pill.installProto.split("\t");
                pill.installKind = parts[0];
                pill.installAction = parts[2];
                if (parts[0] === "app" || parts[0] === "native")
                    pill.installedApp = true;
                if (parts[0] === "font" && parts.length >= 4)
                    droppedFont.source = "file://" + parts[3];
            } else {
                pill.installFailed = true;
            }
            pill.runNextInstall();
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: pill.dragStage === "installing"
        onTriggered: pill.installSeconds++
    }

    /**
     * Registers a just-dropped font in this running process; the fontconfig
     * cache alone only reaches apps started later. Ready -> the font picker's
     * family list refreshes and the new face shows up without a restart.
     */
    FontLoader {
        id: droppedFont
        onStatusChanged: if (status === FontLoader.Ready) Theme.refreshFonts()
    }

    Timer {
        id: dropDoneTimer
        interval: 1100
        onTriggered: {
            pill.dragActive = false;
            pill.dragStage = "";
            if (pill.installedApp)
                pill.requestSurface("launcher");
        }
    }

    Timer {
        id: dropBadTimer
        interval: 1300
        onTriggered: {
            pill.dragActive = false;
            pill.dragStage = "";
        }
    }

    /**
     * File drops land only on the resting pill; an open surface turns the pill
     * into a fullscreen modal that swallows the drag before it can start.
     * app-install.sh routes each drop by type (apps install, fonts land in the
     * font dir, images become the wallpaper), anything else flashes a rejection.
     */
    DropArea {
        anchors.fill: parent
        enabled: !pill.surfaceOpen && pill.dragStage !== "installing" && pill.dragStage !== "done"
        keys: ["text/uri-list"]
        onEntered: (drag) => {
            drag.acceptProposedAction();
            pill.dragActive = true;
            pill.dragStage = pill.droppablePaths(drag.urls).length > 0 ? "hover" : "bad";
            pill.dragName = pill.dropLabel(drag.urls);
        }
        onExited: {
            if (pill.dragStage === "hover" || pill.dragStage === "bad") {
                pill.dragActive = false;
                pill.dragStage = "";
            }
        }
        onDropped: (drop) => {
            drop.acceptProposedAction();
            var files = pill.droppablePaths(drop.urls);
            if (files.length === 0) {
                pill.dragActive = true;
                pill.dragStage = "bad";
                pill.dragName = pill.dropLabel(drop.urls);
                dropBadTimer.restart();
                return;
            }
            pill.dragActive = true;
            pill.dragStage = "installing";
            pill.installedAny = false;
            pill.installedApp = false;
            pill.installFailed = false;
            pill.installKind = "app";
            pill.installAction = "new";
            pill.installSeconds = 0;
            pill.installQueue = files;
            pill.runNextInstall();
        }
    }

    /**
     * Drop-zone face: corner brackets frame a stage glyph and label that walk
     * from "drop to install" through the spinner to a checkmark. Shares the morph
     * fade of the other pill faces, so it grows in as the pill reaches its size.
     */
    Item {
        id: dragOverView
        anchors.fill: parent
        anchors.margins: 11 * pill.s
        enabled: pill.mode === "dragOver"
        opacity: pill.mode === "dragOver" ? Math.pow(pill.morphCloseness, 1.2) : 0
        visible: opacity > 0.01

        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }

        readonly property color accent: (pill.dragStage === "bad" || pill.dragStage === "fail") ? "#e0533f" : Theme.vermLit
        readonly property real brLen: 15 * pill.s
        readonly property real brThick: 2 * pill.s

        Repeater {
            model: [[0, 0], [1, 0], [0, 1], [1, 1]]
            delegate: Item {
                id: corner
                required property var modelData
                readonly property bool rightSide: modelData[0] === 1
                readonly property bool bottomSide: modelData[1] === 1
                x: rightSide ? dragOverView.width - dragOverView.brLen : 0
                y: bottomSide ? dragOverView.height - dragOverView.brLen : 0
                width: dragOverView.brLen
                height: dragOverView.brLen

                Rectangle {
                    width: dragOverView.brLen
                    height: dragOverView.brThick
                    radius: dragOverView.brThick / 2
                    color: dragOverView.accent
                    anchors.top: corner.bottomSide ? undefined : parent.top
                    anchors.bottom: corner.bottomSide ? parent.bottom : undefined
                    anchors.left: corner.rightSide ? undefined : parent.left
                    anchors.right: corner.rightSide ? parent.right : undefined
                }
                Rectangle {
                    width: dragOverView.brThick
                    height: dragOverView.brLen
                    radius: dragOverView.brThick / 2
                    color: dragOverView.accent
                    anchors.top: corner.bottomSide ? undefined : parent.top
                    anchors.bottom: corner.bottomSide ? parent.bottom : undefined
                    anchors.left: corner.rightSide ? undefined : parent.left
                    anchors.right: corner.rightSide ? parent.right : undefined
                }
            }
        }

        Column {
            anchors.centerIn: parent
            width: parent.width - 44 * pill.s
            spacing: 7 * pill.s

            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 26 * pill.s
                height: 26 * pill.s

                GlyphIcon {
                    id: dragGlyph
                    anchors.fill: parent
                    stroke: 2
                    color: dragOverView.accent
                    name: (pill.dragStage === "bad" || pill.dragStage === "fail") ? "close"
                        : (pill.dragStage === "installing" ? "reboot"
                        : (pill.dragStage === "done" ? "check" : "download"))

                    RotationAnimation on rotation {
                        running: pill.dragStage === "installing"
                        loops: Animation.Infinite
                        from: 0
                        to: 360
                        duration: 900
                    }
                    onNameChanged: if (pill.dragStage !== "installing") rotation = 0
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: pill.dragStage === "bad" ? "Can't install this"
                    : (pill.dragStage === "fail" ? "Install failed"
                    : (pill.dragStage === "installing" ? ("Installing"
                        + (pill.installPct.length > 0 ? " " + pill.installPct : "")
                        + (pill.installSeconds >= 3 ? "  " + Math.floor(pill.installSeconds / 60) + ":" + String(pill.installSeconds % 60).padStart(2, "0") : ""))
                    : (pill.dragStage === "done" ? (pill.installFailed ? "Installed, some failed"
                        : (!pill.installedApp && pill.installKind === "wallpaper" ? "Wallpaper set"
                        : (!pill.installedApp && pill.installKind === "font" ? "Font installed"
                        : (pill.installAction === "updated" ? "Updated"
                        : (pill.installAction === "reinstalled" ? "Reinstalled" : "Installed")))))
                    : "Drop to install")))
                color: Theme.cream
                font.family: Theme.font
                font.pixelSize: 13 * pill.s
                font.weight: Font.Medium
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: pill.dragStage === "installing" && pill.installLine.length > 0 ? pill.installLine : pill.dragName
                color: Theme.subtle
                font.family: Theme.font
                font.pixelSize: 11 * pill.s
                elide: Text.ElideMiddle
                maximumLineCount: 1
            }
        }
    }

    /**
     * Game-mode face: the pill docks into a flush top bar carrying only the clock
     * and, when something plays, the current track. Everything else the desktop
     * usually shows is deliberately gone.
     */
    Item {
        id: gameBar
        anchors.fill: parent
        enabled: pill.mode === "game"
        opacity: pill.mode === "game" ? Math.pow(pill.morphCloseness, 1.2) : 0
        visible: opacity > 0.01

        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }

        Row {
            anchors.left: parent.left
            anchors.leftMargin: 18 * pill.s
            anchors.verticalCenter: parent.verticalCenter
            spacing: 9 * pill.s
            opacity: Players.has ? 1 : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 26 * pill.s
                height: 26 * pill.s
                radius: 7 * pill.s
                color: Theme.tileBg
                clip: true
                Image {
                    anchors.fill: parent
                    source: Players.artUrl
                    sourceSize.width: 384
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: status === Image.Ready
                }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    text: Players.title
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 12.5 * pill.s
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, 220 * pill.s)
                }
                Text {
                    text: Players.artist
                    color: Theme.dim
                    font.family: Theme.font
                    font.pixelSize: 10.5 * pill.s
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, 220 * pill.s)
                    visible: text.length > 0
                }
            }
        }

        Text {
            anchors.centerIn: parent
            text: clock.hhmm
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 16 * pill.s
            font.weight: Font.DemiBold
            font.features: ({ "tnum": 1 })
        }

        /**
         * Volume/brightness/mic feedback stays visible while gaming as a compact
         * chip on the bar's right, since the full OSD face is parked behind
         * game mode in the mode ladder. Notifications stay suppressed.
         */
        Rectangle {
            id: exitChip
            anchors.right: parent.right
            anchors.rightMargin: 14 * pill.s
            anchors.verticalCenter: parent.verticalCenter
            width: 26 * pill.s
            height: 26 * pill.s
            radius: 8 * pill.s
            color: exitHover.hovered ? Theme.frameBg : Qt.alpha(Theme.tileBg, 0.45)
            border.width: 1
            border.color: exitHover.hovered ? Qt.alpha(Theme.onGlow, 0.5) : Theme.border

            Behavior on color {
                ColorAnimation { duration: Motion.fast }
            }

            GlyphIcon {
                anchors.centerIn: parent
                width: 15 * pill.s
                height: 15 * pill.s
                name: "gamepad"
                color: exitHover.hovered ? Theme.vermLit : Theme.iconDim
                stroke: 1.7
            }

            HoverHandler {
                id: exitHover
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: Flags.gameMode = false
            }

            Tooltip {
                s: pill.s
                placement: "below"
                align: "right"
                title: "Exit game mode"
                desc: "Restore the desktop"
                show: exitHover.hovered
            }
        }

        Row {
            anchors.right: exitChip.left
            anchors.rightMargin: 9 * pill.s
            anchors.verticalCenter: parent.verticalCenter
            spacing: 9 * pill.s
            opacity: osd.flashing && (osd.kind === "volume" || osd.kind === "brightness" || osd.kind === "mic") ? 1 : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: Motion.fast } }

            GlyphIcon {
                anchors.verticalCenter: parent.verticalCenter
                width: 14 * pill.s
                height: 14 * pill.s
                name: osd.kind === "brightness" ? "sun"
                    : (osd.kind === "mic" ? (osd.micMuted ? "mic-off" : "mic")
                    : (osd.muted ? "speaker-off" : "speaker"))
                color: (osd.kind === "volume" && osd.muted) || (osd.kind === "mic" && osd.micMuted) ? Theme.dim : Theme.iconDim
                stroke: 1.7
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 64 * pill.s
                height: 3 * pill.s
                radius: 1.5 * pill.s
                color: Theme.threadBg

                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: parent.width * (osd.kind === "brightness" ? osd.brightness
                        : (osd.kind === "mic" ? osd.micVolume : osd.volume))
                    radius: parent.radius
                    color: (osd.kind === "volume" && osd.muted) || (osd.kind === "mic" && osd.micMuted) ? Theme.vermDim : Theme.vermLit
                    Behavior on width { NumberAnimation { duration: Motion.fast } }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: osd.kind === "mic"
                    ? (osd.micMuted ? "off" : Math.round(osd.micVolume * 100) + "%")
                    : Math.round((osd.kind === "brightness" ? osd.brightness : osd.volume) * 100) + "%"
                color: (osd.kind === "volume" && osd.muted) || (osd.kind === "mic" && osd.micMuted) ? Theme.dim : Theme.cream
                font.family: Theme.font
                font.pixelSize: 10.5 * pill.s
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
            }
        }
    }

    Item {
        id: rest
        anchors.fill: parent
        opacity: (pill.expanded || pill.dragActive || pill.mode === "game" || pill.mode === "toast" || pill.mode === "osd" || pill.mode === "quickChoose" || pill.mode === "quickCount") ? 0 : 1
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: pill.mode === "rest" ? Motion.fast : Math.round(260 * Motion.mult) } }

        Row {
            id: restRow
            visible: false // Custom now uses the Minimal-style dynamic face below.
            anchors.centerIn: parent
            spacing: 8 * pill.s
            Item {
                id: restMusic
                visible: pill.specialView === "" && Flags.musicViz && Cava.active
                anchors.verticalCenter: parent.verticalCenter
                width: visible ? 32 * pill.s : 0
                height: 18 * pill.s

                MusicBars {
                    anchors.centerIn: parent
                    s: pill.s
                    span: 17
                }
            }

            Rectangle {
                visible: pill.specialView === "" && Flags.musicViz && Cava.active
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 12 * pill.s
                color: Theme.hairSoft
            }
            /* WORKSPACE */
            Workspaces {
                id: restWs
                screenName: pill.screenName
                s: pill.s
                opacity: 0
                enabled: true
                width: 1
                height: 1
            }

Workspaces {
    id: customWs
    anchors.verticalCenter: parent.verticalCenter
    screenName: pill.screenName
    firstFiveOnly: true
    s: pill.s
    stickW: 13 * pill.s
    dotW: 4 * pill.s
    gap: 3 * pill.s
}
            Rectangle {
                visible: pill.specialView === ""
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 12 * pill.s
                color: Theme.hairSoft
            }

            /* CLOCK */
            Item {
                id: restKanji
                visible: pill.specialView === ""
                anchors.verticalCenter: parent.verticalCenter
                width: 17 * pill.s
                height: 17 * pill.s

                Text {
                    anchors.centerIn: parent
                    visible: Flags.showGlyphs
                    text: "時"
                    color: Theme.cream
                    font.family: Theme.fontJp
                    font.weight: Font.Medium
                    font.pixelSize: 15 * pill.s
                }

                GlyphIcon {
                    anchors.centerIn: parent
                    visible: !Flags.showGlyphs
                    width: 17 * pill.s
                    height: 17 * pill.s
                    name: "clock"
                    color: Theme.cream
                    stroke: 1.7
                }
            }

             Item {
    id: restClockSlot
    visible: pill.specialView === ""
    anchors.verticalCenter: parent.verticalCenter
    width: clockRow.implicitWidth
    height: 18 * pill.s

    Row {
        id: clockRow
        anchors.verticalCenter: parent.verticalCenter
        spacing: 7 * pill.s

        Text {
            id: restClockText
            anchors.verticalCenter: parent.verticalCenter
            text: clock.hhmm
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 16 * pill.s
            font.weight: Font.DemiBold
            font.features: ({ "tnum": 1 })
        }

    }
}

             Rectangle {
                visible: pill.specialView === ""
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 12 * pill.s
                color: Theme.hairSoft
            }

            /* APPS */
            Text {
                id: restAppsText
                visible: pill.specialView === ""
                anchors.verticalCenter: parent.verticalCenter

                text: {
                    var all = Hyprland.toplevels.values;
                    var names = [];
                    var seen = ({});
                    var ws = restWs.activeName;

                    for (var i = 0; i < all.length; i++) {
                        var t = all[i];
                        if (!t || !t.workspace || String(t.workspace.id) !== String(ws))
                            continue;

                        var cls = "";
                        if (t.lastIpcObject && t.lastIpcObject.class)
                            cls = String(t.lastIpcObject.class);
                        else if (t.wayland && t.wayland.appId)
                            cls = String(t.wayland.appId);

                        if (!cls || seen[cls])
                            continue;

                        seen[cls] = true;

                        var label = cls;
                        var apps = DesktopEntries.applications.values;

                        for (var j = 0; j < apps.length; j++) {
                            var e = apps[j];
                            if (!e)
                                continue;

                            var eid = String(e.id || "");
                            var ename = String(e.name || "");

                            if (eid.toLowerCase() === cls.toLowerCase()) {
                                if (ename)
                                    label = ename;
                                break;
                            }
                        }

                        if (label === cls) {
                            label = label
                                .replace(/^app[.]/i, "")
                                .replace(/^org[.]/i, "")
                                .replace(/^com[.]/i, "")
                                .replace(/^net[.]/i, "")
                                .replace(/[._-]+/g, " ");

                            label = label.replace(/\b\w/g, function(c) {
                                return c.toUpperCase();
                            });
                        }

                        names.push(label);
                    }

                    if (names.length <= 3)
                        return names.join(" · ");

                    return names.slice(0, 3).join(" · ")
                        + " +" + (names.length - 3);
                }

                color: Theme.subtle
                font.family: Theme.font
                font.pixelSize: 9.5 * pill.s
                font.weight: Font.Medium
                elide: Text.ElideRight
                width: Math.min(210 * pill.s, implicitWidth)
            }
        }


    }

    WaybarTheme.Waybar {
        id: waybarTheme
        anchors.fill: parent
        z: 40
        visible: pill.waybar
        pill: pill
        clock: pill.waybarClock
    }

    Item {
        id: mainDisplayFace
        anchors.fill: parent
        visible: pill.specialView === "" && pill.mode === "rest" && !pill.waybar
        opacity: visible ? Math.pow(pill.morphCloseness, 1.5) : 0

        Item {
            id: stripFace
            visible: Flags.mainDisplay === "strip"
            anchors.fill: parent

            Row {
                id: stripLeft
                anchors.left: parent.left
                anchors.leftMargin: 18 * pill.s
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12 * pill.s

                Workspaces {
                    id: stripWs
                    anchors.verticalCenter: parent.verticalCenter
                    screenName: pill.screenName
                    firstFiveOnly: true
                    s: pill.s
                    stickW: 13 * pill.s
                    dotW: 4 * pill.s
                    gap: 3 * pill.s
                }


            }

            Row {
                id: stripRight
                anchors.right: parent.right
                anchors.rightMargin: 18 * pill.s
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12 * pill.s

                Row {
                    id: stripNowPlaying
                    visible: Players.playing && Players.title.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7 * pill.s

                    Item {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22 * pill.s
                        height: 22 * pill.s

                        Rectangle {
                            anchors.fill: parent
                            radius: 6 * pill.s
                            color: Theme.frameBg
                            visible: Players.artUrl.length === 0
                        }

                        Image {
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            source: Players.artUrl
                            sourceSize.width: 384
                            visible: source !== ""
                            mipmap: true
                        }

                        GlyphIcon {
                            anchors.centerIn: parent
                            width: 15 * pill.s
                            height: 15 * pill.s
                            name: "music"
                            color: Theme.iconDim
                            stroke: 1.6
                            visible: Players.artUrl.length === 0
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Players.title
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 10.5 * pill.s
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                        width: Math.min(190 * pill.s, implicitWidth)
                    }
                }

                Item {
                    visible: Flags.musicViz && Cava.active
                    anchors.verticalCenter: parent.verticalCenter
                    width: visible ? 32 * pill.s : 0
                    height: 18 * pill.s

                    MusicBars {
                        anchors.centerIn: parent
                        s: pill.s
                        span: 17
                    }
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: 15 * pill.s
                    color: Theme.hairSoft
                }

                Item {
                    id: stripWifiBars
                    visible: pill.wifiDev !== null
                    anchors.verticalCenter: parent.verticalCenter
                    width: visible ? 16 * pill.s : 0
                    height: 15 * pill.s

                    Row {
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 2 * pill.s

                        Repeater {
                            model: 4
                            delegate: Rectangle {
                                required property int index
                                width: 2.5 * pill.s
                                height: (5 + index * 3) * pill.s
                                radius: 1 * pill.s
                                anchors.bottom: parent.bottom
                                color: pill.wifiOn && pill.wifiActive !== null
                                       && pill.wifiLevel > index * 0.25
                                       ? pill.wifiSignalColor
                                       : Qt.alpha(pill.wifiSignalColor, 0.25)
                            }
                        }
                    }
                }

                GlyphIcon {
                    id: stripBluetoothIcon
                    visible: pill.headphonesConnected
                             || (pill.btAdapter !== null && pill.btOn)
                    anchors.verticalCenter: parent.verticalCenter
                    width: visible ? 16 * pill.s : 0
                    height: 16 * pill.s
                    name: pill.headphonesConnected ? "headphones" : "bluetooth"
                    color: pill.headphonesConnected ? Theme.cream : Theme.iconDim
                    stroke: 1.7
                }

                GlyphIcon {
                    id: stripNotificationIcon
                    visible: Notifs.unread > 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: visible ? 17 * pill.s : 0
                    height: 17 * pill.s
                    name: "bell"
                    color: Theme.flameGlow
                    stroke: 1.7
                }


                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Qt.formatDate(clock.now, "d MMM")
                    color: Theme.dim
                    font.family: Theme.font
                    font.pixelSize: 11 * pill.s
                    font.weight: Font.DemiBold
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: clock.hhmm
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 17 * pill.s
                    font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                }

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    Text {
                        anchors.centerIn: parent
                        visible: Flags.showGlyphs
                        text: "時"
                        color: Theme.cream
                        font.family: Theme.fontJp
                        font.weight: Font.Medium
                        font.pixelSize: 15 * pill.s
                    }

                    GlyphIcon {
                        anchors.centerIn: parent
                        visible: !Flags.showGlyphs
                        width: 16 * pill.s
                        height: 16 * pill.s
                        name: "clock"
                        color: Theme.cream
                        stroke: 1.7
                    }
                }
            }
            Row {
                id: stripTimerFace
                visible: pill.countdownEngaged
                anchors.centerIn: parent
                spacing: 6 * pill.s
                z: 2
                                Text {
                    id: stripTimerTime
                    anchors.verticalCenter: parent.verticalCenter
                    text: pill.countdownText(Countdown.remaining)
                    color: "#78B8F5"
                    font.family: Theme.fontMono
                    font.pixelSize: 16 * pill.s
                    font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Countdown.paused
                    text: "PAUSED"
                    color: "#9CB5D0"
                    font.family: Theme.font
                    font.pixelSize: 8 * pill.s
                    font.weight: Font.Bold
                }
            }
        }
        // Dynamic display: clock at rest, countdown while armed, player while audio plays.
        Item {
            id: customDynamicFace
            visible: (Flags.mainDisplay === "custom" || ((Flags.mainDisplay === "minimal" || Flags.mainDisplay === "classic" || Flags.mainDisplay === "system") && Players.playing)) && !pill.clipboardToastActive
            anchors.centerIn: parent
            implicitWidth: Players.playing ? playerFace.implicitWidth
                : (pill.countdownEngaged ? timerFace.implicitWidth : clockFace.implicitWidth)
            implicitHeight: Math.max(clockFace.implicitHeight, timerFace.implicitHeight, playerFace.implicitHeight)
            width: implicitWidth
            height: implicitHeight

            Row {
                id: clockFace
                visible: !Players.playing && !pill.countdownEngaged
                anchors.centerIn: parent
                spacing: 8 * pill.s

                Item {
                    width: 17 * pill.s
                    height: 17 * pill.s
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        anchors.centerIn: parent
                        visible: Flags.showGlyphs
                        text: "時"
                        color: Theme.cream
                        font.family: Theme.fontJp
                        font.weight: Font.Medium
                        font.pixelSize: 15 * pill.s
                    }

                    GlyphIcon {
                        anchors.centerIn: parent
                        visible: !Flags.showGlyphs
                        width: 17 * pill.s
                        height: 17 * pill.s
                        name: "clock"
                        color: Theme.cream
                        stroke: 1.7
                    }
                }

                Text {
                    id: clockTime
                    anchors.verticalCenter: parent.verticalCenter
                    text: clock.hhmm
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 16 * pill.s
                    font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                }
            }

            Row {
                id: timerFace
                visible: !Players.playing && pill.countdownEngaged
                anchors.centerIn: parent
                spacing: 7 * pill.s

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "時"
                    color: "#78B8F5"
                    font.family: Theme.fontJp
                    font.weight: Theme.fontJpWeight
                    font.pixelSize: 16 * pill.s
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: pill.countdownText(Countdown.remaining)
                    color: "#78B8F5"
                    font.family: Theme.fontMono
                    font.pixelSize: 16 * pill.s
                    font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Countdown.paused
                    text: "PAUSED"
                    color: Theme.dim
                    font.family: Theme.font
                    font.pixelSize: 8.5 * pill.s
                    font.weight: Font.Bold
                    font.letterSpacing: 0.7 * pill.s
                }
            }

            Row {
                id: playerFace
                visible: Players.playing
                anchors.centerIn: parent
                spacing: 7 * pill.s

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 24 * pill.s
                    height: 24 * pill.s
                    radius: 6 * pill.s
                    color: Theme.tileBg
                    clip: true

                    Image {
                        id: customTrackArt
                        anchors.fill: parent
                        source: Players.artUrl
                        sourceSize.width: 96
                        sourceSize.height: 96
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        visible: status === Image.Ready
                    }

                    GlyphIcon {
                        anchors.centerIn: parent
                        visible: customTrackArt.status !== Image.Ready
                        width: 14 * pill.s
                        height: 14 * pill.s
                        name: "music"
                        color: Theme.iconDim
                        stroke: 1.7
                    }
                }

                Marquee {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 150 * pill.s
                    text: Players.title.length > 0 ? Players.title : Players.serviceLabel
                    color: Theme.cream
                    pixelSize: 11.5 * pill.s
                    weight: Font.DemiBold
                    active: Players.playing
                }

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Flags.musicViz && Cava.active ? 14 * pill.s : 0
                    height: 18 * pill.s
                    visible: width > 0

                    MusicBars {
                        anchors.centerIn: parent
                        s: pill.s
                        span: 17
                    }
                }

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: pill.countdownEngaged ? musicTimerRow.implicitWidth : 0
                    height: 16 * pill.s
                    visible: width > 0

                    Row {
                        id: musicTimerRow
                        anchors.centerIn: parent
                        spacing: 4 * pill.s

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "時"
                            color: "#78B8F5"
                            font.family: Theme.fontJp
                            font.weight: Theme.fontJpWeight
                            font.pixelSize: 10 * pill.s
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: pill.countdownText(Countdown.remaining)
                            color: "#78B8F5"
                            font.family: Theme.fontMono
                            font.pixelSize: 10.5 * pill.s
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                        }
                    }
                }
            }
        }

        // Self-dismisses after a short moment and never enters the notification system.
        Row {
            id: customCopyToast
            // Keep the row alive while opacity animates, so the fade-out completes.
            visible: Flags.mainDisplay === "custom" || Flags.mainDisplay === "minimal" || Flags.mainDisplay === "classic" || Flags.mainDisplay === "system"
            opacity: pill.clipboardToastActive ? 1 : 0
            scale: pill.clipboardToastActive ? 1 : 0.94
            anchors.centerIn: parent
            spacing: 7 * pill.s

            Behavior on opacity {
                NumberAnimation { duration: Motion.standard; easing.type: Easing.OutCubic }
            }
            Behavior on scale {
                NumberAnimation { duration: Motion.standard; easing.type: Easing.OutBack }
            }

            GlyphIcon {
                anchors.verticalCenter: parent.verticalCenter
                width: 14 * pill.s
                height: 14 * pill.s
                name: "check"
                color: Theme.vermLit
                stroke: 2
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Copied to clipboard"
                color: Theme.cream
                font.family: Theme.font
                font.pixelSize: 11.5 * pill.s
                font.weight: Font.DemiBold
            }
        }

        Row {
            id: minimalFace
            visible: Flags.mainDisplay === "minimal" && !Players.playing && !pill.clipboardToastActive
            anchors.centerIn: parent
            spacing: 8 * pill.s

            // Fixed workspace slots 1–5 on the left.
            Workspaces {
                id: statusWorkspaces
                anchors.verticalCenter: parent.verticalCenter
                screenName: pill.screenName
                s: pill.s
                firstFiveOnly: true
                stickW: 10 * pill.s
                dotW: 4 * pill.s
                gap: 3 * pill.s
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1 * pill.s
                height: 13 * pill.s
                color: Theme.hairSoft
            }

            // Clock in the centre group.
            Text {
                id: minimalTimeText
                anchors.verticalCenter: parent.verticalCenter
                text: pill.countdownEngaged ? pill.countdownText(Countdown.remaining) : clock.hhmm
                color: pill.countdownEngaged ? "#78B8F5" : Theme.cream
                font.family: Theme.font
                font.pixelSize: 16 * pill.s
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1 * pill.s
                height: 13 * pill.s
                color: Theme.hairSoft
            }

            // Network status on the right: four cellular-style signal bars,
            // then Bluetooth or headphones when an audio headset is active.
            Row {
                id: minimalConnectivity
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7 * pill.s

                Item {
                    id: statusWifiBars
                    visible: pill.wifiDev !== null
                    width: visible ? 16 * pill.s : 0
                    height: 15 * pill.s

                    Row {
                        anchors.fill: parent
                        spacing: 1.4 * pill.s

                        Repeater {
                            model: [5, 8, 11, 14]

                            delegate: Rectangle {
                                required property int index
                                required property var modelData
                                readonly property bool lit:
                                    pill.wifiOn && pill.wifiActive !== null
                                    && pill.wifiLevel > index * 0.25

                                width: 2.5 * pill.s
                                height: lit ? modelData * pill.s : 2.5 * pill.s
                                anchors.bottom: parent.bottom
                                radius: width / 2
                                color: lit
                                    ? pill.wifiSignalColor
                                    : Qt.alpha(pill.wifiSignalColor, 0.16)

                                Behavior on height {
                                    NumberAnimation {
                                        duration: Motion.fast
                                        easing.type: Motion.easeStandard
                                    }
                                }

                                Behavior on color {
                                    ColorAnimation { duration: Motion.fast }
                                }
                            }
                        }
                    }
                }

                GlyphIcon {
                    id: statusBluetoothIcon
                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.headphonesConnected || (pill.btAdapter !== null && pill.btOn)
                    width: visible ? 16 * pill.s : 0
                    height: 16 * pill.s
                    name: pill.headphonesConnected ? "headphones" : "bluetooth"
                    color: pill.headphonesConnected ? Theme.cream : Theme.iconDim
                    stroke: 1.7
                }
            }
        }

        Row {
            id: classicFace
            visible: Flags.mainDisplay === "classic" && !Players.playing && !pill.clipboardToastActive
            anchors.centerIn: parent
            spacing: 9 * pill.s

            Text {
                visible: pill.specialView === "" && Flags.mainDisplay === "classic"
                anchors.verticalCenter: parent.verticalCenter
                text: clock.date
                color: Theme.dim
                font.family: Theme.font
                font.pixelSize: 11 * pill.s
                font.weight: Font.DemiBold
            }

            Text {
                id: classicTimerKanji
                visible: pill.specialView === "" && pill.countdownEngaged
                anchors.verticalCenter: parent.verticalCenter
                text: "時"
                color: "#78B8F5"
                font.family: Theme.fontJp
                font.weight: Font.Medium
                font.pixelSize: 13 * pill.s
            }
            Text {
                visible: pill.specialView === "" && Flags.mainDisplay === "classic"
                anchors.verticalCenter: parent.verticalCenter
                text: pill.countdownEngaged ? pill.countdownText(Countdown.remaining) : clock.hhmm
                color: pill.countdownEngaged ? "#78B8F5" : Theme.cream
                font.family: Theme.font
                font.pixelSize: 16 * pill.s
                font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
            }
        }
        Row {
            id: systemFace
            visible: Flags.mainDisplay === "system" && !Players.playing && !pill.clipboardToastActive
            anchors.centerIn: parent
            spacing: 9 * pill.s

            Text {
                visible: pill.specialView === "" && Flags.mainDisplay === "system"
                anchors.verticalCenter: parent.verticalCenter
                text: clock.loc.toString(clock.now, "ddd")
                color: Theme.dim
                font.family: Theme.font
                font.pixelSize: 11 * pill.s
                font.weight: Font.DemiBold
            }

            Text {
                id: systemTimerKanji
                visible: pill.specialView === "" && pill.countdownEngaged
                anchors.verticalCenter: parent.verticalCenter
                text: "時"
                color: "#78B8F5"
                font.family: Theme.fontJp
                font.weight: Font.Medium
                font.pixelSize: 12.5 * pill.s
            }
            Text {
                visible: pill.specialView === "" && Flags.mainDisplay === "system"
                anchors.verticalCenter: parent.verticalCenter
                text: pill.countdownEngaged ? pill.countdownText(Countdown.remaining) : clock.hhmm
                color: pill.countdownEngaged ? "#78B8F5" : Theme.cream
                font.family: Theme.font
                font.pixelSize: 15 * pill.s
                font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
            }

            Text {
                visible: pill.specialView === "" && Flags.mainDisplay === "system"
                    && ws.activeName !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: ws.activeName
                color: Theme.vermLit
                font.family: Theme.font
                font.pixelSize: 11 * pill.s
                font.weight: Font.Bold
                font.features: { "tnum": 1 }
            }

            Text {
                visible: pill.specialView === "" && Flags.mainDisplay === "system"
                anchors.verticalCenter: parent.verticalCenter
                text: kbLayout.code
                color: Theme.dim
                font.family: Theme.font
                font.pixelSize: 11 * pill.s
                font.weight: Font.DemiBold
            }

            Row {
                visible: pill.specialView === "" && Flags.mainDisplay === "system"
                    && Battery.present
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3 * pill.s

                GlyphIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Battery.charging
                    width: 10 * pill.s
                    height: 10 * pill.s
                    name: "bolt"
                    color: Battery.low ? Theme.vermLit : Theme.dim
                    stroke: 1.6
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Battery.pct + "%"
                    color: Battery.low ? Theme.vermLit : Theme.dim
                    font.family: Theme.font
                    font.pixelSize: 11 * pill.s
                    font.weight: Font.DemiBold
                    font.features: { "tnum": 1 }
                }
            }
        }

    }

    Item {
        id: hover
        anchors.fill: parent
        opacity: pill.mode === "hover" ? Math.pow(pill.morphCloseness, 1.2) : 0
        visible: !pill.waybar
        Behavior on opacity { NumberAnimation { duration: pill.mode === "hover" ? Motion.fast : 40 } }

        readonly property bool live: pill.mode === "hover"

        Row {
            id: hoverRow
            anchors.centerIn: parent
            spacing: 20 * pill.s

            Workspaces {
                id: ws
                anchors.verticalCenter: parent.verticalCenter
                width: implicitWidth
                screenName: pill.screenName
                s: pill.s
                gap: 8 * pill.s
                enabled: hover.live
                onHoverIndexChanged: if (hoverIndex >= 0) {
                    pill.soulTarget = "ws";
                    pill.soulWsIndex = hoverIndex;
                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 22 * pill.s
                color: Theme.hair
            }

            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: hoverClock.implicitWidth
                height: hoverClock.implicitHeight

                Column {
                    id: hoverClock
                    anchors.centerIn: parent
                    spacing: 2 * pill.s
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: clock.hhmm
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 18 * pill.s
                        font.weight: Font.DemiBold
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: clock.date
                        color: Theme.dim
                        font.family: Theme.font
                        font.pixelSize: 8.5 * pill.s
                        font.weight: Font.Medium
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.6 * pill.s
                    }
                }

                MouseArea {
                    anchors.centerIn: parent
                    width: hoverClock.implicitWidth + 22 * pill.s
                    height: hoverClock.implicitHeight + 10 * pill.s
                   enabled: true
                    cursorShape: Qt.PointingHandCursor
onClicked: {
    pill.requestSurface("calendar")
}                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 22 * pill.s
                color: Theme.hair
            }

            Row {
                id: statusRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12 * pill.s

                Row {
                    id: weatherGlance
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Weather.ready
                    spacing: 5 * pill.s

                    HoverHandler {
                        cursorShape: Qt.PointingHandCursor
                        enabled: hover.live
                    }
                    TapHandler {
                        enabled: hover.live
 onTapped: pill.requestSurface("weather")
                     }

                    GlyphIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16 * pill.s
                        height: 16 * pill.s
                        name: Weather.glyphFor(Weather.codeNow, Weather.isDay)
                        color: Theme.subtle
                        stroke: 1.8
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Weather.tempNow + "°"
                        color: Theme.subtle
                        font.family: Theme.font
                        font.pixelSize: 12.5 * pill.s
                        font.weight: Font.Medium
                        font.features: { "tnum": 1 }
                    }
                }

                MinimizedTray {
                    id: minimized
                    anchors.verticalCenter: parent.verticalCenter
                    s: pill.s
                    screenName: pill.screenName
                    enabled: hover.live
                    visible: count > 0
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: minimized.count > 0
                    width: 1
                    height: 14 * pill.s
                    color: Theme.hair
                    opacity: 0.7
                }

                Tray {
                    anchors.verticalCenter: parent.verticalCenter
                    s: pill.s
                    barWindow: pill.barWindow
                    enabled: hover.live
                }

                Item {
                    id: dndIcon
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Flags.dnd
                    width: 16 * pill.s
                    height: 16 * pill.s

                    Shape {
                        id: dndShape

                        width: 16
                        height: 16
                        scale: pill.s
                        transformOrigin: Item.TopLeft
                        x: dndShape.boundingRect.width > 0
                           ? dndIcon.width / 2 - (dndShape.boundingRect.x + dndShape.boundingRect.width / 2) * pill.s
                           : (dndIcon.width - 16 * pill.s) / 2
                        y: dndShape.boundingRect.height > 0
                           ? dndIcon.height / 2 - (dndShape.boundingRect.y + dndShape.boundingRect.height / 2) * pill.s
                           : (dndIcon.height - 16 * pill.s) / 2
                        preferredRendererType: Shape.CurveRenderer

                        ShapePath {
                            strokeColor: Theme.vermLit
                            strokeWidth: 1.5
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            startX: 5.2; startY: 12.2
                            PathLine { x: 12.2; y: 12.2 }
                            PathLine { x: 12.2; y: 7.2 }
                            PathCubic {
                                control1X: 12.2; control1Y: 5.4
                                control2X: 11.2; control2Y: 4.0
                                x: 9.5; y: 3.5
                            }
                        }
                        ShapePath {
                            strokeColor: Theme.vermLit
                            strokeWidth: 1.5
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            startX: 6.8; startY: 13.6
                            PathLine { x: 9.2; y: 13.6 }
                        }
                        ShapePath {
                            strokeColor: Theme.vermLit
                            strokeWidth: 1.6
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            startX: 3.2; startY: 2.8
                            PathLine { x: 13.0; y: 13.4 }
                        }
                    }
                }

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.wifiDev !== null || pill.btAdapter !== null || Battery.present
                    spacing: 12 * pill.s

                    Item {
                        id: wifiIcon
                        anchors.verticalCenter: parent.verticalCenter
                        visible: pill.wifiDev !== null
                        width: 15 * pill.s
                        height: 15 * pill.s

                        WifiGlyph {
                            anchors.centerIn: parent
                            s: pill.s
                            level: pill.wifiLevel
                            on: pill.wifiOn
                            stroke: 1.7
                        }

                        MouseArea {
                            id: wifiArea
                            anchors.fill: parent
                            anchors.margins: -6 * pill.s
                            hoverEnabled: true
                            enabled: hover.live
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: (e) => {
                                if (e.button === Qt.RightButton) {
                                    if (typeof Networking !== "undefined" && Networking)
                                        Networking.wifiEnabled = !Networking.wifiEnabled;
                                    return;
                                }
                                pill.requestSurface("wifi");
                            }
                            onContainsMouseChanged: if (containsMouse) pill.soulTarget = "wifi"
                        }
                    }

                    Item {
                        id: btIcon
                        anchors.verticalCenter: parent.verticalCenter
                        visible: pill.btAdapter !== null
                        width: 15 * pill.s
                        height: 15 * pill.s

                        GlyphIcon {
                            anchors.fill: parent
                            name: "bluetooth"
                            color: btArea.containsMouse ? Theme.cream
                                : (pill.btOn ? Theme.iconDim : Qt.alpha(Theme.iconDim, 0.4))
                            stroke: 1.7
                        }

                        MouseArea {
                            id: btArea
                            anchors.fill: parent
                            anchors.margins: -6 * pill.s
                            hoverEnabled: true
                            enabled: hover.live
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: (e) => {
                                if (e.button === Qt.RightButton) {
                                    if (pill.btAdapter)
                                        pill.btAdapter.enabled = !pill.btAdapter.enabled;
                                    return;
                                }
                                pill.requestSurface("bt");
                            }
                            onContainsMouseChanged: if (containsMouse) pill.soulTarget = "bt"
                        }
                    }

                    Item {
                        id: batteryIcon
                        anchors.verticalCenter: parent.verticalCenter
                        visible: Battery.present
                        width: battPct.implicitWidth
                        height: 17 * pill.s

                        Text {
                            id: battPct
                            anchors.centerIn: parent
                            text: Battery.pct + "%"
                            color: Battery.low ? Theme.vermLit : (Battery.charging ? Theme.flameGlow : Theme.subtle)
                            font.family: Theme.font
                            font.pixelSize: 13 * pill.s
                            font.weight: Battery.charging ? Font.DemiBold : Font.Medium
                            font.features: { "tnum": 1 }
                        }

                        MouseArea {
                            id: batteryArea
                            anchors.fill: parent
                            anchors.margins: -6 * pill.s
                            hoverEnabled: true
                            enabled: hover.live
                            cursorShape: Qt.PointingHandCursor
                            onClicked: pill.requestSurface("battery")
                            onContainsMouseChanged: if (containsMouse) pill.soulTarget = "battery"
                        }
                    }
                }

                Item {
                    id: inboxIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "inbox"
                        color: inboxArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    Rectangle {
                        visible: Notifs.unread > 0
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: -2 * pill.s
                        anchors.rightMargin: -2 * pill.s
                        width: 5 * pill.s
                        height: 5 * pill.s
                        radius: width / 2
                        color: Theme.flameGlow
                    }

                    MouseArea {
                        id: inboxArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("link")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "inbox"
                    }
                }

                Item {
                    id: beatsIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "music"
                        color: beatsArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: beatsArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("beats")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "beats"
                    }
                }

                Item {
                    id: mixerIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "mixer"
                        color: mixerArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: mixerArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("mixer")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "mixer"
                    }
                }

                Item {
                    id: sysmonIcon
                    visible: Flags.pillShowSysmon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "monitor"
                        color: sysmonArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: sysmonArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("sysmon")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "sysmon"
                    }
                }

                Item {
                    id: recorderIcon
                    visible: Flags.pillShowRecorder
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        visible: !ScreenRec.recording
                        name: "video"
                        color: recorderArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        visible: ScreenRec.recording
                        width: 12 * pill.s
                        height: 12 * pill.s
                        radius: width / 2
                        color: Theme.verm
                        SequentialAnimation on opacity {
                            running: ScreenRec.recording
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.4; duration: 500; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1; duration: 500; easing.type: Easing.InOutSine }
                        }
                    }

                    MouseArea {
                        id: recorderArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (e) => {
                            if (e.button === Qt.RightButton) {
                                if (ScreenRec.recording)
                                    ScreenRec.stop();
                                return;
                            }
                            pill.requestSurface("recorder");
                        }
                        onDoubleClicked: (e) => {
                            if (e.button === Qt.LeftButton && ScreenRec.recording)
                                ScreenRec.stop();
                        }
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "recorder"
                    }
                }

                Item {
                    id: wallpaperIcon
                    visible: Flags.pillShowWallpaper
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "wallpaper"
                        color: wallpaperArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: wallpaperArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("wallpaper")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "wallpaper"
                    }
                }

                Item {
                    id: timerIcon
                    visible: Flags.pillShowTimer
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "clock"
                        color: pill.countdownEngaged
                            ? "#78B8F5"
                            : (timerArea.containsMouse ? Theme.cream : Theme.iconDim)
                        stroke: 1.7
                    }

                    Rectangle {
                        anchors.right: parent.right
                        anchors.top: parent.top
                        width: 5 * pill.s
                        height: 5 * pill.s
                        radius: width / 2
                        color: "#78B8F5"
                        visible: pill.countdownEngaged
                    }

                    MouseArea {
                        id: timerArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("timer")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "timer"
                    }
                }

                Item {
                    id: scratchIcon
                    visible: Flags.pillShowScratch
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "type"
                        color: scratchArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }
                    MouseArea {
                        id: scratchArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("scratch")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "scratch"
                    }
                }

                Item {
                    id: clipboardIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "clipboard"
                        color: clipboardArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: clipboardArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("clipboard")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "clipboard"
                    }
                }



                Item {
                    id: launcherIcon
                    visible: Flags.pillShowLauncher
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "app-window"
                        color: launcherArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: launcherArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("launcher")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "launcher"
                    }
                }





                Item {
                    id: appearanceIcon
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        width: 15 * pill.s
                        height: 15 * pill.s
                        anchors.centerIn: parent
                        name: "cog"
                        color: appearanceArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.6
                    }

                    MouseArea {
                        id: appearanceArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("appearance")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "appearance"
                    }
                }



                Item {
                    id: powerIcon
                    visible: Flags.pillShowPower
                    anchors.verticalCenter: parent.verticalCenter
                    width: 17 * pill.s
                    height: 17 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "shutdown"
                        color: powerArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: powerArea
                        anchors.fill: parent
                        anchors.margins: -6 * pill.s
                        hoverEnabled: true
                        enabled: hover.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestSurface("power")
                        onContainsMouseChanged: if (containsMouse) pill.soulTarget = "power"
                    }
                }
            }
        }
    }

    /**
     * Morphing surfaces, one lazy Loader each (see surfaceItem). Eager,
     * they dominated startup and per-monitor RAM; now a surface is built
     * on first open. The Memory Saver releases only the static allowlist;
     * complex views stay cached. Each loader fills the pill so
     * the PillSurface inside anchors exactly as it did as a direct child.
     *
     * The hot trio preloads shortly after startup: the mixer needs its Pipewire
     * trackers bound before it looks right, so a cold first open visibly popped
     * faders in. Startup itself stays light.
     */
    Timer {
        interval: 2500
        // Keep the warm cache on one startup monitor; other monitors
        // create these surfaces lazily when the user first opens them.
        running: pill.preloadSurfaces
        onTriggered: {
            ldMixer.active = true;
            ldMedia.active = true;
            ldLink.active = true;
        }
    }

Item {
    id: surfaceHost
    x: pill.waybar && pill.waybarPopupName ? pill.waybarPopupX : 0
    y: pill.waybar && pill.waybarPopupName ? pill.waybarPopupY : 0
    width: pill.waybar && pill.waybarPopupName ? pill.waybarPopupW : pill.width
    height: pill.waybar && pill.waybarPopupName ? pill.waybarPopupH : pill.height
    visible: pill.waybar && pill.surfaceOpen
    z: 60

    opacity: pill.waybar ? (pill.surfaceOpen ? 1 : 0) : 1
    Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
    transformOrigin: Item.Top
    scale: pill.waybar ? (pill.surfaceOpen ? 1 : 0.97) : 1
    Behavior on scale { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
    transform: Translate {
        y: pill.waybar ? (pill.surfaceOpen ? 0 : -10 * pill.s) : 0
        Behavior on y { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
    }

    Rectangle {
        anchors.fill: parent
        visible: pill.waybar
        radius: 16 * pill.s
        color: pill.waybarPanel
        border.width: 1
        border.color: Theme.hairSoft
    }
}    Loader {
        id: ldMixer
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Mixer {
            s: pill.s
            open: pill.mixerOpen
            morphCloseness: pill.morphCloseness
        }
    }

    Loader {
        id: ldScratch
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Scratchpad {
            s: pill.s
            open: pill.scratchOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldTimer
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: TimerSurface {
            s: pill.s
            open: pill.timerOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldCalendar
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Calendar {
            s: pill.s
            open: pill.calendarOpen
            morphCloseness: pill.morphCloseness
        }
    }

    Loader {
        id: ldWeather
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Flags.styleWeather === "breeze"
            ? weatherBreezeComponent : weatherDefaultComponent
    }

    Component {
        id: weatherDefaultComponent
        WeatherSurface {
            s: pill.s
            open: pill.weatherOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Component {
        id: weatherBreezeComponent
        WeatherSurfaceBreeze {
            s: pill.s
            open: pill.weatherOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldLauncher
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Launcher {
            s: pill.s
            open: pill.launcherOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldClip
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Clipboard {
            s: pill.s
            open: pill.clipboardOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldWall
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Wallpaper {
            s: pill.s
            open: pill.wallpaperOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldPower
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Power {
            s: pill.s
            open: pill.powerOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldMedia
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Media {
            s: pill.s
            open: pill.mediaOpen
            morphCloseness: pill.morphCloseness
            topFlat: (pill.mode === "game" || pill.stripBar) ? 1 : 0
            pinned: pill.pinned
            onRequestClose: pill.requestClose()
            onRequestPin: pill.forcePinned = !pill.forcePinned
            onRequestExpand: {
                pill.requestClose();
                pill.hoverLatch = true;
            }
        }
    }


    Loader {
        id: ldBeats
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Beats {
            s: pill.s
            open: pill.beatsOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldLink
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Link {
            s: pill.s
            open: pill.linkOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldWifi
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: WifiSurface {
            s: pill.s
            open: pill.wifiOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldBt
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: BtSurface {
            s: pill.s
            open: pill.btOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldBattery
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: BatterySurface {
            s: pill.s
            open: pill.batteryOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldRecorder
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Recorder {
            s: pill.s
            screenName: pill.screenName
            open: pill.recorderOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldSysmon
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: SysmonSurface {
            s: pill.s
            open: pill.sysmonOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldAppearance
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Appearance {
            s: pill.s
            open: pill.appearanceOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldDisplay
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: DisplaySurface {
            s: pill.s
            open: pill.displayOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldTheme
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: ThemeSurface {
            s: pill.s
            open: pill.themeOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldInterface
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: InterfaceSurface {
            s: pill.s
            open: pill.interfaceOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldRightClick
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: RightClickSurface {
            s: pill.s
            open: pill.rightclickOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldStyles
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: SurfaceStyles {
            s: pill.s
            open: pill.surfacestylesOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldDock
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: DockSurface {
            s: pill.s
            open: pill.dockOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Loader {
        id: ldCalendarSettings
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: CalendarSettings {
            s: pill.s
            open: pill.calendarSettingsOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldProfile
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: Profile {
            s: pill.s
            open: pill.profileOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldFontpicker
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: FontPicker {
            s: pill.s
            open: pill.fontpickerOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldWallpaperSettings
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: WallpaperSettings {
            s: pill.s
            open: pill.wallpaperSettingsOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
            onRequestSurface: (name) => pill.requestSurface(name)
        }
    }

    Loader {
        id: ldModules
        parent: pill.waybar ? surfaceHost : pill
        active: false
        anchors.fill: parent
        sourceComponent: ModulesSurface {
            s: pill.s
            open: pill.modulesOpen
            morphCloseness: pill.morphCloseness
            onRequestClose: pill.requestClose()
        }
    }

    Row {
        id: stripCopyToast
        anchors.centerIn: parent
        spacing: 7 * pill.s
        visible: Flags.mainDisplay === "strip" && pill.clipboardToastActive
                 && pill.mode === "copyToast"
        opacity: visible ? 1 : 0

        Behavior on opacity {
            NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard }
        }

        GlyphIcon {
            anchors.verticalCenter: parent.verticalCenter
            width: 14 * pill.s
            height: 14 * pill.s
            name: "check"
            color: Theme.vermLit
            stroke: 2
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "Copied to clipboard"
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 11.5 * pill.s
            font.weight: Font.DemiBold
        }
    }

    Osd {
        id: osd
        anchors.fill: parent
        anchors.topMargin: 12 * pill.s
        anchors.leftMargin: 18 * pill.s
        anchors.rightMargin: 18 * pill.s
        anchors.bottomMargin: 12 * pill.s
        s: pill.s
        screenName: pill.screenName
        suppressed: pill.surfaceOpen || pill.held
        expanded: pill.expanded
        enabled: pill.mode === "osd"
        opacity: pill.mode === "osd" ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity {
            NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard }
        }
    }

    Loader {
        id: toastLoader
        active: pill.toastActive && !pill.waybar
        anchors.fill: parent
        anchors.topMargin: 12 * pill.s
        anchors.leftMargin: 16 * pill.s
        anchors.rightMargin: 16 * pill.s
        anchors.bottomMargin: 12 * pill.s
        enabled: pill.mode === "toast"
        opacity: pill.mode === "toast" ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity {
            NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard }
        }

        sourceComponent: Item {
            implicitHeight: toastContent.implicitHeight

            Toast {
                id: toastContent
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                s: pill.s
                live: pill.mode === "toast"
                notif: Notifs.popups.length > 0 ? Notifs.popups[Notifs.popups.length - 1] : null
            }

            Text {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                visible: Notifs.popups.length > 1
                text: "+" + (Notifs.popups.length - 1)
                color: Theme.dim
                font.family: Theme.font
                font.pixelSize: 9 * pill.s
                font.weight: Font.DemiBold
            }
        }
    }

    /**
     * Standalone quick-record source chooser. Driven by the SUPER+D keybind with
     * no recorder surface open: it grows the pill on the focused monitor only
     * (mode "quickChoose") and offers the same Screen and Window / Region picks as
     * the surface. Screen with one monitor resolves at once; several monitors flip
     * to the inline sub-choice. A pick fires ScreenRec.prepareScreen / prepareWindow
     * → targetReady → the central countdown, then closes.
     */
    Item {
        id: quickChooser
        anchors.fill: parent
        anchors.margins: 6 * pill.s
        enabled: pill.mode === "quickChoose"
        opacity: pill.mode === "quickChoose" ? Math.pow(pill.morphCloseness, 1.3) : 0
        visible: opacity > 0.01
        Behavior on opacity {
            NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard }
        }

        Row {
            id: quickSources
            anchors.fill: parent
            visible: !ScreenRec.quickScreenChoosing
            spacing: 6 * pill.s

            Repeater {
                model: [
                    { kind: "screen", label: "Screen", glyph: "monitor" },
                    { kind: "window", label: "Window / Region", glyph: "video" }
                ]

                Rectangle {
                    id: qSrcTile
                    required property var modelData
                    width: (quickSources.width - 6 * pill.s) / 2
                    height: parent.height
                    radius: 11 * pill.s
                    color: qSrcArea.containsMouse ? Qt.alpha(Theme.vermLit, 0.16) : Theme.tileBg
                    border.width: 1
                    border.color: qSrcArea.containsMouse ? Qt.alpha(Theme.vermLit, 0.5) : Theme.border
                    Behavior on color { ColorAnimation { duration: Motion.fast } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 8 * pill.s

                        GlyphIcon {
                            width: 16 * pill.s
                            height: 16 * pill.s
                            name: qSrcTile.modelData.glyph
                            color: qSrcArea.containsMouse ? Theme.vermLit : Theme.iconDim
                            stroke: 1.7
                        }
                        Text {
                            height: 16 * pill.s
                            verticalAlignment: Text.AlignVCenter
                            text: qSrcTile.modelData.label
                            color: qSrcArea.containsMouse ? Theme.cream : Theme.subtle
                            font.family: Theme.font
                            font.pixelSize: 11 * pill.s
                            font.weight: Font.Bold
                        }
                    }

                    MouseArea {
                        id: qSrcArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.quickChooseSource(qSrcTile.modelData.kind)
                    }
                }
            }
        }

        ListView {
            id: quickScreens
            anchors.fill: parent
            anchors.rightMargin: 22 * pill.s
            visible: ScreenRec.quickScreenChoosing
            orientation: ListView.Horizontal
            spacing: 6 * pill.s
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: ScreenRec.monitors

            delegate: Rectangle {
                id: qMonTile
                required property var modelData
                width: 152 * pill.s
                height: quickScreens.height
                radius: 11 * pill.s
                color: qMonArea.containsMouse ? Qt.alpha(Theme.vermLit, 0.16) : Theme.tileBg
                border.width: 1
                border.color: qMonArea.containsMouse ? Qt.alpha(Theme.vermLit, 0.5) : Theme.border
                Behavior on color { ColorAnimation { duration: Motion.fast } }

                Column {
                    anchors.centerIn: parent
                    spacing: 2 * pill.s

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: qMonTile.modelData.name
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 11.5 * pill.s
                        font.weight: Font.Bold
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: qMonTile.modelData.w + " × " + qMonTile.modelData.h
                        color: Theme.subtle
                        font.family: Theme.font
                        font.pixelSize: 9.5 * pill.s
                        font.features: { "tnum": 1 }
                    }
                }

                MouseArea {
                    id: qMonArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: pill.quickPickMonitor(qMonTile.modelData.name)
                }
            }
        }

        WheelScroller {
            flick: quickScreens
            s: pill.s
            anchors.fill: quickScreens
            visible: ScreenRec.quickScreenChoosing
        }

        GlyphIcon {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 5 * pill.s
            visible: ScreenRec.quickScreenChoosing
            width: 12 * pill.s
            height: 12 * pill.s
            name: "chevron-left"
            color: qBackArea.containsMouse ? Theme.cream : Theme.faint
            stroke: 2

            MouseArea {
                id: qBackArea
                anchors.fill: parent
                anchors.margins: -7 * pill.s
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ScreenRec.quickScreenChoosing = false
            }
        }
    }

    /**
     * Standalone pre-roll countdown toast. Shown at the pill top on the focused
     * monitor when the central countdown runs and the recorder surface is closed
     * (mode "quickCount"): a big flame-glow numeral over a small "GET READY" label.
     * Tapping cancels. The surface's own in-bar countdown covers the surface case.
     */
    Item {
        id: quickCount
        anchors.fill: parent
        enabled: pill.mode === "quickCount"
        opacity: pill.mode === "quickCount" ? Math.pow(pill.morphCloseness, 1.3) : 0
        visible: opacity > 0.01
        Behavior on opacity {
            NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard }
        }

        Column {
            anchors.centerIn: parent
            spacing: 1 * pill.s

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: ScreenRec.countdown
                color: Theme.flameGlow
                font.family: Theme.font
                font.pixelSize: 28 * pill.s
                font.weight: Font.ExtraBold
                font.features: { "tnum": 1 }
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "GET READY"
                color: Theme.dim
                font.family: Theme.font
                font.pixelSize: 8.5 * pill.s
                font.weight: Font.Bold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.6 * pill.s
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: ScreenRec.cancel()
        }
    }

}
