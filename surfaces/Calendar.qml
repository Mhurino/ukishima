pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Quickshell
import "../Singletons"
import "../components"

/**
 * Calendar surface: the month grid and an event editor that grows out to the
 * right when a day is picked.
 *
 * The month grid keeps its header, month navigation, weekday row and day cells.
 * Today keeps its warm frame and Ame ring; days with stored events mark their
 * number warm with a small ember dot. Selecting a day opens an editor listing
 * that day's events with a delete tap and an add form (start, end, title).
 *
 * The date math (offset/monthLen/rows/today/shiftMonth/resetToday) is unchanged.
 * The pill grows wider only when the event editor opens, while implicitHeight
 * still follows the live row count. The view date resets to today on open, and
 * Ame keeps targeting today via ameForm/amePoint.
 */
PillSurface {
    id: root

    mTop: 16
    mLeft: 18
    mRight: 18
    mBottom: 16

    readonly property var loc: Qt.locale("en_US")
    readonly property bool remoteMode: CalendarConfig.mode === "nextcloud"
    property string remoteStatus: ""
    property var deleteCandidate: null

    function scheduleRemoteRefresh() {
        if (root.active && root.remoteMode)
            remoteRefreshTimer.restart();
    }

    function requestRemoteDeleteConfirmation(itemData) {
        if (!root.remoteMode || !itemData)
            return;
        if (itemData.calendarWritable !== true) {
            root.remoteStatus = "Questo calendario è di sola lettura oppure non espone i permessi di scrittura.";
            return;
        }
        if (!itemData.href || !itemData.etag || !itemData.uid) {
            root.remoteStatus = "Questo elemento non ha un ETag/UID valido. Aggiorna il calendario prima di cancellarlo.";
            return;
        }
        if (String(itemData.componentType || "VEVENT").toUpperCase() === "VFREEBUSY") {
            root.remoteStatus = "Le informazioni di disponibilità non sono eliminabili da questa schermata.";
            return;
        }
        root.deleteCandidate = itemData;
    }

    function confirmRemoteDelete() {
        if (!root.deleteCandidate)
            return;
        if (CalDAV.deleteEvent(root.deleteCandidate))
            root.remoteStatus = "Cancellazione richiesta a Nextcloud…";
    }

    function restoreVisibleRemoteCache() {
        var found = Events.useRemoteCache(root.viewYear, root.viewMonth);
        if (found) {
            root.remoteStatus = "Showing saved events"
                + (Events.remoteCacheSyncedAt.length > 0
                    ? " · last sync " + Events.remoteCacheSyncedAt : "") + ".";
        } else {
            root.remoteStatus = "No saved copy for this month yet. Syncing with Nextcloud…";
        }
    }

    function requestRemoteRefresh() {
        if (!root.active || !root.remoteMode || CalDAV.eventLoading
                || CalDAV.eventSaving || CalDAV.eventDeleting)
            return;
        remoteRefreshTimer.stop();
        if (CalDAV.connected) {
            CalDAV.refreshEvents(root.viewYear, root.viewMonth);
        } else if (CalendarConfig.serverUrl.length > 0 && CalendarConfig.username.length > 0) {
            CalDAV.restoreConnection();
        } else {
            root.remoteStatus = "Connect to Nextcloud in Settings → Calendar first.";
        }
    }

    Timer {
        id: remoteRefreshTimer
        interval: 300
        repeat: false
        onTriggered: root.requestRemoteRefresh()
    }

    // Pick up changes made on the phone while this calendar stays open.
    Timer {
        interval: 300000
        repeat: true
        running: root.active && root.remoteMode
        onTriggered: root.scheduleRemoteRefresh()
    }

    Connections {
        target: CalDAV
        function onConnectedChanged() {
            if (CalDAV.connected && root.active && root.remoteMode)
                root.scheduleRemoteRefresh();
        }
        function onEventsLoaded(items, year, month, message) {
            if (!root.active || !root.remoteMode)
                return;
            if (Number(year) !== root.viewYear || Number(month) !== root.viewMonth) {
                root.scheduleRemoteRefresh();
                return;
            }
            // A partial response must not replace a complete saved snapshot.
            if (message.indexOf("Some calendars could not be read:") !== -1) {
                root.remoteStatus = message + (Events.remoteCacheHit
                    ? " Showing the last saved copy." : " The partial result was not cached.");
                return;
            }
            Events.setRemoteEvents(items, year, month, true);
            root.remoteStatus = message;
        }
        function onEventLoadFailed(message, year, month) {
            if (!root.active || !root.remoteMode)
                return;
            if (Number(year) !== root.viewYear || Number(month) !== root.viewMonth) {
                root.scheduleRemoteRefresh();
                return;
            }
            // Keep the last valid cache in memory; a network failure is not an empty calendar.
            root.remoteStatus = message + (Events.remoteCacheHit
                ? " Showing the last saved local copy." : "");
        }
    }

    Connections {
        target: CalDAV
        function onEventCreated(message, uid) {
            root.remoteStatus = message;
            editor.clearForm();
            root.scheduleRemoteRefresh();
        }
        function onEventCreateFailed(message) {
            root.remoteStatus = message;
        }
        function onEventDeleted(message, href, uid) {
            root.deleteCandidate = null;
            root.remoteStatus = message;
            root.scheduleRemoteRefresh();
        }
        function onEventDeleteFailed(message) {
            root.deleteCandidate = null;
            root.remoteStatus = message;
            // A conflict, refresh the current snapshot before the next attempt.
            root.scheduleRemoteRefresh();
        }
    }

    readonly property date today: sysClock.date
    property int viewYear: today.getFullYear()
    property int viewMonth: today.getMonth()

    readonly property int offset: firstWeekdayOffset(viewYear, viewMonth)
    readonly property int monthLen: daysInMonth(viewYear, viewMonth)
    readonly property int rows: Math.ceil((offset + monthLen) / 7)

    readonly property real cellH: 24 * s
    readonly property real rowGap: 2 * s

    readonly property real gridW: 282 * s
    readonly property real editorW: 220 * s
    readonly property real gutter: 18 * s

    readonly property bool editorShown: selectedDate.length > 0

    /**
     * Selection: selectedDate is the picked day (and a span's start), selEndDate
     * the span's last day or "" for a single day. pickingEnd arms the grid so the
     * next day click closes the span; hoverDay previews that span live while the
     * pointer moves. Keys are zero-padded "YYYY-MM-DD" so a string compare spans
     * them, even across months.
     */
    property string selectedDate: ""
    property string selEndDate: ""
    property bool pickingEnd: false
    property int hoverDay: 0

    /** Span end the grid paints: the live hover while arming, else the set end. */
    readonly property string rangeEndKey: pickingEnd && hoverDay > 0 ? dateKey(hoverDay) : selEndDate
    readonly property string rangeLo: {
        if (selectedDate.length === 0) return "";
        var b = rangeEndKey;
        if (b.length === 0) return selectedDate;
        return selectedDate < b ? selectedDate : b;
    }
    readonly property string rangeHi: {
        if (selectedDate.length === 0) return "";
        var b = rangeEndKey;
        if (b.length === 0) return selectedDate;
        return selectedDate < b ? b : selectedDate;
    }
    function inRange(key) {
        return key.length > 0 && rangeLo.length > 0 && key >= rangeLo && key <= rangeHi;
    }

    /** "ddd d MMM" for a single day, "d MMM" without the weekday. */
    function fmtDay(key, dow) {
        var p = key.split("-");
        var d = new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]));
        return loc.toString(d, dow ? "ddd d MMM" : "d MMM");
    }

    /** "22–25 Jun" within a month, "29 Jun – 2 Jul" across one. */
    function fmtSpan(loKey, hiKey) {
        var lp = loKey.split("-");
        var hp = hiKey.split("-");
        if (lp[0] === hp[0] && lp[1] === hp[1]) {
            var d = new Date(Number(lp[0]), Number(lp[1]) - 1, Number(lp[2]));
            return Number(lp[2]) + "–" + Number(hp[2]) + " " + loc.toString(d, "MMM");
        }
        return fmtDay(loKey, false) + " – " + fmtDay(hiKey, false);
    }

    readonly property real gridHeight: grid.y + rows * cellH + (rows - 1) * rowGap

    /** The editor adds its column and divider gutter only when visible. */
    implicitWidth: gridW + (editorShown ? editorW + gutter : 0)

    implicitHeight: gridHeight + (remoteMode ? 21 * s : 0)

    readonly property bool todayVisible: viewMonth === today.getMonth()
        && viewYear === today.getFullYear()

    /**
     * Ame is the focus cursor: it rings the picked day, or today when this month
     * is in view with nothing picked. Browsing another month with nothing picked
     * leaves no focus, so the bead parks as a soul ember on the 暦 header glyph
     * (the calendar's lantern, mirroring Sysmon) rather than floating over a
     * random date cell — which is what read as Ame jumping somewhere random.
     */
    readonly property bool selectedInView: selectedDate.length > 0
        && Number(selectedDate.split("-")[1]) === viewMonth + 1
        && Number(selectedDate.split("-")[0]) === viewYear
    readonly property int focusDay: selectedInView
        ? Number(selectedDate.split("-")[2])
        : (todayVisible ? today.getDate() : 0)
    readonly property bool focused: focusDay > 0
    readonly property int focusIndex: offset + focusDay - 1
    readonly property real cellW: grid.width / 7
    readonly property real focusX: gridPane.x + grid.x + (focusIndex % 7 + 0.5) * cellW
    readonly property real focusY: gridPane.y + grid.y + (Math.floor(focusIndex / 7) + 0.5) * (cellH + rowGap) - rowGap / 2

    readonly property point soulPoint: {
        void width;
        void height;
        if (Flags.showGlyphs)
            return calGlyph.mapToItem(root, calGlyph.width / 2, -3 * s);
        return monthLabel.mapToItem(root, -8 * s, monthLabel.height / 2);
    }

    ameForm: focused ? "ring" : "soul"
    amePoint: focused ? Qt.point(focusX, focusY) : soulPoint

    SystemClock {
        id: sysClock
        precision: SystemClock.Minutes
    }

    function firstWeekdayOffset(year, month) {
        var d = new Date(year, month, 1).getDay();
        return (d + 6) % 7;
    }

    function daysInMonth(year, month) {
        return new Date(year, month + 1, 0).getDate();
    }

    function isToday(day) {
        return day === today.getDate()
            && viewMonth === today.getMonth()
            && viewYear === today.getFullYear();
    }

    /** "YYYY-MM-DD" for a day number in the viewed month, zero-padded for keys. */
    function dateKey(day) {
        var m = viewMonth + 1;
        var mm = m < 10 ? "0" + m : "" + m;
        var dd = day < 10 ? "0" + day : "" + day;
        return viewYear + "-" + mm + "-" + dd;
    }

    function shiftMonth(delta) {
        var m = viewMonth + delta;
        var y = viewYear;
        while (m < 0) { m += 12; y -= 1; }
        while (m > 11) { m -= 12; y += 1; }
        viewMonth = m;
        viewYear = y;
        hoverDay = 0;
        if (!pickingEnd) {
            selectedDate = "";
            selEndDate = "";
        }
    }

    function resetToday() {
        viewYear = today.getFullYear();
        viewMonth = today.getMonth();
        selectedDate = "";
        selEndDate = "";
        pickingEnd = false;
        hoverDay = 0;
    }

    /**
     * Click handling: while arming a span the next click sets its end (clicking
     * the start again drops the span); a click below the start swaps the two so
     * the earlier day stays the start. Otherwise it toggles a single day and
     * re-clicking the open day closes the editor.
     */
    function selectDay(day) {
        var key = dateKey(day);
        if (pickingEnd) {
            pickingEnd = false;
            hoverDay = 0;
            if (key === selectedDate)
                selEndDate = "";
            else if (key < selectedDate) {
                selEndDate = selectedDate;
                selectedDate = key;
            } else {
                selEndDate = key;
            }
            return;
        }
        if (selectedDate === key && selEndDate.length === 0) {
            selectedDate = "";
            return;
        }
        selectedDate = key;
        selEndDate = "";
    }

    function openAddEvent() {
        resetToday();
        selectedDate = dateKey(today.getDate());
        selEndDate = "";
        pickingEnd = false;
        Qt.callLater(function() { titleField.forceActiveFocus(); });
    }

    onActiveChanged: if (active) {
        resetToday();
        if (root.remoteMode) {
            root.restoreVisibleRemoteCache();
            root.scheduleRemoteRefresh();
        } else {
            Events.useLocalEvents();
            root.remoteStatus = "";
        }
    }
    onViewMonthChanged: {
        if (root.active && root.remoteMode)
            root.restoreVisibleRemoteCache();
        root.scheduleRemoteRefresh();
    }
    onViewYearChanged: {
        if (root.active && root.remoteMode)
            root.restoreVisibleRemoteCache();
        root.scheduleRemoteRefresh();
    }

    Item {
        id: gridPane
        anchors.left: parent.left
        anchors.leftMargin: 0
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.gridW

        Item {
            id: header
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 24 * root.s

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8 * root.s

                Text {
                    id: calGlyph
                    anchors.verticalCenter: parent.verticalCenter
                    visible: Flags.showGlyphs
                    text: "暦"
                    color: Theme.cream
                    font.family: Theme.fontJp
                    font.weight: Font.Medium
                    font.pixelSize: 16 * root.s
                }
                Text {
                    id: monthLabel
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.loc.standaloneMonthName(root.viewMonth, Locale.LongFormat)
                        + " " + root.viewYear
                    color: Theme.subtle
                    font.family: Theme.font
                    font.pixelSize: 11 * root.s
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.0 * root.s
                }
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2 * root.s

                Rectangle {
                    id: addEventShortcut
                    visible: true
                    width: 22 * root.s
                    height: 22 * root.s
                    radius: Motion.rSmall * root.s
                    color: addEventArea.containsMouse ? Theme.frameBg : "transparent"
                    border.width: addEventArea.containsMouse ? 1 : 0
                    border.color: Theme.frameBorder

                    GlyphIcon {
                        anchors.centerIn: parent
                        width: 15 * root.s
                        height: 15 * root.s
                        name: "plus"
                        color: addEventArea.containsMouse ? Theme.cream : Theme.iconDim
                        stroke: 1.9
                    }
                    MouseArea {
                        id: addEventArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openAddEvent()
                    }
                    Tooltip {
                        placement: "below"
                        title: "Add event"
                        desc: "Create an event for today"
                        show: addEventArea.containsMouse
                    }
                }

                Rectangle {
                    id: remoteRefreshButton
                    visible: root.remoteMode
                    width: 22 * root.s
                    height: 22 * root.s
                    radius: Motion.rSmall * root.s
                    color: remoteRefreshArea.containsMouse ? Theme.frameBg : "transparent"
                    border.width: remoteRefreshArea.containsMouse ? 1 : 0
                    border.color: Theme.frameBorder

                    GlyphIcon {
                        anchors.centerIn: parent
                        width: 15 * root.s
                        height: 15 * root.s
                        name: "refresh"
                        color: CalDAV.eventLoading ? Theme.flameGlow : Theme.iconDim
                        stroke: 1.8
                    }
                    MouseArea {
                        id: remoteRefreshArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        enabled: !CalDAV.eventLoading
                        preventStealing: true
                        propagateComposedEvents: false
                        onPressed: function(mouse) { mouse.accepted = true; }
                        onClicked: function(mouse) {
                            mouse.accepted = true;
                            root.requestRemoteRefresh();
                        }
                    }
                }

                Repeater {
                    model: [-1, 1]

                    Rectangle {
                        id: nav
                        required property int modelData
                        width: 22 * root.s
                        height: 22 * root.s
                        radius: Motion.rSmall * root.s
                        color: navArea.containsMouse ? Theme.frameBg : "transparent"
                        border.width: navArea.containsMouse ? 1 : 0
                        border.color: Theme.frameBorder

                        GlyphIcon {
                            anchors.centerIn: parent
                            width: 16 * root.s
                            height: 16 * root.s
                            name: nav.modelData < 0 ? "chevron-left" : "chevron-right"
                            color: navArea.containsMouse ? Theme.cream : Theme.iconDim
                            stroke: 1.8
                        }

                        MouseArea {
                            id: navArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.shiftMonth(nav.modelData)
                        }
                    }
                }
            }
        }

        Rectangle {
            id: divider
            anchors.top: header.bottom
            anchors.topMargin: 9 * root.s
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.hair
        }

        Row {
            id: weekdays
            anchors.top: divider.bottom
            anchors.topMargin: 8 * root.s
            anchors.left: parent.left
            anchors.right: parent.right

            Repeater {
                model: 7

                Item {
                    id: wd
                    required property int index
                    readonly property bool weekend: index >= 5
                    width: weekdays.width / 7
                    height: 16 * root.s

                    Text {
                        anchors.centerIn: parent
                        text: root.loc.standaloneDayName((wd.index + 1) % 7, Locale.NarrowFormat)
                        color: wd.weekend ? Theme.faint : Theme.dim
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        font.weight: Font.Medium
                        font.letterSpacing: 0.5 * root.s
                    }
                }
            }
        }

        Grid {
            id: grid
            y: weekdays.y + weekdays.height + 4 * root.s
            anchors.left: parent.left
            anchors.right: parent.right
            columns: 7
            rowSpacing: root.rowGap
            columnSpacing: 0

            Repeater {
                model: root.rows * 7

                Item {
                    id: cell
                    required property int index
                    readonly property int weekday: index % 7
                    readonly property bool weekend: weekday >= 5
                    width: grid.width / 7
                    height: root.cellH

                    readonly property int dayNum: index - root.offset + 1
                    readonly property bool inMonth: dayNum >= 1 && dayNum <= root.monthLen
                    readonly property bool current: inMonth && root.isToday(dayNum)
                    readonly property string dayKey: inMonth ? root.dateKey(dayNum) : ""
                    readonly property bool hasEvent: inMonth && Events.hasEvents(cell.dayKey)
                    readonly property bool sel: inMonth && root.inRange(cell.dayKey)
                    readonly property bool selEdge: cell.sel
                        && (cell.dayKey === root.rangeLo || cell.dayKey === root.rangeHi)
                    readonly property int ghostNum: dayNum < 1
                        ? root.daysInMonth(root.viewYear, root.viewMonth - 1) + dayNum
                        : dayNum - root.monthLen

                    Rectangle {
                        anchors.centerIn: parent
                        width: 22 * root.s
                        height: 22 * root.s
                        radius: Motion.rSmall * root.s
                        color: cellArea.containsMouse && cell.inMonth && !cell.current
                            ? Qt.rgba(0.94, 0.88, 0.84, 0.04) : "transparent"
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 24 * root.s
                        height: 24 * root.s
                        radius: Motion.rSmall * root.s
                        visible: cell.current || cell.sel
                        color: cell.sel && !cell.current ? Qt.alpha(Theme.vermLit, 0.12) : Theme.frameBg
                        border.width: 1
                        border.color: cell.selEdge ? Qt.alpha(Theme.vermLit, 0.55)
                            : (cell.sel ? Qt.alpha(Theme.vermLit, 0.22) : Theme.frameBorder)
                    }

                    Text {
                        anchors.centerIn: parent
                        text: cell.inMonth ? cell.dayNum : cell.ghostNum
                        color: cell.inMonth
                            ? (cell.current ? Theme.todayWarm
                                : (cell.hasEvent ? Theme.flameGlow
                                    : (cell.weekend ? Theme.subtle : Theme.cream)))
                            : Theme.ghost
                        opacity: cell.inMonth && !cell.current && !cell.weekend && !cell.hasEvent ? 0.85 : 1.0
                        font.family: Theme.font
                        font.pixelSize: 11 * root.s
                        font.weight: cell.current || cell.hasEvent ? Font.DemiBold : Font.Normal
                        font.features: { "tnum": 1 }
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.verticalCenter
                        anchors.topMargin: 9 * root.s
                        visible: cell.hasEvent && !cell.current
                        width: 3 * root.s
                        height: 3 * root.s
                        radius: width / 2
                        color: Theme.flameGlow
                    }

                    MouseArea {
                        id: cellArea
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: cell.inMonth
                        cursorShape: cell.inMonth ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (cell.inMonth) root.selectDay(cell.dayNum)
                        onContainsMouseChanged: if (root.pickingEnd && cell.inMonth && containsMouse)
                            root.hoverDay = cell.dayNum
                    }
                }
            }
        }

        Text {
            anchors.horizontalCenter: grid.horizontalCenter
            anchors.top: grid.bottom
            anchors.topMargin: 6 * root.s
            visible: root.pickingEnd
            text: "click the end day"
            color: Theme.flameGlow
            font.family: Theme.font
            font.pixelSize: 9 * root.s
            font.weight: Font.DemiBold
            font.letterSpacing: 0.4 * root.s
        }

        MouseArea {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: grid.bottom
            anchors.bottom: parent.bottom
            enabled: root.editorShown && !root.pickingEnd
            onClicked: {
                root.selectedDate = "";
                root.selEndDate = "";
                root.pickingEnd = false;
            }
        }

        Text {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: grid.bottom
            anchors.topMargin: 6 * root.s
            visible: root.remoteMode
            text: root.remoteStatus.length > 0 ? root.remoteStatus
                : (CalDAV.eventLoading ? "Loading Nextcloud events…" : "Nextcloud calendar · read-only subscriptions are protected")
            color: root.remoteStatus.indexOf("Loaded ") === 0 ? Theme.flameGlow : Theme.faint
            font.family: Theme.font
            font.pixelSize: 8.2 * root.s
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }
    }

    Rectangle {
        id: editorSeam
        anchors.left: gridPane.right
        anchors.leftMargin: root.gutter / 2
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 1
        color: Theme.hair
        visible: root.editorShown
        opacity: editor.opacity
    }

    Item {
        id: editor
        anchors.left: gridPane.right
        anchors.leftMargin: root.gutter
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.editorShown ? root.editorW : 0
        Behavior on width {
            NumberAnimation { duration: Motion.morph; easing.type: Motion.easeMorph; easing.bezierCurve: Motion.morphCurve }
        }
        clip: true
        visible: width > 1
        opacity: root.editorShown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }

        /** Events covering the picked day (a span's start), empty until a day is picked. */
        readonly property var dayEvents: root.selectedDate.length > 0
            ? Events.forDate(root.selectedDate) : []

        /** Single day reads "Mon 9 Jun"; a span reads its range. */
        readonly property string heading: {
            if (root.selectedDate.length === 0)
                return "";
            if (root.selEndDate.length === 0)
                return root.fmtDay(root.selectedDate, true);
            return root.fmtSpan(root.rangeLo, root.rangeHi);
        }

        readonly property string spanLabel: root.selEndDate.length === 0
            ? root.fmtDay(root.selectedDate, false)
            : root.fmtSpan(root.rangeLo, root.rangeHi)

        /** "allday" (default) hides the time fields; "timed" reveals start/end. */
        property string mode: "allday"
        property string startVal: ""
        property string endVal: ""
        property string titleVal: ""

        /**
         * recur is "" / "month" / "year". It suggests yearly by itself once the
         * title reads like a birthday and then stays as the user left it after they
         * work the Repeat toggle by hand (recurManual).
         */
        property string recur: ""
        property bool recurManual: false

        /** Suggest yearly for a birthday title, unless the user already chose. */
        function autoRecur() {
            if (!recurManual)
                recur = Events.isBirthday(titleVal) ? "year" : "";
        }

        function clearForm() {
            startVal = "";
            endVal = "";
            titleVal = "";
            recur = "";
            recurManual = false;
            startField.text = "";
            endField.text = "";
            titleField.text = "";
        }

        /** A time is kept only when it reads as HH:MM, otherwise it drops to an all-day blank. */
        function cleanTime(t) {
            var v = t.trim();
            return /^\d{1,2}:\d{2}$/.test(v) ? v : "";
        }

        /** Add the form's event when a title is set, then reset the inputs. */
        function commit() {
            if (titleVal.trim().length === 0)
                return;
            var t = editor.mode === "timed" ? editor.cleanTime(startVal) : "";
            var e = editor.mode === "timed" ? editor.cleanTime(endVal) : "";
            if (root.remoteMode) {
                CalDAV.createEvent({
                    date: root.selectedDate,
                    endDate: editor.recur !== "" ? "" : root.selEndDate,
                    time: t,
                    endTime: e,
                    title: titleVal.trim(),
                    recur: editor.recur,
                    allDay: editor.mode === "allday"
                });
                return;
            }
            Events.add(root.selectedDate, editor.recur !== "" ? "" : root.selEndDate,
                       t, e, titleVal.trim(), editor.recur);
            clearForm();
            titleField.forceActiveFocus();
        }

        onWidthChanged: if (width < 1) { clearForm(); mode = "allday"; }

        Flickable {
            id: editorScroll
            anchors.fill: parent
            clip: true
            contentWidth: width
            contentHeight: edCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            interactive: root.editorShown && contentHeight > height

            // Scroll only the right-hand drawer. The month grid on the left
            // remains outside this Flickable and never moves with the wheel.
            WheelHandler {
                enabled: root.editorShown && editorScroll.contentHeight > editorScroll.height
                target: null
                orientation: Qt.Vertical
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: function(event) {
                    var delta = Number(event.pixelDelta.y || 0);
                    if (delta === 0)
                        delta = Number(event.angleDelta.y || 0) / 120 * 44 * root.s;
                    if (delta === 0)
                        return;
                    var limit = Math.max(0, editorScroll.contentHeight - editorScroll.height);
                    editorScroll.contentY = Math.max(0, Math.min(limit, editorScroll.contentY - delta));
                    event.accepted = true;
                }
            }

            ScrollBar.vertical: ScrollBar {
                policy: ScrollBar.AsNeeded
                width: 4 * root.s
            }

        Column {
            id: edCol
            width: editorScroll.width
            spacing: 8 * root.s

            Text {
                width: parent.width
                text: editor.heading
                color: Theme.cream
                font.family: Theme.font
                font.pixelSize: 12 * root.s
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 0.8 * root.s
                elide: Text.ElideRight
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.hair
            }

            Text {
                visible: root.remoteMode
                width: parent.width
                text: CalDAV.eventSaving ? CalDAV.eventSaveMessage : "New appointments are saved to Nextcloud · Personale. Events in read-only calendars cannot be deleted. Editing existing remote event details is not available yet."
                color: Theme.faint
                font.family: Theme.font
                font.pixelSize: 8.8 * root.s
                wrapMode: Text.WordWrap
            }

            /** Capped so a day stacked with events scrolls instead of growing the surface. */
            Column {
                        id: edList
                        width: parent.width
                        spacing: 4 * root.s

                        Text {
                            visible: editor.dayEvents.length === 0
                            text: root.remoteMode ? "No Nextcloud events on this day" : "Nothing yet"
                            color: Theme.faint
                            font.family: Theme.font
                            font.pixelSize: 11 * root.s
                            font.weight: Font.Medium
                            font.italic: true
                        }

                        Repeater {
                            model: editor.dayEvents

                            Rectangle {
                                id: evRow
                                required property var modelData
                                width: edList.width
                                height: evBody.implicitHeight + 12 * root.s
                                radius: Motion.rSmall * root.s
                                color: evArea.hovered ? Theme.frameBg : "transparent"

                                /** "all day" or "09:00–10:00", a date span when multi-day, "every year" when recurring. */
                                readonly property string meta: {
                                    var datePart = "";
                                    if (evRow.modelData.endDate && evRow.modelData.endDate.length > 0)
                                        datePart = root.fmtSpan(evRow.modelData.date, evRow.modelData.endDate);
                                    var t = evRow.modelData.time || "";
                                    var e = evRow.modelData.endTime || "";
                                    var timePart = t.length === 0 ? "all day"
                                        : (e.length > 0 ? t + "–" + e : t);
                                    var base = datePart.length > 0 ? datePart + " · " + timePart : timePart;
                                    if (evRow.modelData.isTask) {
                                        var taskStatus = String(evRow.modelData.taskStatus || "").toUpperCase();
                                        base = taskStatus === "COMPLETED" ? "task · completed · " + base : "task · " + base;
                                    }
                                    var r = evRow.modelData.recur;
                                    if (r === "year") base = "every year · " + base;
                                    if (r === "month") base = "every month · " + base;
                                    var kind = String(evRow.modelData.componentType || "VEVENT").toUpperCase();
                                    if (kind === "VTODO" && !evRow.modelData.isTask) base = "task · " + base;
                                    if (kind === "VJOURNAL") base = "note · " + base;
                                    if (kind === "VFREEBUSY") base = String(evRow.modelData.freeBusyType || "BUSY").toLowerCase().replace(/-/g, " ") + " · " + base;
                                    var labels = [];
                                    var sourceName = String(evRow.modelData.calendarName || "").trim();
                                    if (sourceName.length > 0) labels.push(sourceName);
                                    var categories = Array.isArray(evRow.modelData.categories)
                                        ? evRow.modelData.categories : [];
                                    if (categories.length > 0) labels.push("Etichette: " + categories.join(", "));
                                    if (labels.length > 0) base += " · " + labels.join(" · ");
                                    return base;
                                }

                                HoverHandler { id: evArea }

                                Column {
                                    id: evBody
                                    anchors.left: parent.left
                                    anchors.leftMargin: 8 * root.s
                                    anchors.right: evDel.left
                                    anchors.rightMargin: 6 * root.s
                                    anchors.top: parent.top
                                    anchors.topMargin: 6 * root.s
                                    spacing: 2 * root.s

                                    Text {
                                        text: evRow.modelData.text
                                        width: parent.width
                                        color: Theme.cream
                                        font.family: Theme.font
                                        font.pixelSize: 11 * root.s
                                        font.weight: Font.Medium
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 4
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: evRow.meta
                                        width: parent.width
                                        color: Theme.flameGlow
                                        font.family: Theme.font
                                        font.pixelSize: 9 * root.s
                                        font.weight: Font.DemiBold
                                        font.features: { "tnum": 1 }
                                        wrapMode: Text.Wrap
                                        elide: Text.ElideRight
                                    }
                                }

                                Item {
                                    id: evDel
                                    visible: !root.remoteMode || (root.remoteMode
                                        && evRow.modelData.href && evRow.modelData.etag && evRow.modelData.uid
                                        && String(evRow.modelData.componentType || "VEVENT").toUpperCase() !== "VFREEBUSY"
                                        && evRow.modelData.calendarWritable === true)
                                    anchors.right: parent.right
                                    anchors.rightMargin: 7 * root.s
                                    anchors.top: parent.top
                                    anchors.topMargin: 7 * root.s
                                    width: 16 * root.s
                                    height: 16 * root.s
                                    opacity: evArea.hovered ? 1 : 0.32
                                    Behavior on opacity { NumberAnimation { duration: Motion.fast } }

                                    GlyphIcon {
                                        anchors.fill: parent
                                        name: "close"
                                        color: delArea.containsMouse ? Theme.vermLit : Theme.iconDim
                                        stroke: 1.6
                                    }

                                    MouseArea {
                                        id: delArea
                                        anchors.fill: parent
                                        anchors.margins: -5 * root.s
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (root.remoteMode)
                                                root.requestRemoteDeleteConfirmation(evRow.modelData);
                                            else
                                                Events.remove(evRow.modelData.id);
                                        }
                                    }
                                }
                            }
                        }
                    }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.hair
            }

            Row {
                width: parent.width
                spacing: 8 * root.s
                visible: true

                Item {
                    width: parent.width - addBtn.width - 8 * root.s
                    height: 28 * root.s

                    TextField {
                        id: titleField
                        anchors.fill: parent
                        background: null
                        padding: 0
                        leftPadding: 2 * root.s
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 13 * root.s
                        placeholderText: "what's on"
                        placeholderTextColor: Theme.faint
                        selectByMouse: true
                        selectionColor: Theme.verm
                        onTextChanged: { editor.titleVal = text; editor.autoRecur(); }
                        Keys.onReturnPressed: editor.commit()
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Theme.faint
                        opacity: titleField.activeFocus ? 0.7 : 0.2
                        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
                    }
                }

                Rectangle {
                    id: addBtn
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28 * root.s
                    height: 28 * root.s
                    radius: Motion.rSmall * root.s
                    readonly property bool armed: editor.titleVal.trim().length > 0
                    color: addArea.containsMouse && armed ? Qt.alpha(Theme.vermLit, 0.22)
                        : (armed ? Qt.alpha(Theme.vermLit, 0.12) : Theme.frameBg)
                    border.width: 1
                    border.color: armed ? Qt.alpha(Theme.vermLit, 0.5) : Theme.frameBorder
                    Behavior on color { ColorAnimation { duration: Motion.fast } }

                    Text {
                        anchors.centerIn: parent
                        text: CalDAV.eventSaving ? "…" : "+"
                        color: addBtn.armed ? Theme.vermLit : Theme.iconDim
                        font.family: Theme.font
                        font.pixelSize: 18 * root.s
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: addArea
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: !CalDAV.eventSaving
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.commit()
                    }
                }
            }

            SettingsSeg {
                visible: true
                s: root.s
                options: [
                    { label: "All day", value: "allday" },
                    { label: "Timed", value: "timed" }
                ]
                value: editor.mode
                onPicked: (v) => editor.mode = v
            }

            Row {
                width: parent.width
                spacing: 8 * root.s
                visible: editor.mode === "timed"

                Item {
                    width: (parent.width - 8 * root.s) / 2
                    height: 26 * root.s

                    TextField {
                        id: startField
                        anchors.fill: parent
                        background: null
                        padding: 0
                        leftPadding: 2 * root.s
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 13 * root.s
                        font.features: { "tnum": 1 }
                        placeholderText: "09:00"
                        placeholderTextColor: Theme.faint
                        inputMethodHints: Qt.ImhPreferNumbers
                        selectByMouse: true
                        selectionColor: Theme.verm
                        onTextChanged: editor.startVal = text
                        Keys.onReturnPressed: editor.commit()
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Theme.faint
                        opacity: startField.activeFocus ? 0.7 : 0.2
                        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
                    }
                }

                Item {
                    width: (parent.width - 8 * root.s) / 2
                    height: 26 * root.s

                    TextField {
                        id: endField
                        anchors.fill: parent
                        background: null
                        padding: 0
                        leftPadding: 2 * root.s
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 13 * root.s
                        font.features: { "tnum": 1 }
                        placeholderText: "until"
                        placeholderTextColor: Theme.faint
                        inputMethodHints: Qt.ImhPreferNumbers
                        selectByMouse: true
                        selectionColor: Theme.verm
                        onTextChanged: editor.endVal = text
                        Keys.onReturnPressed: editor.commit()
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Theme.faint
                        opacity: endField.activeFocus ? 0.7 : 0.2
                        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
                    }
                }
            }

            SettingsSeg {
                visible: true
                s: root.s
                options: [
                    { label: "Once", value: "" },
                    { label: "Monthly", value: "month" },
                    { label: "Yearly", value: "year" }
                ]
                value: editor.recur
                onPicked: (v) => {
                    editor.recurManual = true;
                    editor.recur = v;
                    if (v !== "") {
                        root.selEndDate = "";
                        root.pickingEnd = false;
                    }
                }
            }

            /**
             * Span control: the chip shows the day or range, the button arms the
             * grid so the next day click closes a span (the under-grid hint and
             * range tint guide it), and ✕ drops a set span back to a single day.
             * Hidden for a recurring entry, which is a single repeating day.
             */
            Row {
                width: parent.width
                spacing: 8 * root.s
                visible: editor.recur === ""

                Rectangle {
                    id: spanChip
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - extendBtn.width - clearSpan.width - 16 * root.s
                    height: 28 * root.s
                    radius: Motion.rSmall * root.s
                    color: Theme.frameBg
                    border.width: 1
                    border.color: Theme.frameBorder

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 9 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 7 * root.s

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 9 * root.s
                            height: 9 * root.s
                            radius: 3 * root.s
                            color: Theme.flameGlow
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: editor.spanLabel
                            color: root.selEndDate.length > 0 ? Theme.cream : Theme.subtle
                            font.family: Theme.font
                            font.pixelSize: 11 * root.s
                            font.weight: Font.Medium
                            font.features: { "tnum": 1 }
                        }
                    }
                }

                Rectangle {
                    id: extendBtn
                    anchors.verticalCenter: parent.verticalCenter
                    readonly property bool armed: root.pickingEnd
                    width: extendLabel.implicitWidth + 18 * root.s
                    height: 28 * root.s
                    radius: Motion.rSmall * root.s
                    color: armed ? Qt.alpha(Theme.vermLit, 0.14) : Theme.frameBg
                    border.width: 1
                    border.color: armed ? Qt.alpha(Theme.vermLit, 0.5) : Theme.frameBorder
                    Behavior on color { ColorAnimation { duration: Motion.fast } }

                    Text {
                        id: extendLabel
                        anchors.centerIn: parent
                        text: root.pickingEnd ? "pick…" : (root.selEndDate.length > 0 ? "edit" : "+ days")
                        color: extendBtn.armed ? Theme.vermLit : Theme.dim
                        font.family: Theme.font
                        font.pixelSize: 10.5 * root.s
                        font.weight: Font.Bold
                        font.letterSpacing: 0.3 * root.s
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.pickingEnd) {
                                root.pickingEnd = false;
                                root.hoverDay = 0;
                            } else {
                                root.selEndDate = "";
                                root.pickingEnd = true;
                            }
                        }
                    }
                }

                Item {
                    id: clearSpan
                    anchors.verticalCenter: parent.verticalCenter
                    width: visible ? 16 * root.s : 0
                    height: 16 * root.s
                    visible: root.selEndDate.length > 0 && !root.pickingEnd

                    GlyphIcon {
                        anchors.fill: parent
                        name: "close"
                        color: clearArea.containsMouse ? Theme.vermLit : Theme.iconDim
                        stroke: 1.6
                    }
                    MouseArea {
                        id: clearArea
                        anchors.fill: parent
                        anchors.margins: -5 * root.s
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selEndDate = ""
                    }
                }
            }
        }
        }
    }


    Rectangle {
        id: remoteDeleteConfirm
        anchors.fill: parent
        z: 1000
        visible: root.deleteCandidate !== null
        color: Qt.rgba(0.015, 0.02, 0.03, 0.78)
        radius: Motion.rSmall * root.s

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onClicked: { /* modal backdrop: consume clicks */ }
        }

        Rectangle {
            id: remoteDeleteCard
            anchors.centerIn: parent
            width: Math.min(300 * root.s, parent.width - 28 * root.s)
            height: deleteConfirmColumn.implicitHeight + 28 * root.s
            radius: Motion.rSmall * root.s
            color: Theme.tileBg
            border.width: 1
            border.color: Theme.frameBorder

            Column {
                id: deleteConfirmColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 14 * root.s
                spacing: 9 * root.s

                Text {
                    width: parent.width
                    text: "Delete from Nextcloud?"
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 13 * root.s
                    font.weight: Font.Bold
                    wrapMode: Text.WordWrap
                }
                Text {
                    width: parent.width
                    text: root.deleteCandidate
                        ? String(root.deleteCandidate.text || "Selected item")
                        : "Selected item"
                    color: Theme.flameGlow
                    font.family: Theme.font
                    font.pixelSize: 11 * root.s
                    font.weight: Font.DemiBold
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: "If this belongs to a recurring series, only this occurrence will be removed. Other dates will remain."
                    color: Theme.subtle
                    font.family: Theme.font
                    font.pixelSize: 9.5 * root.s
                    wrapMode: Text.WordWrap
                }
                Text {
                    visible: CalDAV.eventDeleting
                    width: parent.width
                    text: CalDAV.eventDeleteMessage
                    color: Theme.flameGlow
                    font.family: Theme.font
                    font.pixelSize: 9 * root.s
                    wrapMode: Text.WordWrap
                }
                Row {
                    width: parent.width
                    spacing: 8 * root.s

                    Rectangle {
                        width: (parent.width - 8 * root.s) / 2
                        height: 29 * root.s
                        radius: Motion.rSmall * root.s
                        color: cancelDeleteArea.containsMouse ? Theme.frameBg : "transparent"
                        border.width: 1
                        border.color: Theme.frameBorder
                        Text {
                            anchors.centerIn: parent
                            text: "Cancel"
                            color: Theme.subtle
                            font.family: Theme.font
                            font.pixelSize: 10 * root.s
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            id: cancelDeleteArea
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !CalDAV.eventDeleting
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.deleteCandidate = null
                        }
                    }
                    Rectangle {
                        width: (parent.width - 8 * root.s) / 2
                        height: 29 * root.s
                        radius: Motion.rSmall * root.s
                        color: confirmDeleteArea.containsMouse ? Theme.vermLit : Theme.verm
                        opacity: CalDAV.eventDeleting ? 0.45 : 1
                        Text {
                            anchors.centerIn: parent
                            text: CalDAV.eventDeleting ? "Deleting…" : "Delete"
                            color: Theme.cream
                            font.family: Theme.font
                            font.pixelSize: 10 * root.s
                            font.weight: Font.Bold
                        }
                        MouseArea {
                            id: confirmDeleteArea
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !CalDAV.eventDeleting
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.confirmRemoteDelete()
                        }
                    }
                }
            }
        }
    }

}
