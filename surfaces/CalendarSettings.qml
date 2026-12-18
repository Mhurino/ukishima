pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Quickshell
import "../Singletons"
import "../components"

/** Calendar settings: Offline or Nextcloud Login Flow v2. */
SettingsSurface {
    id: root

    mTop: 15
    mLeft: 19
    mRight: 19
    mBottom: 14
    backSurface: "appearance"
    implicitHeight: content.implicitHeight
    rows: []

    readonly property bool nextcloudMode: CalendarConfig.mode === "nextcloud"

    Component.onCompleted: {
        if (nextcloudMode && CalendarConfig.serverUrl.length > 0)
            Qt.callLater(CalDAV.restoreConnection);
    }

    Column {
        id: content
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 9 * root.s

        SettingsHeader {
            s: root.s
            glyph: "暦"
            title: "CALENDAR"
            showBack: true
        }

        Text {
            width: parent.width
            text: "Choose where Ukishima stores calendar events. Nextcloud uses your server account; Offline keeps events on this PC."
            color: Theme.subtle
            font.family: Theme.font
            font.pixelSize: 10.5 * root.s
            wrapMode: Text.WordWrap
        }

        SettingsSeg {
            s: root.s
            options: [
                { label: "Offline", value: "offline" },
                { label: "Nextcloud", value: "nextcloud" }
            ]
            value: CalendarConfig.mode
            onPicked: (value) => {
                CalendarConfig.mode = value;
                if (value === "nextcloud" && CalendarConfig.serverUrl.length > 0)
                    CalDAV.restoreConnection();
            }
        }

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.hair
        }

        Column {
            width: parent.width
            spacing: 7 * root.s
            visible: !root.nextcloudMode

            Row {
                spacing: 7 * root.s
                GlyphIcon {
                    width: 16 * root.s
                    height: 16 * root.s
                    name: "hard-drive"
                    color: Theme.iconDim
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    text: "Offline calendar"
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 12 * root.s
                    font.weight: Font.DemiBold
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
            Text {
                width: parent.width
                text: "Events stay on this PC. No account login or network connection is needed. Switching modes does not copy or delete events on either side."
                color: Theme.subtle
                font.family: Theme.font
                font.pixelSize: 10.5 * root.s
                wrapMode: Text.WordWrap
            }
        }

        Column {
            width: parent.width
            spacing: 7 * root.s
            visible: root.nextcloudMode

            Text {
                width: parent.width
                text: "Enter only your Nextcloud server address. Ukishima opens your default browser for sign-in; your main password and two-factor authentication are entered only on Nextcloud. Ukishima receives a device-specific app credential."
                color: Theme.subtle
                font.family: Theme.font
                font.pixelSize: 10 * root.s
                wrapMode: Text.WordWrap
            }

            Text {
                text: "SERVER ADDRESS"
                color: Theme.subtle
                font.family: Theme.font
                font.pixelSize: 9.5 * root.s
                font.weight: Font.DemiBold
            }
            Rectangle {
                width: parent.width
                height: 35 * root.s
                radius: 8 * root.s
                color: Theme.frameBg
                border.width: 1
                border.color: serverInput.activeFocus ? Theme.flameGlow : Theme.frameBorder

                TextInput {
                    id: serverInput
                    anchors.fill: parent
                    anchors.leftMargin: 10 * root.s
                    anchors.rightMargin: 10 * root.s
                    verticalAlignment: TextInput.AlignVCenter
                    text: CalendarConfig.serverUrl
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 11 * root.s
                    selectByMouse: true
                    selectionColor: Theme.verm
                    onTextEdited: CalendarConfig.serverUrl = text
                    onEditingFinished: CalendarConfig.serverUrl = text.trim()
                }
            }
            Text {
                width: parent.width
                text: "Example: https://cloud.example.com — use the server root, not /apps/calendar. The address is saved only in your local user settings."
                color: Theme.faint
                font.family: Theme.font
                font.pixelSize: 9 * root.s
                wrapMode: Text.WordWrap
            }

            Rectangle {
                width: parent.width
                height: 34 * root.s
                radius: 8 * root.s
                color: CalDAV.busy ? Theme.frameBg : Qt.alpha(Theme.flameGlow, 0.15)
                border.width: 1
                border.color: Qt.alpha(Theme.flameGlow, 0.45)
                opacity: serverInput.text.trim().length > 0 && !CalDAV.busy ? 1 : 0.55

                Text {
                    anchors.centerIn: parent
                    text: CalDAV.state === "waiting-browser" ? "Waiting for browser approval…"
                        : CalDAV.busy ? "Connecting…"
                        : (CalDAV.state === "connected" ? "Test connection again" : "Connect with Nextcloud")
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 10.5 * root.s
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: serverInput.text.trim().length > 0 && !CalDAV.busy
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        if (CalDAV.state === "connected")
                            CalDAV.restoreConnection();
                        else
                            CalDAV.startLogin(serverInput.text);
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 29 * root.s
                radius: 8 * root.s
                color: "transparent"
                border.width: 1
                border.color: Theme.frameBorder
                visible: CalDAV.state === "waiting-browser"
                Text {
                    anchors.centerIn: parent
                    text: "Cancel login"
                    color: Theme.subtle
                    font.family: Theme.font
                    font.pixelSize: 9.5 * root.s
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CalDAV.cancelLogin()
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.hair
            }

            Row {
                width: parent.width
                spacing: 7 * root.s
                GlyphIcon {
                    width: 15 * root.s
                    height: 15 * root.s
                    name: CalDAV.connected ? "check" : (CalDAV.state === "error" ? "close" : "cloud")
                    color: CalDAV.connected ? Theme.flameGlow : (CalDAV.state === "error" ? Theme.vermLit : Theme.iconDim)
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    width: parent.width - 22 * root.s
                    text: CalDAV.connected ? "CONNECTED — CALDAV VERIFIED"
                        : (CalDAV.state === "error" ? "CONNECTION FAILED" : "NOT CONNECTED")
                    color: CalDAV.connected ? Theme.flameGlow : (CalDAV.state === "error" ? Theme.vermLit : Theme.subtle)
                    font.family: Theme.font
                    font.pixelSize: 9.5 * root.s
                    font.weight: Font.Bold
                    anchors.verticalCenter: parent.verticalCenter
                    wrapMode: Text.WordWrap
                }
            }

            Text {
                width: parent.width
                text: CalDAV.message
                color: CalDAV.state === "error" ? Theme.vermLit : Theme.subtle
                font.family: Theme.font
                font.pixelSize: 9.5 * root.s
                wrapMode: Text.WordWrap
            }

            Text {
                visible: CalDAV.connected
                width: parent.width
                text: "Account: " + CalDAV.username + " · " + CalDAV.calendars.length + " calendar(s) found"
                color: Theme.faint
                font.family: Theme.font
                font.pixelSize: 9 * root.s
                wrapMode: Text.WordWrap
            }

            Column {
                width: parent.width
                spacing: 4 * root.s
                visible: CalDAV.connected && CalDAV.calendars.length > 0
                Repeater {
                    model: CalDAV.calendars
                    delegate: Row {
                        required property var modelData
                        width: parent.width
                        spacing: 6 * root.s
                        GlyphIcon {
                            width: 12 * root.s
                            height: 12 * root.s
                            name: "calendar-days"
                            color: Theme.iconDim
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            width: parent.width - 18 * root.s
                            text: modelData.name + (modelData.writable ? " · writable"
                                : (modelData.permissionsKnown ? " · read-only" : " · permissions unknown"))
                            color: Theme.subtle
                            font.family: Theme.font
                            font.pixelSize: 9.5 * root.s
                            elide: Text.ElideRight
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 29 * root.s
                radius: 8 * root.s
                color: "transparent"
                border.width: 1
                border.color: Theme.frameBorder
                visible: CalDAV.connected
                Text {
                    anchors.centerIn: parent
                    text: "Disconnect and remove saved access"
                    color: Theme.vermLit
                    font.family: Theme.font
                    font.pixelSize: 9.5 * root.s
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: CalDAV.disconnectAndForget()
                }
            }

            Text {
                width: parent.width
                text: "Opening Calendar downloads the displayed month from all discovered Nextcloud calendars, including subscriptions. New appointments are saved to Personale. Calendars without write permission are read-only; editing existing remote event details is not available yet."
                color: Theme.faint
                font.family: Theme.font
                font.pixelSize: 8.8 * root.s
                wrapMode: Text.WordWrap
            }
        }
    }
}
