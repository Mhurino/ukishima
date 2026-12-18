pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../Singletons"

/**
 * Nextcloud Login Flow v2 + authenticated CalDAV discovery.
 * Secrets are only held in memory briefly and stored with secret-tool; they
 * are never written to CalendarConfig or passed in process arguments.
 * This singleton verifies the authenticated CalDAV account and enumerates
 * calendar collections. Event import/mutation/sync is a separate layer.
 */
Singleton {
    id: root

    readonly property string keyringApplication: "ukishima-calendar-login-v2"
    readonly property string caldavNamespace: "urn:ietf:params:xml:ns:caldav"

    property string state: "disconnected"
    property string message: "Not connected to Nextcloud."
    property bool connected: false
    property string username: ""
    property var calendars: []

    // Remote event loading and conditional server-side mutations. Each item
    // carries the write permission of its originating calendar collection.
    property bool eventLoading: false
    property string eventMessage: "Events have not been loaded yet."
    property int eventCount: 0
    signal eventsLoaded(var items, int year, int month, string message)
    signal eventLoadFailed(string message, int year, int month)

    // Remote event creation is separate from the offline Events store.
    property bool eventSaving: false
    property string eventSaveMessage: ""
    property var _pendingCreate: null
    property int _createCounter: 0
    signal eventCreated(string message, string uid)
    signal eventCreateFailed(string message)

    // Conditional remote deletion is isolated from the offline Events store.
    property bool eventDeleting: false
    property string eventDeleteMessage: ""
    property var _pendingDelete: null
    signal eventDeleted(string message, string href, string uid)
    signal eventDeleteFailed(string message)

    property string _credentialPurpose: "test"
    property int _activeYear: 0
    property int _activeMonth: 0
    property int _calendarFetchIndex: 0
    property int _calendarFetchSuccesses: 0
    property var _eventResults: []
    property string _calendarFetchErrors: ""

    property string _server: ""
    property string _pollEndpoint: ""
    property string _pollToken: ""
    property string _loginUrl: ""
    property int _pollSecondsLeft: 0
    property int _pollNetworkErrors: 0
    property bool _pollInFlight: false
    property var _activeRequest: null
    property string _passwordInMemory: ""
    property string _lookupOutput: ""
    property string _processError: ""

    readonly property bool busy: state === "starting" || state === "waiting-browser"
        || state === "saving-credential" || state === "checking-keyring"
        || state === "testing-caldav" || state === "discovering-calendars"

    function normalizeServer(raw) {
        var value = String(raw || "").trim();
        if (!value)
            return "";
        value = value.replace(/\/+$/, "");
        if (!/^https?:\/\//i.test(value))
            value = "https://" + value;
        if (!/^https:\/\//i.test(value))
            return "";
        if (/[?#]/.test(value))
            return "";
        var authority = value.match(/^https:\/\/([^/]+)/i);
        if (!authority || authority[1].indexOf("@") >= 0)
            return "";
        if (!/^[A-Za-z0-9.\-:\[\]]+$/.test(authority[1]))
            return "";
        return value;
    }

    function originOf(url) {
        var match = String(url || "").match(/^(https:\/\/[^/]+)/i);
        return match ? match[1].toLowerCase() : "";
    }

    function sameOriginHttps(url) {
        return originOf(url) !== "" && originOf(url) === originOf(root._server);
    }

    function setFailure(text) {
        root.connected = false;
        root.state = "error";
        root.message = text;
        root._passwordInMemory = "";
        root._pollInFlight = false;
        pollTimer.stop();
    }

    function cancelLogin() {
        pollTimer.stop();
        if (root._activeRequest) {
            try { root._activeRequest.abort(); } catch (e) {}
            root._activeRequest = null;
        }
        root._pollInFlight = false;
        root._pollToken = "";
        root._pollEndpoint = "";
        root._loginUrl = "";
        root._pollSecondsLeft = 0;
        root.state = "disconnected";
        root.message = "Login cancelled. No new credential was saved.";
    }

    function startLogin(rawServer) {
        if (root.busy)
            return;
        var server = normalizeServer(rawServer);
        if (!server) {
            setFailure("Enter a valid HTTPS server address (for example https://cloud.example.com). Do not include an app page or credentials.");
            return;
        }

        root._server = server;
        CalendarConfig.serverUrl = server;
        CalendarConfig.mode = "nextcloud";
        root.connected = false;
        root.calendars = [];
        root.username = "";
        root.state = "starting";
        root.message = "Contacting your Nextcloud server…";

        var xhr = new XMLHttpRequest();
        root._activeRequest = xhr;
        xhr.timeout = 20000;
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            if (root._activeRequest === xhr)
                root._activeRequest = null;
            if (xhr.status !== 200) {
                root.setFailure(xhr.status === 0
                    ? "Could not reach the server. Check the address, network and TLS certificate."
                    : "Nextcloud Login Flow could not start (HTTP " + xhr.status + "). Check the server address and that this is a Nextcloud server.");
                return;
            }
            var data;
            try { data = JSON.parse(xhr.responseText); }
            catch (e) { root.setFailure("Nextcloud returned an invalid Login Flow response."); return; }
            var poll = data && data.poll ? data.poll : null;
            var login = String(data && data.login ? data.login : "");
            var endpoint = String(poll && poll.endpoint ? poll.endpoint : "");
            var token = String(poll && poll.token ? poll.token : "");
            if (!poll || !token || !endpoint || !login
                    || !root.sameOriginHttps(endpoint) || !root.sameOriginHttps(login)) {
                root.setFailure("The server returned an incomplete or unsafe Login Flow response. No credentials were accepted.");
                return;
            }
            root._pollEndpoint = endpoint;
            root._pollToken = token;
            root._loginUrl = login;
            root._pollSecondsLeft = 1200;
            root._pollNetworkErrors = 0;
            root._pollInFlight = false;
            root.state = "waiting-browser";
            root.message = "Browser opened. Sign in to Nextcloud and approve Ukishima; this window will continue automatically.";
            Quickshell.execDetached(["xdg-open", root._loginUrl]);
            pollTimer.start();
        };
        xhr.open("POST", server + "/index.php/login/v2", true);
        xhr.setRequestHeader("Accept", "application/json");
        xhr.send("");
    }

    function pollLoginFlow() {
        if (root.state !== "waiting-browser" || root._pollInFlight)
            return;
        if (root._pollSecondsLeft <= 0) {
            root.setFailure("Login timed out after 20 minutes. Press Connect with Nextcloud to try again.");
            return;
        }
        root._pollSecondsLeft -= 1;
        root._pollInFlight = true;

        var xhr = new XMLHttpRequest();
        root._activeRequest = xhr;
        xhr.timeout = 12000;
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            if (root._activeRequest === xhr)
                root._activeRequest = null;
            root._pollInFlight = false;

            if (root.state !== "waiting-browser")
                return;
            if (xhr.status === 404)
                return; // Normal until the user approves in the browser.
            if (xhr.status === 0) {
                root._pollNetworkErrors += 1;
                if (root._pollNetworkErrors >= 8)
                    root.setFailure("Lost contact with Nextcloud while waiting for browser approval. Check the network and retry.");
                return;
            }
            if (xhr.status !== 200) {
                root.setFailure("Nextcloud Login Flow polling failed (HTTP " + xhr.status + "). Please retry.");
                return;
            }

            var data;
            try { data = JSON.parse(xhr.responseText); }
            catch (e) { root.setFailure("Nextcloud returned invalid login credentials. Please retry."); return; }
            var returnedServer = normalizeServer(data && data.server ? data.server : "");
            var loginName = String(data && data.loginName ? data.loginName : "").trim();
            var appPassword = String(data && data.appPassword ? data.appPassword : "");
            if (!returnedServer || !root.sameOriginHttps(returnedServer)
                    || !loginName || !appPassword) {
                root.setFailure("Login completed, but the server returned incomplete or unexpected account details. No credential was stored.");
                return;
            }
            pollTimer.stop();
            root._pollToken = "";
            root._pollEndpoint = "";
            root._loginUrl = "";
            root._server = returnedServer;
            CalendarConfig.serverUrl = returnedServer;
            CalendarConfig.username = loginName;
            root.username = loginName;
            root.storeCredential(appPassword);
        };
        xhr.open("POST", root._pollEndpoint, true);
        xhr.setRequestHeader("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8");
        xhr.setRequestHeader("Accept", "application/json");
        xhr.send("token=" + encodeURIComponent(root._pollToken));
    }

    function keyringAttributes() {
        return ["application", root.keyringApplication,
                "server", root._server,
                "username", root.username];
    }

    function storeCredential(secret) {
        root.state = "saving-credential";
        root.message = "Login approved. Saving the dedicated app credential in the system keyring…";
        var args = ["secret-tool", "store", "--label=Ukishima Calendar"]
            .concat(root.keyringAttributes());
        var proc = secretStoreComponent.createObject(root, {
            command: args,
            secret: secret
        });
        if (!proc) {
            root.setFailure("Could not create the keyring process. Check that secret-tool (libsecret) is installed.");
            return;
        }
        proc.running = true;
    }

    function afterStore(exitCode, errorText) {
        if (exitCode !== 0) {
            root.setFailure(errorText.length > 0
                ? "Could not save the Nextcloud credential in the system keyring: " + errorText
                : "Could not save the Nextcloud credential. Check secret-tool and that a desktop keyring is unlocked.");
            return;
        }
        root.message = "Credential saved securely. Testing the CalDAV connection…";
        root.loadCredential();
    }

    function restoreConnection() {
        root._credentialPurpose = "test";
        var server = normalizeServer(CalendarConfig.serverUrl);
        if (!server || !String(CalendarConfig.username || "").trim()) {
            root.state = "disconnected";
            root.connected = false;
            root.message = "Not connected. Enter your Nextcloud server address to begin.";
            return;
        }
        root._server = server;
        root.username = String(CalendarConfig.username).trim();
        root.state = "checking-keyring";
        root.message = "Checking the saved Nextcloud credential…";
        root.loadCredential();
    }

    function loadCredential() {
        root._lookupOutput = "";
        root._processError = "";
        keyringLookup.command = ["secret-tool", "lookup"].concat(root.keyringAttributes());
        keyringLookup.running = true;
    }

    function lookupFinished(exitCode) {
        var secret = String(root._lookupOutput || "").trim();
        root._lookupOutput = "";
        if (exitCode !== 0 || !secret) {
            if (root._credentialPurpose === "delete") {
                root._credentialPurpose = "test";
                root._passwordInMemory = "";
                root.eventDeleting = false;
                root._pendingDelete = null;
                root.eventDeleteMessage = "Non riesco a recuperare la credenziale Nextcloud dal portachiavi. Ricollega il calendario.";
                root.eventDeleteFailed(root.eventDeleteMessage);
                return;
            }
            if (root._credentialPurpose === "create") {
                root._credentialPurpose = "test";
                root._passwordInMemory = "";
                root.eventSaving = false;
                root.eventSaveMessage = "Non riesco a recuperare la credenziale Nextcloud dal portachiavi. Ricollega il calendario.";
                root.eventCreateFailed(root.eventSaveMessage);
                return;
            }
            if (root._credentialPurpose === "events") {
                root._credentialPurpose = "test";
                root.eventLoading = false;
                root.eventMessage = "The Nextcloud credential is missing from the system keyring. Reconnect in Calendar settings.";
                root.eventLoadFailed(root.eventMessage, root._activeYear, root._activeMonth);
                root.connected = false;
                root.state = "disconnected";
                root.message = root.eventMessage;
                return;
            }
            root.connected = false;
            root.state = "disconnected";
            root.message = "No Login Flow credential found in the system keyring. Connect to Nextcloud to authorize this device.";
            return;
        }
        root._passwordInMemory = secret;
        if (root._credentialPurpose === "delete") {
            root._credentialPurpose = "test";
            root.performDeleteEvent();
            return;
        }
        if (root._credentialPurpose === "create") {
            root._credentialPurpose = "test";
            root.performCreateEvent();
            return;
        }
        if (root._credentialPurpose === "events") {
            root._credentialPurpose = "test";
            root.fetchNextCalendarEvents();
            return;
        }
        root._credentialPurpose = "test";
        root.testCalDAV();
    }

    function pad2(value) {
        return Number(value) < 10 ? "0" + Number(value) : String(Number(value));
    }

    function localDateKey(date) {
        return date.getFullYear() + "-" + pad2(date.getMonth() + 1) + "-" + pad2(date.getDate());
    }

    function shiftDateKey(key, delta) {
        var p = String(key || "").split("-");
        if (p.length !== 3)
            return key;
        var d = new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]));
        d.setDate(d.getDate() + delta);
        return root.localDateKey(d);
    }

    // CalDAV time-range uses UTC DATE-TIME values. These boundaries represent
    // local midnight at the beginning of the requested month and next month.
    function calDavTimestamp(date) {
        return date.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}Z$/, "Z");
    }

    function parseIcsDate(value) {
        var v = String(value || "").trim();
        var m = v.match(/^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})?(Z)?)?$/i);
        if (!m)
            return null;
        var y = Number(m[1]), mo = Number(m[2]), day = Number(m[3]);
        var hasTime = m[4] !== undefined;
        var hh = hasTime ? Number(m[4]) : 0;
        var mm = hasTime ? Number(m[5]) : 0;
        var ss = hasTime && m[6] ? Number(m[6]) : 0;
        if (m[7]) {
            var utc = new Date(Date.UTC(y, mo - 1, day, hh, mm, ss));
            return {
                date: root.localDateKey(utc),
                time: pad2(utc.getHours()) + ":" + pad2(utc.getMinutes()),
                allDay: false,
                raw: v
            };
        }
        return {
            date: y + "-" + pad2(mo) + "-" + pad2(day),
            time: hasTime ? pad2(hh) + ":" + pad2(mm) : "",
            allDay: !hasTime,
            raw: v
        };
    }

    function parseIcsProperty(line) {
        var colon = line.indexOf(":");
        if (colon < 1)
            return null;
        var lhs = line.slice(0, colon).split(";");
        var params = {};
        for (var i = 1; i < lhs.length; i++) {
            var at = lhs[i].indexOf("=");
            if (at > 0)
                params[lhs[i].slice(0, at).toUpperCase()] = lhs[i].slice(at + 1).replace(/^"|"$/g, "");
        }
        return { name: lhs[0].toUpperCase(), params: params, value: line.slice(colon + 1) };
    }

    function unescapeIcsText(value) {
        return String(value || "")
            .replace(/\\[nN]/g, "\n")
            .replace(/\\,/g, ",")
            .replace(/\\;/g, ";")
            .replace(/\\\\/g, "\\");
    }

    function eventFromIcsProperties(props, href, etag, calendarName, calendarWritable) {
        if (!props.DTSTART || (props.STATUS && String(props.STATUS.value).toUpperCase() === "CANCELLED"))
            return null;
        var start = root.parseIcsDate(props.DTSTART.value);
        if (!start)
            return null;
        var end = props.DTEND ? root.parseIcsDate(props.DTEND.value) : null;
        var endDate = "";
        var endTime = "";
        if (end) {
            if (start.allDay) {
                // RFC 5545 all-day DTEND is exclusive; Ukishima stores the last
                // visible day as inclusive endDate.
                var lastAllDay = root.shiftDateKey(end.date, -1);
                if (lastAllDay > start.date)
                    endDate = lastAllDay;
            } else {
                endTime = end.time;
                var lastTimed = end.date;
                if (end.time === "00:00" && end.date > start.date)
                    lastTimed = root.shiftDateKey(end.date, -1);
                if (lastTimed > start.date)
                    endDate = lastTimed;
            }
        }
        var uid = props.UID ? String(props.UID.value) : "";
        var recurrenceId = props["RECURRENCE-ID"] ? String(props["RECURRENCE-ID"].value) : start.raw;
        var summary = props.SUMMARY ? root.unescapeIcsText(props.SUMMARY.value) : "Untitled event";
        if (!summary.trim())
            summary = "Untitled event";
        return root.decorateIcsItem({
            id: String(href) + "|" + uid + "|" + recurrenceId,
            uid: uid,
            href: href,
            etag: etag,
            calendarName: calendarName,
            date: start.date,
            endDate: endDate,
            time: start.time,
            endTime: endTime,
            text: summary,
            recur: "",
            remote: true
        }, props, "VEVENT", calendarWritable);
    }

    // The REPORT asks the server to expand RRULE instances within the viewed
    // month. That keeps weekly/monthly/yearly recurrence rules on the server,
    // rather than approximating RFC 5545 recurrence expansion in this UI.
    function parseIcsEvents(icsText, href, etag, calendarName, calendarWritable) {
        var unfolded = String(icsText || "")
            .replace(/\r\n/g, "\n")
            .replace(/\r/g, "\n")
            .replace(/\n[ \t]/g, "");
        var lines = unfolded.split("\n");
        var output = [];
        var inEvent = false;
        var props = {};
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim();
            if (line === "BEGIN:VEVENT") {
                inEvent = true;
                props = {};
                continue;
            }
            if (line === "END:VEVENT") {
                if (inEvent) {
                    var event = root.eventFromIcsProperties(props, href, etag, calendarName, calendarWritable);
                    if (event)
                        output.push(event);
                }
                inEvent = false;
                props = {};
                continue;
            }
            if (!inEvent)
                continue;
            var property = root.parseIcsProperty(line);
            if (property)
                props[property.name] = property;
        }
        return output;
    }

    // VTODO represents Nextcloud Tasks. The web calendar can display these
    // alongside VEVENTs, so import them as dated calendar rows too.
    // Completed tasks are intentionally retained: Nextcloud may show them.
    // RFC 5545 TEXT lists use commas as separators, but an escaped comma (\\,)
    // belongs to the label itself. Keep both decoded labels and their source names.
    function splitIcsTextList(value) {
        var raw = String(value || "");
        var parts = [];
        var current = "";
        var escaped = false;
        for (var i = 0; i < raw.length; i++) {
            var ch = raw.charAt(i);
            if (escaped) {
                current += "\\" + ch;
                escaped = false;
            } else if (ch === "\\") {
                escaped = true;
            } else if (ch === ",") {
                var item = root.unescapeIcsText(current).trim();
                if (item.length > 0) parts.push(item);
                current = "";
            } else {
                current += ch;
            }
        }
        if (escaped) current += "\\";
        var last = root.unescapeIcsText(current).trim();
        if (last.length > 0) parts.push(last);
        return parts;
    }

    function storeIcsProperty(props, property) {
        if (property.name === "CATEGORIES" && props.CATEGORIES) {
            props.CATEGORIES.value += "," + property.value;
            return;
        }
        if (property.name === "FREEBUSY") {
            if (!Array.isArray(props.FREEBUSY)) props.FREEBUSY = [];
            props.FREEBUSY.push(property);
            return;
        }
        props[property.name] = property;
    }

    function decorateIcsItem(item, props, componentType, calendarWritable) {
        item.componentType = componentType;
        item.calendarWritable = calendarWritable === true;
        var startProperty = props.DTSTART || null;
        var recurrenceProperty = props["RECURRENCE-ID"] || null;
        item.startRaw = startProperty ? String(startProperty.value || "") : String(item.startRaw || "");
        item.startParams = startProperty && startProperty.params ? startProperty.params : ({});
        item.recurrenceId = recurrenceProperty ? String(recurrenceProperty.value || "")
            : (props.RRULE ? item.startRaw : "");
        item.recurrenceIdParams = recurrenceProperty && recurrenceProperty.params
            ? recurrenceProperty.params : ({});
        item.rrule = props.RRULE ? String(props.RRULE.value || "")
            : String(item.taskRrule || "");
        item.isRecurring = item.rrule.length > 0 || !!props.RDATE || item.recurrenceId.length > 0;
        item.categories = props.CATEGORIES ? root.splitIcsTextList(props.CATEGORIES.value) : [];
        item.description = props.DESCRIPTION ? root.unescapeIcsText(props.DESCRIPTION.value) : "";
        item.location = props.LOCATION ? root.unescapeIcsText(props.LOCATION.value) : "";
        item.status = props.STATUS ? String(props.STATUS.value).toUpperCase() : "";
        item.priority = props.PRIORITY ? String(props.PRIORITY.value) : "";
        item.classification = props.CLASS ? String(props.CLASS.value).toUpperCase() : "";
        item.transparency = props.TRANSP ? String(props.TRANSP.value).toUpperCase() : "";
        item.timezoneId = props.DTSTART && props.DTSTART.params
            ? String(props.DTSTART.params.TZID || "") : "";
        item.sequence = props.SEQUENCE ? String(props.SEQUENCE.value) : "";
        item.lastModified = props["LAST-MODIFIED"] ? String(props["LAST-MODIFIED"].value) : "";
        item.url = props.URL ? String(props.URL.value) : "";
        item.relatedTo = props["RELATED-TO"] ? String(props["RELATED-TO"].value) : "";
        return item;
    }

    function parseIcsDurationMinutes(value) {
        var v = String(value || "").toUpperCase();
        var m = v.match(/^P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/);
        if (!m) return 0;
        return Number(m[1] || 0) * 10080 + Number(m[2] || 0) * 1440
            + Number(m[3] || 0) * 60 + Number(m[4] || 0) + (Number(m[5] || 0) >= 30 ? 1 : 0);
    }

    function addIcsDuration(start, duration) {
        var minutes = root.parseIcsDurationMinutes(duration);
        var p = String(start.date).split("-");
        var t = String(start.time || "00:00").split(":");
        var d = new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]), Number(t[0]), Number(t[1]) + minutes);
        return {
            date: root.localDateKey(d),
            time: pad2(d.getHours()) + ":" + pad2(d.getMinutes()),
            allDay: false,
            raw: root.localDateKey(d) + "T" + pad2(d.getHours()) + pad2(d.getMinutes()) + "00"
        };
    }

    function parseIcsTodos(icsText, href, etag, calendarName, calendarWritable) {
        var unfolded = String(icsText || "")
            .replace(/\r\n/g, "\n")
            .replace(/\r/g, "\n")
            .replace(/\n[ \t]/g, "");
        var lines = unfolded.split("\n");
        var output = [];
        var inTodo = false;
        var props = {};

        for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim();
            if (line === "BEGIN:VTODO") {
                inTodo = true;
                props = {};
                continue;
            }
            if (line === "END:VTODO") {
                if (inTodo) {
                    var status = props.STATUS ? String(props.STATUS.value).toUpperCase() : "";
                    if (status !== "CANCELLED") {
                        // DTSTART is the scheduled date; if absent, use DUE.
                        var startProp = props.DTSTART || props.DUE;
                        var dueProp = props.DUE || null;
                        var start = startProp ? root.parseIcsDate(startProp.value) : null;
                        var due = dueProp ? root.parseIcsDate(dueProp.value) : null;
                        if (start) {
                            var endDate = "";
                            var endTime = "";
                            if (due) {
                                if (due.date > start.date)
                                    endDate = due.date;
                                else if (due.date === start.date && due.time && due.time > start.time)
                                    endTime = due.time;
                            }
                            var uid = props.UID ? String(props.UID.value) : "";
                            var recurrenceId = props["RECURRENCE-ID"]
                                ? String(props["RECURRENCE-ID"].value) : start.raw;
                            var summary = props.SUMMARY
                                ? root.unescapeIcsText(props.SUMMARY.value) : "Untitled task";
                            if (!summary.trim())
                                summary = "Untitled task";
                            output.push(root.decorateIcsItem({
                                id: String(href) + "|VTODO|" + uid + "|" + recurrenceId,
                                uid: uid,
                                href: href,
                                etag: etag,
                                calendarName: calendarName,
                                date: start.date,
                                endDate: endDate,
                                time: start.time,
                                endTime: endTime,
                                text: summary,
                                recur: "",
                                remote: true,
                                isTask: true,
                                taskStatus: status,
                                taskPercentComplete: props["PERCENT-COMPLETE"]
                                    ? String(props["PERCENT-COMPLETE"].value) : "",
                                taskDue: due ? due.raw : "",
                                taskRrule: props.RRULE ? String(props.RRULE.value) : ""
                            }, props, "VTODO", calendarWritable));
                        }
                    }
                }
                inTodo = false;
                props = {};
                continue;
            }
            if (!inTodo)
                continue;
            var property = root.parseIcsProperty(line);
            if (property)
                props[property.name] = property;
        }
        return output;
    }

    function parseIcsJournals(icsText, href, etag, calendarName, calendarWritable) {
        var unfolded = String(icsText || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n").replace(/\n[ \t]/g, "");
        var lines = unfolded.split("\n");
        var output = [];
        var active = false;
        var props = {};
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim();
            if (line === "BEGIN:VJOURNAL") { active = true; props = {}; continue; }
            if (line === "END:VJOURNAL") {
                if (active && !(props.STATUS && String(props.STATUS.value).toUpperCase() === "CANCELLED")) {
                    var start = props.DTSTART ? root.parseIcsDate(props.DTSTART.value) : null;
                    if (start) {
                        var uid = props.UID ? String(props.UID.value) : "";
                        var summary = props.SUMMARY ? root.unescapeIcsText(props.SUMMARY.value) : "Journal note";
                        output.push(root.decorateIcsItem({
                            id: String(href) + "|VJOURNAL|" + uid + "|" + start.raw,
                            uid: uid, href: href, etag: etag, calendarName: calendarName,
                            date: start.date, endDate: "", time: "", endTime: "",
                            text: summary.trim() || "Journal note", recur: "", remote: true,
                            isJournal: true
                        }, props, "VJOURNAL", calendarWritable));
                    }
                }
                active = false; props = {}; continue;
            }
            if (!active) continue;
            var property = root.parseIcsProperty(line);
            if (property) root.storeIcsProperty(props, property);
        }
        return output;
    }

    function parseIcsFreeBusy(icsText, href, etag, calendarName, calendarWritable) {
        var unfolded = String(icsText || "").replace(/\r\n/g, "\n").replace(/\r/g, "\n").replace(/\n[ \t]/g, "");
        var lines = unfolded.split("\n");
        var output = [];
        var active = false;
        var props = {};
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim();
            if (line === "BEGIN:VFREEBUSY") { active = true; props = {}; continue; }
            if (line === "END:VFREEBUSY") {
                if (active) {
                    var uid = props.UID ? String(props.UID.value) : "";
                    var summary = props.SUMMARY ? root.unescapeIcsText(props.SUMMARY.value) : "Busy time";
                    var freeBusyProperties = Array.isArray(props.FREEBUSY)
                        ? props.FREEBUSY : (props.FREEBUSY ? [props.FREEBUSY] : []);
                    var periodIndex = 0;
                    for (var fbIndex = 0; fbIndex < freeBusyProperties.length; fbIndex++) {
                        var fbProperty = freeBusyProperties[fbIndex];
                        var periods = root.splitIcsTextList(fbProperty.value);
                        for (var pIndex = 0; pIndex < periods.length; pIndex++) {
                            var period = periods[pIndex].split("/");
                            if (period.length !== 2) continue;
                            var start = root.parseIcsDate(period[0]);
                            var end = /^P/i.test(period[1]) && start
                                ? root.addIcsDuration(start, period[1]) : root.parseIcsDate(period[1]);
                            if (!start || !end) continue;
                            var fbType = fbProperty.params
                                ? String(fbProperty.params.FBTYPE || "BUSY").toUpperCase() : "BUSY";
                            output.push(root.decorateIcsItem({
                                id: String(href) + "|VFREEBUSY|" + uid + "|" + start.raw + "|" + periodIndex,
                                uid: uid, href: href, etag: etag, calendarName: calendarName,
                                date: start.date, endDate: end.date > start.date ? end.date : "",
                                time: start.time, endTime: end.time,
                                text: summary.trim() || "Busy time", recur: "", remote: true,
                                isFreeBusy: true, freeBusyType: fbType
                            }, props, "VFREEBUSY", calendarWritable));
                            periodIndex += 1;
                        }
                    }
                }
                active = false; props = {}; continue;
            }
            if (!active) continue;
            var property = root.parseIcsProperty(line);
            if (property) root.storeIcsProperty(props, property);
        }
        return output;
    }

    function eventIntersectsActiveMonth(item) {
        if (!item || !item.date)
            return false;
        var monthStart = root._activeYear + "-" + pad2(root._activeMonth + 1) + "-01";
        var monthAfter = root.localDateKey(new Date(root._activeYear, root._activeMonth + 1, 1));
        var itemEnd = item.endDate && item.endDate.length > 0 ? item.endDate : item.date;
        return item.date < monthAfter && itemEnd >= monthStart;
    }

    function refreshEvents(year, month) {
        if (root.eventLoading || root.eventSaving || root.eventDeleting)
            return;
        if (!root.connected || root.calendars.length === 0) {
            root.eventMessage = "Connect to Nextcloud and discover at least one calendar before loading events.";
            root.eventLoadFailed(root.eventMessage, Number(year), Number(month));
            return;
        }
        var y = Number(year), m = Number(month);
        if (!isFinite(y) || !isFinite(m) || m < 0 || m > 11) {
            root.eventMessage = "Invalid calendar month requested.";
            root.eventLoadFailed(root.eventMessage, y, m);
            return;
        }
        root._server = root.normalizeServer(CalendarConfig.serverUrl);
        root.username = String(CalendarConfig.username || "").trim();
        if (!root._server || !root.username) {
            root.eventMessage = "Nextcloud account settings are incomplete. Reconnect in Calendar settings.";
            root.eventLoadFailed(root.eventMessage, y, m);
            return;
        }
        root._activeYear = y;
        root._activeMonth = m;
        root._calendarFetchIndex = 0;
        root._calendarFetchSuccesses = 0;
        root._eventResults = [];
        root._calendarFetchErrors = "";
        root.eventLoading = true;
        root.eventMessage = "Loading Nextcloud events…";
        root._credentialPurpose = "events";
        root.loadCredential();
    }

    function fetchNextCalendarEvents() {
        if (root._calendarFetchIndex >= root.calendars.length) {
            root.eventLoading = false;
            root.eventCount = root._eventResults.length;
            if (root._calendarFetchSuccesses === 0) {
                root.eventMessage = root._calendarFetchErrors || "No calendar data could be read from Nextcloud.";
                root.eventLoadFailed(root.eventMessage, root._activeYear, root._activeMonth);
            } else {
                var monthLabel = pad2(root._activeMonth + 1) + "/" + root._activeYear;
                root.eventMessage = "Loaded " + root.eventCount + " event(s) and task(s) from "
                    + root._calendarFetchSuccesses + " calendar(s) for " + monthLabel + "."
                    + (root._calendarFetchErrors ? " Some calendar data could not be read: " + root._calendarFetchErrors : "");
                root.eventsLoaded(root._eventResults.slice(0), root._activeYear, root._activeMonth, root.eventMessage);
            }
            root._passwordInMemory = "";
            return;
        }

        var calendar = root.calendars[root._calendarFetchIndex++];
        var start = new Date(root._activeYear, root._activeMonth, 1, 0, 0, 0, 0);
        var end = new Date(root._activeYear, root._activeMonth + 1, 1, 0, 0, 0, 0);
        var startStamp = root.calDavTimestamp(start);
        var endStamp = root.calDavTimestamp(end);
        var body = '<?xml version="1.0" encoding="UTF-8"?>'
            + '<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
            + '<d:prop><d:getetag/><c:calendar-data><c:expand start="' + startStamp + '" end="' + endStamp + '"/></c:calendar-data></d:prop>'
            + '<c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">'
            + '<c:time-range start="' + startStamp + '" end="' + endStamp + '"/>'
            + '</c:comp-filter></c:comp-filter></c:filter></c:calendar-query>';

        root.sendReport(calendar.href, body, function(xhr) {
            var eventsSucceeded = true;
            if (xhr.status !== 207 || xhr.error) {
                eventsSucceeded = false;
                var failure = xhr.error || ("HTTP " + xhr.status);
                root._calendarFetchErrors += (root._calendarFetchErrors ? "; " : "")
                    + calendar.name + " VEVENT (" + failure + ")";
            } else {
                var responses = Array.isArray(xhr.responses) ? xhr.responses : [];
                var dataObjects = 0;
                for (var i = 0; i < responses.length; i++) {
                    var response = responses[i];
                    var eventHref = root.resolveDavHref(String(response.href || ""));
                    var ics = String(response.calendarData || "");
                    if (!eventHref || !ics)
                        continue;
                    dataObjects += 1;
                    var parsed = root.parseIcsEvents(ics, eventHref, String(response.etag || ""), calendar.name, calendar.writable);
                    for (var j = 0; j < parsed.length; j++)
                        root._eventResults.push(parsed[j]);
                }
                if (responses.length > 0 && dataObjects === 0) {
                    eventsSucceeded = false;
                    root._calendarFetchErrors += (root._calendarFetchErrors ? "; " : "")
                        + calendar.name + " VEVENT (server did not return calendar-data)";
                }
            }
            root.fetchNextCalendarTodos(calendar, eventsSucceeded);
        });
    }

    function fetchNextCalendarTodos(calendar, eventsSucceeded) {
        // Query VTODO over the visible month and ask CalDAV to expand recurring
        // tasks into their individual instances. RFC 4791 defines time-range
        // matching for VTODO and the CALDAV:expand response transformation.
        var taskStart = new Date(root._activeYear, root._activeMonth, 1, 0, 0, 0, 0);
        var taskEnd = new Date(root._activeYear, root._activeMonth + 1, 1, 0, 0, 0, 0);
        var taskStartStamp = root.calDavTimestamp(taskStart);
        var taskEndStamp = root.calDavTimestamp(taskEnd);
        var body = '<?xml version="1.0" encoding="UTF-8"?>'
            + '<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
            + '<d:prop><d:getetag/><c:calendar-data/></d:prop>'
            + '<c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VTODO">'
            + '<c:time-range start="' + taskStartStamp + '" end="' + taskEndStamp + '"/>'
            + '</c:comp-filter></c:comp-filter></c:filter></c:calendar-query>';

        root.sendReport(calendar.href, body, function(xhr) {
            var todosSucceeded = true;
            if (xhr.status !== 207 || xhr.error) {
                todosSucceeded = false;
                var failure = xhr.error || ("HTTP " + xhr.status);
                root._calendarFetchErrors += (root._calendarFetchErrors ? "; " : "")
                    + calendar.name + " VTODO (" + failure + ")";
            } else {
                var responses = Array.isArray(xhr.responses) ? xhr.responses : [];
                var dataObjects = 0;
                for (var i = 0; i < responses.length; i++) {
                    var response = responses[i];
                    var todoHref = root.resolveDavHref(String(response.href || ""));
                    var ics = String(response.calendarData || "");
                    if (!todoHref || !ics)
                        continue;
                    dataObjects += 1;
                    var parsed = root.parseIcsTodos(ics, todoHref, String(response.etag || ""), calendar.name, calendar.writable);
                    for (var j = 0; j < parsed.length; j++) {
                        if (root.eventIntersectsActiveMonth(parsed[j]))
                            root._eventResults.push(parsed[j]);
                    }
                }
                if (responses.length > 0 && dataObjects === 0) {
                    todosSucceeded = false;
                    root._calendarFetchErrors += (root._calendarFetchErrors ? "; " : "")
                        + calendar.name + " VTODO (server did not return calendar-data)";
                }
            }
            root.fetchNextCalendarJournals(calendar, eventsSucceeded || todosSucceeded);
        });
    }

    function fetchNextCalendarJournals(calendar, priorSucceeded) {
        var start = new Date(root._activeYear, root._activeMonth, 1, 0, 0, 0, 0);
        var end = new Date(root._activeYear, root._activeMonth + 1, 1, 0, 0, 0, 0);
        var startStamp = root.calDavTimestamp(start);
        var endStamp = root.calDavTimestamp(end);
        var body = '<?xml version="1.0" encoding="UTF-8"?>'
            + '<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
            + '<d:prop><d:getetag/><c:calendar-data><c:expand start="' + startStamp + '" end="' + endStamp + '"/></c:calendar-data></d:prop>'
            + '<c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VJOURNAL">'
            + '<c:time-range start="' + startStamp + '" end="' + endStamp + '"/>'
            + '</c:comp-filter></c:comp-filter></c:filter></c:calendar-query>';
        root.sendReport(calendar.href, body, function(xhr) {
            var succeeded = priorSucceeded;
            if (xhr.status === 207 && !xhr.error) {
                succeeded = true;
                var responses = Array.isArray(xhr.responses) ? xhr.responses : [];
                for (var i = 0; i < responses.length; i++) {
                    var response = responses[i];
                    var itemHref = root.resolveDavHref(String(response.href || ""));
                    var ics = String(response.calendarData || "");
                    if (!itemHref || !ics) continue;
                    var parsed = root.parseIcsJournals(ics, itemHref, String(response.etag || ""), calendar.name, calendar.writable);
                    for (var j = 0; j < parsed.length; j++)
                        root._eventResults.push(parsed[j]);
                }
            } else if (xhr.status !== 400 && xhr.status !== 403 && xhr.status !== 501) {
                root._calendarFetchErrors += (root._calendarFetchErrors ? "; " : "")
                    + calendar.name + " VJOURNAL (" + (xhr.error || ("HTTP " + xhr.status)) + ")";
            }
            root.fetchNextCalendarFreeBusy(calendar, succeeded);
        });
    }

    function fetchNextCalendarFreeBusy(calendar, priorSucceeded) {
        var start = new Date(root._activeYear, root._activeMonth, 1, 0, 0, 0, 0);
        var end = new Date(root._activeYear, root._activeMonth + 1, 1, 0, 0, 0, 0);
        var startStamp = root.calDavTimestamp(start);
        var endStamp = root.calDavTimestamp(end);
        var body = '<?xml version="1.0" encoding="UTF-8"?>'
            + '<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
            + '<d:prop><d:getetag/><c:calendar-data/></d:prop>'
            + '<c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VFREEBUSY">'
            + '<c:time-range start="' + startStamp + '" end="' + endStamp + '"/>'
            + '</c:comp-filter></c:comp-filter></c:filter></c:calendar-query>';
        root.sendReport(calendar.href, body, function(xhr) {
            var succeeded = priorSucceeded;
            if (xhr.status === 207 && !xhr.error) {
                succeeded = true;
                var responses = Array.isArray(xhr.responses) ? xhr.responses : [];
                for (var i = 0; i < responses.length; i++) {
                    var response = responses[i];
                    var itemHref = root.resolveDavHref(String(response.href || ""));
                    var ics = String(response.calendarData || "");
                    if (!itemHref || !ics) continue;
                    var parsed = root.parseIcsFreeBusy(ics, itemHref, String(response.etag || ""), calendar.name, calendar.writable);
                    for (var j = 0; j < parsed.length; j++)
                        root._eventResults.push(parsed[j]);
                }
            } else if (xhr.status !== 400 && xhr.status !== 403 && xhr.status !== 501) {
                root._calendarFetchErrors += (root._calendarFetchErrors ? "; " : "")
                    + calendar.name + " VFREEBUSY (" + (xhr.error || ("HTTP " + xhr.status)) + ")";
            }
            if (succeeded)
                root._calendarFetchSuccesses += 1;
            root.fetchNextCalendarEvents();
        });
    }

    function findPersonalCalendar() {
        for (var i = 0; i < root.calendars.length; i++) {
            var calendar = root.calendars[i];
            if (String(calendar.name || "").trim().toLowerCase() === "personale"
                    && root.sameOriginHttps(calendar.href))
                return calendar;
        }
        return null;
    }

    function failCreate(message) {
        root.eventSaving = false;
        root.eventSaveMessage = String(message || "Salvataggio dell'impegno non riuscito.");
        root.eventCreateFailed(root.eventSaveMessage);
    }

    function createEvent(eventData) {
        if (root.eventSaving || root.eventDeleting || root.eventLoading) {
            root.eventSaveMessage = "È già in corso un salvataggio su Nextcloud.";
            root.eventCreateFailed(root.eventSaveMessage);
            return false;
        }
        if (!root.connected || root.calendars.length === 0) {
            root.failCreate("Collega Nextcloud prima di creare un impegno remoto.");
            return false;
        }
        if (root.eventLoading) {
            root.failCreate("Il calendario sta ancora caricando. Riprova tra qualche istante.");
            return false;
        }
        root._server = root.normalizeServer(CalendarConfig.serverUrl);
        root.username = String(CalendarConfig.username || "").trim();
        if (!root._server || !root.username) {
            root.failCreate("Le impostazioni dell'account Nextcloud sono incomplete. Ricollega il calendario.");
            return false;
        }
        var target = root.findPersonalCalendar();
        if (!target) {
            root.failCreate("Non trovo la raccolta Personale. Non ho salvato l'impegno in un altro calendario.");
            return false;
        }
        var data = eventData || {};
        var dateText = String(data.date || "");
        var title = String(data.title || "").trim();
        if (!/^\d{4}-\d{2}-\d{2}$/.test(dateText) || !title) {
            root.failCreate("Inserisci un titolo e seleziona una data valida.");
            return false;
        }
        var signature = [dateText, String(data.endDate || ""), String(data.time || ""),
            String(data.endTime || ""), title, String(data.recur || ""), String(data.allDay === true)].join("|");
        var stableUid = root._pendingCreate && root._pendingCreate.signature === signature
            ? root._pendingCreate.uid
            : ("ukishima-" + new Date().toISOString().replace(/[^0-9]/g, "")
                + "-" + (++root._createCounter) + "@ukishima");
        root._pendingCreate = {
            signature: signature,
            uid: stableUid,
            calendarUrl: target.href,
            date: dateText,
            endDate: String(data.endDate || ""),
            time: String(data.time || ""),
            endTime: String(data.endTime || ""),
            title: title,
            recur: String(data.recur || ""),
            allDay: data.allDay === true,
            categories: Array.isArray(data.categories) ? data.categories : []
        };
        root.eventSaving = true;
        root.eventSaveMessage = "Salvataggio su Nextcloud · Personale…";
        root._credentialPurpose = "create";
        root.loadCredential();
        return true;
    }

    function performCreateEvent() {
        if (!root._pendingCreate || !root._passwordInMemory) {
            root._passwordInMemory = "";
            root.failCreate("Non è disponibile una richiesta completa per il salvataggio.");
            return;
        }
        var payload = JSON.stringify({
            calendarUrl: root._pendingCreate.calendarUrl,
            serverOrigin: root.originOf(root._server),
            username: root.username,
            password: root._passwordInMemory,
            event: {
                uid: root._pendingCreate.uid,
                date: root._pendingCreate.date,
                endDate: root._pendingCreate.endDate,
                time: root._pendingCreate.time,
                endTime: root._pendingCreate.endTime,
                title: root._pendingCreate.title,
                recur: root._pendingCreate.recur,
                allDay: root._pendingCreate.allDay,
                categories: root._pendingCreate.categories
            }
        });
        var proc = caldavPutProcessComponent.createObject(root, {
            requestPayload: payload,
            completion: function(result) {
                root._passwordInMemory = "";
                root.eventSaving = false;
                if (result && (result.status === 200 || result.status === 201 || result.status === 204)) {
                    var message = "Impegno salvato su Nextcloud · Personale.";
                    var uid = String(result.uid || "");
                    root.eventSaveMessage = message;
                    root._pendingCreate = null;
                    root.eventCreated(message, uid);
                } else {
                    var error = result && result.error
                        ? String(result.error)
                        : "Nextcloud non ha confermato il salvataggio dell'impegno.";
                    root.eventSaveMessage = error;
                    root.eventCreateFailed(error);
                }
            }
        });
        if (!proc) {
            root._passwordInMemory = "";
            root.failCreate("Non riesco ad avviare il trasporto CalDAV PUT.");
            return;
        }
        proc.running = true;
    }

    function failDelete(message) {
        root._passwordInMemory = "";
        root.eventDeleting = false;
        root._pendingDelete = null;
        root.eventDeleteMessage = String(message || "Cancellazione dell'impegno non riuscita.");
        root.eventDeleteFailed(root.eventDeleteMessage);
    }

    function deleteEvent(eventData) {
        if (root.eventDeleting || root.eventSaving) {
            root.failDelete("È già in corso un'operazione su Nextcloud.");
            return false;
        }
        if (!root.connected || root.eventLoading) {
            root.failDelete("Collega Nextcloud e attendi il completamento dell'aggiornamento prima di cancellare.");
            return false;
        }
        var item = eventData || {};
        if (item.calendarWritable !== true) {
            root.failDelete("Questa raccolta è di sola lettura oppure non espone i permessi di scrittura.");
            return false;
        }
        var componentType = String(item.componentType || "VEVENT").toUpperCase();
        if (["VEVENT", "VTODO", "VJOURNAL"].indexOf(componentType) < 0) {
            root.failDelete("Questo tipo di elemento non può essere cancellato da questa schermata.");
            return false;
        }
        var href = String(item.href || "");
        var etag = String(item.etag || "");
        var uid = String(item.uid || "");
        if (!href || !etag || !uid || !root.sameOriginHttps(href)) {
            root.failDelete("Mancano i dati di sicurezza della risorsa (URL, ETag o UID). Aggiorna il calendario e riprova.");
            return false;
        }
        root._server = root.normalizeServer(CalendarConfig.serverUrl);
        root.username = String(CalendarConfig.username || "").trim();
        if (!root._server || !root.username) {
            root.failDelete("Le impostazioni dell'account Nextcloud sono incomplete. Ricollega il calendario.");
            return false;
        }
        root._pendingDelete = {
            url: href,
            etag: etag,
            uid: uid,
            componentType: componentType,
            recurrenceId: String(item.recurrenceId || ""),
            startRaw: String(item.startRaw || ""),
            recurrenceIdParams: item.recurrenceIdParams && typeof item.recurrenceIdParams === "object"
                ? item.recurrenceIdParams : ({})
        };
        root.eventDeleting = true;
        root.eventDeleteMessage = "Controllo la versione dell'elemento su Nextcloud…";
        root._credentialPurpose = "delete";
        root.loadCredential();
        return true;
    }

    function performDeleteEvent() {
        if (!root._pendingDelete || !root._passwordInMemory) {
            root.failDelete("Non è disponibile una richiesta completa per la cancellazione.");
            return;
        }
        var payload = JSON.stringify({
            url: root._pendingDelete.url,
            serverOrigin: root.originOf(root._server),
            username: root.username,
            password: root._passwordInMemory,
            etag: root._pendingDelete.etag,
            uid: root._pendingDelete.uid,
            componentType: root._pendingDelete.componentType,
            recurrenceId: root._pendingDelete.recurrenceId,
            startRaw: root._pendingDelete.startRaw,
            recurrenceIdParams: root._pendingDelete.recurrenceIdParams
        });
        var proc = caldavDeleteProcessComponent.createObject(root, {
            requestPayload: payload,
            completion: function(result) {
                root._passwordInMemory = "";
                root.eventDeleting = false;
                if (result && [200, 201, 202, 204].indexOf(result.status) >= 0) {
                    var message = String(result.message || "Elemento eliminato da Nextcloud.");
                    var href = root._pendingDelete ? root._pendingDelete.url : "";
                    var uid = root._pendingDelete ? root._pendingDelete.uid : "";
                    root.eventDeleteMessage = message;
                    root._pendingDelete = null;
                    root.eventDeleted(message, href, uid);
                } else {
                    var error = result && result.error
                        ? String(result.error)
                        : "Nextcloud non ha confermato la cancellazione.";
                    root._pendingDelete = null;
                    root.eventDeleteMessage = error;
                    root.eventDeleteFailed(error);
                }
            }
        });
        if (!proc) {
            root.failDelete("Non riesco ad avviare il trasporto CalDAV DELETE.");
            return;
        }
        proc.running = true;
    }

    function authHeader() {
        return "Basic " + Qt.btoa(root.username + ":" + root._passwordInMemory);
    }

    function sendDav(url, body, depth, onDone) {
        if (!root.sameOriginHttps(url)) {
            root.setFailure("Nextcloud returned a DAV address on a different server. The credential was not sent there.");
            return;
        }
        var xhr = new XMLHttpRequest();
        root._activeRequest = xhr;
        xhr.timeout = 20000;
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            if (root._activeRequest === xhr)
                root._activeRequest = null;
            onDone(xhr);
        };
        xhr.open("PROPFIND", url, true);
        xhr.setRequestHeader("Authorization", root.authHeader());
        xhr.setRequestHeader("Depth", String(depth));
        xhr.setRequestHeader("Content-Type", "application/xml; charset=utf-8");
        // Match the headers used by the successful standalone CalDAV diagnostic.
        // Some reverse proxies/CDN rules reject Qt's default XMLHttpRequest headers.
        xhr.setRequestHeader("User-Agent", "Ukishima-Calendar-Diagnostic/1.1");
        xhr.setRequestHeader("Accept", "application/xml, text/xml, */*");
        xhr.setRequestHeader("X-NC-CalDAV-Webcal-Caching", "On");
        xhr.send(body);
    }

    function sendReport(url, body, onDone) {
        if (!root.sameOriginHttps(url)) {
            root.eventLoading = false;
            root._passwordInMemory = "";
            root.eventMessage = "Nextcloud returned a calendar URL on a different server. Credentials were not sent there.";
            root.eventLoadFailed(root.eventMessage, root._activeYear, root._activeMonth);
            return;
        }

        // Qt's QML XMLHttpRequest rejects the CalDAV REPORT verb before sending it.
        // Use the bundled one-shot Python transport; credentials are passed on stdin,
        // never as process arguments or written to disk.
        var payload = JSON.stringify({
            url: url,
            username: root.username,
            password: root._passwordInMemory,
            body: body,
            depth: 1
        });
        var proc = caldavReportProcessComponent.createObject(root, {
            requestPayload: payload,
            completion: onDone
        });
        if (!proc) {
            onDone({ status: 0, responses: [], error: "Could not create the CalDAV REPORT process." });
            return;
        }
        proc.running = true;
    }

    function resolveDavHref(href) {
        var value = String(href || "").trim();
        if (!value)
            return "";
        if (/^https:\/\//i.test(value))
            return root.sameOriginHttps(value) ? value : "";
        if (value.indexOf("//") === 0)
            return "";
        if (value.charAt(0) === "/")
            return root.originOf(root._server) + value;
        return root._server + "/" + value.replace(/^\.\//, "");
    }

    // Qt QML exposes only a reduced XML DOM. Walk the
    // supported Node firstChild/nextSibling tree and match namespace-local names.
    function xmlLocalName(node) {
        if (!node)
            return "";
        var name = String(node.nodeName || node.tagName || "");
        var colon = name.lastIndexOf(":");
        return colon >= 0 ? name.slice(colon + 1) : name;
    }

    function findXmlNode(node, wantedName) {
        if (!node)
            return null;
        if (node.nodeType === 1 && root.xmlLocalName(node) === wantedName)
            return node;
        for (var child = node.firstChild; child; child = child.nextSibling) {
            var found = root.findXmlNode(child, wantedName);
            if (found)
                return found;
        }
        return null;
    }

    function collectXmlNodes(node, wantedName, output) {
        if (!node)
            return;
        if (node.nodeType === 1 && root.xmlLocalName(node) === wantedName)
            output.push(node);
        for (var child = node.firstChild; child; child = child.nextSibling)
            root.collectXmlNodes(child, wantedName, output);
    }

    function xmlNodeText(node) {
        if (!node)
            return "";
        if (node.nodeType === 3 || node.nodeType === 4) {
            var value = node.nodeValue;
            if (value === undefined || value === null)
                value = node.data;
            return value === undefined || value === null ? "" : String(value);
        }
        var result = "";
        for (var child = node.firstChild; child; child = child.nextSibling)
            result += root.xmlNodeText(child);
        return result.trim();
    }

    function firstHrefInside(xml, namespaceUri, localName) {
        if (!xml || !xml.documentElement)
            return "";
        var propertyNode = root.findXmlNode(xml.documentElement, localName);
        if (!propertyNode)
            return "";
        return root.xmlNodeText(root.findXmlNode(propertyNode, "href"));
    }

    function testCalDAV() {
        root.connected = false;
        root.calendars = [];
        root.state = "testing-caldav";
        root.message = "Testing authenticated access to Nextcloud CalDAV…";
        var body = '<?xml version="1.0" encoding="UTF-8"?>'
            + '<d:propfind xmlns:d="DAV:"><d:prop><d:current-user-principal/></d:prop></d:propfind>';
        root.sendDav(root._server + "/remote.php/dav/", body, 0, function(xhr) {
            if (xhr.status !== 207) {
                var detail = xhr.status === 401 ? "The server rejected the app credential (HTTP 401). Reconnect through the browser."
                    : xhr.status === 404 ? "The WebDAV endpoint was not found (HTTP 404). Check the server root address and Nextcloud installation path."
                    : xhr.status === 0 ? "Could not reach CalDAV. Check your network and server TLS certificate."
                    : "CalDAV authentication test failed (HTTP " + xhr.status + ").";
                root.setFailure(detail);
                return;
            }
            var principal = root.firstHrefInside(xhr.responseXML, "DAV:", "current-user-principal");
            var principalUrl = root.resolveDavHref(principal);
            if (!principalUrl) {
                root.setFailure("CalDAV answered, but did not provide a valid current-user-principal address.");
                return;
            }
            root.discoverCalendarHome(principalUrl);
        });
    }

    function discoverCalendarHome(principalUrl) {
        root.state = "discovering-calendars";
        root.message = "CalDAV authenticated. Discovering your calendar collections…";
        var body = '<?xml version="1.0" encoding="UTF-8"?>'
            + '<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
            + '<d:prop><c:calendar-home-set/></d:prop></d:propfind>';
        root.sendDav(principalUrl, body, 0, function(xhr) {
            if (xhr.status !== 207) {
                root.setFailure("Could not discover the CalDAV calendar home (HTTP " + xhr.status + ").");
                return;
            }
            var href = root.firstHrefInside(xhr.responseXML, root.caldavNamespace, "calendar-home-set");
            var homeUrl = root.resolveDavHref(href);
            if (!homeUrl) {
                root.setFailure("Nextcloud did not return a valid calendar-home-set address.");
                return;
            }
            root.listCalendars(homeUrl);
        });
    }

    function calendarWriteAccess(response) {
        var privilegeSet = root.findXmlNode(response, "current-user-privilege-set");
        if (!privilegeSet)
            return { known: false, writable: false };

        var writableNames = ["all", "write", "write-content"];
        for (var i = 0; i < writableNames.length; i++) {
            var matches = [];
            root.collectXmlNodes(privilegeSet, writableNames[i], matches);
            if (matches.length > 0)
                return { known: true, writable: true };
        }

        return { known: true, writable: false };
    }

    function listCalendars(homeUrl) {
        var body = '<?xml version="1.0" encoding="UTF-8"?>'
            + '<d:propfind xmlns:d="DAV:"><d:prop><d:displayname/><d:resourcetype/><d:current-user-privilege-set/></d:prop></d:propfind>';
        root.sendDav(homeUrl, body, 1, function(xhr) {
            if (xhr.status !== 207) {
                root.setFailure("CalDAV authentication succeeded, but listing calendars failed (HTTP " + xhr.status + ").");
                return;
            }
            var xml = xhr.responseXML;
            if (!xml || !xml.documentElement) {
                root.setFailure("CalDAV responded, but its XML calendar list is not valid XML (HTTP 207).");
                return;
            }
            var responses = [];
            root.collectXmlNodes(xml.documentElement, "response", responses);
            var found = [];
            for (var i = 0; i < responses.length; i++) {
                var response = responses[i];
                var resourceType = root.findXmlNode(response, "resourcetype");
                if (!resourceType || !root.findXmlNode(resourceType, "calendar"))
                    continue;
                var href = root.xmlNodeText(root.findXmlNode(response, "href"));
                var url = root.resolveDavHref(href);
                if (!url)
                    continue;
                var name = root.xmlNodeText(root.findXmlNode(response, "displayname"));
                if (!name)
                    name = href.split("/").filter(function(part) { return part.length > 0; }).pop() || "Calendar";
                var access = root.calendarWriteAccess(response);
                found.push({ name: name, href: url,
                    writable: access.writable, permissionsKnown: access.known });
            }
            root.calendars = found;
            var personalHref = "";
            var selectedStillExists = false;
            for (var c = 0; c < found.length; c++) {
                if (String(found[c].name || "").trim().toLowerCase() === "personale")
                    personalHref = found[c].href;
                if (found[c].href === CalendarConfig.selectedCalendar)
                    selectedStillExists = true;
            }
            // Prefer the user's confirmed "Personale" collection, even if an old
            // setting still points to the contacts' birthdays calendar.
            if (personalHref)
                CalendarConfig.selectedCalendar = personalHref;
            else if (found.length > 0 && !selectedStillExists)
                CalendarConfig.selectedCalendar = found[0].href;
            root.connected = true;
            root.state = "connected";
            root.message = found.length > 0
                ? "Connected to Nextcloud via CalDAV. " + found.length + " calendar(s) discovered."
                : "Connected to CalDAV, but no calendar collections were found. Check that Nextcloud Calendar is enabled.";
            // Do not retain the app password in QML after the connection check.
            root._passwordInMemory = "";
        });
    }

    function disconnectAndForget() {
        pollTimer.stop();
        if (root._activeRequest) {
            try { root._activeRequest.abort(); } catch (e) {}
            root._activeRequest = null;
        }
        var server = normalizeServer(CalendarConfig.serverUrl);
        var user = String(CalendarConfig.username || "").trim();
        if (!server || !user) {
            root.connected = false;
            root.state = "disconnected";
            root.message = "No saved Nextcloud account.";
            return;
        }
        var args = ["secret-tool", "clear", "application", root.keyringApplication,
                    "server", server, "username", user];
        keyringClear.command = args;
        keyringClear.running = true;
    }


    Component {
        id: caldavReportProcessComponent

        Process {
            id: reportProc
            property string requestPayload: ""
            property string stdoutText: ""
            property string stderrText: ""
            property var completion: null

            command: ["python3", Quickshell.env("HOME")
                + "/.local/share/quickshell/ukishima/scripts/caldav_report_transport.py"]
            stdinEnabled: true

            stdout: StdioCollector {
                onStreamFinished: reportProc.stdoutText = this.text
            }
            stderr: StdioCollector {
                onStreamFinished: reportProc.stderrText = this.text
            }

            onStarted: {
                reportProc.write(reportProc.requestPayload);
                reportProc.requestPayload = "";
                reportProc.stdinEnabled = false;
            }

            onExited: (exitCode, exitStatus) => {
                var result = null;
                try {
                    result = JSON.parse(String(reportProc.stdoutText || "").trim());
                } catch (e) {
                    result = {
                        status: 0,
                        responses: [],
                        error: "CalDAV transport returned invalid JSON. "
                            + String(reportProc.stderrText || "").trim()
                    };
                }
                if (!result || typeof result.status !== "number") {
                    result = {
                        status: 0,
                        responses: [],
                        error: "CalDAV transport returned an incomplete response."
                    };
                }
                if (exitCode !== 0 && result.status === 0 && !result.error)
                    result.error = "CalDAV transport process failed (exit " + exitCode + ").";
                var done = reportProc.completion;
                reportProc.completion = null;
                if (done)
                    done(result);
                reportProc.destroy();
            }
        }
    }

    Component {
        id: caldavPutProcessComponent

        Process {
            id: putProc
            property string requestPayload: ""
            property string stdoutText: ""
            property string stderrText: ""
            property var completion: null

            command: ["python3", Quickshell.env("HOME")
                + "/.local/share/quickshell/ukishima/scripts/caldav_put_transport.py"]
            stdinEnabled: true

            stdout: StdioCollector {
                onStreamFinished: putProc.stdoutText = this.text
            }
            stderr: StdioCollector {
                onStreamFinished: putProc.stderrText = this.text
            }

            onStarted: {
                putProc.write(putProc.requestPayload);
                putProc.requestPayload = "";
                putProc.stdinEnabled = false;
            }

            onExited: (exitCode, exitStatus) => {
                var result = null;
                try {
                    result = JSON.parse(String(putProc.stdoutText || "").trim());
                } catch (e) {
                    result = { status: 0, uid: "", etag: "", error: "Il trasporto CalDAV PUT ha restituito una risposta non valida." };
                }
                if (!result || typeof result.status !== "number")
                    result = { status: 0, uid: "", etag: "", error: "Il trasporto CalDAV PUT ha restituito una risposta incompleta." };
                if (exitCode !== 0 && result.status === 0 && !result.error)
                    result.error = "Il processo CalDAV PUT è terminato con codice " + exitCode + ".";
                var done = putProc.completion;
                putProc.completion = null;
                if (done)
                    done(result);
                putProc.destroy();
            }
        }
    }

    Component {
        id: caldavDeleteProcessComponent

        Process {
            id: deleteProc
            property string requestPayload: ""
            property string stdoutText: ""
            property string stderrText: ""
            property var completion: null

            command: ["python3", Quickshell.env("HOME")
                + "/.local/share/quickshell/ukishima/scripts/caldav_delete_transport.py"]
            stdinEnabled: true

            stdout: StdioCollector {
                onStreamFinished: deleteProc.stdoutText = this.text
            }
            stderr: StdioCollector {
                onStreamFinished: deleteProc.stderrText = this.text
            }
            onStarted: {
                deleteProc.write(deleteProc.requestPayload);
                deleteProc.requestPayload = "";
                deleteProc.stdinEnabled = false;
            }
            onExited: (exitCode, exitStatus) => {
                var result = null;
                try {
                    result = JSON.parse(String(deleteProc.stdoutText || "").trim());
                } catch (e) {
                    result = { status: 0, action: "", message: "", error: "Il trasporto CalDAV DELETE ha restituito una risposta non valida." };
                }
                if (!result || typeof result.status !== "number")
                    result = { status: 0, action: "", message: "", error: "Il trasporto CalDAV DELETE ha restituito una risposta incompleta." };
                if (exitCode !== 0 && result.status === 0 && !result.error)
                    result.error = "Il processo CalDAV DELETE è terminato con codice " + exitCode + ".";
                var done = deleteProc.completion;
                deleteProc.completion = null;
                if (done)
                    done(result);
                deleteProc.destroy();
            }
        }
    }

    Timer {
        id: pollTimer
        interval: 1000
        repeat: true
        running: false
        onTriggered: root.pollLoginFlow()
    }

    Component {
        id: secretStoreComponent
        Process {
            id: storeProc
            property string secret: ""
            property string errorText: ""
            stdinEnabled: true
            stderr: StdioCollector {
                onStreamFinished: storeProc.errorText = this.text.trim()
            }
            onStarted: {
                storeProc.write(storeProc.secret);
                storeProc.secret = "";
                storeProc.stdinEnabled = false;
            }
            onExited: (exitCode, exitStatus) => {
                root.afterStore(exitCode, storeProc.errorText);
                storeProc.destroy();
            }
        }
    }

    Process {
        id: keyringLookup
        running: false
        stdout: StdioCollector {
            onStreamFinished: root._lookupOutput = this.text
        }
        stderr: StdioCollector {
            onStreamFinished: root._processError = this.text.trim()
        }
        onExited: (exitCode, exitStatus) => root.lookupFinished(exitCode)
    }

    Process {
        id: keyringClear
        running: false
        stdout: StdioCollector {}
        stderr: StdioCollector {
            onStreamFinished: root._processError = this.text.trim()
        }
        onExited: (exitCode, exitStatus) => {
            root.connected = false;
            root._passwordInMemory = "";
            root.calendars = [];
            if (exitCode === 0) {
                root.state = "disconnected";
                root.message = "Local Nextcloud access removed from the system keyring. You can connect again at any time.";
                CalendarConfig.username = "";
                CalendarConfig.selectedCalendar = "";
            } else {
                root.state = "error";
                root.message = root._processError || "Could not remove the credential from the system keyring.";
            }
        }
    }
}
