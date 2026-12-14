pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Hyprland
import "../../Singletons"
import "../../components"

/*
 * Original Ukishima Waybar face and drawer, extracted from upstream Pill.qml.
 * Only compositor/workspace and unavailable-surface adapters are fork-specific.
 */
Item {
    id: root

    property var pill: null
    property var clock: null
    property alias capsuleItem: capsulePanel

    readonly property var windowList: (Hyprland.toplevels && Hyprland.toplevels.values)
        ? Hyprland.toplevels.values : []

    function activeWorkspaceName(output) {
        return String(WorkspaceData.activeByMonitor[output] || "");
    }

    function workspacesFor(output) {
        const out = [];
        const seen = ({});
        const ruled = Workspacerules.byMonitor[output] || [];
        for (let i = 0; i < ruled.length; i++) {
            const id = Number(ruled[i]);
            if (Number.isFinite(id) && id >= 1 && !seen[id]) {
                seen[id] = true;
                out.push(id);
            }
        }
        const current = WorkspaceData.wsList;
        for (let i = 0; i < current.length; i++) {
            const ws = current[i];
            if (ws && ws.id >= 1 && ws.monitor === output && !seen[ws.id]) {
                seen[ws.id] = true;
                out.push(ws.id);
            }
        }
        const active = parseInt(root.activeWorkspaceName(output), 10);
        if (Number.isFinite(active) && active >= 1 && !seen[active])
            out.push(active);
        out.sort((a, b) => a - b);
        return out.map(id => ({ id: id, name: String(id) }));
    }

    function activateWorkspace(ws) {
        if (!ws || ws.name === undefined)
            return;
        const name = String(ws.name);
        const literal = /^-?\d+$/.test(name) ? name : JSON.stringify(name);
        Hyprland.dispatch("hl.dsp.focus({ workspace = " + literal + " })");
    }



    Item {
        id: waybarFace
        visible: pill.specialView === "" && pill.waybar && pill.mode !== "game"
        anchors.fill: parent

        readonly property bool live: pill.waybar ? pill.mode !== "game"
            : (pill.mode === "rest" || pill.mode === "hover")
        readonly property bool open: pill.mode === "hover"
        readonly property var sink: pill.audioSink
        readonly property bool muted: sink && sink.audio ? sink.audio.muted : false
        readonly property int vol: sink && sink.audio
            ? Math.round(Math.max(0, Math.min(1, sink.audio.volume)) * 100) : 0

        function wsLabel(name) {
            const t = String(name);
            return t.indexOf("special:") === 0 ? t.slice(8, 10).toUpperCase() : t;
        }

        function wsKanji(name) {
            const t = String(name);
            if (t.indexOf("special:") === 0)
                return "特";
            const n = parseInt(t, 10);
            if (!isFinite(n) || n <= 0 || n > 99)
                return t;
            const d = ["", "壱", "弐", "参", "肆", "伍", "陸", "柒", "捌", "玖"];
            if (n < 10)
                return d[n];
            const tens = Math.floor(n / 10);
            const ones = n % 10;
            return (tens === 1 ? "拾" : d[tens] + "拾") + (ones ? d[ones] : "");
        }

        Item {
            id: barBand
            anchors.top: parent.top
            width: parent.width
            height: pill.restH

            Rectangle {
                visible: pill.waybarIslands
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: barLeft.left
                anchors.leftMargin: -8 * pill.s
                width: barLeft.width + 16 * pill.s
                height: 28 * pill.s
                radius: 9 * pill.s
                color: pill.waybarPanel
                border.width: 1
                border.color: Theme.hairSoft
            }

            Rectangle {
                visible: pill.waybarIslands
                anchors.verticalCenter: parent.verticalCenter
                anchors.horizontalCenter: parent.horizontalCenter
                width: clockItem.width + 24 * pill.s
                height: 28 * pill.s
                radius: 9 * pill.s
                color: pill.waybarPanel
                border.width: 1
                border.color: Theme.hairSoft
            }

            Rectangle {
                visible: pill.waybarIslands
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: barRight.right
                anchors.rightMargin: -8 * pill.s
                width: barRight.width + 16 * pill.s
                height: 28 * pill.s
                radius: 9 * pill.s
                color: pill.waybarPanel
                border.width: 1
                border.color: Theme.hairSoft
            }

            SeamlessBar {
                visible: pill.waybarRail
                anchors.fill: parent
                leftWidth: barLeft.width + 30 * pill.s
                rightWidth: barRight.width + 30 * pill.s
                radius: 14 * pill.s
                swoosh: 28 * pill.s
                color: pill.waybarPanel
            }

            Rectangle {
                id: clockPlate
                visible: pill.waybarRail
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 8 * pill.s
                width: clockItem.width + 34 * pill.s
                height: pill.restH - 8 * pill.s
                radius: height / 2
                color: pill.waybarPanel
            }

            Rectangle {
                id: capsulePanel
                visible: pill.waybarCapsule
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: pill.waybarCapsuleTop
                width: Math.min(parent.width - 24 * pill.s,
                    Math.max(pill.waybarCapsuleMinShare * parent.width,
                        barLeft.implicitWidth + clockItem.width
                        + barRight.implicitWidth + 80 * pill.s))
                height: pill.waybarCapsuleH
                radius: height / 2
                color: pill.waybarPanel
                border.width: 1
                border.color: Theme.hairSoft
            }

            Row {
                id: barLeft
                anchors.left: pill.waybarCapsule ? capsulePanel.left : parent.left
                anchors.leftMargin: (pill.waybarCapsule ? 22 : (pill.waybarIslands ? 16 : 10)) * pill.s
                anchors.verticalCenter: parent.verticalCenter
                spacing: (pill.waybarCapsule ? 16 : 13) * pill.s

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: wsRow.implicitWidth
                    height: wsRow.implicitHeight

                    Row {
                        id: wsRow
                        anchors.centerIn: parent
                        spacing: (pill.waybarRail ? 4 : 1) * pill.s

                        Repeater {
                            model: root.workspacesFor(pill.screenName)

                            delegate: Item {
                                id: wsBtn
                                required property var modelData

                                readonly property bool isActive: String(modelData.name) === root.activeWorkspaceName(pill.screenName)
                                readonly property bool occupied: {
                                    const wins = root.windowList;
                                    for (let i = 0; i < wins.length; i++) {
                                        const w = wins[i];
                                        if (w && w.workspace && String(w.workspace.name) === String(modelData.name))
                                            return true;
                                    }
                                    return false;
                                }

                                width: pill.waybarRail
                                    ? 25 * pill.s
                                    : Math.max(19 * pill.s, wsNum.implicitWidth + 12 * pill.s)
                                height: 22 * pill.s

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 5 * pill.s
                                    color: (wsBtn.isActive && pill.waybarRail) ? Theme.cream
                                        : (wsArea.containsMouse ? Qt.alpha(Theme.cream, 0.1) : "transparent")
                                }
                                Text {
                                    id: wsNum
                                    anchors.centerIn: parent
                                    text: pill.waybarRail
                                        ? waybarFace.wsKanji(modelData.name)
                                        : waybarFace.wsLabel(modelData.name)
                                    color: (wsBtn.isActive && pill.waybarRail) ? Theme.tileBg
                                        : (wsBtn.isActive ? Theme.accent
                                            : Qt.alpha(Theme.accent, wsBtn.occupied ? 0.65 : 0.4))
                                    font.family: pill.waybarRail ? Theme.font : Theme.fontMono
                                    font.pixelSize: (pill.waybarRail ? 13 : 12.5) * pill.s
                                    font.weight: wsBtn.isActive ? Font.Bold : Font.Medium
                                }
                                MouseArea {
                                    id: wsArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: waybarFace.live
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.activateWorkspace(modelData)
                                }
                            }
                        }
                    }
                }

                Item {
                    id: loadModule
                    anchors.verticalCenter: parent.verticalCenter
                    width: loadRow.implicitWidth
                    height: loadRow.implicitHeight

                    Row {
                        id: loadRow
                        spacing: 11 * pill.s

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "CPU " + Sysmon.cpu + "%"
                            color: loadArea.containsMouse ? Theme.cream : Theme.iconDim
                            font.family: Theme.fontMono
                            font.pixelSize: 12 * pill.s
                            font.weight: Font.Medium
                            font.features: { "tnum": 1 }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "RAM " + Sysmon.memUsedGb.toFixed(1) + "G"
                            color: loadArea.containsMouse ? Theme.cream : Theme.iconDim
                            font.family: Theme.fontMono
                            font.pixelSize: 12 * pill.s
                            font.weight: Font.Medium
                            font.features: { "tnum": 1 }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: Sysmon.cpuTemp >= 0
                            text: Sysmon.cpuTemp + "°C"
                            color: loadArea.containsMouse ? Theme.cream
                                : (Sysmon.cpuTemp >= 85 ? Theme.vermLit : Theme.iconDim)
                            font.family: Theme.fontMono
                            font.pixelSize: 12 * pill.s
                            font.weight: Font.Medium
                            font.features: { "tnum": 1 }
                        }
                    }

                    MouseArea {
                        id: loadArea
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        enabled: waybarFace.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestWaybarSurface("sysmon", loadModule, "left")
                    }
                }
            }

            Item {
                id: clockItem
                anchors.horizontalCenter: pill.waybarCapsule
                    ? capsulePanel.horizontalCenter : parent.horizontalCenter
                anchors.verticalCenter: pill.waybarRail
                    ? clockPlate.verticalCenter : parent.verticalCenter
                width: barClock.implicitWidth
                height: barClock.implicitHeight

                Text {
                    id: barClock
                    anchors.centerIn: parent
                    text: clock.hhmm
                    color: Theme.cream
                    font.family: Theme.fontMono
                    font.pixelSize: 13.5 * pill.s
                    font.weight: Font.Medium
                    font.features: { "tnum": 1 }
                }

                MouseArea {
                    anchors.centerIn: parent
                    width: barClock.implicitWidth + 16 * pill.s
                    height: 22 * pill.s
                    hoverEnabled: true
                    enabled: waybarFace.live
                    cursorShape: Qt.PointingHandCursor
                    onClicked: pill.requestWaybarSurface("calendar", clockItem, "center")
                }
            }

            Row {
                id: barRight
                anchors.right: pill.waybarCapsule ? capsulePanel.right : parent.right
                anchors.rightMargin: (pill.waybarCapsule ? 22 : (pill.waybarIslands ? 16 : 10)) * pill.s
                anchors.verticalCenter: parent.verticalCenter
                spacing: (pill.waybarCapsule ? 16 : 13) * pill.s

                Item {
                    id: audioModule
                    anchors.verticalCenter: parent.verticalCenter
                    width: barAudioRow.implicitWidth
                    height: 16 * pill.s

                    Row {
                        id: barAudioRow
                        anchors.centerIn: parent
                        spacing: 3 * pill.s

                        GlyphIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14 * pill.s
                            height: 14 * pill.s
                            name: waybarFace.muted ? "speaker-off" : "speaker"
                            color: (waybarFace.muted || barAudioArea.containsMouse) ? Theme.vermLit : Theme.iconDim
                            stroke: 1.7
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: waybarFace.vol + "%"
                            color: barAudioArea.containsMouse ? Theme.cream : (waybarFace.muted ? Theme.vermLit : Theme.iconDim)
                            font.family: Theme.fontMono
                            font.pixelSize: 12 * pill.s
                            font.weight: Font.Medium
                            font.features: { "tnum": 1 }
                        }
                    }

                    MouseArea {
                        id: barAudioArea
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        enabled: waybarFace.live
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (e) => {
                            if (e.button === Qt.RightButton) {
                                if (waybarFace.sink && waybarFace.sink.audio)
                                    waybarFace.sink.audio.muted = !waybarFace.sink.audio.muted;
                                return;
                            }
                            pill.requestWaybarSurface("mixer", audioModule, "right");
                        }
                        onWheel: (e) => {
                            if (waybarFace.sink && waybarFace.sink.audio) {
                                const step = e.angleDelta.y > 0 ? 0.05 : -0.05;
                                waybarFace.sink.audio.volume = Math.max(0, Math.min(1, waybarFace.sink.audio.volume + step));
                            }
                        }
                    }
                }

                Item {
                    id: battModule
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Battery.present
                    width: barBattRow.implicitWidth
                    height: 16 * pill.s

                    Row {
                        id: barBattRow
                        anchors.centerIn: parent
                        spacing: 3 * pill.s

                        BatteryGlyph {
                            anchors.verticalCenter: parent.verticalCenter
                            s: pill.s
                            frac: Battery.frac
                            charging: Battery.charging
                            low: Battery.low
                            color: Battery.low ? Theme.vermLit
                                : (Battery.charging ? Theme.flameGlow : Theme.iconDim)
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Battery.pct + "%"
                            color: Battery.low ? Theme.vermLit
                                : (Battery.charging ? Theme.flameGlow : (battArea.containsMouse ? Theme.cream : Theme.iconDim))
                            font.family: Theme.fontMono
                            font.pixelSize: 12 * pill.s
                            font.weight: Battery.charging ? Font.DemiBold : Font.Medium
                            font.features: { "tnum": 1 }
                        }
                    }

                    MouseArea {
                        id: battArea
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        enabled: waybarFace.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestWaybarSurface("battery", battModule, "right")
                    }
                }

                                Tray {
                    anchors.verticalCenter: parent.verticalCenter
                    s: pill.s
                    barWindow: pill.barWindow
                    enabled: waybarFace.live
                    width: implicitWidth
                    height: implicitHeight
                }

                Item {
                    id: wifiModule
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
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        enabled: waybarFace.live
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (e) => {
                            if (e.button === Qt.RightButton) {
                                if (typeof Networking !== "undefined" && Networking)
                                    Networking.wifiEnabled = !Networking.wifiEnabled;
                                return;
                            }
                            pill.requestWaybarSurface("wifi", wifiModule, "right");
                        }
                    }
                }

                Item {
                    id: btModule
                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.btAdapter !== null
                    width: 15 * pill.s
                    height: 15 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "bluetooth"
                        color: barBtArea.containsMouse ? Theme.cream
                            : (pill.btOn ? Theme.iconDim : Qt.alpha(Theme.iconDim, 0.4))
                        stroke: 1.7
                    }

                    MouseArea {
                        id: barBtArea
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        enabled: waybarFace.live
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (e) => {
                            if (e.button === Qt.RightButton) {
                                if (pill.btAdapter)
                                    pill.btAdapter.enabled = !pill.btAdapter.enabled;
                                return;
                            }
                            pill.requestWaybarSurface("bt", btModule, "right");
                        }
                    }
                }

                Item {
                    id: inboxModule
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16 * pill.s
                    height: 16 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "inbox"
                        color: Flags.dnd ? Theme.vermLit
                            : (barInboxArea.containsMouse ? Theme.cream : Theme.iconDim)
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
                        id: barInboxArea
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        enabled: waybarFace.live
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: (e) => {
                            if (e.button === Qt.RightButton) {
                                Flags.dnd = !Flags.dnd;
                                return;
                            }
                            pill.requestWaybarSurface("link", inboxModule, "right");
                        }
                    }
                }

                Item {
                    id: mediaModule
                    anchors.verticalCenter: parent.verticalCenter
                    visible: pill.hasMedia
                    width: 16 * pill.s
                    height: 16 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "play"
                        color: barMediaArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: barMediaArea
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        enabled: waybarFace.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.requestWaybarSurface("media", mediaModule, "right")
                    }
                }

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16 * pill.s
                    height: 16 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: waybarFace.open ? "chevron-up" : "chevron-down"
                        color: chevronArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }

                    MouseArea {
                        id: chevronArea
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        enabled: waybarFace.live
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (pill.surfaceOpen) {
                                pill.closeWaybarDrawer();
                                pill.requestClose();
                            } else if (waybarFace.open) {
                                pill.closeWaybarDrawer();
                            } else {
                                pill.hoverLatch = true;
                                pill.expandLatch = true;
                            }
                        }
                    }
                }
            }
        }
    }

    Item {
        id: waybarDrawer
        readonly property bool open: pill.waybarDrawer
        readonly property var shortcuts: [
            { name: "calendar", glyph: "clock", label: "Calendar", on: true },
            { name: "weather", glyph: Weather.ready ? Weather.glyphFor(Weather.codeNow, Weather.isDay) : "sun", label: "Weather", on: Weather.ready },
            { name: "link", glyph: "inbox", label: "Inbox", on: true },
            { name: "launcher", glyph: "app-window", label: "Apps", on: Flags.pillShowLauncher },
            { name: "clipboard", glyph: "clipboard", label: "Clip", on: true },
            { name: "mixer", glyph: "mixer", label: "Mixer", on: true },
            { name: "scratch", glyph: "type", label: "Scratch", on: Flags.pillShowScratch },
            { name: "wallpaper", glyph: "wallpaper", label: "Wall", on: Flags.pillShowWallpaper },
            { name: "sysmon", glyph: "monitor", label: "System", on: Flags.pillShowSysmon },
            { name: "recorder", glyph: "video", label: "Record", on: Flags.pillShowRecorder },
            { name: "timer", glyph: "stopwatch", label: "Timer", on: Flags.pillShowTimer },
            { name: "beats", glyph: "music", label: "Beats", on: true },
            { name: "media", glyph: "music", label: "Media", on: true },
            { name: "appearance", glyph: "cog", label: "Settings", on: true },
            { name: "power", glyph: "shutdown", label: "Power", on: Flags.pillShowPower }
        ]


        x: pill.waybarCapsule
            ? capsulePanel.mapToItem(pill, capsulePanel.width, 0).x - width
            : pill.width - width - 10 * pill.s
        y: pill.restH + 8 * pill.s
        width: 296 * pill.s
        height: drawerBody.implicitHeight + 28 * pill.s
        visible: opacity > 0.01
        opacity: open ? 1 : 0
        enabled: open
        transform: Translate {
            x: waybarDrawer.open ? 0 : 18 * pill.s
            Behavior on x { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
        }
        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }

        Rectangle {
            anchors.fill: parent
            radius: 16 * pill.s
            color: pill.waybarPanel
            border.width: 1
            border.color: Theme.hairSoft
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        Column {
            id: drawerBody
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14 * pill.s
            spacing: 10 * pill.s

            Item {
                width: parent.width
                height: 40 * pill.s

                Column {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2 * pill.s
                    Text {
                        text: clock.hhmm
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 22 * pill.s
                        font.weight: Font.DemiBold
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        text: clock.date
                        color: Theme.dim
                        font.family: Theme.font
                        font.pixelSize: 9 * pill.s
                        font.weight: Font.Medium
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: 1.4 * pill.s
                    }
                }

                Item {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    width: 18 * pill.s
                    height: 18 * pill.s

                    GlyphIcon {
                        anchors.fill: parent
                        name: "close"
                        color: drawerCloseArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.7
                    }
                    MouseArea {
                        id: drawerCloseArea
                        anchors.fill: parent
                        anchors.margins: -5 * pill.s
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: pill.closeWaybarDrawer()
                    }
                }
            }

            Text {
                text: "WORKSPACES"
                color: Theme.dim
                font.family: Theme.fontMono
                font.pixelSize: 8 * pill.s
                font.letterSpacing: 1.3 * pill.s
            }
            Workspaces {
                s: pill.s
                screenName: pill.screenName
                gap: 6 * pill.s
                enabled: waybarDrawer.open
            }

            Text {
                text: "TOGGLES"
                color: Theme.dim
                font.family: Theme.fontMono
                font.pixelSize: 8 * pill.s
                font.letterSpacing: 1.3 * pill.s
            }
            Flow {
                width: parent.width
                spacing: 6 * pill.s

                Repeater {
                    model: [
                        { key: "wifi", glyph: "wifi", label: "Wi-Fi", on: pill.wifiOn },
                        { key: "bt", glyph: "bluetooth", label: "Bluetooth", on: pill.btOn },
                        { key: "dnd", glyph: "dnd", label: "DND", on: Flags.dnd },
                        { key: "awake", glyph: "awake", label: "Awake", on: Flags.keepAwake }
                    ]

                    delegate: Rectangle {
                        required property var modelData

                        width: (parent.width - 6 * pill.s) / 2
                        height: 30 * pill.s
                        radius: 9 * pill.s
                        color: modelData.on
                            ? Qt.alpha(Theme.vermLit, toggleArea.containsMouse ? 0.26 : 0.16)
                            : (toggleArea.containsMouse ? Qt.alpha(Theme.cream, 0.12) : pill.waybarChipBg)

                        Row {
                            anchors.centerIn: parent
                            spacing: 6 * pill.s
                            GlyphIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 13 * pill.s
                                height: 13 * pill.s
                                name: modelData.glyph
                                color: modelData.on ? Theme.vermLit : Theme.iconDim
                                stroke: 1.7
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.label
                                color: modelData.on ? Theme.cream : Theme.iconDim
                                font.family: Theme.font
                                font.pixelSize: 10 * pill.s
                            }
                        }

                        MouseArea {
                            id: toggleArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (modelData.key === "wifi")
                                    pill.requestWaybarSurface("wifi", null, "center");
                                else if (modelData.key === "bt")
                                    pill.requestWaybarSurface("bt", null, "center");
                                else if (modelData.key === "dnd")
                                    Flags.dnd = !Flags.dnd;
                                else if (modelData.key === "awake")
                                    Flags.keepAwake = !Flags.keepAwake;
                            }
                        }
                    }
                }
            }

            Text {
                text: "SURFACES"
                color: Theme.dim
                font.family: Theme.fontMono
                font.pixelSize: 8 * pill.s
                font.letterSpacing: 1.3 * pill.s
            }
            Flow {
                width: parent.width
                spacing: 6 * pill.s

                Repeater {
                    model: waybarDrawer.shortcuts

                    delegate: Rectangle {
                        required property var modelData

                        visible: modelData.on
                        width: (parent.width - 18 * pill.s) / 4
                        height: 50 * pill.s
                        radius: 10 * pill.s
                        color: tileArea.containsMouse ? Qt.alpha(Theme.cream, 0.12) : "transparent"

                        Column {
                            anchors.centerIn: parent
                            spacing: 4 * pill.s
                            GlyphIcon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 17 * pill.s
                                height: 17 * pill.s
                                name: modelData.glyph
                                color: tileArea.containsMouse ? Theme.cream : Theme.iconDim
                                stroke: 1.7
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: modelData.label
                                color: tileArea.containsMouse ? Theme.cream : Theme.dim
                                font.family: Theme.font
                                font.pixelSize: 8.5 * pill.s
                            }
                        }

                        MouseArea {
                            id: tileArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: pill.requestWaybarSurface(modelData.name, null, "center")
                        }
                    }
                }
            }

        }
    }
}
