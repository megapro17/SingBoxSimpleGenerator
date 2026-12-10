#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
CLIENT_USERS_DIR="${1:-$ROOT_DIR/../Client/servers/users}"

for f in nodes.json users.json; do
    if [ ! -f "$ROOT_DIR/$f" ]; then
        echo "Ошибка: $ROOT_DIR/$f не найден. Скопируйте $f.example и заполните его." >&2
        exit 1
    fi
done

if [ ! -d "$(dirname "$CLIENT_USERS_DIR")" ]; then
    echo "Ошибка: папка $(dirname "$CLIENT_USERS_DIR") не найдена." >&2
    exit 1
fi

TMP_DIR="$(mktemp -d /tmp/sing-box-client-export.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[1/2] Generating client nodes with jsonnet..."
jsonnet -m "$TMP_DIR" -c --tla-str target=client "$ROOT_DIR/build.jsonnet"

echo "[2/2] Syncing changed files (*.json) to $CLIENT_USERS_DIR..."
mkdir -p "$CLIENT_USERS_DIR"

updated=0
unchanged=0
removed=0

# 1. Удаляем только те *.json, которых больше нет в новой генерации
while IFS= read -r -d '' existing; do
    rel="${existing#"$CLIENT_USERS_DIR/"}"
    if [ ! -f "$TMP_DIR/$rel" ]; then
        rm -f "$existing"
        removed=$((removed + 1))
    fi
done < <(find "$CLIENT_USERS_DIR" -type f -name '*.json' -print0)

# 2. Копируем только новые или изменившиеся файлы
while IFS= read -r -d '' generated; do
    rel="${generated#"$TMP_DIR/"}"
    dest="$CLIENT_USERS_DIR/$rel"
    if [ -f "$dest" ] && cmp -s "$generated" "$dest"; then
        unchanged=$((unchanged + 1))
    else
        mkdir -p "$(dirname "$dest")"
        cp "$generated" "$dest"
        updated=$((updated + 1))
    fi
done < <(find "$TMP_DIR" -type f -name '*.json' -print0)

find "$CLIENT_USERS_DIR" -mindepth 1 -maxdepth 1 -type d -empty -delete

echo "Done! Updated: $updated, unchanged: $unchanged, removed: $removed"
