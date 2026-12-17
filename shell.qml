//@ pragma UseQApplication

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import "Singletons"
import "surfaces"

/**
 * Ukishima top shell. Each monitor carries two layer-shell windows:
 *
 *  - `reserve` is a zero-content strip that only claims an exclusive zone the
 *    height of the rest pill, so tiled windows always sit below the pill even
 *    while it is expanded or a surface is open.
 *  - `overlay` is a full-screen transparent Overlay layer hosting the single
 *    morphing pill anchored at top-centre. The pill never moves windows and is
 *    never re-parented; it just grows in place, so every surface grows out of
 *    the rest pill instead of popping up as a separate panel.
 *
 * Input is routed by the window mask. While the pill is collapsed the mask is
 * the pill rect only, so the rest of the screen clicks through to windows.
 * While the pill is expanded (hovered/pinned) or a surface is open the mask is
 * cleared so the whole layer catches clicks. A backdrop press dismisses, and
 * keyboard focus is taken on demand so Escape closes the open surface.
 */
ShellRoot {
    id: root

    property string openMon: ""
    property string openSurface: ""
    property string peekMon: ""
    property string warmPreloadMonitor: ""

    function refresh() {
        Hyprland.refreshMonitors();
        Hyprland.refreshWorkspaces();
        Hyprland.refreshToplevels();
    }

    property bool pendingMonitorRefresh: false
    property bool pendingWorkspaceRefresh: false
    property bool pendingToplevelRefresh: false

    function normalizeDockDisplayCompatibility() {
        var dockOnTop = Flags.dockPosition === "top-left"
            || Flags.dockPosition === "top-right";
        if (Flags.mainDisplay === "waybar" && dockOnTop) {
            console.warn("Ukishima: Waybar non è compatibile con la Dock in alto; sposto la Dock in basso.");
            Flags.dockPosition = "bottom";
        }
    }

    Connections {
        target: Flags
        function onMainDisplayChanged() { root.normalizeDockDisplayCompatibility(); }
        function onDockPositionChanged() { root.normalizeDockDisplayCompatibility(); }
    }

    function queueRefresh(monitors, workspaces, toplevels) {
        pendingMonitorRefresh = pendingMonitorRefresh || monitors;
        pendingWorkspaceRefresh = pendingWorkspaceRefresh || workspaces;
        pendingToplevelRefresh = pendingToplevelRefresh || toplevels;
        if (!modelRefreshDebounce.running)
            modelRefreshDebounce.start();
    }

    function refreshPendingModels() {
        var monitors = pendingMonitorRefresh;
        var workspaces = pendingWorkspaceRefresh;
        var toplevels = pendingToplevelRefresh;
        pendingMonitorRefresh = false;
        pendingWorkspaceRefresh = false;
        pendingToplevelRefresh = false;
        if (monitors) Hyprland.refreshMonitors();
        if (workspaces) Hyprland.refreshWorkspaces();
        if (toplevels) Hyprland.refreshToplevels();
    }

    Component.onCompleted: {
        normalizeDockDisplayCompatibility();
        refresh();
        Devices.restore();
        warmPreloadMonitor = Hyprland.focusedMonitor
            ? Hyprland.focusedMonitor.name
            : (Quickshell.screens.length > 0 ? Quickshell.screens[0].name : "");
        if (Flags.waywallenEnabled)
            Qt.callLater(function() { Waywallen.ensureStarted(); });
        void GameMode.active;
        void Dyn.surface;
    }

    /**
     * After an update relaunches the shell, raise a one-shot toast naming what
     * landed, so the apply ends in a confirmation instead of a silent restart. The
     * updater drops the marker just before it restarts; the short delay lets the
     * notification server own the bus before we post to it, and the marker is
     * removed as it is read so the toast only ever fires once.
     */
    Timer {
        interval: 2500
        running: true
        onTriggered: updatedToast.running = true
    }
    Process {
        id: updatedToast
        command: ["sh", "-c",
            "m=\"${XDG_STATE_HOME:-$HOME/.local/state}/ukishima/updated\"; [ -f \"$m\" ] || exit 0; "
            + "b=$(cat \"$m\"); rm -f \"$m\"; "
            + "gdbus call --session --dest org.freedesktop.Notifications "
            + "--object-path /org/freedesktop/Notifications "
            + "--method org.freedesktop.Notifications.Notify "
            + "Pill 0 '' 'Pill updated' \"$b\" '[]' '{}' 5000 >/dev/null 2>&1"]
    }

    PanelWindow {
        id: inhibitWin
        visible: Flags.keepAwake
        implicitWidth: 1
        implicitHeight: 1
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "ukishima-inhibit"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        anchors { top: true; left: true }
        IdleInhibitor { window: inhibitWin; enabled: Flags.keepAwake }
    }

    /**
     * The Wayland IdleInhibitor above only pauses the compositor's own idle
     * (DPMS); hypridle runs its own timer and never sees it, so the lock still
     * fired with keep-awake on. A logind idle inhibitor is the wire hypridle
     * does respect, so hold one for as long as the flag is set.
     */
    Process {
        running: Flags.keepAwake
        command: ["systemd-inhibit", "--what=idle:sleep", "--who=Ukishima",
                  "--why=keep awake", "--mode=block", "sleep", "infinity"]
    }

    /**
     * Route events to only the models they invalidate. Workspace/focus and
     * monitor changes can affect all three models; window-only changes need
     * to refresh toplevels without reparsing monitors and workspaces.
     */
    readonly property var refreshAllEvents: ({
        workspace: true, workspacev2: true,
        createworkspace: true, createworkspacev2: true,
        destroyworkspace: true, destroyworkspacev2: true,
        moveworkspace: true, moveworkspacev2: true,
        renameworkspace: true, activespecial: true,
        focusedmon: true, focusedmonv2: true,
        monitoradded: true, monitoraddedv2: true, monitorremoved: true
    })

    readonly property var refreshToplevelEvents: ({
        openwindow: true, closewindow: true,
        movewindow: true, movewindowv2: true, fullscreen: true,
        changefloatingmode: true
    })

    // Accorpa gli eventi Hyprland ravvicinati in un solo aggiornamento.
    Timer {
        id: modelRefreshDebounce
        interval: 40
        repeat: false
        onTriggered: root.refreshPendingModels()
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (root.refreshAllEvents[event.name])
                root.queueRefresh(true, true, true);
            else if (root.refreshToplevelEvents[event.name])
                root.queueRefresh(false, false, true);
        }
    }

    /**
     * An empty monitor argument resolves to the focused monitor here, so the
     * keybind scripts skip their hyprctl+jq round trip and a surface open costs
     * one IPC call instead of three process spawns.
     */
    function toggleSurface(mon, surface) {
        if (!mon || mon.length === 0)
            mon = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "";
        if (root.openMon === mon && root.openSurface === surface) {
            root.close();
            return;
        }
        root.openMon = mon;
        root.openSurface = surface;
    }

    function close() {
        root.openMon = "";
        root.openSurface = "";
    }

    function peek(mon) {
        root.peekMon = root.peekMon === mon ? "" : mon;
    }

    IpcHandler {
        target: "ukishima"
        function mixer(mon: string): void { root.toggleSurface(mon, "mixer"); }
function calendar(mon: string): void { root.toggleSurface(mon, "calendar"); }
        function launcher(mon: string): void { root.toggleSurface(mon, "launcher"); }
        function power(mon: string): void { root.toggleSurface(mon, "power"); }
        function link(mon: string): void { root.toggleSurface(mon, "link"); }
        function battery(mon: string): void { root.toggleSurface(mon, "battery"); }
        function recorder(mon: string): void { root.toggleSurface(mon, "recorder"); }
        function screenrec(mon: string): void { root.toggleSurface(mon, "recorder"); }
        function record(mon: string): void { root.toggleSurface(mon, "recorder"); }

        /**
         * Quick-record keybind (SUPER+D): one button cycles the whole flow with no
         * surface. Recording → stop. Counting down → cancel. A chooser already up
         * on this monitor → dismiss. Otherwise open the standalone source chooser on
         * the focused monitor `mon`, so only that pill renders it.
         */
        function quickRecord(mon: string): void {
            if (ScreenRec.recording) {
                ScreenRec.stop();
            } else if (ScreenRec.counting) {
                ScreenRec.cancel();
            } else if (ScreenRec.quickChoosing) {
                ScreenRec.quickChoosing = false;
                ScreenRec.quickScreenChoosing = false;
            } else {
                ScreenRec.quickMon = mon;
                ScreenRec.quickScreenChoosing = false;
                ScreenRec.quickChoosing = true;
            }
        }
        function gameMode(mon: string): void { Flags.gameMode = !Flags.gameMode; }
        function sysmon(mon: string): void { root.toggleSurface(mon, "sysmon"); }
        function system(mon: string): void { root.toggleSurface(mon, "sysmon"); }
        function clipboard(mon: string): void { root.toggleSurface(mon, "clipboard"); }
        function wallpaper(mon: string): void { root.toggleSurface(mon, "wallpaper"); }
        function media(mon: string): void {
            if (Players.list.length > 0)
                root.toggleSurface(mon, "media");
        }
        function beats(mon: string): void { root.toggleSurface(mon, "beats"); }
        function peek(mon: string): void { root.peek(mon); }
        function hide(): void { root.close(); }

        /** Opens any surface by name, settings sub-pages included; dev and scripting door. */
        function page(mon: string, name: string): void { root.toggleSurface(mon, name); }

        /**
         * The two halves of the SUPER+M minimize toggle, driven by the
         * minimize-toggle script which has already read the focused window. A
         * desktop window drops into the minimized stash; a window already stashed
         * comes back to the workspace it is handed, so the same key hides and
         * restores. Both target the window by address so they act on the one the
         * user pressed on, not whatever the compositor calls active afterwards.
         */
        function minimizeWindow(addr: string): void {
            Hyprland.dispatch('hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:' + addr + '" })');
        }
        function restoreWindow(arg: string): void {
            var p = arg.split("|");
            if (p.length < 2 || p[0].length === 0)
                return;
            Hyprland.dispatch('hl.dsp.window.move({ workspace = ' + p[1] + ', window = "address:' + p[0] + '" })');
        }
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: reserve
            required property var modelData
            readonly property real s: modelData ? (modelData.height / 1080) * Flags.uiScale : 1
            readonly property real topGap: 8 * Flags.topGap * s
            readonly property real restHeight: (Flags.mainDisplay === "strip" ? 33 : 38) * s

            /** Trimming the reserved band below the pill's bottom lets windows climb, so App gap sets the pill-to-window air without touching the desktop gaps_out. */
            readonly property real reservedH: Math.max(0, restHeight + ((Flags.mainDisplay === "strip" || Flags.mainDisplay === "waybar") ? 0 : topGap) - 12 * (1 - Flags.appGap) * s - ((Flags.dockEnabled && (Flags.dockPosition === "top-left" || Flags.dockPosition === "top-right")) ? 2 * s : 0))

            readonly property real gameBarH: 34 * s

            /** The strip bar and game mode reserve the full band even with auto-hide on. */
            readonly property bool barLives: Flags.gameMode || Flags.mainDisplay === "strip" || !Flags.autoHide

            screen: modelData
            visible: true
            color: "transparent"
            exclusionMode: ExclusionMode.Normal
            exclusiveZone: Flags.gameMode ? gameBarH : (barLives ? reservedH : 0)
            aboveWindows: true

            anchors { top: true; left: true; right: true }
            implicitHeight: Flags.gameMode ? gameBarH : (barLives ? reservedH : 0)

            mask: emptyReserve
            Region { id: emptyReserve }
        }
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: overlay
            required property var modelData
            readonly property real s: modelData ? (modelData.height / 1080) * Flags.uiScale : 1
            readonly property real topGap: 8 * Flags.topGap * s
            readonly property string surface: root.openMon === modelData.name ? root.openSurface : ""
            readonly property bool surfaceOpen: surface.length > 0
            readonly property bool modal: surfaceOpen || pill.held || pill.quickChoosing || pill.waybarDrawer || pill.expandLatch

            /**
             * True while this monitor's active workspace reports a fullscreen
             * client. The pill then retracts off the top edge and the whole
             * layer becomes click-through so fullscreen content owns the screen.
             */
            readonly property bool monFullscreen: {
                var tops = Hyprland.toplevels.values;

                for (var i = 0; i < tops.length; i++) {
                    var t = tops[i];

                    if (!t || !t.activated || !t.monitor)
                        continue;

                    if (t.monitor.name !== modelData.name)
                        continue;

                    var wl = t.wayland;
                    return !!(wl && wl.fullscreen);
                }

                return false;
            }

            onMonFullscreenChanged: {
                if (monFullscreen) {
                    if (root.openMon === modelData.name) root.close();
                    if (root.peekMon === modelData.name) root.peekMon = "";
                    pill.pinned = false;
                    pill.expandLatch = false;
                }
            }

            screen: modelData
            visible: true
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: !monFullscreen && ((surfaceOpen || pill.quickChoosing) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None)
            WlrLayershell.namespace: "ukishima"

            anchors { top: true; left: true; right: true; bottom: true }

            mask: monFullscreen
                ? ((pill.osdActive || pill.clipboardToastActive) ? pillRegion : hiddenRegion)
                : (modal
                    ? fullRegion
                    : (pill.stripBar || pill.waybar
                        ? pillRegion
                        : (Flags.autoHide
                            ? (pill.revealSession || pill.transientLive
                                ? revealPillRegion
                                : (pill.expanded ? pillRegion : revealRegion))
                            : pillRegion)))
            Region { id: hiddenRegion }

            /**
             * The only input left alive while the pill is auto-hidden: a thin
             * top-centre edge strip the pointer can always find. Hovering it
             * slides the pill back in, whether it is resting on a focused
             * monitor or retracted off a non-focused one. Kept to a few pixels
             * so the pill only ever appears when the cursor actually touches the
             * screen edge — passing through the top area deeper down triggers
             * nothing, and (because the strip doubles as the reveal input mask)
             * no invisible click-blocking band lingers below the visible pill.
             */
            Region {
                id: revealRegion
                readonly property real revealW: pill.waybar ? 0 : (pill.stripBar ? Math.max(420 * pill.s, pill.width) : 420 * pill.s)
                readonly property real revealH: pill.waybar ? 0 : 10 * pill.s
                x: Math.max(0, overlay.width / 2 - revealW / 2)
                y: 0
                width: revealW
                height: revealH
            }
            Region {
                id: pillRegion
                readonly property real baseW: Math.max(pill.width, pill.targetW)
                x: pill.calendarSidePanelExpanded ? pill.x : pill.x + (pill.width - baseW) / 2
                y: pill.y
                width: baseW + pill.inputPadRight
                height: Math.max(pill.height, pill.targetH)
            }

            /**
             * Mask while the pill is being pulled in from the reveal strip. The
             * plain pillRegion alone would flicker: it follows the pill's morphing
             * geometry, so a cursor waiting in the strip below the still-growing
             * pill slips out of the mask, drops the hover, and re-triggers the
             * reveal in a loop. Unioning the fixed strip keeps the cursor covered
             * for the whole pull-in; the pill part grows to catch it on the way up.
             */
            Region {
                id: revealPillRegion
                x: revealRegion.x
                y: revealRegion.y
                width: revealRegion.width
                height: revealRegion.height

                Region {
                    x: pillRegion.x
                    y: pillRegion.y
                    width: pillRegion.width
                    height: pillRegion.height
                }
            }
            Region {
                id: fullRegion
                width: overlay.width
                height: overlay.height
            }

            MouseArea {
                anchors.fill: parent
                enabled: overlay.modal
                acceptedButtons: Qt.AllButtons
                onPressed: (mouse) => {
                    if (pill.quickChoosing) {
                        ScreenRec.quickChoosing = false;
                        ScreenRec.quickScreenChoosing = false;
                    } else if (overlay.surfaceOpen) {
                        const insideBar = mouse.x >= pillRegion.x && mouse.x <= pillRegion.x + pillRegion.width
                            && mouse.y >= pillRegion.y && mouse.y <= pillRegion.y + pillRegion.height;
                        const insidePopup = pill.waybar
                            && mouse.x >= pill.waybarPopupX && mouse.x <= pill.waybarPopupX + pill.waybarPopupW
                            && mouse.y >= pill.waybarPopupY && mouse.y <= pill.waybarPopupY + pill.waybarPopupH;
                        if (!insideBar && !insidePopup)
                            root.close();
                        else if (pill.waybar && insidePopup && mouse.y <= pill.waybarPopupY + 40 * pill.s)
                            pill.surfaceBack();
                        else if (!pill.waybar && insideBar && mouse.y <= pillRegion.y + 40 * pill.s)
                            pill.surfaceBack();
                        else if (pill.waybar && insideBar) {
                            pill.closeWaybarDrawer();
                            root.close();
                        }
                    } else if (pill.waybarDrawer) {
                        pill.closeWaybarDrawer();
                    } else {
                        pill.pinned = false;
                        root.peekMon = "";
                    }
                }
            }

            Connections {
                target: Flags
                function onAutoHideChanged() {
                    if (!Flags.autoHide) {
                        pill.revealSession = false;
                        pill.hovered = false;
                        pill.hoverLatch = false;
                    } else {
                        pill.pinned = false;
                    }
                }
            }

            FocusScope {
                id: focusScope
                anchors.fill: parent
                focus: overlay.surfaceOpen || pill.quickChoosing

                HoverHandler {
                    enabled: !overlay.surfaceOpen && !pill.pinned && !pill.waybar
                    onHoveredChanged: if (enabled) pill.hovered = hovered
                }

                MouseArea {
                    id: volumeWheelArea
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton

                    property real acc: 0

                    onWheel: (event) => {
                        var inside = mouseX >= pillRegion.x
                            && mouseX <= pillRegion.x + pillRegion.width
                            && mouseY >= pillRegion.y
                            && mouseY <= pillRegion.y + pillRegion.height;

                        if (!inside || event.modifiers !== Qt.NoModifier) {
                            acc = 0;
                            return;
                        }

                        acc += event.angleDelta.y / 120;
                        const notches = Math.trunc(acc);

                        if (notches !== 0) {
                            var sink = pill.audioSink;
                            if (sink && sink.audio) {
                                sink.audio.volume = Math.max(
                                    0,
                                    Math.min(1, sink.audio.volume + notches * 0.05)
                                );
                                acc -= notches;
                            }
                        }

                        event.accepted = true;
                    }
                }
                Keys.onEscapePressed: {
                    if (pill.quickChoosing) {
                        ScreenRec.quickChoosing = false;
                        ScreenRec.quickScreenChoosing = false;
                    } else {
                        root.close();
                    }
                }
                Keys.onUpPressed: (e) => {
                    e.accepted = pill.mixerStep(1) || pill.recorderStep(5) || pill.settingsMove(-1);
                }
                Keys.onDownPressed: (e) => {
                    e.accepted = pill.mixerStep(-1) || pill.recorderStep(-5) || pill.settingsMove(1);
                }
                Keys.onLeftPressed: (e) => {
                    if (pill.mixerOpen) { pill.mixerFocusMove(-1); e.accepted = true; }
                    else if (pill.wallpaperOpen) { pill.wallpaperMove(-1); e.accepted = true; }
                    else if (pill.powerOpen) { pill.powerMove(-1); e.accepted = true; }
                    else if (pill.recorderOpen) { e.accepted = pill.recorderStep(-5); }
                    else if (pill.settingsLike) { pill.settingsAdjust(-1); e.accepted = true; }
                }
                Keys.onRightPressed: (e) => {
                    if (pill.mixerOpen) { pill.mixerFocusMove(1); e.accepted = true; }
                    else if (pill.wallpaperOpen) { pill.wallpaperMove(1); e.accepted = true; }
                    else if (pill.powerOpen) { pill.powerMove(1); e.accepted = true; }
                    else if (pill.recorderOpen) { e.accepted = pill.recorderStep(5); }
                    else if (pill.settingsLike) { pill.settingsAdjust(1); e.accepted = true; }
                }

                /**
                 * Return/Enter/Space: the wallpaper strip applies its focused
                 * thumb on every press; the power surface fires a safe tile on
                 * the first press and, for a destructive tile, holds the heat
                 * fill across autorepeat presses (drained on release). Autorepeat
                 * is swallowed for everything else so a held key never re-fires.
                 */
                Keys.onPressed: (e) => {
                    if (pill.wallpaperOpen && !pill.wallpaperSearching
                        && e.text.length === 1 && e.text > " ") {
                        pill.wallpaperType(e.text);
                        e.accepted = true;
                        return;
                    }
                    if (e.key !== Qt.Key_Return && e.key !== Qt.Key_Enter && e.key !== Qt.Key_Space)
                        return;
                    if (pill.wallpaperOpen) {
                        if (!e.isAutoRepeat) pill.wallpaperActivate();
                        e.accepted = true;
                    } else if (pill.powerOpen) {
                        if (!e.isAutoRepeat) pill.powerPress();
                        e.accepted = true;
                    } else if (pill.settingsLike) {
                        if (!e.isAutoRepeat) pill.settingsActivate();
                        e.accepted = true;
                    }
                }
                Keys.onReleased: (e) => {
                    if (e.isAutoRepeat)
                        return;
                    if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space)
                        && pill.powerOpen) {
                        pill.powerRelease();
                        e.accepted = true;
                    }
                }

                Pill {
                    id: pill
                    anchors.top: parent.top
                    anchors.topMargin: (pill.stripBar || pill.waybar || pill.mode === "game") ? 0 : Math.max(0, overlay.topGap - 3 * overlay.s)
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.horizontalCenterOffset: pill.calendarSidePanelExpanded
                        ? (pill.width - pill.calendarCollapsedWidth) / 2
                        : 0

                    Behavior on anchors.topMargin {
                        NumberAnimation {
                            duration: Motion.morph
                            easing.type: Motion.easeMorph
                            easing.bezierCurve: Motion.morphCurve
                        }
                    }
                    s: overlay.s
                    screenName: overlay.modelData.name
                    preloadSurfaces: root.warmPreloadMonitor === overlay.modelData.name
                    barWindow: overlay
                    surface: overlay.surface
                    monFullscreen: overlay.monFullscreen
                    forcePinned: root.peekMon === overlay.modelData.name

                    transform: Translate {
                        y: pill.hidden ? -(pill.height + overlay.topGap) : 0
                        Behavior on y {
                            NumberAnimation {
                                duration: Motion.morph
                                easing.type: Motion.easeMorph
                                easing.bezierCurve: Motion.morphCurve
                            }
                        }
                    }

                    onRequestSurface: (name) => root.toggleSurface(overlay.modelData.name, name)
                    onRequestClose: root.close()
                }
            }

            onSurfaceOpenChanged: if (surfaceOpen) focusScope.forceActiveFocus()

            Connections {
                target: pill
                function onQuickChoosingChanged() {
                    if (pill.quickChoosing)
                        focusScope.forceActiveFocus();
                }
                function onWallpaperSearchingChanged() {
                    if (!pill.wallpaperSearching && overlay.surfaceOpen)
                        focusScope.forceActiveFocus();
                }
            }
        }
    }

    // Notifiche Waybar indipendenti dalla geometria della Pill.
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: waybarNotification
            required property var modelData

            readonly property real s:
                modelData ? (modelData.height / 1080) * Flags.uiScale : 1
            readonly property var activeNotif:
                Notifs.popups.length > 0
                    ? Notifs.popups[Notifs.popups.length - 1] : null

            screen: modelData
            visible: Flags.mainDisplay === "waybar"
                && activeNotif !== null
                && Hyprland.focusedMonitor
                && Hyprland.focusedMonitor.name === modelData.name
                && !(root.openMon === modelData.name && root.openSurface.length > 0)

            implicitWidth: 360 * s
            implicitHeight: toastCard.item ? toastCard.item.implicitHeight : 0

            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "ukishima-waybar-notification-" + modelData.name
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            anchors { top: true; right: true }
            margins { top: 48 * s; right: 16 * s }

            Loader {
                id: toastCard
                anchors.fill: parent
                active: waybarNotification.activeNotif !== null

                sourceComponent: Component {
                    Item {
                        width: waybarNotification.implicitWidth
                        implicitHeight: toastContent.implicitHeight
                            + 24 * waybarNotification.s

                        Rectangle {
                            anchors.fill: parent
                            radius: 14 * waybarNotification.s
                            color: Theme.tileBg
                            border.width: 1
                            border.color: Theme.hairSoft
                        }

                        Toast {
                            id: toastContent
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 14 * waybarNotification.s
                            anchors.rightMargin: 14 * waybarNotification.s
                            anchors.topMargin: 12 * waybarNotification.s
                            s: waybarNotification.s
                            live: waybarNotification.activeNotif !== null
                            notif: waybarNotification.activeNotif
                        }

                        Text {
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.rightMargin: 12 * waybarNotification.s
                            anchors.bottomMargin: 6 * waybarNotification.s
                            visible: Notifs.popups.length > 1
                            text: "+" + (Notifs.popups.length - 1)
                            color: Theme.dim
                            font.family: Theme.font
                            font.pixelSize: 9 * waybarNotification.s
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }
        }
    }

    Variants {
        model: Quickshell.screens

        Loader {
            id: appDockLoader
            required property var modelData

            active: Flags.dockEnabled
            source: "surfaces/AppDock.qml"

            onStatusChanged: {
                console.warn("Ukishima AppDock loader status:", status);
                if (status === Loader.Error)
                    console.error("Ukishima: impossibile caricare surfaces/AppDock.qml");
            }

            onLoaded: {
                item.screenTarget = modelData;

                item.launcherRequested.connect(function(mon) {
                    root.toggleSurface(mon, "launcher");
                });
            }
        }
    }


    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: dockReserve

            required property var modelData

            readonly property real s:
                modelData ? (modelData.height / 1080) * Flags.uiScale : 1

            readonly property real reserve:
                (Flags.dockSize + 12) * s + 6 * s

            readonly property bool monFullscreen: {
                var tops = Hyprland.toplevels.values;

                for (var i = 0; i < tops.length; i++) {
                    var t = tops[i];

                    if (!t || !t.activated || !t.monitor)
                        continue;

                    if (t.monitor.name !== modelData.name)
                        continue;

                    var wl = t.wayland;
                    return !!(wl && wl.fullscreen);
                }

                return false;
            }

            screen: modelData

            visible:
                Flags.dockEnabled
                && Flags.dockAlwaysVisible
                && !monFullscreen
                && Flags.dockPosition !== "top-left"
                && Flags.dockPosition !== "top-right"

            color: "transparent"

            exclusionMode: ExclusionMode.Normal
            exclusiveZone: reserve

            WlrLayershell.layer: WlrLayer.Background
            WlrLayershell.namespace: "ukishima-dock-reserve"

            anchors.top:
                Flags.dockPosition === "top-left"
                || Flags.dockPosition === "top-right"
                || Flags.dockPosition === "left"
                || Flags.dockPosition === "right"

            anchors.bottom:
                Flags.dockPosition === "bottom"
                || Flags.dockPosition === "left"
                || Flags.dockPosition === "right"

            anchors.left:
                Flags.dockPosition === "bottom"
                || Flags.dockPosition === "left"
                || Flags.dockPosition === "top-left"
                || Flags.dockPosition === "top-right"

            anchors.right:
                Flags.dockPosition === "bottom"
                || Flags.dockPosition === "right"
                || Flags.dockPosition === "top-left"
                || Flags.dockPosition === "top-right"

            mask: dockReserveMask

            Region {
                id: dockReserveMask
            }
        }
    }

}
