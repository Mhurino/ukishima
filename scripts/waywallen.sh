#!/usr/bin/env bash
set -euo pipefail

APP_ID="org.waywallen.waywallen"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LAYER_BIN="$HOME/.local/bin/waywallen-layer-shell"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
DAEMON_UNIT="ukishima-waywallen.service"
LAYER_UNIT="ukishima-waywallen-layer-shell.service"
PALETTE_UNIT="ukishima-waywallen-palette.service"
TMP_WORKDIR=""
cleanup() { if [ -n "$TMP_WORKDIR" ] && [ -d "$TMP_WORKDIR" ]; then rm -rf -- "$TMP_WORKDIR"; fi; }
trap cleanup EXIT

notify() {
    command -v notify-send >/dev/null 2>&1 && notify-send --app-name=Ukishima "Waywallen" "$1" >/dev/null 2>&1 || true
}
require_flatpak() {
    command -v flatpak >/dev/null 2>&1 || { echo "flatpak non trovato" >&2; notify "Flatpak non disponibile nel PATH."; return 1; }
    flatpak info "$APP_ID" >/dev/null 2>&1 || { echo "Flatpak $APP_ID non installato" >&2; notify "Installa prima Waywallen da Flatpak."; return 1; }
}

flatpak_app_running() {
    flatpak ps --columns=application:full 2>/dev/null |
        awk -v app="$APP_ID" '$1 == app { found = 1 } END { exit !found }'
}

# Keep systemd attached even when flatpak run exits after starting the app.
run_daemon_supervisor() {
    local started_at elapsed launch_status i
    started_at=$SECONDS

    if flatpak run --command=waywallen "$APP_ID" --no-ui; then
        launch_status=0
    else
        launch_status=$?
    fi

    if [ "$launch_status" -ne 0 ]; then
        echo "Avvio del daemon Waywallen fallito (codice $launch_status)." >&2
        return "$launch_status"
    fi

    elapsed=$((SECONDS - started_at))
    if [ "$elapsed" -ge 5 ] && ! flatpak_app_running; then
        echo "Il daemon Waywallen è terminato; systemd tenterà il riavvio." >&2
        return 1
    fi

    # A detached Flatpak instance can appear shortly after the launcher exits.
    for i in $(seq 1 20); do
        if flatpak_app_running; then
            while flatpak_app_running; do
                sleep 2
            done
            echo "Istanza Flatpak Waywallen terminata inaspettatamente." >&2
            return 1
        fi
        sleep 1
    done

    echo "Il launcher è terminato senza lasciare un'istanza Waywallen attiva." >&2
    return 1
}

