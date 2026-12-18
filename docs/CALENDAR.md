# Calendar

Calendar is available from the Calendar surface and supports two independent modes. Choose the mode in **Settings → Calendar**.

## Data modes

### Offline

Offline mode uses Ukishima's local event store at:

```text
${XDG_STATE_HOME:-$HOME/.local/state}/pill/events.json
```

It remains independent of the Nextcloud account. Local entries support all-day and timed events, multi-day spans, one-off/monthly/yearly recurrence, and session-based reminders. Switching to Nextcloud does not migrate or merge this store; switching back to Offline returns to the local entries.

### Nextcloud

Nextcloud mode uses CalDAV. Nextcloud is the authoritative copy; Ukishima keeps a rebuildable local cache so the current month can appear immediately while the server is checked. A connection error does not replace a valid cached snapshot with an empty list. The cache is separate from the Offline event store and is not an independent calendar to edit. Ukishima requests Nextcloud subscription items using its X-NC-CalDAV-Webcal-Caching extension. Calendars without DAV:write-content permission, including read-only subscriptions, are protected from deletion. If the server does not expose permissions, Ukishima defaults to read-only.

To connect:

1. Open **Settings → Calendar** and select **Nextcloud**.
2. Enter the HTTPS server root address, not an individual Calendar app URL.
3. Start the browser-based Nextcloud Login Flow and approve the device in the browser, including any account-side second-factor step.
4. Return to Ukishima. The account metadata is kept in the user's state directory; the app password is stored in the desktop Secret Service through `secret-tool`, not in the settings JSON.

Ukishima discovers the account's CalDAV collections, including cached subscription calendars exposed by Nextcloud. Creating a new appointment targets the collection whose display name is **Personale**; it will not silently choose another collection when that one is unavailable. The account must have permission to write to that collection.

The Calendar surface refreshes when opened and periodically while it remains open. Use the refresh control to request an immediate update. When offline, the last complete cached snapshot remains available for viewing; creating or deleting remote items requires a working connection.

## What is displayed

Ukishima reads these iCalendar component types from the discovered collections:

| Component | Calendar presentation |
|---|---|
| `VEVENT` | Appointments and events |
| `VTODO` | Tasks, including their available completion status |
| `VJOURNAL` | Dated notes |
| `VFREEBUSY` | Busy/free intervals returned by the server |

Each displayed item can show its source calendar and its `CATEGORIES` values as labels. `VTIMEZONE` and `VALARM` are supporting components within an iCalendar object; they are not shown as independent entries.

`VTODO` resources are requested without server-side `c:expand`: on the tested Nextcloud response, combining task queries with `c:expand` returned no task components. Ukishima therefore filters the returned tasks against the visible month locally. `VEVENT` recurrence expansion remains handled separately by the CalDAV query.

UTC date-times are displayed in the local desktop time zone. Full interpretation of every custom `TZID`/`VTIMEZONE` combination and every advanced iCalendar extension is not guaranteed yet; these details are not all editable from the Ukishima interface.

## Browse, create, and delete

- Use the arrows to change month and select a day to inspect its items.
- The month grid stays fixed on the left. The details/editor drawer on the right has its own vertical scrolling area and can be scrolled with the mouse wheel or touchpad.
- In Offline mode, the existing local editor creates and removes local entries.
- In Nextcloud mode, the editor can create all-day or timed `VEVENT` appointments, with an optional end time/date and the available monthly/yearly repeat choices. New appointments are written directly to **Personale** and the form is cleared only after the server confirms the save. Remote items can be deleted only when their source calendar grants write-content permission; subscribed/read-only calendars remain view-only.
- Remote items can be deleted after confirmation. The request uses the item's ETag as a condition, so a change made on another device is not silently overwritten. For a recurring event occurrence, Ukishima excludes the selected occurrence rather than deleting the whole series.

Editing the title, time, or other properties of an existing remote item is not currently available. `VFREEBUSY` entries are informational and are not editable as appointments. A server-rejected write/delete is reported in the Calendar surface. If the network drops while a request is in flight, refresh before retrying: the server may have completed the operation even if the client did not receive its confirmation.

## Storage and dependencies

- Offline event data: `${XDG_STATE_HOME:-$HOME/.local/state}/pill/events.json`.
- Nextcloud account metadata: `${XDG_STATE_HOME:-$HOME/.local/state}/ukishima/calendar-settings.json`.
- Nextcloud app password: desktop Secret Service, accessed with `secret-tool`.
- Nextcloud event snapshot: Quickshell's per-user/per-shell cache area; it is disposable and can be rebuilt from CalDAV.

Nextcloud mode requires a working HTTPS connection, Python 3, and a running/unlocked Secret Service keyring. The bundled CalDAV helpers perform the WebDAV `REPORT` and write requests; credentials are passed to those one-shot processes through standard input rather than command-line arguments or persistent helper files.

## Troubleshooting

- **Calendar is offline or asks to connect:** check the server root and reconnect through the browser Login Flow. Confirm that the desktop keyring is unlocked.
- **No new appointment is saved:** confirm that a collection named **Personale** is present and writable. Ukishima deliberately does not fall back to the contacts' birthday collection.
- **The view is empty after a network error:** check the status text and try Refresh when the connection is restored. A previously saved complete cache is retained when a refresh fails.
- **An item changed on the phone cannot be deleted:** refresh the calendar and retry. The ETag guard refuses to delete a server resource that changed since it was read.

