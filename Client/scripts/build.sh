#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
SERVERS_DIR="$ROOT_DIR/servers"
DIST_DIR="${1:-$ROOT_DIR/dist}"

if [ ! -f "$ROOT_DIR/config.libsonnet" ]; then
    echo "Ошибка: $ROOT_DIR/config.libsonnet не найден. Скопируйте config.libsonnet.example и заполните его." >&2
    exit 1
fi

INDEX_DIR="$(mktemp -d /tmp/sing-box-index.XXXXXX)"
trap 'rm -rf "$INDEX_DIR"' EXIT

rm -rf "$DIST_DIR"
mkdir -p "$SERVERS_DIR" "$DIST_DIR"

echo "[1/3] Indexing servers/..."
found_count=0
{
    echo "{"

    # Общие серверы: servers/*.json
    echo "  shared: {"
    for f in "$SERVERS_DIR"/*.json; do
        [ -e "$f" ] || continue
        name="$(basename "$f" .json)"
        echo "    '$name': import '$name.json',"
        found_count=$((found_count + 1))
    done
    echo "  },"

    # Личные серверы: servers/users/<имя>/*.json
    echo "  personal: {"
    if [ -d "$SERVERS_DIR/users" ]; then
        for udir in "$SERVERS_DIR"/users/*/; do
            [ -d "$udir" ] || continue
            uname="$(basename "$udir")"
            user_files=0
            echo "    '$uname': {"
            for f in "$udir"*.json; do
                [ -e "$f" ] || continue
                fname="$(basename "$f" .json)"
                echo "      '$fname': import 'users/$uname/$fname.json',"
                user_files=$((user_files + 1))
                found_count=$((found_count + 1))
            done
            echo "    },"
            if [ "$user_files" -eq 0 ]; then
                echo "[!] Предупреждение: папка servers/users/$uname/ пуста." >&2
            fi
        done
    fi
    echo "  },"

    echo "}"
} > "$INDEX_DIR/_index.libsonnet"

if [ "$found_count" -eq 0 ]; then
    echo "Ошибка: в $SERVERS_DIR не найдено ни одного .json файла. Сборка остановлена." >&2
    exit 1
fi

echo "[2/3] Generating configs with jsonnet..."
jsonnet -J "$INDEX_DIR" -J "$SERVERS_DIR" -m "$DIST_DIR" -c "$ROOT_DIR/build.jsonnet"

echo "[3/3] Validating with sing-box format..."
sing-box format -w -C "$DIST_DIR"

echo "Done! Configs written to $DIST_DIR"
