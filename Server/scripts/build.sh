#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
CONF_DIR="${1:-$ROOT_DIR/conf.d}"

for f in nodes.json users.json; do
    if [ ! -f "$ROOT_DIR/$f" ]; then
        echo "Ошибка: $ROOT_DIR/$f не найден. Скопируйте $f.example и заполните его." >&2
        exit 1
    fi
done

TMP_DIR="$(mktemp -d /tmp/sing-box-server-build.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[1/2] Generating server configs with jsonnet..."
jsonnet -m "$TMP_DIR" -c --tla-str target=server "$ROOT_DIR/build.jsonnet"

echo "[2/2] Validating with sing-box format..."
for node_dir in "$TMP_DIR"/*/; do
    [ -d "$node_dir" ] || continue
    sing-box format -w -C "$node_dir"
done

rm -rf "$CONF_DIR"
mkdir -p "$CONF_DIR"
cp -a "$TMP_DIR/." "$CONF_DIR/"

echo "Done! Server configs written to $CONF_DIR"
