import QtQuick
import Quickshell
import Quickshell.Io
import "../components"
import "../Singletons"

PillSurface {
    id: root

    mTop: 13
    mLeft: 14
    mRight: 14
    mBottom: 12

    property string page: "main"
    property string message: ""
    property string manageName: ""
    property string manageUrl: ""

    readonly property string helper:
        Config.join(Config.env("XDG_CONFIG_HOME", Quickshell.env("HOME") + "/.config"), ["hypr", "UserScripts", "UkishimaBeats.sh"])

    property var onlineItems: []
    property var localItems: []
    property string localSearch: ""
    property var filteredLocalItems: []

    function filterLocalItems() {
        var query = localSearch.trim().toLowerCase();

        if (!query) {
            filteredLocalItems = localItems;
            return;
        }

        var out = [];
        for (var i = 0; i < localItems.length; i++) {
            var item = localItems[i];
            if (String(item.label).toLowerCase().indexOf(query) !== -1)
                out.push(item);
        }

        filteredLocalItems = out;
    }
    property bool addingMusicFolder: false
    property string musicFolderPath: ""

    function addMusicFolder() {
        var path = musicFolderPath.trim();
        if (!path)
            return;

        Quickshell.execDetached([root.helper, "add-dir", path]);
        musicFolderPath = "";
        addingMusicFolder = false;
        loadLocal();
    }


    function loadOnline() {
        onlineProc.running = true;
    }

    function loadLocal() {
        localProc.running = true;
    }

    function playOnline(name) {
        Quickshell.execDetached([helper, "play-online", name]);
        root.message = "Playing " + name;
        root.page = "main";
    }

    function playLocal(path, label) {
        Quickshell.execDetached([helper, "play-local", path]);
        root.message = "Playing " + label;
        root.page = "main";
    }

    function shuffle() {
        Quickshell.execDetached([helper, "shuffle"]);
        root.message = "Shuffle";
    }

    function stop() {
        Quickshell.execDetached([helper, "stop"]);
        root.message = "Stopped";
    }


    function addStation() {
        var name = root.manageName.trim();
        var url = root.manageUrl.trim();

        if (!name || !url) {
            root.message = "Name and URL required";
            return;
        }

        Quickshell.execDetached([root.helper, "add", name, url]);
        root.manageName = "";
        root.manageUrl = "";
        root.message = "Added " + name;
        root.loadOnline();
    }

    function removeStation(name) {
        if (!name)
            return;

        Quickshell.execDetached([root.helper, "remove", name]);
        root.message = "Removed " + name;
        root.loadOnline();
    }

    component ActionRow: Rectangle {
        id: row

        property string glyph: ""
        property string title: ""
        property string subtitle: ""
        signal activated()

        width: parent ? parent.width : 0
        height: 38 * root.s
        radius: 9 * root.s
        color: rowHover.hovered ? Theme.frameBg : "transparent"
        border.width: 1
        border.color: Theme.border

        HoverHandler { id: rowHover }

        GlyphIcon {
            anchors.left: parent.left
            anchors.leftMargin: 12 * root.s
            anchors.verticalCenter: parent.verticalCenter
            width: 18 * root.s
            height: 18 * root.s
            name: row.glyph
            color: rowHover.hovered ? Theme.cream : Theme.iconDim
            stroke: 1.7
        }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: 40 * root.s
            anchors.right: parent.right
            anchors.rightMargin: 12 * root.s
            anchors.verticalCenter: parent.verticalCenter
            text: row.title
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 10.5 * root.s
            font.weight: Font.Medium
            elide: Text.ElideRight
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: row.activated()
        }
    }

    Component {
        id: mediaRow

        Rectangle {
            id: media

            property string label: ""
            property string value: ""
            property bool selected: false
            signal chosen()

            width: parent ? parent.width : 0
            height: 34 * root.s
            radius: 8 * root.s
            color: mediaHover.hovered ? Theme.frameBg : "transparent"
            border.width: 1
            border.color: selected ? Theme.frameBorder : Theme.border

            HoverHandler { id: mediaHover }

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 11 * root.s
                anchors.right: parent.right
                anchors.rightMargin: 11 * root.s
                anchors.verticalCenter: parent.verticalCenter
                text: media.label
                elide: Text.ElideRight
                color: Theme.cream
                font.family: Theme.font
                font.pixelSize: 10 * root.s
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: media.chosen()
            }
        }
    }

    Process {
        id: onlineProc
        command: [root.helper, "list-online"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                var lines = this.text.split("\n");
                var out = [];

                for (var i = 0; i < lines.length; i++) {
                    if (!lines[i])
                        continue;

                    var parts = lines[i].split("\t");
                    if (parts.length >= 2)
                        out.push({ label: parts[0], value: parts.slice(1).join("\t") });
                }

                root.onlineItems = out;
            }
        }
    }

    Process {
        id: localProc
        command: [root.helper, "list-local"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                var lines = this.text.split("\n");
                var out = [];

                for (var i = 0; i < lines.length; i++) {
                    if (!lines[i])
                        continue;

                    var parts = lines[i].split("\t");
                    if (parts.length >= 2)
                        out.push({ label: parts[0], value: parts.slice(1).join("\t") });
                }

                root.localItems = out;
                root.filteredLocalItems = out;
            }
        }
    }

    Item {
        anchors.fill: parent

        // ── Header ──────────────────────────────────────────────────────
        Row {
            id: beatsHeader
            width: parent.width
            height: 22 * root.s

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5 * root.s

                Text {
                    visible: Flags.showGlyphs
                    text: "音"
                    color: Theme.subtle
                    font.family: Theme.fontJp
                    font.pixelSize: 16 * root.s
                    font.weight: Font.DemiBold
                }

                Text {
                    text: "BEATS"
                    color: Theme.subtle
                    font.family: Theme.font
                    font.pixelSize: 10.5 * root.s
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.6 * root.s
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            Item {
                width: parent.width - 62 * root.s
                height: 1
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.page === "main" ? "" : "‹"
                color: Theme.cream
                font.pixelSize: 20 * root.s
                visible: root.page !== "main"

                MouseArea {
                    anchors.centerIn: parent
                    width: 36 * root.s
                    height: 36 * root.s
                    onClicked: root.page = "main"
                }
            }
        }

        // Tutto il contenuto delle pagine parte sotto l'header.
        Item {
            id: pageArea
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: beatsHeader.bottom
            anchors.topMargin: 10 * root.s
            anchors.bottom: parent.bottom

            // ── Main ────────────────────────────────────────────────────
            Column {
                id: mainPage
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                spacing: 7 * root.s
                visible: root.page === "main"

                ActionRow {
                    glyph: "music"
                    title: "Online Stations"
                    onActivated: {
                        root.page = "online";
                        root.loadOnline();
                    }
                }

                ActionRow {
                    glyph: "folder"
                    title: "Local Music"
                    onActivated: {
                        root.page = "local";
                        root.loadLocal();
                    }
                }

                Row {
                    width: parent.width
                    spacing: 7 * root.s

                    ActionRow {
                        width: (parent.width - 7 * root.s) / 2
                        glyph: "shuffle"
                        title: "Shuffle"
                        onActivated: root.shuffle()
                    }

                    ActionRow {
                        width: (parent.width - 7 * root.s) / 2
                        glyph: "stop"
                        title: "Stop"
                        onActivated: root.stop()
                    }
                }

                ActionRow {
                    glyph: "settings"
                    title: "Manage Music"
                    onActivated: root.page = "manage"
                }

                Text {
                    width: parent.width
                    height: 18 * root.s
                    text: root.message
                    color: Theme.subtle
                    horizontalAlignment: Text.AlignHCenter
                    visible: text.length > 0
                    font.family: Theme.font
                    font.pixelSize: 9 * root.s
                }
            }

            // ── Manage ──────────────────────────────────────────────────
            Item {
                id: managePage
                anchors.fill: parent
                visible: root.page === "manage"

                Text {
                    id: addStationLabel
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    text: "ADD STATION"
                    color: Theme.subtle
                    font.family: Theme.font
                    font.pixelSize: 8.5 * root.s
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.1 * root.s
                }

                Rectangle {
                    id: manageNameBox
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: addStationLabel.bottom
                    anchors.topMargin: 3 * root.s
                    height: 34 * root.s
                    radius: 8 * root.s
                    color: Theme.frameBg
                    border.width: 1
                    border.color: Theme.border

                    TextInput {
                        anchors.fill: parent
                        anchors.leftMargin: 10 * root.s
                        anchors.rightMargin: 10 * root.s
                        color: Theme.cream
                        selectionColor: Theme.onGlow
                        font.family: Theme.font
                        font.pixelSize: 10 * root.s
                        verticalAlignment: TextInput.AlignVCenter
                        text: root.manageName
                        onTextChanged: root.manageName = text
                    }
                }

                Rectangle {
                    id: manageUrlBox
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: manageNameBox.bottom
                    anchors.topMargin: 3 * root.s
                    height: 34 * root.s
                    radius: 8 * root.s
                    color: Theme.frameBg
                    border.width: 1
                    border.color: Theme.border

                    TextInput {
                        anchors.fill: parent
                        anchors.leftMargin: 10 * root.s
                        anchors.rightMargin: 10 * root.s
                        color: Theme.cream
                        selectionColor: Theme.onGlow
                        font.family: Theme.font
                        font.pixelSize: 10 * root.s
                        verticalAlignment: TextInput.AlignVCenter
                        text: root.manageUrl
                        onTextChanged: root.manageUrl = text
                    }
                }

                Row {
                    id: manageButtons
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: manageUrlBox.bottom
                    anchors.topMargin: 4 * root.s
                    spacing: 7 * root.s
                    height: 36 * root.s

                    Rectangle {
                        width: (parent.width - 7 * root.s) / 2
                        height: parent.height
                        radius: 9 * root.s
                        color: addHover.hovered ? Theme.frameBg : Qt.alpha(Theme.onGlow, 0.10)
                        border.width: 1
                        border.color: Theme.frameBorder

                        HoverHandler { id: addHover }

                        Text {
                            anchors.centerIn: parent
                            text: "＋  Add"
                            color: Theme.cream
                            font.family: Theme.font
                            font.pixelSize: 10 * root.s
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.addStation()
                        }
                    }

                    Rectangle {
                        width: (parent.width - 7 * root.s) / 2
                        height: parent.height
                        radius: 9 * root.s
                        color: backHover.hovered ? Theme.frameBg : "transparent"
                        border.width: 1
                        border.color: Theme.border

                        HoverHandler { id: backHover }

                        Text {
                            anchors.centerIn: parent
                            text: "‹  Back"
                            color: Theme.cream
                            font.family: Theme.font
                            font.pixelSize: 10 * root.s
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.page = "main"
                        }
                    }
                }

                Text {
                    id: removeViewLabel
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: manageButtons.bottom
                    anchors.topMargin: 6 * root.s
                    text: "REMOVE / VIEW"
                    color: Theme.subtle
                    font.family: Theme.font
                    font.pixelSize: 8.5 * root.s
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.1 * root.s
                }

                ListView {
                    id: manageStations
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: removeViewLabel.bottom
                    anchors.topMargin: 3 * root.s
                    anchors.bottom: manageMessage.top
                    anchors.bottomMargin: 3 * root.s
                    clip: true
                    spacing: 4 * root.s
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.onlineItems

                    delegate: Rectangle {
                        width: ListView.view.width
                        height: 28 * root.s
                        radius: 7 * root.s
                        color: removeHover.hovered ? Theme.frameBg : "transparent"
                        border.width: 1
                        border.color: Theme.border

                        HoverHandler { id: removeHover }

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 9 * root.s
                            anchors.right: removeButton.left
                            anchors.rightMargin: 6 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label
                            color: Theme.subtle
                            font.family: Theme.font
                            font.pixelSize: 9 * root.s
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            id: removeButton
                            anchors.right: parent.right
                            anchors.rightMargin: 4 * root.s
                            anchors.verticalCenter: parent.verticalCenter
                            width: 22 * root.s
                            height: 22 * root.s
                            radius: 6 * root.s
                            color: "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "−"
                                color: Theme.vermLit
                                font.pixelSize: 14 * root.s
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.removeStation(modelData.label)
                            }
                        }
                    }
                }

                Text {
                    id: manageMessage
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 16 * root.s
                    text: root.message
                    color: Theme.subtle
                    horizontalAlignment: Text.AlignHCenter
                    visible: text.length > 0
                    font.family: Theme.font
                    font.pixelSize: 9 * root.s
                }
            }

            // ── Online ──────────────────────────────────────────────────
            ListView {
                id: onlinePage
                anchors.fill: parent
                visible: root.page === "online"
                clip: true
                spacing: 5 * root.s
                boundsBehavior: Flickable.StopAtBounds
                model: root.onlineItems

                delegate: Loader {
                    width: ListView.view.width
                    sourceComponent: mediaRow

                    onLoaded: {
                        item.label = modelData.label;
                        item.value = modelData.value;
                        item.chosen.connect(function() {
                            root.playOnline(modelData.label);
                        });
                    }
                }
            }

            // ── Local ───────────────────────────────────────────────────
            Item {
                id: localPage
                anchors.fill: parent
                visible: root.page === "local"

                Rectangle {
                    id: localSearchBox
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: 28 * root.s
                    radius: 8 * root.s
                    color: Qt.alpha(Theme.tileBg, 0.96)
                    border.width: 1
                    border.color: Qt.alpha(Theme.cream, 0.28)

                    TextInput {
                        id: localSearchInput
                        anchors.fill: parent
                        anchors.leftMargin: 10 * root.s
                        anchors.rightMargin: 10 * root.s
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        verticalAlignment: TextInput.AlignVCenter
                        selectByMouse: true
                        clip: true
                        text: root.localSearch

                        onTextChanged: {
                            root.localSearch = text;
                            root.filterLocalItems();
                        }
                    }

                    Text {
                        anchors.left: localSearchInput.left
                        anchors.verticalCenter: localSearchInput.verticalCenter
                        text: "Search music..."
                        color: Qt.alpha(Theme.cream, 0.55)
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                        visible: localSearchInput.text.length === 0
                    }
                }

                ListView {
                    id: localList
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: localSearchBox.bottom
                    anchors.topMargin: 7 * root.s
                    anchors.bottom: localAddButton.top
                    anchors.bottomMargin: 7 * root.s
                    clip: true
                    spacing: 5 * root.s
                    model: root.filteredLocalItems

                    delegate: Loader {
                        width: ListView.view.width
                        height: 34 * root.s
                        sourceComponent: mediaRow

                        onLoaded: {
                            item.label = modelData.label;
                            item.value = modelData.value;
                            item.chosen.connect(function() {
                                root.playLocal(modelData.value, modelData.label);
                            });
                        }
                    }
                }

                Rectangle {
                    id: localAddButton
                    visible: !root.addingMusicFolder
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    width: 150 * root.s
                    height: 28 * root.s
                    radius: 8 * root.s
                    color: Theme.tileBg
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: "+ Add music folder"
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 9 * root.s
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.addingMusicFolder = true
                    }
                }

                Rectangle {
                    visible: root.addingMusicFolder
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 42 * root.s
                    radius: 10 * root.s
                    color: Theme.tileBg
                    border.width: 1
                    border.color: Theme.border

                    TextInput {
                        id: musicFolderInput
                        anchors.left: parent.left
                        anchors.leftMargin: 10 * root.s
                        anchors.right: addFolderButton.left
                        anchors.rightMargin: 8 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        height: 26 * root.s
                        text: root.musicFolderPath
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 10 * root.s
                        verticalAlignment: TextInput.AlignVCenter
                        selectByMouse: true
                        clip: true

                        onTextChanged: root.musicFolderPath = text

                        Keys.onReturnPressed: root.addMusicFolder()
                        Keys.onEscapePressed: {
                            root.musicFolderPath = "";
                            root.addingMusicFolder = false;
                        }

                        Component.onCompleted: forceActiveFocus()
                    }

                    Text {
                        anchors.left: musicFolderInput.left
                        anchors.verticalCenter: musicFolderInput.verticalCenter
                        text: "Music folder path..."
                        color: Qt.alpha(Theme.cream, 0.55)
                        font.family: Theme.font
                        font.pixelSize: 10 * root.s
                        visible: musicFolderInput.text.length === 0
                    }

                    Rectangle {
                        id: addFolderButton
                        anchors.right: parent.right
                        anchors.rightMargin: 6 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        width: 42 * root.s
                        height: 30 * root.s
                        radius: 8 * root.s
                        color: Theme.frameBg

                        Text {
                            anchors.centerIn: parent
                            text: "Add"
                            color: Theme.cream
                            font.family: Theme.font
                            font.pixelSize: 9 * root.s
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.addMusicFolder()
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: root.localItems.length === 0 && !root.addingMusicFolder
                    text: "No music available"
                    color: Theme.subtle
                    font.family: Theme.font
                    font.pixelSize: 10 * root.s
                }
            }
        }
    }
}
