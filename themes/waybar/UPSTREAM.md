# Original Ukishima Waybar import

Visual blocks extracted from [`Pill.qml`](https://github.com/amanhex/Ukishima/blob/d336c388a04f6f51eb71071a91b454c4b71ac2db/Pill.qml)
at upstream commit `d336c388a04f6f51eb71071a91b454c4b71ac2db`.

The Waybar face and drawer retain upstream structure, dimensions, styling variants, module interactions and popup anchoring. Fork-specific adapters connect workspace listing/focus to `WorkspaceData`, `Workspacerules` and Hyprland; the fork's existing surface loaders are reused. The `filetray` and `emoji` shortcuts are omitted because those surfaces are not part of this fork. Waybar panel and popup backplates use opaque `Theme.tileBg` colors. Existing `LiquidGlass` surfaces are also forced to fully opaque theme gradients only while Waybar is selected, then return to the user's normal glass setting. The initial style is Islands so the left, centre and right groups render as three separate panels.

The upstream project license is included in `UPSTREAM-LICENSE`.
