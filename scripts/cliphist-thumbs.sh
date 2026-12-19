#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MAGICK_CONFIGURE_PATH="$SCRIPT_DIR/magick-policy"
export MAGICK_CONFIGURE_PATH

: "${HOME:?HOME must be set}"

command -v cliphist >/dev/null 2>&1 || exit 0
command -v magick >/dev/null 2>&1 || exit 0

cache_home=${XDG_CACHE_HOME:-"$HOME/.cache"}
cache="$cache_home/ukishima/cliphist-thumbs"

mkdir -p "$cache" || exit 0
umask 077

list_tmp=$(mktemp "$cache/.list.XXXXXX") || exit 0
ids_tmp=$(mktemp "$cache/.ids.XXXXXX") || {
    rm -f -- "$list_tmp"
    exit 0
}

raw_tmp=
png_tmp=

cleanup() {
    [ -z "$raw_tmp" ] || rm -f -- "$raw_tmp"
    [ -z "$png_tmp" ] || rm -f -- "$png_tmp"
    rm -f -- "$list_tmp" "$ids_tmp"
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

# Non eliminare cache se la lettura della cronologia fallisce.
if ! cliphist list > "$list_tmp"; then
    exit 0
fi

: > "$ids_tmp"
TAB=$(printf '\t')

while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
        *"$TAB"*) ;;
        *) continue ;;
    esac

    id=${line%%"$TAB"*}
    preview=${line#*"$TAB"}

    case "$id" in
        ''|*[!0-9]*) continue ;;
    esac

    # Formato emesso da cliphist 0.7.0:
    # [[ binary data 123 KiB png 1920x1080 ]]
    format=$(printf '%s\n' "$preview" | sed -nE \
        's/^\[\[ binary data [0-9]+ (B|KiB|MiB) (png|jpeg|gif|bmp|tiff|webp) [0-9]+x[0-9]+ \]\]$/\2/p')

    [ -n "$format" ] || continue

    printf '%s\n' "$id" >> "$ids_tmp"

    thumb="$cache/$id.png"

    # Le miniature valide già presenti non vengono rigenerate.
    [ -s "$thumb" ] && continue

    raw_tmp=$(mktemp "$cache/.decode.XXXXXX") || break
    png_tmp=$(mktemp "$cache/.thumb.XXXXXX") || {
        rm -f -- "$raw_tmp"
        raw_tmp=
        break
    }

    # decode richiede la riga originale ID<TAB>anteprima.
    if printf '%s\n' "$line" | cliphist decode > "$raw_tmp" 2>/dev/null \
        && [ -s "$raw_tmp" ] \
        && magick "${raw_tmp}[0]" \
            -auto-orient -strip -thumbnail '128x128>' \
            "png:$png_tmp" >/dev/null 2>&1 \
        && [ -s "$png_tmp" ]; then
        mv -f -- "$png_tmp" "$thumb" || :
    fi

    rm -f -- "$raw_tmp" "$png_tmp"
    raw_tmp=
    png_tmp=
done < "$list_tmp"

# Rimuove esclusivamente PNG con ID numerici non più presenti
# tra le voci immagine riconosciute nella cronologia.
for thumb in "$cache"/*.png; do
    [ -f "$thumb" ] || continue

    filename=${thumb##*/}
    id=${filename%.png}

    case "$id" in
        ''|*[!0-9]*) continue ;;
    esac

    if ! grep -Fqx -- "$id" "$ids_tmp"; then
        rm -f -- "$thumb"
    fi
done
