#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

if [ -f "$ROOT_DIR/.env" ]; then
    set -a
    # shellcheck disable=SC1091
    source "$ROOT_DIR/.env"
    set +a
fi

DEFAULT_REMOTE_DIR="${REMOTE_CONF_DIR:-/etc/sing-box/conf.d}"
DEFAULT_SERVICE="${SING_BOX_SERVICE:-sing-box}"
TARGET_NODE="${1:-}"

for f in nodes.json users.json; do
    if [ ! -f "$ROOT_DIR/$f" ]; then
        echo "Ошибка: $ROOT_DIR/$f не найден. Скопируйте $f.example и заполните его." >&2
        exit 1
    fi
done

TMP_DIR="$(mktemp -d /tmp/sing-box-server-deploy.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[1/4] Generating server configs into temp dir..."
jsonnet -m "$TMP_DIR" -c --tla-str target=server "$ROOT_DIR/build.jsonnet"

echo "[2/4] Validating syntax with sing-box format..."
for node_dir in "$TMP_DIR"/*/; do
    [ -d "$node_dir" ] || continue
    sing-box format -w -C "$node_dir"
done

# Читаем параметры SSH для активных серверов из nodes.json (файл в .gitignore)
DEPLOY_LIST="$(jsonnet -J "$ROOT_DIR" -S -e '
  local nodes = import "nodes.json";
  std.join("\n", [
    name + "|" +
    std.get(nodes[name], "ssh", "") + "|" +
    std.get(nodes[name], "remote_dir", "") + "|" +
    std.get(nodes[name], "service", "")
    for name in std.objectFields(nodes)
    if std.get(nodes[name], "enabled", true)
  ])
')"

REMOTE_SCRIPT='
set -euo pipefail
REMOTE_DIR="$1"
SERVICE="$2"
SUDO=""
[ "$(id -u)" -eq 0 ] || SUDO="sudo"

STAGE_DIR="$(mktemp -d /tmp/sing-box-stage.XXXXXX)"
trap "rm -rf \"$STAGE_DIR\"" EXIT

tar -xf - -C "$STAGE_DIR"

echo "  [remote] Checking config with sing-box check -C..."
$SUDO sing-box check -C "$STAGE_DIR"

echo "  [remote] Installing configs to $REMOTE_DIR..."
$SUDO mkdir -p "$REMOTE_DIR"
$SUDO find "$REMOTE_DIR" -maxdepth 1 -type f -name "*.json" -delete
$SUDO cp -a "$STAGE_DIR"/*.json "$REMOTE_DIR/"

echo "  [remote] Restarting $SERVICE..."
$SUDO systemctl restart "$SERVICE"
$SUDO systemctl is-active --quiet "$SERVICE"
'

echo "[3/4] Deploying via SSH..."
deployed=0
found_target=0

while IFS='|' read -r name ssh_target remote_dir service; do
    [ -n "$name" ] || continue
    if [ -n "$TARGET_NODE" ] && [ "$name" != "$TARGET_NODE" ]; then
        continue
    fi
    found_target=1

    if [ -z "$ssh_target" ]; then
        if [ -n "$TARGET_NODE" ]; then
            echo "Ошибка: у сервера \"$name\" в Server/nodes.json не указано поле \"ssh\"." >&2
            exit 1
        fi
        echo "  - Пропуск \"$name\": в nodes.json не указано поле \"ssh\""
        continue
    fi

    node_dir="$TMP_DIR/$name"
    remote_dir="${remote_dir:-$DEFAULT_REMOTE_DIR}"
    service="${service:-$DEFAULT_SERVICE}"

    echo "  -> $name ($ssh_target -> $remote_dir)"
    printf -v remote_script_q '%q' "$REMOTE_SCRIPT"
    printf -v remote_dir_q '%q' "$remote_dir"
    printf -v service_q '%q' "$service"

    tar -C "$node_dir" -cf - . | ssh -o BatchMode=yes "$ssh_target" \
        "bash -c $remote_script_q _ $remote_dir_q $service_q"

    deployed=$((deployed + 1))
done <<< "$DEPLOY_LIST"

if [ -n "$TARGET_NODE" ] && [ "$found_target" -eq 0 ]; then
    echo "Ошибка: активный сервер \"$TARGET_NODE\" не найден в Server/nodes.json." >&2
    exit 1
fi

if [ "$deployed" -eq 0 ]; then
    echo "Ошибка: ни один сервер не был выгружен. Добавьте поле \"ssh\" в Server/nodes.json." >&2
    exit 1
fi

echo "[4/4] Exporting client nodes..."
bash "$SCRIPT_DIR/export_client.sh"

echo "Done! Deployed $deployed server(s)."
