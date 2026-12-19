import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "../Singletons"
import "../components"

/**
 * Mixer surface: DND / Keep-Awake and Night Light controls, plus temperature,
 * volume and microphone faders. Night Light warmth is controlled by hyprsunset.
 */
PillSurface {
    id: root

    mTop: 13
    mLeft: 14
    mRight: 14
    mBottom: 12

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource

    /**
     * Candidate playback nodes. PwObjectTracker binds these nodes below so
     * their PipeWire properties and audio controls are safe to read/write.
     * This list is per-node only internally; the UI is grouped per application.
     */
    readonly property var audioStreamNodes: {
        void Pipewire.nodes.values;
        var out = [];
        var all = Pipewire.nodes.values;

        for (var i = 0; i < all.length; i++) {
            var n = all[i];
            if (n && n.isStream && n.audio)
                out.push(n);
        }
        return out;
    }

    /**
     * One Mixer entry per application. Streams are joined when they share
     * a stable application ID, a meaningful application name, or a
     * non-generic process binary. This also joins helper/child processes
     * whose PipeWire application.name differs from the main application.
     */
    readonly property var activeAudioApps: {
        var entries = [];
        var all = root.audioStreamNodes;

        for (var i = 0; i < all.length; i++) {
            var n = all[i];
            if (!n || !n.audio)
                continue;

            var props = n.properties || {};
            var mediaClass = String(props["media.class"] || "").trim();
            if (mediaClass) {
                if (mediaClass !== "Stream/Output/Audio")
                    continue;
            } else if (!n.isSink || !n.isStream) {
                continue;
            }

            // Hide utility streams from the Mixer UI only.
            var streamIdentity = [
                props["application.name"],
                props["node.name"],
                props["node.description"],
                props["media.name"],
                n.description,
                n.name
            ].filter(Boolean).join(" ").toLowerCase();

            var isCava = /(^|[^a-z0-9])cava([^a-z0-9]|$)/.test(streamIdentity);
            var isGsrDefaultOut = /(^|[^a-z0-9])gsr([^a-z0-9]|$)/.test(streamIdentity)
                && /default[\s_-]*(audio|out|output)/.test(streamIdentity);
            if (isCava || isGsrDefaultOut)
                continue;

            var appName = String(props["application.name"] || "").trim();
            var appId = String(props["application.id"] || "").trim();
            var appIcon = String(props["application.icon-name"] || "").trim();
            var binary = String(props["application.process.binary"] || "").trim();

            // Audio-engine labels (e.g. WEBRTC VoiceEngine) are not app names.
            var genericAppName = !appName
                || /webrtc|voice\s*engine|audio\s*engine|^pipewire$|^pulseaudio$|^alsa$/i.test(appName);
            // Do not merge unrelated apps merely because they share a runtime.
            var genericBinary = !binary
                || /^(electron|node|nodejs|python[0-9.]*|java|javaw|gjs|webview|chromium-sandbox|plugin-container)$/i.test(binary);

            var aliases = [];
            if (appId)
                aliases.push("id:" + appId.toLowerCase());
            if (!genericAppName)
                aliases.push("name:" + appName.toLowerCase());
            if (!genericBinary)
                aliases.push("binary:" + binary.toLowerCase());

            var label;
            var labelRank;
            if (!genericAppName) {
                label = appName;
                labelRank = 4;
            } else if (!genericBinary) {
                label = binary;
                labelRank = 3;
            } else if (appId) {
                label = appId;
                labelRank = 2;
            } else if (appIcon) {
                label = appIcon;
                labelRank = 1;
            } else {
                label = n.description || n.name || "Audio";
                labelRank = 0;
            }

            entries.push({
                node: n,
                aliases: aliases,
                label: label,
                labelRank: labelRank,
                fallbackKey: "node:" + String(n.id)
            });
        }

        // Join streams transitively when any strong application identity matches.
        // PID, media title, and node description are deliberately not identities.
        var parents = [];
        for (var p = 0; p < entries.length; p++)
            parents[p] = p;

        function findRoot(index) {
            while (parents[index] !== index) {
                parents[index] = parents[parents[index]];
                index = parents[index];
            }
            return index;
        }

        function joinRoots(a, b) {
            var rootA = findRoot(a);
            var rootB = findRoot(b);
            if (rootA !== rootB)
                parents[rootB] = rootA;
        }

        var aliasOwners = ({});
        for (var e = 0; e < entries.length; e++) {
            var aliases = entries[e].aliases;
            for (var a = 0; a < aliases.length; a++) {
                var alias = aliases[a];
                if (aliasOwners[alias] !== undefined)
                    joinRoots(e, aliasOwners[alias]);
                else
                    aliasOwners[alias] = e;
            }
        }

        var groups = ({});
        for (var j = 0; j < entries.length; j++) {
            var entry = entries[j];
            var groupRoot = findRoot(j);
            var groupKey = String(groupRoot);
            if (!groups[groupKey]) {
                groups[groupKey] = {
                    key: entry.aliases.length ? entry.aliases[0] : entry.fallbackKey,
                    label: entry.label,
                    labelRank: entry.labelRank,
                    nodes: []
                };
            } else if (entry.labelRank > groups[groupKey].labelRank) {
                groups[groupKey].label = entry.label;
                groups[groupKey].labelRank = entry.labelRank;
            }
            groups[groupKey].nodes.push(entry.node);
        }

        var out = Object.keys(groups).map(function(key) {
            var group = groups[key];
            delete group.labelRank;
            return group;
        });
        out.sort(function(a, b) { return a.label.localeCompare(b.label); });
        return out;
    }

    function applicationLabel(app) {
        return app && app.label ? String(app.label) : "Audio";
    }

    function applicationVolume(app) {
        if (!app || !app.nodes || app.nodes.length === 0)
            return 0;
        var total = 0;
        var count = 0;
        for (var i = 0; i < app.nodes.length; i++) {
            var node = app.nodes[i];
            if (node && node.audio) {
                total += Math.max(0, Math.min(1, Number(node.audio.volume) || 0));
                count++;
            }
        }
        return count > 0 ? total / count : 0;
    }

    function applicationMuted(app) {
        if (!app || !app.nodes || app.nodes.length === 0)
            return false;
        var found = false;
        for (var i = 0; i < app.nodes.length; i++) {
            var node = app.nodes[i];
            if (!node || !node.audio)
                continue;
            found = true;
            if (!node.audio.muted)
                return false;
        }
        return found;
    }

    function setApplicationVolume(app, value) {
        if (!app || !app.nodes)
            return;
        var volume = Math.max(0, Math.min(1, Number(value) || 0));
        for (var i = 0; i < app.nodes.length; i++) {
            var node = app.nodes[i];
            if (node && node.audio)
                node.audio.volume = volume;
        }
    }

    /**
     * Output devices the user can make default: real sinks only, never the
     * per-app playback streams. Sorted by label so the list order stays stable
     * as nodes appear and vanish.
     */
    readonly property var outputSinks: {
        void Pipewire.nodes.values;
        var out = [];
        var all = Pipewire.nodes.values;
        for (var i = 0; i < all.length; i++) {
            var n = all[i];
            if (n && n.isSink && !n.isStream && n.audio)
                out.push(n);
        }
        out.sort((a, b) => root.deviceLabel(a).localeCompare(root.deviceLabel(b)));
        return out;
    }

    /**
     * Input devices the user can make default: real sources only. The sink
     * monitors that Pipewire exposes alongside real mics also match isSink=false,
     * so they are dropped by name to keep the list to actual capture devices.
     */
    readonly property var inputSources: {
        void Pipewire.nodes.values;
        var out = [];
        var all = Pipewire.nodes.values;
        for (var i = 0; i < all.length; i++) {
            var n = all[i];
            if (n && !n.isSink && !n.isStream && n.audio && !/monitor/i.test(n.name || ""))
                out.push(n);
        }
        out.sort((a, b) => root.deviceLabel(a).localeCompare(root.deviceLabel(b)));
        return out;
    }

    function deviceLabel(node) {
        if (!node)
            return "";
        return node.description || node.nickname || node.name || "";
    }

    /** Which device dropdown is open: "out", "in", or "" for none. */
    property string openPicker: ""

    property int focusIndex: -1
    readonly property int faderCount: faders.length
    readonly property var faders: {
        return [nightFader, volFader, micFader];
    }
    readonly property bool surfaceHovered: hoverTracker.hovered

    /**
     * Tick centre of the focused fader, mapped into this mixer's root so the
     * bead glides as keyboard/hover focus moves across the row. Layout deps are
     * voided before mapToItem so the binding re-evaluates on resize (else stale).
     */
    readonly property point focusTickPoint: {
        void root.width;
        void root.height;
        void root.focusIndex;
        const i = Math.max(0, Math.min(faders.length - 1, root.focusIndex));
        const f = faders[i];
        if (!f)
            return Qt.point(0, 0);
        return f.mapToItem(root, f.tickCenter.x, f.tickCenter.y);
    }

    ameForm: "tick"
    amePoint: focusTickPoint

    /**
     * Pointer-driven fader targeting. MouseArea hover is flaky on this
     * layer-shell surface, so a non-blocking HoverHandler is the only hover
     * source. Its pointer x maps to a fader column and drives keyboard focus.
     */
    readonly property int hoverIndex: surfaceHovered && width > 0 && faders.length > 0
        && hoverTracker.point.position.y >= faderRow.y
        ? Math.max(0, Math.min(faders.length - 1, Math.floor(hoverTracker.point.position.x / (width / faders.length))))
        : -1
    onHoverIndexChanged: if (hoverIndex >= 0 && !keyLatch.running) focusIndex = hoverIndex

    HoverHandler {
        id: hoverTracker
    }

    /**
     * Brief keyboard-nav precedence: an arrow keypress latches focus for
     * Motion.standard so a stray pointer move doesn't yank the target away
     * mid-navigation. Hover resumes driving focus once it lapses.
     */
    Timer {
        id: keyLatch
        interval: Motion.standard
    }

    onActiveChanged: {
        focusIndex = active ? 0 : -1;
        if (!active)
            openPicker = "";
    }

    /**
     * Nudge the focused fader by `deltaPct` percent. Returns true when a fader
     * handled the step.
     */
    function stepFocused(deltaPct) {
        if (focusIndex < 0)
            return false;
        faders[focusIndex].step(deltaPct);
        keyLatch.restart();
        return true;
    }

    /**
     * Move keyboard focus across the fader row, wrapping at the ends. `dir` is +1
     * (right) or -1 (left); a fresh focus lands on the first or last fader.
     */
    function moveFocus(dir) {
        focusIndex = focusIndex < 0 ? (dir > 0 ? 0 : faders.length - 1)
                                    : (focusIndex + dir + faders.length) % faders.length;
        keyLatch.restart();
    }

    Component.onCompleted: Devices.detect()

    property int pendingNightTemp: -1
    property int pendingBacklight: -1

    Timer {
        id: nightTempDebounce
        interval: 160
        onTriggered: if (root.pendingNightTemp >= 0) {
            NightLight.setTemp(root.pendingNightTemp);
            root.pendingNightTemp = -1;
        }
    }

    Timer {
        id: blDebounce
        interval: 160
        onTriggered: if (root.pendingBacklight >= 0) {
            Devices.setBacklight(root.pendingBacklight);
            root.pendingBacklight = -1;
        }
    }

    PwObjectTracker {
        objects: [root.sink, root.source]
            .concat(root.outputSinks)
            .concat(root.inputSources)
            .concat(root.audioStreamNodes)
            .filter(Boolean)
    }

    /**
     * Keep the internal-backlight fader live: Devices.backlightPct is only
     * written at startup and on drag, so keyboard changes (swayosd writing the
     * same sysfs node) never showed up. The Backlight poller sees those writes
     * within its 1s loop and this mirrors the reading into the fader's value.
     */
    Connections {
        target: Backlight
        function onChanged() {
            Devices.backlightPct = Math.round(Backlight.brightness * 100);
        }
    }

    component IconChip: Rectangle {
        id: chip
        property string glyph: ""
        property bool on: false
        property string tipTitle: ""
        property string tipDesc: ""
        signal toggled()

        width: 26 * root.s
        height: 26 * root.s
        radius: 8 * root.s
        color: chip.on ? Theme.frameBg : "transparent"
        border.width: 1
        border.color: chip.on ? Theme.frameBorder : Theme.border

        GlyphIcon {
            anchors.centerIn: parent
            width: 16 * root.s
            height: 16 * root.s
            name: chip.glyph
            color: chip.on ? Theme.vermLit : Theme.iconDim
            stroke: 1.7
        }
        HoverHandler {
            id: chipHover
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.toggled()
        }

        Tooltip {
            s: root.s
            placement: "below"
            title: chip.tipTitle
            desc: chip.tipDesc
            show: chipHover.hovered
        }
    }

    /**
     * Header device picker: an icon-only button that toggles its dropdown. It
     * reads as an open field (onGlow tint and border) while its list is showing,
     * the same affordance the display surface uses, so no chevron is needed.
     */
    component DevicePickerChip: Rectangle {
        id: dchip
        property string glyph: ""
        property bool open: false
        property string tip: ""
        signal toggled()

        width: 26 * root.s
        height: 26 * root.s
        radius: 8 * root.s
        color: dchip.open ? Qt.alpha(Theme.onGlow, 0.14)
            : (dchipHover.hovered ? Theme.frameBg : "transparent")
        border.width: 1
        border.color: dchip.open ? Qt.alpha(Theme.onGlow, 0.5) : Theme.border
        Behavior on color { ColorAnimation { duration: Motion.fast } }

        GlyphIcon {
            anchors.centerIn: parent
            width: 16 * root.s
            height: 16 * root.s
            name: dchip.glyph
            color: dchip.open ? Theme.vermLit : Theme.iconDim
            stroke: 1.7
        }
        HoverHandler {
            id: dchipHover
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: dchip.toggled()
        }

        Tooltip {
            s: root.s
            placement: "below"
            title: dchip.tip
            show: dchipHover.hovered && !dchip.open
        }
    }

    Item {
        id: header
        z: 5
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 26 * root.s

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8 * root.s
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: Flags.showGlyphs
                text: "調"
                color: Theme.cream
                font.family: Theme.fontJp
                font.weight: Font.Medium
                font.pixelSize: 16 * root.s
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "MIXER"
                color: Theme.subtle
                font.family: Theme.font
                font.pixelSize: 11 * root.s
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.6 * root.s
            }
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6 * root.s
            DevicePickerChip {
                glyph: "speaker"
                open: root.openPicker === "out"
                tip: "Output device"
                onToggled: root.openPicker = root.openPicker === "out" ? "" : "out"
            }
            DevicePickerChip {
                glyph: "mic"
                open: root.openPicker === "in"
                tip: "Input device"
                onToggled: root.openPicker = root.openPicker === "in" ? "" : "in"
            }
            IconChip {
                glyph: "dnd"
                on: Flags.dnd
                tipTitle: "Do not disturb"
                tipDesc: "Silence notifications"
                onToggled: Flags.dnd = !Flags.dnd
            }
            IconChip {
                glyph: "awake"
                on: Flags.keepAwake
                tipTitle: "Keep awake"
                tipDesc: "Block sleep & screen-off"
                onToggled: Flags.keepAwake = !Flags.keepAwake
            }

            IconChip {
                glyph: "sun"
                on: Flags.nightLightMode === "on"
                    || (Flags.nightLightMode === "scheduled" && NightLight.windowOpen())
                tipTitle: "Night light"
                tipDesc: "Toggle night light"
                onToggled: {
                    if (Flags.nightLightMode === "on"
                        || (Flags.nightLightMode === "scheduled" && NightLight.windowOpen()))
                        NightLight.setMode("off");
                    else
                        NightLight.setMode("on");
                }
            }

            IconChip {
                glyph: "gamepad"
                on: Flags.gameMode
                tipTitle: "Game mode"
                tipDesc: "Strip effects, quiet the desktop"
                onToggled: Flags.gameMode = !Flags.gameMode
            }
        }
    }

    Rectangle {
        id: divider
        anchors.top: header.bottom
        anchors.topMargin: 10 * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Theme.hair
    }

    /**
     * Device dropdown overlay. Both the output and input pickers reuse this: the
     * `kind` ("out"/"in") keys it to root.openPicker, `model` is the node list,
     * `current` is the active default, and `onPick` writes the matching
     * preferredDefault. It floats above the faders right-aligned under the header
     * so the mixer height stays fixed while a list is open.
     */
    component DeviceMenu: Item {
        id: menu
        property string kind: ""
        property var model: []
        property var current
        signal pick(var node)

        readonly property bool open: root.openPicker === kind
        z: 7
        visible: open
        anchors.top: divider.bottom
        anchors.topMargin: 6 * root.s
        anchors.right: parent.right
        width: 300 * root.s
        height: panel.height

        /**
         * Shadow caster kept apart from the option text. A layer over the labels
         * would rasterise the glyphs and soften them, so the halo lives on this
         * textless backing rect and the panel above stays unlayered and crisp.
         */
        Rectangle {
            anchors.fill: panel
            visible: menu.open
            radius: panel.radius
            color: Theme.cardBot
            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: Theme.shadow
                shadowBlur: 0.6
                shadowVerticalOffset: 4 * root.s
            }
        }

        Rectangle {
            id: panel
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: Math.min(menu.model.length * 24 * root.s + 4 * root.s, 150 * root.s)
            clip: true
            radius: 9 * root.s
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardTop }
                GradientStop { position: 1.0; color: Theme.cardBot }
            }
            border.width: 1
            border.color: Theme.frameBorder

            ListView {
                anchors.fill: parent
                anchors.margins: 2 * root.s
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: menu.model

                delegate: Rectangle {
                    id: devRow
                    required property var modelData
                    readonly property bool current: menu.current === modelData

                    width: ListView.view.width
                    height: 24 * root.s
                    radius: 7 * root.s
                    color: devRowHover.hovered ? Theme.frameBg
                        : (devRow.current ? Qt.alpha(Theme.onGlow, 0.16) : "transparent")

                    HoverHandler { id: devRowHover }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 9 * root.s
                        anchors.right: parent.right
                        anchors.rightMargin: 9 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.deviceLabel(devRow.modelData)
                        elide: Text.ElideRight
                        color: devRow.current ? Theme.cream : Theme.subtle
                        font.family: Theme.font
                        font.pixelSize: 10.5 * root.s
                        font.weight: devRow.current ? Font.Bold : Font.Medium
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            menu.pick(devRow.modelData);
                            root.openPicker = "";
                        }
                    }
                }
            }
        }
    }

    DeviceMenu {
        kind: "out"
        model: root.outputSinks
        current: root.sink
        onPick: (node) => Pipewire.preferredDefaultAudioSink = node
    }

            DeviceMenu {
        kind: "in"
        model: root.inputSources
        current: root.source
        onPick: (node) => Pipewire.preferredDefaultAudioSource = node
    }

    Process {
        id: nightLightProc
        command: [
            Config.join(Config.env("XDG_CONFIG_HOME", Quickshell.env("HOME") + "/.config"), ["hypr", "UserScripts", "scripts", "Hyprsunset.sh"]),
            "toggle"
        ]
    }

    Row {
        id: faderRow
        anchors.top: divider.bottom
        anchors.topMargin: 11 * root.s
        anchors.left: parent.left
        anchors.right: parent.right
        height: 146 * root.s
        spacing: 0

        readonly property real colW: width / Math.max(1, root.faderCount)




        VFader {
            id: nightFader
            width: faderRow.colW
            s: root.s
            icon: "moon"
            subLabel: "Night Light"
            subPersistent: true
            focused: root.focusIndex === 0
            value: Math.max(0, Math.min(1,
                ((root.pendingNightTemp >= 0 ? root.pendingNightTemp : NightLight.clampTemp(Flags.nightLightTemp)) - 2200) / 3800))
            valueLabel: (root.pendingNightTemp >= 0 ? root.pendingNightTemp : NightLight.clampTemp(Flags.nightLightTemp)) + "K"
            onMoved: (v) => root.pendingNightTemp = Math.round(2200 + v * 3800)
            onCommitted: (v) => {
                root.pendingNightTemp = Math.round(2200 + v * 3800);
                nightTempDebounce.restart();
            }
        }
        VFader {
            id: volFader
            width: faderRow.colW
            s: root.s
            icon: (root.sink && root.sink.audio && root.sink.audio.muted) ? "speaker-off" : "speaker"
            subLabel: "Volume"
            subPersistent: false
            focused: root.focusIndex === 1
            value: root.sink && root.sink.audio ? root.sink.audio.volume : 0
            valueLabel: Math.round((root.sink && root.sink.audio ? root.sink.audio.volume : 0) * 100) + "%"
            muted: root.sink && root.sink.audio ? root.sink.audio.muted : false
            onMoved: (v) => { if (root.sink && root.sink.audio) root.sink.audio.volume = v; }
        }
        VFader {
            id: micFader
            width: faderRow.colW
            s: root.s
            icon: (root.source && root.source.audio && root.source.audio.muted) ? "mic-off" : "mic"
            subLabel: "Microphone"
            subPersistent: false
            focused: root.focusIndex === 2
            value: root.source && root.source.audio ? root.source.audio.volume : 0
            valueLabel: (root.source && root.source.audio && root.source.audio.muted)
                ? "off"
                : (Math.round((root.source && root.source.audio ? root.source.audio.volume : 0) * 100) + "%")
            muted: root.source && root.source.audio ? root.source.audio.muted : false
            onMoved: (v) => { if (root.source && root.source.audio) root.source.audio.volume = v; }

            MouseArea {
                id: micMute
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: 24 * root.s
                height: 22 * root.s
                cursorShape: Qt.PointingHandCursor
                onClicked: { if (root.source && root.source.audio) root.source.audio.muted = !root.source.audio.muted; }
            }
        }
    }

    Column {
        id: appAudioSection
        anchors.top: faderRow.bottom
        anchors.topMargin: 10 * root.s
        anchors.horizontalCenter: parent.horizontalCenter
        width: 93 * Math.max(4, root.faderCount) * root.s
        spacing: 7 * root.s
        visible: root.settled && root.activeAudioApps.length > 0

        Text {
            visible: root.activeAudioApps.length > 0
            text: "ACTIVE AUDIO"
            horizontalAlignment: Text.AlignHCenter
            width: parent.width
            color: Theme.subtle
            font.family: Theme.font
            font.pixelSize: 8.5 * root.s
            font.weight: Font.DemiBold
            font.letterSpacing: 1.2 * root.s
        }

        Repeater {
            model: root.activeAudioApps

            delegate: Item {
    id: appRow
    required property var modelData

    width: appAudioSection.width
    height: 24 * root.s

    readonly property real level: root.applicationVolume(appRow.modelData)
    readonly property bool muted: root.applicationMuted(appRow.modelData)

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        spacing: 6 * root.s

        Text {
            width: 84 * root.s
            text: root.applicationLabel(appRow.modelData)
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 10 * root.s
            font.weight: Font.Medium
            elide: Text.ElideRight
            verticalAlignment: Text.AlignVCenter
        }

        Rectangle {
            id: track
            width: 124 * root.s
            height: 5 * root.s
            radius: 2.5 * root.s
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.threadBg

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * appRow.level
                radius: parent.radius
                color: appRow.muted ? Theme.vermDim : Theme.vermLit

                Behavior on width {
                    NumberAnimation {
                        duration: Motion.fast
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor

                onPressed: (mouse) => {
                    root.setApplicationVolume(appRow.modelData, mouse.x / width);
                }

                onPositionChanged: (mouse) => {
                    if (pressed)
                        root.setApplicationVolume(appRow.modelData, mouse.x / width);
                }
            }
        }

        Text {
            width: 35 * root.s
            text: Math.round(appRow.level * 100) + "%"
            color: appRow.muted ? Theme.dim : Theme.cream
            font.family: Theme.font
            font.pixelSize: 10 * root.s
            font.weight: Font.DemiBold
            font.features: ({ "tnum": 1 })
            horizontalAlignment: Text.AlignRight
            verticalAlignment: Text.AlignVCenter
        }
    }
}
        }
    }

    MouseArea {
        id: wheelArea
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        property real acc: 0
        onWheel: (event) => {
            acc += event.angleDelta.y / 120;
            const notches = Math.trunc(acc);
            if (notches !== 0 && root.stepFocused(notches * 5))
                acc -= notches;
            event.accepted = true;
        }
    }
}
