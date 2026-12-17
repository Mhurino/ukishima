pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import "../Singletons"
import "../components"

/**
 * 相 APPEARANCE index: the door into the appearance settings, split into four
 * category tiles — DISPLAY (pill layout, clock, glyphs), THEME (colours and the
 * wallpaper folder), FONT (the family picker) and INTERFACE (scale, motion,
 * auto-hide). Picking a tile morphs the pill into that category's sub-surface;
 * the back chevron on each returns here, and an empty click or the cog closes.
 * Reached from the pill's hover row and folds back into it on a dismiss.
 */
SettingsSurface {
    id: root

    backSurface: ""
    implicitHeight: content.implicitHeight

    rows: [
        { item: dispTile, kind: "nav", surface: "display" },
        { item: ifaceTile, kind: "nav", surface: "interface" },
        { item: themeTile, kind: "nav", surface: "theme" },
        { item: dockTile, kind: "nav", surface: "dock" },
        { item: calendarTile, kind: "nav", surface: "calendarsettings" },
        { item: profileTile, kind: "nav", surface: "profile" }
    ]


    Column {
        id: content
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 0

                SettingsHeader {
            s: root.s
            glyph: "設"
            title: "SETTINGS"
            showBack: false
        }

        Item { width: 1; height: 12 * root.s }

                SettingsRow {
            id: dispTile
            surface: root
            icon: "monitor"
            name: "Display"
            sub: "Pill layout · time · glyphs"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === dispTile ? Theme.cream : Theme.iconDim
                stroke: 1.9
            }
        }

                SettingsRow {
            id: ifaceTile
            surface: root
            icon: "mixer"
            name: "Interface"
            sub: "Scale, motion, auto-hide"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === ifaceTile ? Theme.cream : Theme.iconDim
                stroke: 1.9
            }
        }

                SettingsRow {
            id: themeTile
            surface: root
            icon: "palette"
            name: "Appearance"
            sub: "Theme, glass, colors and wallpaper"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === themeTile ? Theme.cream : Theme.iconDim
                stroke: 1.9
            }
        }

                SettingsRow {
            id: dockTile
            surface: root
            icon: "app-window"
            name: "Dock"
            sub: "Position, size and visibility"
            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === dockTile ? Theme.cream : Theme.iconDim
                stroke: 1.9
            }
        }

                SettingsRow {
            id: calendarTile
            surface: root
            icon: "calendar-days"
            name: "Calendar"
            sub: "Nextcloud sync or offline calendar"

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === calendarTile ? Theme.cream : Theme.iconDim
                stroke: 1.9
            }
        }

        SettingsRow {
            id: profileTile
            surface: root
            icon: "user"
            name: "Profile"
            sub: "User and system information"
            last: true

            GlyphIcon {
                width: 16 * root.s
                height: 16 * root.s
                name: "chevron-right"
                color: root.focusRowItem === profileTile ? Theme.cream : Theme.iconDim
                stroke: 1.9
            }
        }
    }
}
