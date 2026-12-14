pragma ComponentBehavior: Bound

import QtQuick
import "../Singletons"
import "../components"

SettingsSurface {
    id: root

    backSurface: "theme"
    implicitHeight: content.implicitHeight
    property int openPicker: 0

    Component.onCompleted: {
        if (["default", "matrix", "cassette"].indexOf(Flags.styleMedia) < 0)
            Flags.styleMedia = "default";
        if (["default", "breeze"].indexOf(Flags.styleWeather) < 0)
            Flags.styleWeather = "default";
        if (Flags.styleWaybar === "minimal")
            Flags.styleWaybar = "flat";
        if (["flat", "rail", "islands", "capsule"].indexOf(Flags.styleWaybar) < 0)
            Flags.styleWaybar = "islands";
    }


    readonly property var waybarStyleChoices: [
        { label: "Flat", value: "flat" },
        { label: "Rail", value: "rail" },
        { label: "Islands", value: "islands" },
        { label: "Capsule", value: "capsule" }
    ]

    readonly property var displayChoices: [
        { label: "Waybar", value: "waybar" },
        { label: "Dynamic", value: "custom" },
        { label: "Status", value: "minimal" },
        { label: "Classic", value: "classic" },
        { label: "System", value: "system" },
    ]

    readonly property var mediaStyleChoices: [
        { label: "Default", value: "default" },
        { label: "Matrix", value: "matrix" },
        { label: "Musicassetta", value: "cassette" }
    ]

    readonly property var scratchChoices: [
        { label: "Default", value: "default" },
        { label: "Cassette", value: "cassette" },
        { label: "Index", value: "index" },
        { label: "Console", value: "console" },
        { label: "Ash", value: "ash" }
    ]

    readonly property var weatherStyleChoices: [
        { label: "Default", value: "default" },
        { label: "Breeze", value: "breeze" }
    ]

    rows: {
        var out = [
            {
                item: pillStyleRow,
                kind: "seg",
                vals: ["custom", "minimal", "classic", "system", "waybar"],
                get: function () { return Flags.mainDisplay; },
                set: function (v) {
                    Flags.mainDisplay = v;
                }
            }
        ];

        if (Flags.mainDisplay === "waybar") {
            out.push({
                item: waybarStyleRow,
                kind: "seg",
                vals: ["flat", "rail", "islands", "capsule"],
                get: function () { return Flags.styleWaybar; },
                set: function (v) { Flags.styleWaybar = v; }
            });
        }

        out.push(
            { item: mediaStyleRow, kind: "seg", vals: ["default", "matrix", "cassette"], get: function () { return Flags.styleMedia; }, set: function (v) { Flags.styleMedia = v; } },
            { item: scratchStyleRow, kind: "seg", vals: ["default", "cassette", "index", "console", "ash"], get: function () { return Flags.styleScratch; }, set: function (v) { Flags.styleScratch = v; } },
            { item: weatherStyleRow, kind: "seg", vals: ["default", "breeze"], get: function () { return Flags.styleWeather; }, set: function (v) { Flags.styleWeather = v; } }
        );
        return out;
    }

    Column {
        id: content
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 0

        SettingsHeader {
            s: root.s
            glyph: "枠"
            title: "SURFACE STYLES"
            showBack: true
        }

        Item { width: 1; height: 12 * root.s }

        SettingsRow {
            id: pillStyleRow
            surface: root
            name: "Pill display"
            icon: "clock"
            sub: "Layout of the resting pill"
            z: root.openPicker === 1 ? 20 : 0

            SettingsDropdown {
                s: root.s
                options: root.displayChoices
                value: Flags.mainDisplay
                open: root.openPicker === 1
                onRequestToggle: root.openPicker = root.openPicker === 1 ? 0 : 1
                onPicked: (v) => {
                    Flags.mainDisplay = v;
                    root.openPicker = 0;
                }
            }
        }

        SettingsRow {
            id: waybarStyleRow
            surface: root
            name: "Waybar style"
            icon: "panel-top"
            visible: Flags.mainDisplay === "waybar"
            sub: "Original Waybar geometry and panel style"
            z: root.openPicker === 5 ? 20 : 0
            last: false

            SettingsDropdown {
                s: root.s
                options: root.waybarStyleChoices
                value: Flags.styleWaybar
                open: root.openPicker === 5
                onRequestToggle: root.openPicker = root.openPicker === 5 ? 0 : 5
                onPicked: (v) => {
                    Flags.styleWaybar = v;
                    root.openPicker = 0;
                }
            }
        }


        SettingsRow {
            id: mediaStyleRow
            surface: root
            name: "Media Player"
            icon: "music"
            sub: "Choose the player card design"
            z: root.openPicker === 2 ? 20 : 0

            SettingsDropdown {
                s: root.s
                options: root.mediaStyleChoices
                value: Flags.styleMedia
                open: root.openPicker === 2

                onRequestToggle: root.openPicker =
                    root.openPicker === 2 ? 0 : 2

                onPicked: (v) => {
                    Flags.styleMedia = v;
                    root.openPicker = 0;
                }
            }
        }

        SettingsRow {
            id: scratchStyleRow
            surface: root
            name: "Scratchpad"
            icon: "type"
            sub: "Choose the notes deck layout"
            z: root.openPicker === 3 ? 20 : 0

            SettingsDropdown {
                s: root.s
                options: root.scratchChoices
                value: Flags.styleScratch
                open: root.openPicker === 3
                onRequestToggle: root.openPicker = root.openPicker === 3 ? 0 : 3
                onPicked: (v) => {
                    Flags.styleScratch = v;
                    root.openPicker = 0;
                }
            }
        }

        SettingsRow {
            id: weatherStyleRow
            surface: root
            name: "Weather"
            icon: "cloud"
            sub: "Choose the weather surface layout"
            z: root.openPicker === 4 ? 20 : 0
            last: true

            SettingsDropdown {
                s: root.s
                options: root.weatherStyleChoices
                value: Flags.styleWeather
                open: root.openPicker === 4
                onRequestToggle: root.openPicker = root.openPicker === 4 ? 0 : 4
                onPicked: (v) => {
                    Flags.styleWeather = v;
                    root.openPicker = 0;
                }
            }
        }
    }
}
