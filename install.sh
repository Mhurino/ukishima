#!/usr/bin/env bash
set -eu

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
USER_HOME="${HOME:-$(getent passwd "$(id -un)" | cut -d: -f6)}"
INSTALL_ROOT="${UKISHIMA_INSTALL_ROOT:-$USER_HOME/.local/share/quickshell/ukishima}"
INSTALL_ROOT="$(realpath -m -- "$INSTALL_ROOT")"

if [ "$SCRIPT_DIR" = "$INSTALL_ROOT" ]; then
  printf 'Repository già nella directory di installazione; copia saltata.\n'
else
  case "$INSTALL_ROOT/" in
    "$SCRIPT_DIR/"*)
      printf 'Errore: destinazione interna al repository sorgente.\n' >&2
      exit 1
      ;;
  esac

  case "$SCRIPT_DIR/" in
    "$INSTALL_ROOT/"*)
      printf 'Errore: repository sorgente interno alla destinazione.\n' >&2
      exit 1
      ;;
  esac

  INSTALL_ROOT_EXISTS=0
  if [ -d "$INSTALL_ROOT" ]; then
    INSTALL_ROOT_EXISTS=1
  fi

  mkdir -p "$INSTALL_ROOT"

  if [ "$INSTALL_ROOT_EXISTS" -eq 1 ]; then
    BACKUP_ROOT="${XDG_STATE_HOME:-$USER_HOME/.local/state}/ukishima/backups"
    mkdir -p "$BACKUP_ROOT"

    BACKUP_DIR="$(mktemp -d "$BACKUP_ROOT/install-$(date +%Y%m%d-%H%M%S)-XXXXXX")"

    cp -a "$INSTALL_ROOT/." "$BACKUP_DIR/"

    printf 'Backup installazione precedente: %s\n' "$BACKUP_DIR"
  fi

  if command -v rsync >/dev/null 2>&1; then
    rsync -a "$SCRIPT_DIR/" "$INSTALL_ROOT/"
  else
    cp -a "$SCRIPT_DIR/." "$INSTALL_ROOT/"
  fi

  printf 'File copiati in: %s\n' "$INSTALL_ROOT"
fi

warn() { printf '  \033[1;33m%s\033[0m\n' "$*"; }

cat <<EOF
Ukishima was installed to:
  $INSTALL_ROOT
  The copy is self-contained: config, scripts and the generated Hyprland
  files all resolve inside this folder, so no environment setup is needed.

Dependencies:
EOF

missing=0
check() {
  if ! command -v "$1" >/dev/null 2>&1; then
    missing=1
    warn "missing: $2 ($1)"
  fi
}

check quickshell   "shell runtime"
check hyprctl      "Hyprland IPC"
check jq           "JSON parsing in helper scripts"
check notify-send  "desktop notifications (libnotify)"
check curl         "weather + wallpaper search/downloads"
check python3      "palette generation (wallcolors.py)"
check magick       "wallpaper thumbs + palette (ImageMagick)"
check awww         "wallpaper daemon"
check awww-daemon  "wallpaper daemon"
check ffmpeg       "video wallpaper stills"
check nmcli        "wifi surface (NetworkManager)"
check bluetoothctl "bluetooth surface (bluez)"
check brightnessctl "backlight control (or light)"
check cava         "music visualiser"
check cliphist     "clipboard history"
check wl-paste     "clipboard history (wl-clipboard)"
check slurp        "window/region picker for screen recording"
check hyprsunset   "night light"
check xdg-open     "open record folder/files (xdg-utils)"

cat <<EOF

Optional, for the full feature set:
EOF

for b in gpu-screen-recorder mpvpaper matugen ddcutil kdialog zenity; do
  command -v "$b" >/dev/null 2>&1 || warn "optional: $b"
done

cat <<EOF

State:  \$XDG_STATE_HOME/ukishima   (default ~/.local/state/ukishima)
Cache:  \$XDG_CACHE_HOME/ukishima   (default ~/.cache/ukishima)

Launch:
  quickshell --config "$INSTALL_ROOT"

If you installed from your live config folder, add the modules to Hyprland:
  source = $INSTALL_ROOT/modules/*.lua
EOF

[ "$missing" -eq 0 ] || printf '\n  \033[1;31mSome core dependencies are missing — install them for full functionality.\033[0m\n' >&2
