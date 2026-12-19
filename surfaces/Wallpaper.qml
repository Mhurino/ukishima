pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "../Singletons"
import "../components"

/**
 * Wallpaper surface: a filmstrip over the wallpaper directory, rendered as one
 * of the pill's surfaces. Thumbs come from the Walls singleton snapshot, newest
 * first. The focused thumb is large and fully lit; neighbours shrink, dim and
 * desaturate as they slide under it, so the strip reads as depth. Arrow keys
 * and wheel move focus, clicking a neighbour glides to it, Enter or a tap on
 * the focused thumb applies it via wallpaper.sh (strip stays open so you can
 * keep trying picks). Hold the focused thumb for the heat duration to trash the
 * file (press-and-hold confirm, same as the clipboard wipe); progress sweeps
 * along the thumb's lower edge and drains on early release.
 *
 * Typing any printable character while the strip is open drops it into a
 * DuckDuckGo image search: a search field reveals at the top, the strip swaps
 * its model from local files to remote results (debounced fetch through
 * wallpaper-search.sh), and selecting a result downloads it, applies it and
 * returns to the local strip. Escape, an emptied query or a finished pick all
 * fall back to the local view.
 */
PillSurface {
    id: root

    property int focusIndex: 0

    /**
     * Search mode. While off the strip browses local files and bare keys are
     * watched for the first printable character; while on the search field is
     * shown, holds focus and the strip renders remote results for `query`.
     */
    property bool searching: false
    property string query: ""
    property var ddgResults: []
    property var waywallenEntries: []
    property bool waywallenInitialScanDone: false
    property bool waywallenRefreshPending: false
    property bool waywallenRequestWasScan: false
    property bool waywallenCatalogLoaded: false
    property bool selectionReady: false

    /** Inline folder edit in the header: true while the path field holds focus. */
    property bool editingDir: false

    /**
     * Kind filter shared by both views: "all", "still" or "motion". Locally it
     * splits the snapshot by extension (gif and video files count as motion);
     * in search mode it steers the DDG request (gif type filter) so the chips
     * act as one control everywhere.
     */
    property string kindFilter: "all"

    // Colour filtering is computed on demand from the already cached previews.
    property bool colorFilterOpen: true
    property string selectedColor: ""
    property var selectedPalette: []
    property var colorIndex: ({})
    property bool colorIndexLoaded: false
    property bool colorIndexLoading: false
    property string colorIndexError: ""
    readonly property var focusedPaletteColors: root.selectedPalette.length > 0
        ? root.selectedPalette
        : ((focusIndex >= 0 && focusIndex < itemCount)
            ? root.paletteForEntry(items[focusIndex]) : [])

    function paletteForEntry(entry) {
        if (!entry || entry.path === undefined)
            return [];
        return root.colorIndex[String(entry.path)] || [];
    }

    function colorToLab(hex) {
        var value = String(hex || "").replace("#", "");
        if (value.length !== 6)
            return [0, 0, 0];

        var r = parseInt(value.slice(0, 2), 16) / 255;
        var g = parseInt(value.slice(2, 4), 16) / 255;
        var b = parseInt(value.slice(4, 6), 16) / 255;
        function linear(c) {
            return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        }
        r = linear(r); g = linear(g); b = linear(b);

        var x = (r * 0.4124564 + g * 0.3575761 + b * 0.1804375) / 0.95047;
        var y = (r * 0.2126729 + g * 0.7151522 + b * 0.0721750);
        var z = (r * 0.0193339 + g * 0.1191920 + b * 0.9503041) / 1.08883;
        function pivot(v) {
            return v > 0.0088564517 ? Math.pow(v, 1 / 3) : (7.787037 * v + 16 / 116);
        }
        var fx = pivot(x), fy = pivot(y), fz = pivot(z);
        return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
    }

    // Compare complete palettes, not one isolated swatch.
    function paletteMatches(candidateColors, targetColors) {
        if (!root.colorIndexLoaded
                || !Array.isArray(candidateColors)
                || !Array.isArray(targetColors)
                || candidateColors.length < 3
                || targetColors.length < 3)
            return false;

        var candidateLab = candidateColors.map(root.colorToLab);
        var targetLab = targetColors.map(root.colorToLab);

        function coverage(from, to) {
            var hits = 0;
            var totalDistance = 0;

            for (var i = 0; i < from.length; i++) {
                var nearest = Infinity;

                for (var j = 0; j < to.length; j++) {
                    var dl = from[i][0] - to[j][0];
                    var da = from[i][1] - to[j][1];
                    var db = from[i][2] - to[j][2];
                    var distance = Math.sqrt(dl * dl + da * da + db * db);
                    nearest = Math.min(nearest, distance);
                }

                totalDistance += nearest;
                if (nearest <= 22)
                    hits++;
            }

            return {
                ratio: hits / from.length,
                average: totalDistance / from.length
            };
        }

        var forward = coverage(targetLab, candidateLab);
        var backward = coverage(candidateLab, targetLab);

        return forward.ratio >= 0.55
            && backward.ratio >= 0.55
            && forward.average <= 24
            && backward.average <= 24;
    }

    function toggleColorPalette() {
        root.colorFilterOpen = true;
        root.ensureColorIndex();
    }

    function selectPaletteColor() {
        var keepPath = "";
        if (root.focusIndex >= 0 && root.focusIndex < root.itemCount)
            keepPath = String(root.items[root.focusIndex].path || "");

        if (root.selectedPalette.length > 0) {
            root.selectedPalette = [];
            root.selectedColor = "";
        } else {
            var reference = root.focusedPaletteColors.slice(0);
            if (reference.length < 3)
                return;

            root.selectedPalette = reference;
            root.selectedColor = "palette";
        }

        Qt.callLater(function() {
            var next = -1;
            for (var i = 0; i < root.itemCount; i++) {
                if (keepPath.length
                        && String(root.items[i].path || "") === keepPath) {
                    next = i;
                    break;
                }
            }
            if (next < 0)
                next = 0;

            root.focusIndex = next;
            root.pos = next;
            root.resetTilePool();
        });
    }

    function ensureColorIndex() {
        if (!root.colorFilterOpen || root.colorIndexLoaded || root.colorIndexLoading)
            return;
        if (!Walls.entriesLoaded)
            return;
        if (Flags.waywallenEnabled && !root.waywallenCatalogLoaded && waywallenListProc.running)
            return;

        root.colorIndexLoading = true;
        root.colorIndexError = "";
        colorIndexProc.command = [
            "python3", root.colorScript, "index",
            String(Walls.wpDir), Flags.waywallenEnabled ? "1" : "0"
        ];
        colorIndexProc.running = true;
    }

    function acceptColorIndex(raw) {
        var payload = {};
        try { payload = JSON.parse(raw); } catch (e) { payload = {}; }
        root.colorIndex = payload.byPath && typeof payload.byPath === "object"
            ? payload.byPath : ({});
        root.colorIndexError = String(payload.error || "");
        root.colorIndexLoaded = true;
        root.colorIndexLoading = false;
    }

    function invalidateColorIndex(reload) {
        if (colorIndexProc.running)
            colorIndexProc.running = false;
        root.colorIndex = ({});
        root.colorIndexLoaded = false;
        root.colorIndexLoading = false;
        root.colorIndexError = "";
        if (reload === true && root.colorFilterOpen)
            Qt.callLater(root.ensureColorIndex);
    }

    function isMotion(path) {
        return /\.(gif|mp4|webm|mkv|mov)$/i.test(path);
    }

    /**
     * Miniature of the physical monitor arrangement, shown on the focused tile
     * when more than one screen is connected. Logical rects are fitted into a
     * small box, keeping their real positions; clicking one sends the pick to
     * that output only, while a tap on the tile itself keeps meaning all.
     */
    readonly property var monMap: {
        var scr = Quickshell.screens;
        if (scr.length < 2)
            return { w: 0, h: 0, tiles: [] };
        var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
        for (var i = 0; i < scr.length; i++) {
            minX = Math.min(minX, scr[i].x);
            minY = Math.min(minY, scr[i].y);
            maxX = Math.max(maxX, scr[i].x + scr[i].width);
            maxY = Math.max(maxY, scr[i].y + scr[i].height);
        }
        var k = Math.min(Math.min(26 * scr.length, 120) * s / (maxX - minX), (22 * s) / (maxY - minY));
        var tiles = [];
        for (i = 0; i < scr.length; i++)
            tiles.push({
                name: scr[i].name,
                x: (scr[i].x - minX) * k,
                y: (scr[i].y - minY) * k,
                w: scr[i].width * k,
                h: scr[i].height * k
            });
        return { w: (maxX - minX) * k, h: (maxY - minY) * k, tiles: tiles };
    }

    readonly property var localItems: {
        var all = [];
        var seen = {};

        for (var i = 0; i < Walls.entries.length; i++) {
            var local = Walls.entries[i];
            all.push(local);
            seen[String(local.path)] = true;
        }

        if (Flags.waywallenEnabled) {
            for (var j = 0; j < waywallenEntries.length; j++) {
                var ww = waywallenEntries[j];
                if (!ww || !ww.path || !ww.waywallenId || seen[String(ww.path)])
                    continue;
                all.push(ww);
                seen[String(ww.path)] = true;
            }
        }

        // Waywallen: newest wallpapers first, preserving stable order for ties.
        if (Flags.waywallenEnabled) {
            var order = [];
            for (var oi = 0; oi < all.length; oi++)
                order.push({ e: all[oi], i: oi });
            order.sort(function(x, y) {
                var d = (Number(y.e.mtime) || 0) - (Number(x.e.mtime) || 0);
                return d !== 0 ? d : x.i - y.i;
            });
            all = order.map(function(o) { return o.e; });
        }

        // Preserve the existing all / still / live filter.
        if (kindFilter !== "all") {
            var wantMotion = kindFilter === "motion";
            var kindFiltered = [];
            for (var k = 0; k < all.length; k++) {
                var entry = all[k];
                var waywallenType = String(entry.waywallenType || "").toLowerCase();
                var motion = entry.waywallenId !== undefined
                    ? (waywallenType !== "image"
                        || /\.(gif|mp4|webm|mkv|mov)$/i.test(entry.path))
                    : /\.(gif|mp4|webm|mkv|mov)$/i.test(entry.path);
                if (motion === wantMotion)
                    kindFiltered.push(entry);
            }
            all = kindFiltered;
        }

        // Apply the selected colour to the same library, never to remote search results.
        if (selectedPalette.length > 0 && colorIndexLoaded) {
            var colorFiltered = [];
            for (var c = 0; c < all.length; c++) {
                if (root.paletteMatches(
                        root.paletteForEntry(all[c]),
                        root.selectedPalette))
                    colorFiltered.push(all[c]);
            }
            all = colorFiltered;
        }

        return all;
    }
    readonly property string waywallenBridgeScript:
        Config.hyprPath("scripts", "waywallen-bridge.py")
    readonly property string waywallenThumbScript:
        Config.hyprPath("scripts", "waywallen-thumb.sh")
    readonly property string colorScript:
        Config.hyprPath("scripts", "wallpaper-colors.py")

    function refreshWaywallenCatalog(forceScan) {
        if (!Flags.waywallenEnabled) {
            waywallenEntries = [];
            waywallenInitialScanDone = false;
            waywallenRefreshPending = false;
            waywallenRequestWasScan = false;
            waywallenCatalogLoaded = false;
            return;
        }

        // Opening reads the cached catalog; only explicit refresh scans the library.
        var shouldScan = forceScan === true;
        if (waywallenListProc.running) {
            if (shouldScan)
                waywallenRefreshPending = true;
            return;
        }

        if (shouldScan)
            waywallenInitialScanDone = true;

        waywallenRequestWasScan = shouldScan;
        waywallenListProc.command = [
            "python3", waywallenBridgeScript, shouldScan ? "refresh" : "list"
        ];
        waywallenListProc.running = true;
    }

    function catalogThumbSource(value) {
        var source = String(value || "");
        if (!source.length)
            return "";
        if (source.indexOf("://") >= 0
                || source.indexOf("qrc:/") === 0
                || source.indexOf("image:/") === 0)
            return source;
        return "file://" + source;
    }

    function applyEntry(entry, output) {
        if (!entry)
            return;

        if (entry.waywallenId !== undefined) {
            if (waywallenApplyProc.running)
                return;
            var args = [
                "python3", waywallenBridgeScript,
                "apply-id", String(entry.waywallenId)
            ];
            if (output)
                args.push(String(output));
            waywallenApplyProc.command = args;
            waywallenApplyProc.running = true;
        } else if (Flags.waywallenEnabled) {
            if (waywallenApplyProc.running)
                return;
            var args = [
                "python3", waywallenBridgeScript,
                "apply", String(entry.path)
            ];
            if (output)
                args.push(String(output));
            waywallenApplyProc.command = args;
            waywallenApplyProc.running = true;
        } else if (output) {
            Walls.apply(entry.path, output);
        } else {
            Walls.apply(entry.path);
        }
    }

    /**
     * Re-centre after a filter switch. Deferred with callLater because this
     * handler fires before dependent bindings refresh, so a direct call would
     * still see the previous filter's list and park the strip on an index the
     * new list does not have.
     */
    onKindFilterChanged: {
        if (searching && query.length > 0)
            debounce.restart();
        else
            Qt.callLater(centerOnCurrent);
    }

    /**
     * Active model and its select handler. The strip, navigation and empty
     * states all read these so the local and search views share one code path:
     * a populated query in search mode shows remote results, anything else the
     * local snapshot.
     */
    readonly property var items: (searching && query.length > 0) ? ddgResults : localItems
    readonly property int itemCount: items.length

    /**
     * Gesture hint visibility. Hidden while the focus is moving so paging
     * through wallpapers stays clean; the dwell timer reveals it only once the
     * pick has been held still, so it reads as a quiet caption, not a nag.
     */
    property bool hintShown: false

    /** Output name under the pointer in the focused tile's screen picker, "" when none. */
    property string monHover: ""

    /**
     * Preview arming: playback and the dimension probe only start once the
     * focus has rested for a beat, so wheeling through the strip never churns
     * decoders or process spawns per step.
     */
    property bool previewArmed: true

    onFocusIndexChanged: {
        syncTilePool();
        hintShown = false;
        hintDwell.restart();
        previewArmed = false;
        previewArm.restart();
    }

    Timer {
        id: previewArm
        interval: 300
        onTriggered: root.previewArmed = true
    }

    onItemsChanged: {
        if (focusIndex >= itemCount)
            focusIndex = Math.max(0, itemCount - 1);
        resetTilePool();
    }

    Timer {
        id: hintDwell
        interval: 600
        onTriggered: root.hintShown = true
    }

    /**
     * Continuous view position chasing focusIndex. The strip renders from this
     * single value, so any input rate (40Hz key autorepeat, wheel bursts) stays
     * coherent: lag is bounded by the chase time constant, not piled up across
     * per-tile retargeting animations.
     */
    property real pos: 0
    property var tilePoolIndices: []
    property int tilePoolFocus: 0

    function resetTilePool() {
        var slots = [];
        for (var i = -5; i <= 5; i++)
            slots.push(focusIndex + i);
        tilePoolIndices = slots;
        tilePoolFocus = focusIndex;
    }

    function syncTilePool() {
        if (tilePoolIndices.length !== 11) {
            resetTilePool();
            return;
        }
        var slots = tilePoolIndices.slice(0);
        var center = tilePoolFocus;
        while (center < focusIndex) {
            var left = slots.indexOf(center - 5);
            if (left < 0) { resetTilePool(); return; }
            slots[left] = center + 6;
            center++;
        }
        while (center > focusIndex) {
            var right = slots.indexOf(center + 5);
            if (right < 0) { resetTilePool(); return; }
            slots[right] = center - 6;
            center--;
        }
        tilePoolIndices = slots;
        tilePoolFocus = center;
    }

    clip: true

    readonly property var slotW:      [196, 126, 104, 88, 74]
    readonly property var slotH:      [110, 71, 59, 50, 42]
    readonly property var slotCX:     [0, 143, 244, 326, 393]
    readonly property var slotBright: [1, 0.56, 0.42, 0.30, 0.22]
    readonly property var slotSat:    [1, 0.65, 0.55, 0.45, 0.40]

    function slotLerp(arr, ao) {
        if (ao >= 4)
            return arr[4];
        var i = Math.floor(ao);
        var f = ao - i;
        return arr[i] + (arr[i + 1] - arr[i]) * f;
    }

    function offsetX(off) {
        var ao = Math.abs(off);
        var cx = ao <= 4 ? slotLerp(slotCX, ao) : slotCX[4] + (ao - 4) * 60;
        return (off < 0 ? -cx : cx) * s;
    }

    function move(delta) {
        if (itemCount === 0)
            return;
        focusIndex = Math.max(0, Math.min(itemCount - 1, focusIndex + delta));
    }

    FrameAnimation {
        running: root.active && root.pos !== root.focusIndex
        onTriggered: {
            var k = 1 - Math.exp(-frameTime / 0.07);
            var next = root.pos + (root.focusIndex - root.pos) * k;
            root.pos = Math.abs(next - root.focusIndex) < 0.001 ? root.focusIndex : next;
        }
    }

    function activate() {
        if (focusIndex < 0 || focusIndex >= itemCount)
            return;
        var entry = items[focusIndex];
        if (entry.image !== undefined) {
            if (dlProc.running)
                return;
            dlProc.target = entry.image;
            dlProc.command = ["bash", root.searchScript, "download", entry.image];
            dlProc.running = true;
        } else {
            applyEntry(entry, "");
        }
    }

    function centerOnCurrent() {
        var idx = 0;
        for (var i = 0; i < localItems.length; i++)
            if (localItems[i].path === Walls.current) {
                idx = i;
                break;
            }
        focusIndex = idx;
        pos = idx;
        resetTilePool();
    }

    // Keep the first frame hidden until the real selection and its catalog are ready.
    function updateInitialSelection() {
        if (!root.active || !Walls.currentLoaded)
            return;
        if (Flags.waywallenEnabled && !root.waywallenCatalogLoaded)
            return;
        if (!Flags.waywallenEnabled && !Walls.entriesLoaded)
            return;
        if (root.searching && root.query.length > 0)
            return;
        Qt.callLater(function() {
            if (!root.active || !Walls.currentLoaded)
                return;
            if (Flags.waywallenEnabled && !root.waywallenCatalogLoaded)
                return;
            if (!Flags.waywallenEnabled && !Walls.entriesLoaded)
                return;
            if (root.searching && root.query.length > 0)
                return;
            root.centerOnCurrent();
            root.selectionReady = true;
        });
    }

    /**
     * Leave search mode and fall back to the local strip, re-centring on the
     * wallpaper currently on screen. Used by Escape, an emptied query and a
     * completed download.
     */
    function exitSearch() {
        searching = false;
        query = "";
        ddgResults = [];
        searchField.text = "";
        centerOnCurrent();
        updateInitialSelection();
    }

    /**
     * Begin a search seeded with the first typed character and move keyboard
     * focus to the field so the rest of the query lands there. shell.qml routes
     * the opening keystroke here and hands focus back when the search ends.
     */
    function startSearch(ch) {
        colorFilterOpen = true;
        searching = true;
        focusIndex = 0;
        pos = 0;
        searchField.text = ch;
        Qt.callLater(searchField.input.forceActiveFocus);
    }

    onActiveChanged: {
        if (active) {
            selectionReady = false;
            resetTilePool();
            colorFilterOpen = true;
            selectedColor = "";
            selectedPalette = [];
            searching = false;
            editingDir = false;
            query = "";
            ddgResults = [];
            searchField.text = "";
            previewArmed = false;
            previewArm.restart();
            updateInitialSelection();
            hintShown = false;
            hintDwell.restart();
            refreshWaywallenCatalog(false);
        } else {
            // Disattiva le miniature subito, anche durante la coda del Loader.
            selectionReady = false;
            colorFilterOpen = true;
            selectedColor = "";
            selectedPalette = [];
            if (colorIndexProc.running)
                colorIndexProc.running = false;
            colorIndexLoaded = false;
            colorIndexLoading = false;
            colorIndex = ({});
            previewArmed = false;
            previewArm.stop();
            hintDwell.stop();

            // Evita che una ricerca conclusa a pannello chiuso aggiorni la UI.
            debounce.stop();
            searchProc.running = false;
            searching = false;
            query = "";
            ddgResults = [];
            searchField.text = "";

            // Rilascia anteprima e dimensioni; invalida gli eventuali processi
            // in corso prima di fermarli, per impedire risultati tardivi.
            prevDebounce.stop();
            prevFetch.url = "";
            prevFetch.running = false;
            previewFile = "";

            dimsDebounce.stop();
            dimsProc.path = "";
            dimsProc.running = false;
            dimsCache = ({});
        }
    }

    Connections {
        target: Flags
        function onWaywallenEnabledChanged() {
            root.waywallenInitialScanDone = false;
            root.waywallenCatalogLoaded = false;
            root.invalidateColorIndex(false);
            root.selectionReady = false;
            root.refreshWaywallenCatalog(false);
            root.updateInitialSelection();
            if (!Flags.waywallenEnabled && root.colorFilterOpen)
                Qt.callLater(root.ensureColorIndex);
        }
    }

    Connections {
        target: Walls
        function onEntriesChanged() {
            if (!root.searching && root.focusIndex >= Walls.count)
                root.focusIndex = Math.max(0, Walls.count - 1);
            root.updateInitialSelection();
        }

        // Lo stato puo' cambiare anche fuori dal picker (ad esempio quando
        // si disattiva Waywallen e viene ripristinato uno sfondo locale).
        function onCurrentChanged() {
            if (root.active && !(root.searching && root.query.length > 0))
                root.updateInitialSelection();
        }

        function onCurrentLoadedChanged() {
            root.updateInitialSelection();
        }

        /**
         * The launch refresh and any later one re-centre the strip once their
         * data actually lands, so a wallpaper changed (or thumbs regenerated)
         * while the switcher was closed shows up instead of leaving the stale
         * previous pick focused. Skipped while a search query is up, since the
         * strip is showing remote results then.
         */
        function onRefreshDone() {
            if (root.active && !(root.searching && root.query.length > 0))
                root.updateInitialSelection();
            root.invalidateColorIndex(root.colorFilterOpen);
        }
    }

    readonly property string searchScript: Config.hyprPath("scripts", "wallpaper-search.sh")

    /**
     * Remote video previews. Qt's MediaPlayer chokes on streaming https, so
     * the focused result's preview clip (small webm) is pulled into /tmp by
     * curl and played from disk. The fetch is debounced behind the focus and
     * keyed by url hash, so paging back to a seen result replays instantly and
     * a stale download can never attach to the wrong tile.
     */
    property string previewFile: ""

    readonly property string focusedPreviewUrl: {
        if (focusIndex < 0 || focusIndex >= itemCount)
            return "";
        var e = items[focusIndex];
        return (e && e.preview !== undefined) ? e.preview : "";
    }

    onFocusedPreviewUrlChanged: {
        previewFile = "";
        prevFetch.running = false;
        prevDebounce.restart();
    }

    Timer {
        id: prevDebounce
        interval: 250
        onTriggered: {
            if (root.focusedPreviewUrl === "")
                return;
            prevFetch.url = root.focusedPreviewUrl;
            prevFetch.command = ["bash", "-c",
                "umask 077; cache=\"${XDG_CACHE_HOME:-$HOME/.cache}/ukishima/wp-previews\"; mkdir -p \"$cache\" || exit 1; f=\"$cache/ukishima-wp-preview-$(printf %s \"$1\" | md5sum | cut -d' ' -f1).webm\"; [ -s \"$f\" ] || curl -fsL --max-time 25 -A 'Mozilla/5.0' -o \"$f\" \"$1\" || { rm -f \"$f\"; exit 1; }; printf %s \"$f\"",
                "_", root.focusedPreviewUrl];
            prevFetch.running = true;
        }
    }

    Process {
        id: prevFetch
        property string url: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.active && this.text.length
                        && prevFetch.url !== ""
                        && prevFetch.url === root.focusedPreviewUrl) {
                    root.previewFile = this.text;
                }
            }
        }
    }

    /**
     * Local resolution badge. Dimensions are probed lazily for the focused
     * tile only (ffprobe reads images and videos alike) and cached per path,
     * so browsing stays cheap and revisits are instant.
     */
    property var dimsCache: ({})

    readonly property string focusedLocalPath: {
        if (searching && query.length > 0)
            return "";
        if (focusIndex < 0 || focusIndex >= itemCount)
            return "";
        var e = items[focusIndex];
        return (e && e.path !== undefined && e.waywallenId === undefined) ? e.path : "";
    }

    onFocusedLocalPathChanged: dimsDebounce.restart()

    Timer {
        id: dimsDebounce
        interval: 320
        onTriggered: {
            var p = root.focusedLocalPath;
            if (p === "" || root.dimsCache[p] !== undefined)
                return;
            dimsProc.running = false;
            dimsProc.path = p;
            dimsProc.command = ["sh", "-c",
                "ffprobe -v quiet -select_streams v:0 -show_entries stream=width,height -of csv=s=x:p=0 \"$1\" | head -1",
                "_", p];
            dimsProc.running = true;
        }
    }

    Process {
        id: dimsProc
        property string path: ""
        stdout: StdioCollector {
            onStreamFinished: {
                var t = this.text.trim();
                if (t.length && dimsProc.path.length) {
                    var c = Object.assign({}, root.dimsCache);
                    c[dimsProc.path] = t;
                    root.dimsCache = c;
                }
            }
        }
    }

    Process {
        id: waywallenListProc

        onExited: function(exitCode) {
            if (exitCode !== 0 && root.waywallenRequestWasScan)
                root.waywallenInitialScanDone = false;
            root.waywallenRequestWasScan = false;

            if (root.waywallenRefreshPending) {
                root.waywallenRefreshPending = false;
                Qt.callLater(function() {
                    root.refreshWaywallenCatalog(true);
                });
            }
        }

        stdout: StdioCollector {
            onStreamFinished: {
                var parsed = [];
                try {
                    var value = JSON.parse(this.text);
                    if (Array.isArray(value))
                        parsed = value;
                } catch (e) {
                    parsed = [];
                }

                var out = [];
                if (Flags.waywallenEnabled) {
                    for (var i = 0; i < parsed.length; i++) {
                        var item = parsed[i];
                        var type = String(item.type || "").toLowerCase();
                        // Include anche le immagini del catalogo Waywallen.
                        if (!item.id || !item.resource)
                            continue;
                        out.push({
                            path: String(item.resource),
                            thumb: String(item.preview || (type === "image" ? item.resource : "")),
                            name: String(item.name || ""),
                            waywallenId: String(item.id),
                            waywallenType: type,
                            mtime: Number(item.mtime) || 0
                        });
                    }
                }

                root.waywallenEntries = out;
                root.waywallenCatalogLoaded = Flags.waywallenEnabled;
                root.invalidateColorIndex(false);
                root.updateInitialSelection();
                if (root.colorFilterOpen)
                    Qt.callLater(root.ensureColorIndex);
            }
        }
    }

    Process {
        id: waywallenApplyProc
        command: []
    }

    Timer {
        id: debounce
        interval: 350
        onTriggered: {
            if (root.query.length === 0) {
                root.ddgResults = [];
                return;
            }
            searchProc.command = ["bash", root.searchScript, "search", root.query, root.kindFilter];
            searchProc.running = true;
        }
    }

    Process {
        id: searchProc
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.active)
                    return;

                var out = [];
                try {
                    var parsed = JSON.parse(this.text);
                    if (Array.isArray(parsed))
                        out = parsed;
                } catch (e) {
                    out = [];
                }
                root.ddgResults = out;
                root.focusIndex = 0;
                root.pos = 0;
            }
        }
    }

    Process {
        id: dlProc
        property string target: ""
        property string failed: ""
        property string savedPath: ""
        stdout: StdioCollector {
            onStreamFinished: dlProc.savedPath = this.text.trim()
        }
        onExited: function(exitCode) {
            if (exitCode === 0 && savedPath.length) {
                failed = "";
                Walls.refresh();
                Walls.apply(savedPath);
                root.exitSearch();
            } else {
                failed = target;
            }
            savedPath = "";
        }
    }

    Process {
        id: colorIndexProc
        command: []

        stdout: StdioCollector {
            onStreamFinished: root.acceptColorIndex(this.text)
        }

        onExited: function(exitCode) {
            if (exitCode !== 0) {
                root.colorIndexLoading = false;
                if (!root.colorIndexLoaded) {
                    root.colorIndexError = "Palette analysis failed";
                    root.colorIndex = ({});
                    root.colorIndexLoaded = true;
                }
            }
        }
    }

    Timer {
        id: colorIndexKickoff
        interval: 350
        repeat: true
        running: root.active && !root.searching && !root.colorIndexLoaded && !root.colorIndexLoading
        onTriggered: root.ensureColorIndex()
    }

    SearchField {
        id: searchField
        anchors.top: parent.top
        anchors.topMargin: 6 * root.s
        anchors.left: parent.left
        anchors.leftMargin: 20 * root.s
        anchors.right: parent.right
        anchors.rightMargin: filterRow.width + 60 * root.s
        s: root.s
        kanji: "探"
        placeholder: "Search wallpapers"
        visible: root.searching
        enabled: root.searching
        horizontalNav: true
        z: 30
        onTextChanged: {
            root.query = text;
            debounce.restart();
        }
        onMoved: (d) => root.move(d)
        onAccepted: root.activate()
        onDismissed: root.exitSearch()
        onKeyPressed: (e) => {
            if (e.key === Qt.Key_Backspace && root.query.length <= 1 && searchField.input.selectedText.length === 0) {
                root.exitSearch();
                e.accepted = true;
            }
        }
    }

    component FilterChip: Item {
        id: fchip

        property string kind: ""
        property string label: ""
        readonly property bool selected: root.kindFilter === kind

        width: fchipText.implicitWidth + 17 * root.s
        height: parent ? parent.height : 0

        Text {
            id: fchipText
            anchors.centerIn: parent
            text: fchip.label
            color: fchip.selected ? Theme.cream : Theme.faint
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            font.weight: Font.DemiBold
            font.letterSpacing: 0.4 * root.s
            Behavior on color { ColorAnimation { duration: Motion.fast } }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.kindFilter = fchip.kind
        }
    }

    /**
     * Kind filter as one inset capsule with a sliding highlight, matching the
     * pill's segmented controls instead of three loose outlined chips.
     */
    Rectangle {
        id: filterRow
        anchors.top: parent.top
        anchors.topMargin: 9 * root.s
        anchors.right: wallpaperFolderBtn.left
        anchors.rightMargin: 8 * root.s
        z: 40
        width: segRow.implicitWidth + 6 * root.s
        height: 22 * root.s
        radius: height / 2
        color: Theme.frameBg
        border.width: 1
        border.color: Theme.hairSoft

        readonly property Item currentChip: root.kindFilter === "all" ? chipAll : (root.kindFilter === "still" ? chipStill : chipLive)

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            height: parent.height - 4 * root.s
            radius: height / 2
            x: segRow.x + filterRow.currentChip.x + 2 * root.s
            width: filterRow.currentChip.width - 4 * root.s
            color: Qt.alpha(Theme.onGlow, 0.18)
            border.width: 1
            border.color: Qt.alpha(Theme.onGlow, 0.45)
            Behavior on x { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
            Behavior on width { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }
        }

        Row {
            id: segRow
            anchors.left: parent.left
            anchors.leftMargin: 3 * root.s
            height: parent.height

            FilterChip { id: chipAll; kind: "all"; label: "all" }
            FilterChip { id: chipStill; kind: "still"; label: "still" }
            FilterChip { id: chipLive; kind: "motion"; label: "live" }
        }
    }

    /**
     * Refresh control, top-right. The only trigger for the thumbnail pipeline:
     * re-runs the whole thing, so missing previews are generated and stale ones
     * regenerated on demand. Opening the strip never refreshes; what is shown
     * is the last snapshot until this is clicked. The glyph spins while the
     * pipeline is in flight and the strip re-centres on the current wallpaper
     * when it lands.
     */
    Rectangle {
        id: refreshBtn
        anchors.top: parent.top
        anchors.topMargin: 9 * root.s
        anchors.right: parent.right
        anchors.rightMargin: 14 * root.s
        z: 40
        width: 22 * root.s
        height: 22 * root.s
        radius: height / 2
        color: refHover.hovered ? Theme.frameBg : "transparent"
        border.width: refHover.hovered ? 1 : 0
        border.color: Theme.hairSoft

        GlyphIcon {
            id: refIcon
            anchors.centerIn: parent
            width: 13 * root.s
            height: 13 * root.s
            name: "refresh"
            color: refHover.hovered ? Theme.vermLit : Theme.iconDim
            Behavior on color { ColorAnimation { duration: Motion.fast } }

            RotationAnimation on rotation {
                running: Walls.refreshing || waywallenListProc.running
                from: 0
                to: 360
                duration: 900
                loops: Animation.Infinite
            }

            Connections {
                target: Walls
                function onRefreshingChanged() {
                    if (!Walls.refreshing)
                        refIcon.rotation = 0;
                }
            }
        }

        HoverHandler {
            id: refHover
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                Walls.refresh();
                root.refreshWaywallenCatalog(true);
            }
        }

        Tooltip {
            placement: "below"
            align: "right"
            title: "Refresh thumbnails"
            desc: "Regenerate missing previews"
            show: refHover.hovered
        }
    }

    // Open Waywallen
    Rectangle {
        id: waywallenBtn
        visible: Flags.waywallenEnabled
        anchors.top: parent.top
        anchors.topMargin: 9 * root.s
        anchors.right: refreshBtn.left
        anchors.rightMargin: 6 * root.s
        z: 40
        width: 22 * root.s
        height: 22 * root.s
        radius: height / 2
        color: waywallenHover.hovered ? Theme.frameBg : "transparent"

        Image {
            anchors.centerIn: parent
            width: 15 * root.s
            height: 15 * root.s
            source: "file:///var/lib/flatpak/exports/share/icons/hicolor/scalable/apps/org.waywallen.waywallen.svg"
            sourceSize.width: 48
            sourceSize.height: 48
            fillMode: Image.PreserveAspectFit
            smooth: true
        }

        HoverHandler { id: waywallenHover }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: Waywallen.openUI()
        }

        Tooltip {
            placement: "below"
            title: "Open Waywallen"
            desc: "Open the Waywallen wallpaper interface"
            show: waywallenHover.hovered
        }
    }

    // Open wallpaper folder
    Rectangle {
        id: wallpaperFolderBtn
        anchors.top: parent.top
        anchors.topMargin: 9 * root.s
        anchors.right: Flags.waywallenEnabled ? waywallenBtn.left : refreshBtn.left
        anchors.rightMargin: 6 * root.s
        z: 40
        width: 22 * root.s
        height: 22 * root.s
        radius: height / 2
        color: folderBtnHover.hovered ? Theme.frameBg : "transparent"

        GlyphIcon {
            anchors.centerIn: parent
            width: 13 * root.s
            height: 13 * root.s
            name: "image"
            color: folderBtnHover.hovered ? Theme.vermLit : Theme.iconDim
        }

        HoverHandler { id: folderBtnHover }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: Quickshell.execDetached(["xdg-open", Walls.wpDir])
        }

        Tooltip {
            placement: "below"
            title: "Open wallpaper folder"
            desc: Walls.wpDir
            show: folderBtnHover.hovered
        }
    }

    /**
     * Current wallpaper folder as a quiet header caption. A click swaps the
     * label for an inline path edit seeded from flags.json: Return commits the
     * override (empty restores autodetect), Escape cancels. The field holds
     * focus while editing, so its keys never reach the strip's type-to-search.
     */
    Item {
        id: folderRow
        anchors.top: parent.top
        anchors.topMargin: 6 * root.s
        anchors.left: parent.left
        anchors.leftMargin: 20 * root.s
        anchors.right: filterRow.left
        anchors.rightMargin: 12 * root.s
        height: 30 * root.s
        visible: !root.searching
        z: 30

        Text {
            id: folderPathLabel
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            visible: !root.editingDir
            text: Walls.wpDir
            elide: Text.ElideMiddle
            color: folderHover.hovered ? Theme.subtle : Theme.faint
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            Behavior on color { ColorAnimation { duration: Motion.fast } }
        }

        TextInput {
            id: dirField
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            visible: root.editingDir
            enabled: root.editingDir
            clip: true
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 11 * root.s
            selectByMouse: true
            selectionColor: Theme.verm
            Keys.onPressed: (e) => {
                if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                    Flags.wallpaperDir = dirField.text.trim();
                    Walls.refresh();
                    root.editingDir = false;
                    e.accepted = true;
                } else if (e.key === Qt.Key_Escape) {
                    root.editingDir = false;
                    e.accepted = true;
                }
            }

            Text {
                anchors.fill: parent
                verticalAlignment: Text.AlignVCenter
                visible: dirField.text.length === 0
                text: Walls.wpDir
                elide: Text.ElideMiddle
                color: Theme.faint
                font.family: Theme.font
                font.pixelSize: 11 * root.s
            }
        }

        HoverHandler {
            id: folderHover
        }

        MouseArea {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(folderPathLabel.implicitWidth + 10 * root.s, 190 * root.s)
            height: parent.height
            enabled: !root.editingDir
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                root.editingDir = true;
                dirField.text = Flags.wallpaperDir;
                Qt.callLater(dirField.forceActiveFocus);
            }
        }
    }

    Text {
        anchors.left: parent.left
        anchors.leftMargin: 20 * root.s
        anchors.verticalCenter: parent.verticalCenter
        z: 0
        visible: Flags.showGlyphs && !root.searching
        text: "壁"
        color: Theme.ghost
        opacity: 0.55
        font.family: Theme.fontJp
        font.weight: Font.Medium
        font.pixelSize: 30 * root.s
    }

    Repeater {
        // Fixed-size ring of delegates: memory use does not grow with the library.
        model: 11

        delegate: Item {
            id: tile

            required property int index
            readonly property int itemIndex: root.tilePoolIndices.length === 11
                ? root.tilePoolIndices[index] : -1
            readonly property var entry: (itemIndex >= 0 && itemIndex < root.itemCount)
                ? root.items[itemIndex] : null

            readonly property string thumb: entry && entry.thumb !== undefined ? entry.thumb : ""
            readonly property bool remote: !!(entry && entry.image !== undefined)

            /**
             * Local thumbs append the source mtime as a cache-buster. Image's
             * QPixmapCache is keyed by URL alone, so a regenerated thumb (new
             * file with the same name, or a source replaced in place) would
             * otherwise keep showing the stale cached frame.
             */
            readonly property bool waywallen: !!(entry && entry.waywallenId !== undefined)
            property string generatedThumb: ""
            property bool thumbnailAttempted: false
            property string thumbnailEntryPath: entry && entry.path !== undefined
                ? String(entry.path) : ""
            property string thumbnailRequestPath: ""

            onThumbnailEntryPathChanged: {
                generatedThumb = "";
                thumbnailAttempted = false;
                thumbnailRequestPath = "";
                if (thumbnailProc.running)
                    thumbnailProc.running = false;
                if (visible)
                    Qt.callLater(requestWaywallenThumb);
            }

            function requestWaywallenThumb() {
                if (!entry
                        || !waywallen
                        || String(entry.waywallenType || "").toLowerCase() !== "video"
                        || generatedThumb.length > 0
                        || thumbnailAttempted
                        || ao > 5)
                    return;

                var requestedPath = String(entry.path || "");
                if (requestedPath.length === 0)
                    return;

                thumbnailAttempted = true;
                thumbnailRequestPath = requestedPath;
                thumbnailProc.command = [
                    "bash", root.waywallenThumbScript,
                    String(entry.waywallenId), requestedPath
                ];
                thumbnailProc.running = true;
            }

            onVisibleChanged: if (visible) requestWaywallenThumb()
            Component.onCompleted: if (visible) requestWaywallenThumb()

            /** The wallpaper wallpaper.sh / the Waywallen bridge applied last, per the shared state file. */
            readonly property bool isCurrent: !!entry && entry.path !== undefined
                && entry.path !== "" && entry.path === Walls.current

            Rectangle {
                visible: tile.isCurrent
                z: 50
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.topMargin: 7 * root.s
                anchors.rightMargin: 7 * root.s
                width: 9 * root.s
                height: width
                radius: width / 2
                color: Theme.vermLit
                border.width: Math.max(1, Math.round(1.5 * root.s))
                border.color: Qt.alpha(Theme.cardBot, 0.85)
            }

            Process {
                id: thumbnailProc
                command: []
                stdout: StdioCollector {
                    onStreamFinished: {
                        var path = this.text.trim();
                        if (path.length > 0
                                && path.charAt(0) === "/"
                                && tile.thumbnailRequestPath.length > 0
                                && tile.thumbnailRequestPath === tile.thumbnailEntryPath
                                && tile.entry
                                && String(tile.entry.path || "") === tile.thumbnailRequestPath)
                            tile.generatedThumb = path;
                    }
                }
            }

            readonly property string thumbSource: !entry ? "" : remote
                ? thumb
                : waywallen
                    ? (String(entry.waywallenType || "").toLowerCase() === "video"
                        ? (generatedThumb.length > 0
                            ? root.catalogThumbSource(generatedThumb)
                            : (thumb.length > 0 ? root.catalogThumbSource(thumb) : ""))
                        : (thumb.length > 0
                            ? root.catalogThumbSource(thumb)
                            : (generatedThumb.length > 0
                                ? root.catalogThumbSource(generatedThumb)
                                : "")))
                    : ("file://" + thumb + "?v=" + (entry.mtime !== undefined ? Math.round(entry.mtime) : 0))

            /**
             * Live preview gating: only the focused tile plays, and only once
             * the strip has settled on it, so paging never spins up decoders.
             * Gifs play in place (remote ones stream the full file), videos
             * loop muted through the ffmpeg backend; everything else keeps the
             * static thumb, which also stays underneath as the loading frame.
             */
            readonly property bool isGif: /\.gif(\?|$)/i.test(remote ? (entry.image || "") : (entry ? entry.path : ""))
            readonly property string videoSource: !entry ? "" : remote
                ? (focused && root.previewFile !== "" ? "file://" + root.previewFile : "")
                : (/\.(mp4|webm|mkv|mov)$/i.test(entry.path) ? "file://" + entry.path : "")
            readonly property bool showPreview: focused && root.previewArmed && ao < 0.5
            readonly property string resLabel: remote
                ? (entry.w > 0 ? entry.w + "x" + entry.h : "")
                : (entry && root.dimsCache[entry.path] !== undefined ? root.dimsCache[entry.path] : "")
            readonly property bool motion: !entry ? false : remote
                ? (entry.preview !== undefined || isGif)
                : waywallen
                    ? (String(entry.waywallenType || "").toLowerCase() !== "image" || isGif)
                    : /\.(gif|mp4|webm|mkv|mov)$/i.test(entry.path)

            readonly property real off: itemIndex - root.pos
            readonly property real ao: Math.abs(off)
            readonly property bool focused: itemIndex === root.focusIndex
            readonly property real bright: root.slotLerp(root.slotBright, ao)
            readonly property real sat: root.slotLerp(root.slotSat, ao)
            readonly property real corner: (8 + 2 * Math.max(0, 1 - ao)) * root.s

            readonly property real hold: trashHeat.hold
            readonly property bool committing: trashHeat.hold >= trashHeat.tapThreshold
            readonly property real commitProgress: Math.max(0, (trashHeat.hold - trashHeat.tapThreshold) / (1 - trashHeat.tapThreshold))

            /**
             * Fade a tile out as its outer edge nears the clipped strip
             * boundary, so the strip ends soften instead of getting hard-cut by
             * the pill's clip.
             */
            readonly property real edgeFade: {
                var soft = 70 * root.s;
                var gap = Math.min(x, root.width - (x + width));
                return Math.max(0, Math.min(1, gap / soft));
            }

            width: root.slotLerp(root.slotW, ao) * root.s
            height: root.slotLerp(root.slotH, ao) * root.s
            x: root.width / 2 + root.offsetX(off) - width / 2
            y: (root.height - height) / 2
            z: 10 - ao
            visible: (root.selectionReady || (root.searching && root.query.length > 0))
                && itemIndex >= 0 && itemIndex < root.itemCount && ao <= 5
            opacity: edgeFade * (ao <= 4 ? 1 : Math.max(0, 5 - ao))

            onFocusedChanged: if (!focused) trashHeat.cancel()

            ClippingRectangle {
                id: card
                anchors.fill: parent
                radius: tile.corner
                color: Theme.tileBg

                layer.enabled: true
                layer.effect: MultiEffect {
                    saturation: tile.sat - 1
                    shadowEnabled: tile.focused
                    shadowColor: Qt.rgba(0, 0, 0, Theme.shadowOpacity)
                    shadowBlur: 0.7
                    shadowVerticalOffset: 4 * root.s
                }

                Image {
                    id: thumbImage
                    anchors.fill: parent
                    source: root.active
                        && (root.selectionReady || (root.searching && root.query.length > 0))
                        && tile.ao <= 5 ? tile.thumbSource : ""
                    sourceSize.width: 392
                    sourceSize.height: 220
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    smooth: true
                    // Evita che le miniature decodificate restino nella cache
                    // globale anche dopo lo scaricamento della superficie.
                    cache: false
                }

                Rectangle {
                    anchors.fill: parent
                    color: Theme.tileBg
                    visible: thumbImage.status === Image.Error
                }

                AnimatedImage {
                    anchors.fill: parent
                    source: tile.showPreview && tile.isGif ? (tile.remote ? tile.entry.image : "file://" + tile.entry.path) : ""
                    playing: source != ""
                    visible: status === AnimatedImage.Ready
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                }

                Loader {
                    anchors.fill: parent
                    active: tile.showPreview && tile.videoSource !== ""

                    sourceComponent: Item {
                        VideoOutput {
                            id: videoPreview
                            anchors.fill: parent
                            fillMode: VideoOutput.PreserveAspectCrop
                            visible: vidPlayer.playbackState === MediaPlayer.PlayingState
                        }

                        MediaPlayer {
                            id: vidPlayer
                            videoOutput: videoPreview
                            loops: MediaPlayer.Infinite
                            source: tile.videoSource
                            onMediaStatusChanged: if (mediaStatus === MediaPlayer.LoadedMedia) play()
                        }
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    color: Qt.rgba(0, 0, 0, 1)
                    opacity: 1 - tile.bright
                }

                Rectangle {
                    id: consume
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: card.height * tile.commitProgress
                    visible: tile.committing
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.alpha(Theme.vermBurn, 0.66) }
                        GradientStop { position: 0.74; color: Qt.alpha(Theme.vermLit, 0.30) }
                        GradientStop { position: 1.0; color: Qt.alpha(Theme.flameGlow, 0.0) }
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: 2 * root.s
                        opacity: Math.min(1, tile.commitProgress * 3)
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Qt.alpha(Theme.flameGlow, 0.0) }
                            GradientStop { position: 0.5; color: Theme.flameGlow }
                            GradientStop { position: 1.0; color: Qt.alpha(Theme.flameGlow, 0.0) }
                        }
                    }
                }

                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.margins: 5 * root.s
                    visible: tile.motion
                    width: motionText.implicitWidth + 9 * root.s
                    height: motionText.implicitHeight + 4 * root.s
                    radius: height / 2
                    color: Qt.rgba(0, 0, 0, 0.55)

                    Text {
                        id: motionText
                        anchors.centerIn: parent
                        text: "▶"
                        color: Theme.cream
                        font.family: Theme.font
                        font.pixelSize: 7.5 * root.s
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: tile.focused && tile.remote && dlProc.running && dlProc.target === tile.entry.image
                    text: "saving…"
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 11 * root.s
                }

                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottomMargin: 6 * root.s
                    visible: tile.focused && tile.resLabel.length > 0 && !(tile.remote && dlProc.running && dlProc.target === tile.entry.image)
                    width: resText.implicitWidth + 12 * root.s
                    height: resText.implicitHeight + 5 * root.s
                    radius: height / 2
                    color: Qt.rgba(0, 0, 0, 0.55)
                    Text {
                        id: resText
                        anchors.centerIn: parent
                        text: tile.resLabel.replace("x", "×")
                        color: Theme.bright
                        font.family: Theme.font
                        font.pixelSize: 9.5 * root.s
                        font.features: { "tnum": 1 }
                    }
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: tile.corner
                color: "transparent"
                border.width: 1
                border.color: {
                    if (tile.remote && dlProc.failed.length && dlProc.failed === tile.entry.image)
                        return Theme.vermLit;
                    return tile.committing ? Theme.vermLit : Theme.border;
                }
                Behavior on border.color { ColorAnimation { duration: Motion.fast } }
            }

            HeatHold {
                id: trashHeat
                tapThreshold: 0.25
                enabled: !tile.remote && !tile.waywallen
                onConfirmed: if (!tile.remote && !tile.waywallen) Walls.trash(tile.entry.path)
                onTapped: root.activate()
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPressed: {
                    if (!tile.focused)
                        return;
                    if (tile.remote || tile.waywallen)
                        root.activate();
                    else
                        trashHeat.press();
                }
                onReleased: if (tile.focused && !tile.remote && !tile.waywallen) trashHeat.release()
                onExited: trashHeat.cancel()
                onClicked: if (!tile.focused) root.focusIndex = tile.itemIndex
            }

            /**
             * Per-screen picker riding the focused tile's upper right corner.
             * Hovering a screen rect names it in the backing pill and lights
             * it, so the miniature reads as "send this pick to that monitor"
             * without a legend. Sits above the tile's press area, so a click
             * here never reaches the trash HeatHold underneath.
             */
            Rectangle {
                id: monPick

                property string hoverOut: ""

                onHoverOutChanged: if (tile.focused) root.monHover = hoverOut

                visible: tile.focused && !tile.remote && root.monMap.tiles.length > 0
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 5 * root.s
                width: hoverLabel.width + screenRects.width + 12 * root.s
                height: screenRects.height + 8 * root.s
                radius: 6 * root.s
                color: Qt.rgba(0, 0, 0, 0.62)

                Behavior on width { NumberAnimation { duration: Motion.fast } }

                Text {
                    id: hoverLabel
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: screenRects.left
                    anchors.rightMargin: monPick.hoverOut.length > 0 ? 6 * root.s : 0
                    width: monPick.hoverOut.length > 0 ? implicitWidth : 0
                    clip: true
                    text: monPick.hoverOut
                    color: Theme.cream
                    font.family: Theme.font
                    font.pixelSize: 9 * root.s
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.3 * root.s
                }

                Item {
                    id: screenRects
                    anchors.right: parent.right
                    anchors.rightMargin: 5 * root.s
                    anchors.verticalCenter: parent.verticalCenter
                    width: root.monMap.w
                    height: root.monMap.h

                    Repeater {
                        model: root.monMap.tiles

                        delegate: Rectangle {
                            id: mrect
                            required property var modelData

                            x: mrect.modelData.x + 0.75 * root.s
                            y: mrect.modelData.y + 0.75 * root.s
                            width: Math.max(2, mrect.modelData.w - 1.5 * root.s)
                            height: Math.max(2, mrect.modelData.h - 1.5 * root.s)
                            radius: 3 * root.s
                            color: monHover.hovered ? Qt.alpha(Theme.vermLit, 0.45) : Qt.rgba(1, 1, 1, 0.10)
                            border.width: 1
                            border.color: monHover.hovered ? Theme.vermLit : Qt.rgba(1, 1, 1, 0.35)

                            Behavior on color { ColorAnimation { duration: Motion.fast } }
                            Behavior on border.color { ColorAnimation { duration: Motion.fast } }

                            HoverHandler {
                                id: monHover
                                onHoveredChanged: monPick.hoverOut = hovered ? mrect.modelData.name : (monPick.hoverOut === mrect.modelData.name ? "" : monPick.hoverOut)
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.applyEntry(tile.entry, mrect.modelData.name)
                            }
                        }
                    }
                }
            }
        }
    }

    Rectangle {
        id: palettePanel
        visible: root.active && root.selectionReady && Flags.showColorPalettes && !root.searching && root.itemCount > 0
        z: 60
        anchors.horizontalCenter: root.horizontalCenter
        y: (root.height - 110 * root.s) / 2 - height - 3 * root.s
        width: Math.max(0, Math.min(parent.width - 24 * root.s, paletteRow.implicitWidth + 12 * root.s))
        height: 18 * root.s
        radius: height / 2
        color: root.selectedPalette.length > 0 ? Qt.alpha(Theme.vermLit, 0.14) : Qt.rgba(0.025, 0.035, 0.05, 0.24)
        border.width: root.selectedPalette.length > 0 ? 2 : 1
        border.color: root.selectedPalette.length > 0 ? Theme.vermLit : Qt.alpha(Theme.cream, 0.22)





        Row {
            id: paletteRow
            anchors.centerIn: parent
            spacing: 4 * root.s



            Repeater {
                model: root.focusedPaletteColors
                delegate: Rectangle {
                    required property string modelData
                    width: 8.5 * root.s
                    height: width
                    radius: width / 2
                    color: modelData
                    border.width: 1
                    border.color: Qt.alpha(Theme.cream, 0.80)
                }
            }
        }

        Text {
            anchors.centerIn: parent
            width: parent.width - 10 * root.s
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            visible: root.focusedPaletteColors.length === 0
            text: root.colorIndexLoading ? "analysing…"
                : (root.colorIndexError.length > 0 ? "palette unavailable" : "no palette")
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 8.5 * root.s
        }

    MouseArea {
        anchors.fill: parent
        z: 100
        enabled: root.focusedPaletteColors.length >= 3
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.selectPaletteColor()
    }
}


    Text {
        anchors.centerIn: parent
        visible: root.itemCount === 0 && !searchProc.running
        text: {
            if (root.searching && root.query.length)
                return "no results";
            if (root.selectedColor.length > 0)
                return "no wallpapers with this palette";
            if (root.colorIndexError.length > 0)
                return "colour palette unavailable";
            if (root.kindFilter === "motion")
                return "no live wallpapers yet";
            if (root.kindFilter === "still")
                return "no still wallpapers";
            return "No wallpapers in " + Walls.wpDir;
        }
        color: Theme.faint
        font.family: Theme.font
        font.pixelSize: 10.5 * root.s
    }

    Text {
        anchors.centerIn: parent
        visible: searchProc.running
        text: "searching…"
        color: Theme.faint
        font.family: Theme.font
        font.pixelSize: 10.5 * root.s
    }

    component HintKey: Row {
        id: hk

        property string key: ""
        property string caption: ""

        spacing: 5 * root.s

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: keyText.implicitWidth + 11 * root.s
            height: keyText.implicitHeight + 6 * root.s
            radius: 5 * root.s
            color: Theme.frameBg
            border.width: 1
            border.color: Theme.hairSoft

            Text {
                id: keyText
                anchors.centerIn: parent
                text: hk.key
                color: Theme.cream
                font.family: Theme.font
                font.pixelSize: 8.5 * root.s
                font.weight: Font.DemiBold
                font.letterSpacing: 0.5 * root.s
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: hk.caption
            color: Theme.faint
            font.family: Theme.font
            font.pixelSize: 9.5 * root.s
            font.weight: Font.Medium
            font.letterSpacing: 0.3 * root.s
        }
    }

    /**
     * Gesture legend: keycap chips for tap / corner / hold instead of one grey
     * text line. Hovering a screen rect swaps the whole legend for a single
     * "set on <output> only" caption, so the corner action explains itself the
     * moment it is about to happen.
     */
    Item {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 9 * root.s
        width: hintLegend.width
        height: hintLegend.height
        visible: root.itemCount > 0 && !root.searching
        opacity: (root.hintShown || root.monHover.length > 0) ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Motion.standard } }

        Row {
            id: hintLegend
            spacing: 14 * root.s
            visible: root.monHover.length === 0

            HintKey { key: "tap"; caption: root.monMap.tiles.length > 0 ? "set all" : "set" }
            HintKey { visible: root.monMap.tiles.length > 0; key: "corner"; caption: "one screen" }
            HintKey { key: "hold"; caption: "delete" }
        }

        Text {
            anchors.centerIn: parent
            visible: root.monHover.length > 0
            text: "set on " + root.monHover + " only"
            color: Theme.cream
            font.family: Theme.font
            font.pixelSize: 10 * root.s
            font.weight: Font.DemiBold
            font.letterSpacing: 0.4 * root.s
        }
    }

    MouseArea {
        id: wheelArea
        anchors.fill: parent
        z: 20
        acceptedButtons: Qt.NoButton
        property real acc: 0
        onWheel: (event) => {
            acc += event.angleDelta.y / 120;
            const notches = Math.trunc(acc);
            if (notches !== 0) {
                root.move(-notches);
                acc -= notches;
            }
            event.accepted = true;
        }
    }
}
