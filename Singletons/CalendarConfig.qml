pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Calendar connection preferences. Only non-secret account metadata is stored
 * here; the Nextcloud app password belongs in the desktop Secret Service.
 * Offline remains the default and keeps using the local Events store.
 */
Singleton {
    id: root

    property alias mode: adapter.mode
    property alias serverUrl: adapter.serverUrl
    property alias username: adapter.username
    property alias selectedCalendar: adapter.selectedCalendar

    readonly property string settingsPath:
        (Quickshell.env("XDG_STATE_HOME")
            || (Quickshell.env("HOME") + "/.local/state"))
        + "/ukishima/calendar-settings.json"

    FileView {
        id: file
        path: root.settingsPath
        blockLoading: true
        watchChanges: true
        printErrors: false

        onFileChanged: reload()
        onAdapterUpdated: writeAdapter()
        onLoadFailed: function(error) {
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: adapter
            property string mode: "offline"
            property string serverUrl: ""
            property string username: ""
            property string selectedCalendar: ""
        }
    }

    function normalizedServerUrl() {
        var value = String(root.serverUrl || "").trim()
        if (!value)
            return ""
        if (/^http:\/\//i.test(value))
            return ""
        if (!/^https:\/\//i.test(value))
            value = "https://" + value
        return value.replace(/\/+$/, "")
    }
}