expand_path() {
    local value="$1"
    if [ "$value" = "~" ]; then printf '%s\n' "$HOME"
    elif [[ "$value" == "~/"* ]]; then printf '%s/%s\n' "$HOME" "${value#~/}"
    elif [[ "$value" = /* ]]; then printf '%s\n' "$value"
    else printf '%s/%s\n' "$PWD" "$value"
    fi
}
grant_folder() {
    require_flatpak
    local folder
    folder="$(expand_path "${1:-}")"
    [ -n "$folder" ] && [ -d "$folder" ] || { notify "La cartella deve esistere: ${1:-}"; echo "Cartella non valida: ${1:-}" >&2; return 1; }
    flatpak override --user "--filesystem=$folder:ro" "$APP_ID"
    notify "Accesso concesso. Aggiungi la cartella in Waywallen → Libraries."
}
# Version-aware Waywallen layer-shell installer
install_layer_shell() {
    local arch asset url digest archive bin share_dir
    local installed_version latest_version newest_version staged staged_version backup

    if ! command -v curl >/dev/null 2>&1; then
        if [ -x "$LAYER_BIN" ]; then
            echo "curl non disponibile: mantengo il layer-shell installato."
            return 0
        fi
        echo "curl non trovato" >&2
        return 1
    fi

    if ! command -v jq >/dev/null 2>&1; then
        if [ -x "$LAYER_BIN" ]; then
            echo "jq non disponibile: mantengo il layer-shell installato."
            return 0
        fi
        echo "jq non trovato" >&2
        return 1
    fi

    installed_version=""
    if [ -x "$LAYER_BIN" ]; then
        installed_version="$("$LAYER_BIN" --version 2>/dev/null | awk '{print $NF}' || true)"
    fi

    case "$(uname -m)" in
        x86_64|amd64) arch="x86_64" ;;
        aarch64|arm64) arch="aarch64" ;;
        *)
            notify "Architettura non supportata: $(uname -m)"
            echo "Architettura non supportata" >&2
            return 1
            ;;
    esac

    TMP_WORKDIR="$(mktemp -d)"

    if ! curl -fsSL \
        "https://api.github.com/repos/waywallen/waywallen-display/releases/latest" \
        -o "$TMP_WORKDIR/release.json"; then
        if [ -x "$LAYER_BIN" ]; then
            echo "Impossibile controllare gli aggiornamenti: mantengo la versione installata."
            return 0
        fi
        echo "Impossibile scaricare le informazioni della release Waywallen." >&2
        return 1
    fi

    latest_version="$(jq -r '.tag_name // empty' "$TMP_WORKDIR/release.json" | sed 's/^v//')"

    [[ "$latest_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
        echo "Versione dell'ultima release non valida: $latest_version" >&2
        return 1
    }

    # Non reinstallare né effettuare downgrade se la versione presente
    # è uguale o più recente dell'ultima release pubblicata.
    if [[ "$installed_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        newest_version="$(printf '%s\n%s\n' "$installed_version" "$latest_version" | sort -V | tail -n 1)"

        if [ "$newest_version" = "$installed_version" ]; then
            echo "Waywallen layer-shell già aggiornato: $installed_version"
            rm -rf -- "$TMP_WORKDIR"
            TMP_WORKDIR=""
            return 0
        fi
    fi

    command -v tar >/dev/null 2>&1 || {
        echo "tar non trovato" >&2
        return 1
    }
    command -v sha256sum >/dev/null 2>&1 || {
        echo "sha256sum non trovato" >&2
        return 1
    }

    asset="$(jq -r --arg arch "$arch" \
        '.assets[] | select(.name | startswith("waywallen-layer-shell-") and endswith("-" + $arch + ".tar.gz")) | [.browser_download_url, .digest] | @tsv' \
        "$TMP_WORKDIR/release.json" | head -n 1)"

    [ -n "$asset" ] || {
        echo "Asset layer-shell non trovato per $arch" >&2
        return 1
    }

    IFS=$'\t' read -r url digest <<< "$asset"

    [[ "$digest" == sha256:* ]] || {
        echo "La release non espone un digest SHA-256; installazione interrotta." >&2
        return 1
    }

    archive="$TMP_WORKDIR/layer-shell.tar.gz"
    curl -fL "$url" -o "$archive"

    printf '%s  %s\n' "${digest#sha256:}" "$archive" | sha256sum -c -

    mkdir -p "$TMP_WORKDIR/unpacked" "$HOME/.local/bin" "$DATA_HOME"
    tar -xzf "$archive" -C "$TMP_WORKDIR/unpacked"

    bin="$(find "$TMP_WORKDIR/unpacked" -type f -name waywallen-layer-shell -print -quit)"

    [ -n "$bin" ] || {
        echo "Il pacchetto non contiene waywallen-layer-shell" >&2
        return 1
    }

    # Prepara il nuovo eseguibile senza toccare quello attualmente funzionante.
    staged="$HOME/.local/bin/.waywallen-layer-shell.new.$$"
    install -m755 "$bin" "$staged"

    staged_version="$("$staged" --version 2>/dev/null | awk '{print $NF}' || true)"

    if [ "$staged_version" != "$latest_version" ]; then
        rm -f "$staged"
        echo "Versione del binario scaricato inattesa: $staged_version (attesa $latest_version)" >&2
        return 1
    fi

    # Backup del binario attuale prima della sostituzione.
    if [ -x "$LAYER_BIN" ]; then
        backup="$LAYER_BIN.bak-$(date +%Y%m%d-%H%M%S)"
        cp -p "$LAYER_BIN" "$backup" || {
            rm -f "$staged"
            echo "Backup del vecchio binario fallito: aggiornamento annullato." >&2
            return 1
        }
        echo "Backup del vecchio layer-shell: $backup"
    fi

    # Sostituzione atomica, dopo verifica della versione.
    mv -f "$staged" "$LAYER_BIN"

    share_dir="$(dirname "$bin")/share"
    if [ -d "$share_dir" ]; then
        cp -a "$share_dir/." "$DATA_HOME/"
    fi

    echo "Waywallen layer-shell aggiornato a $latest_version"

    rm -rf -- "$TMP_WORKDIR"
    TMP_WORKDIR=""
}
write_units() {
    local flatpak_bin bash_bin script_path python_bin
    flatpak_bin="$(command -v flatpak)"
    bash_bin="$(command -v bash)"
    python_bin="$(command -v python3)"
    script_path="$SCRIPT_DIR/waywallen.sh"
    mkdir -p "$UNIT_DIR"
    cat > "$UNIT_DIR/$DAEMON_UNIT" <<EOF
[Unit]
Description=Waywallen wallpaper daemon (Flatpak)
After=basic.target

[Service]
Type=simple
ExecStart=$bash_bin "$script_path" daemon-supervisor
ExecStop=-$flatpak_bin kill $APP_ID
ExecStopPost=-$flatpak_bin kill $APP_ID
Restart=on-failure
RestartSec=3
TimeoutStopSec=30

[Install]
WantedBy=default.target
EOF
    cat > "$UNIT_DIR/$LAYER_UNIT" <<EOF
[Unit]
Description=Waywallen wallpaper layer-shell client for Hyprland
Requires=$DAEMON_UNIT
After=$DAEMON_UNIT
PartOf=$DAEMON_UNIT

[Service]
Type=simple
ExecStart=$bash_bin "$script_path" layer-shell
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF

    cat > "$UNIT_DIR/$PALETTE_UNIT" <<EOF
[Unit]
Description=Synchronize Ukishima palette with Waywallen wallpapers
Requires=$DAEMON_UNIT
After=$DAEMON_UNIT
PartOf=$DAEMON_UNIT

[Service]
Type=simple
ExecStart=$python_bin "$SCRIPT_DIR/waywallen-palette-watch.py"
Restart=always
RestartSec=3

[Install]
WantedBy=default.target
EOF
}
prepare_services() {
    require_flatpak
    local flags_file folder renderer_config_result

    if ! renderer_config_result="$(python3 "$SCRIPT_DIR/waywallen-nvidia-compat.py")"; then
        echo "Configurazione di compatibilità NVIDIA non riuscita." >&2
        return 1
    fi

    case "$renderer_config_result" in
        changed)
            echo "Applicata la compatibilità del renderer Web per NVIDIA."
            # The renderer setting is an identity setting: restart the old instance.
            systemctl --user stop "$PALETTE_UNIT" "$LAYER_UNIT" "$DAEMON_UNIT"                 >/dev/null 2>&1 || true
            flatpak kill "$APP_ID" >/dev/null 2>&1 || true
            notify "Compatibilità NVIDIA Waywallen applicata."
            ;;
        unchanged|not-nvidia)
            ;;
        *)
            echo "Risultato inatteso dalla configurazione NVIDIA: $renderer_config_result" >&2
            return 1
            ;;
    esac

    # Do not update layer-shell during normal startup.
    # Initial installation is handled by run_layer_shell when the binary is missing.
    flags_file="${XDG_STATE_HOME:-$HOME/.local/state}/ukishima/flags.json"
    folder="$(jq -r '.waywallenWallpaperDir // ""' "$flags_file" 2>/dev/null || true)"
    if [ -n "$folder" ]; then
        folder="$(expand_path "$folder")"
        if [ -d "$folder" ]; then flatpak override --user "--filesystem=$folder:ro" "$APP_ID"; fi
    fi
    write_units
    systemctl --user daemon-reload
    systemctl --user import-environment XDG_RUNTIME_DIR WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE >/dev/null 2>&1 || true
}
snapshot_wallpaper_state() {
    local state_dir snapshot
    state_dir="${XDG_STATE_HOME:-$HOME/.local/state}"
    snapshot="$state_dir/ukishima/waywallen-wallpaper-snapshot"

    mkdir -p "$snapshot"
    : > "$snapshot/created"

    # Salva lo stato globale e la mappatura per monitor.
    if [ -f "$state_dir/ukishima-wallpaper" ]; then
        cp -p "$state_dir/ukishima-wallpaper" "$snapshot/wallpaper"
    fi
    if [ -f "$state_dir/ukishima-wallpaper-map" ]; then
        cp -p "$state_dir/ukishima-wallpaper-map" "$snapshot/wallpaper-map"
    fi
}

restore_wallpaper_state() {
    local state_dir snapshot
    state_dir="${XDG_STATE_HOME:-$HOME/.local/state}"
    snapshot="$state_dir/ukishima/waywallen-wallpaper-snapshot"

    # Se non esiste uno snapshot, lascia agire il ripristino standard.
    if [ -f "$snapshot/created" ]; then
        if [ -f "$snapshot/wallpaper" ]; then
            cp -p "$snapshot/wallpaper" "$state_dir/ukishima-wallpaper"
        else
            rm -f "$state_dir/ukishima-wallpaper"
        fi

        if [ -f "$snapshot/wallpaper-map" ]; then
            cp -p "$snapshot/wallpaper-map" "$state_dir/ukishima-wallpaper-map"
        else
            rm -f "$state_dir/ukishima-wallpaper-map"
        fi

        # Ripristina gli sfondi usando lo stato precedente a Waywallen.
        bash "$SCRIPT_DIR/wallpaper.sh" force-init >/dev/null 2>&1 || true
        rm -rf -- "$snapshot"
    else
        bash "$SCRIPT_DIR/wallpaper.sh" force-init >/dev/null 2>&1 || true
    fi
}

enable_integration() {
    prepare_services
    snapshot_wallpaper_state
    awww kill >/dev/null 2>&1 || true
    pkill -x mpvpaper >/dev/null 2>&1 || true
    systemctl --user enable --now "$DAEMON_UNIT" "$LAYER_UNIT" "$PALETTE_UNIT"
    notify "Waywallen attivato e configurato per l'avvio automatico."
}
start_integration() {
    prepare_services
    systemctl --user enable --now "$DAEMON_UNIT" "$LAYER_UNIT" "$PALETTE_UNIT"
}
disable_integration() {
    systemctl --user disable --now "$PALETTE_UNIT" "$LAYER_UNIT" "$DAEMON_UNIT" >/dev/null 2>&1 || true
    systemctl --user daemon-reload >/dev/null 2>&1 || true
    flatpak kill "$APP_ID" >/dev/null 2>&1 || true
    restore_wallpaper_state
    notify "Supporto Waywallen disattivato; ripristinato lo stato degli sfondi di Ukishima."
}
run_layer_shell() {
    local runtime candidate i
    runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    export XDG_RUNTIME_DIR="$runtime"
    for i in $(seq 1 120); do
        if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "$runtime/$WAYLAND_DISPLAY" ]; then break; fi
        candidate="$(find "$runtime" -maxdepth 1 -type s -name 'wayland-*' -printf '%T@ %f\n' 2>/dev/null | sort -nr | awk 'NR == 1 { print $2 }')"
        if [ -n "$candidate" ]; then export WAYLAND_DISPLAY="$candidate"; break; fi
        sleep 1
    done
    [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "$runtime/$WAYLAND_DISPLAY" ] || { echo "Socket Wayland non trovato in $runtime" >&2; return 1; }
    for i in $(seq 1 120); do [ -S "$runtime/waywallen/display.sock" ] && break; sleep 1; done
    [ -S "$runtime/waywallen/display.sock" ] || { echo "Socket del daemon Waywallen non trovato" >&2; return 1; }
    [ -x "$LAYER_BIN" ] || install_layer_shell
    exec "$LAYER_BIN" --socket "$runtime/waywallen/display.sock"
}
case "${1:-}" in
    enable) enable_integration ;;
    start) start_integration ;;
    disable) disable_integration ;;
    open)
        require_flatpak
        command -v busctl >/dev/null 2>&1 || {
            echo "busctl non trovato" >&2
            exit 1
        }
        if ! busctl --user call \
            org.waywallen.waywallen.Daemon \
            /org/waywallen/waywallen/Daemon \
            org.waywallen.waywallen.Daemon1 \
            OpenUi >/dev/null 2>&1; then
            notify "Impossibile aprire Waywallen: il daemon non risponde su D-Bus."
            echo "Metodo D-Bus OpenUi non disponibile. Verifica ukishima-waywallen.service." >&2
            exit 1
        fi
        ;;
    daemon-supervisor) run_daemon_supervisor ;;
    update-layer-shell) install_layer_shell ;;
    grant-folder) grant_folder "${2:-}" ;;
    layer-shell) run_layer_shell ;;
    *) echo "Uso: $0 {enable|start|disable|open|daemon-supervisor|update-layer-shell|grant-folder PATH|layer-shell}" >&2; exit 2 ;;
esac
