# Waybar display

Waybar is an alternative layout for Ukishima's main pill. It is implemented as a native Quickshell/QML surface in this fork: it does **not** start the separate Waybar application and does not require an external Waybar configuration.

The bar is created per monitor and reuses Ukishima's existing surfaces, theme, Hyprland workspace data, audio controls and system indicators.

## Screenshots

![Waybar display](../screenshots/waybar.png)

![Waybar secondary theme](../screenshots/waybar-secondary.png)

![Waybar options](../screenshots/waybar-options.png)

## Enable and choose a style

Open **Settings → Appearance → Surface Styles** and set **Pill display** to **Waybar**. A **Waybar style** selector then appears with four layouts:

| Style | Appearance |
|---|---|
| **Flat** | A clean, unsegmented layout without separate panel backplates. |
| **Rail** | A continuous rail with shaped ends and a distinct central clock area. |
| **Islands** | Three separate panels for the left, centre and right groups. |
| **Capsule** | A centred, rounded capsule containing the bar modules. |

**Islands** is the initial style. The Waybar panels use opaque theme colours; glass and pill transparency settings do not make these panel backplates translucent.

Waybar remains visible when the general **Auto hide** option is enabled. Like the other shell displays, it is hidden on a monitor occupied by a fullscreen application.

When **Auto hide** is enabled, Waybar remains visible but does not reserve an exclusive layer-shell zone. Application windows can therefore extend underneath the bar area. Disabling **Auto hide** restores the reserved top area.

## Bar modules

The bar is arranged into left, centre and right groups.

### Left group

- **Workspaces:** shows the workspaces assigned to the current monitor and identifies the active workspace. Click a workspace to focus it. Rail uses the compact Japanese numeral treatment; other styles use workspace labels.
- **System load:** shows CPU utilization, used RAM and CPU temperature when that temperature is available. Click the readout to open **System Monitor**.

### Centre group

- **Clock:** shows the current time. Click it to open **Calendar**.

### Right group

- **Audio:** shows the current output volume and mute state. Left-click opens **Mixer**; right-click toggles mute; the mouse wheel changes volume in 5-percentage-point steps. Per-application playback controls are grouped by application in the Mixer, keeping the bar itself compact.
- **Battery:** appears when a battery is present and shows charge percentage and charging/low status. Click it to open **Battery**.
- **System tray:** displays the available tray items.
- **Wi-Fi:** left-click opens the Wi-Fi surface; right-click enables or disables Wi-Fi.
- **Bluetooth:** left-click opens the Bluetooth surface; right-click enables or disables the adapter.
- **Inbox:** opens the notification centre. Its indicator appears when unread notifications exist; right-click toggles **Do Not Disturb**.
- **Media:** appears when a compatible player is available and opens the Media surface.
- **Chevron:** opens or closes the Waybar drawer.

Surface popups are positioned relative to the module that opened them where applicable, so controls such as Mixer, Battery, Wi-Fi and Bluetooth remain associated with their bar entry.

## Waybar drawer

Click the chevron at the right end of the bar to expand the drawer. It contains:

- A larger clock and date.
- A workspace selector for the current monitor.
- **Toggles** for Wi-Fi, Bluetooth, Do Not Disturb and Keep Awake. Wi-Fi and Bluetooth open their respective control surfaces; Do Not Disturb and Keep Awake toggle directly.
- **Surface shortcuts** for Calendar, Weather, Inbox, Apps/Launcher, Clipboard, Mixer, Scratchpad, Wallpaper, System Monitor, Recorder, Timer, Beats, Media, Settings and Power.

Some shortcuts follow the existing module-visibility settings, and Weather is shown when its data is ready. The drawer can be closed with its close icon or the bar chevron.

## Behaviour and compatibility

- Workspace and volume OSD popups are suppressed in Waybar mode because the bar already presents those states.
- While Waybar is selected and System Monitor is closed, the lightweight CPU, memory and CPU-temperature values used by the bar refresh every 10 seconds. Opening System Monitor restores its more frequent polling.
- The Dock supports **Bottom**, **Left** and **Right** positions in Waybar mode. Top-left and top-right positions are not supported; if one was already saved when Waybar is selected, Ukishima moves the Dock to **Bottom**.
- Waybar is part of the shell and uses the existing Quickshell/Hyprland integration. It does not add a separate Waybar daemon or configuration file.

## Upstream attribution

The visual Waybar face and drawer are adapted from the original Ukishima `Pill.qml` at upstream commit [`d336c388a04f6f51eb71071a91b454c4b71ac2db`](https://github.com/amanhex/Ukishima/commit/d336c388a04f6f51eb71071a91b454c4b71ac2db). Fork-specific adapters connect the layout to this fork's workspace model and existing surfaces. The import notes and upstream MIT license are kept in [`themes/waybar/UPSTREAM.md`](../themes/waybar/UPSTREAM.md) and [`themes/waybar/UPSTREAM-LICENSE`](../themes/waybar/UPSTREAM-LICENSE).
