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

RCLONE_REMOTE="${RCLONE_REMOTE:-yc-storage}"
S3_HOST="${S3_HOST:-storage.yandexcloud.net}"
S3_BUCKET="${S3_BUCKET:-}"
DIST_DIR=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -d|--dist)
            DIST_DIR="${2:?Ошибка: укажите путь к папке после $1}"
            shift 2
            ;;
        --no-build)
            DIST_DIR="$ROOT_DIR/dist"
            shift
            ;;
        *)
            S3_BUCKET="$1"
            shift
            ;;
    esac
done

: "${S3_BUCKET:?Ошибка: задайте S3_BUCKET в $ROOT_DIR/.env или передайте имя бакета аргументом}"

BASE_URL="https://${S3_HOST}/${S3_BUCKET}"
WORK_DIR=""

cleanup() {
    if [ -n "$WORK_DIR" ]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT

if [ -z "$DIST_DIR" ]; then
    WORK_DIR="$(mktemp -d /tmp/sing-box-s3-deploy.XXXXXX)"
    DIST_DIR="$WORK_DIR/dist"
    bash "$SCRIPT_DIR/build.sh" "$DIST_DIR"
elif [ ! -d "$DIST_DIR" ]; then
    echo "Ошибка: папка $DIST_DIR не найдена." >&2
    exit 1
fi

if ! compgen -G "$DIST_DIR/*.json" > /dev/null; then
    echo "Ошибка: в $DIST_DIR нет .json файлов для публикации." >&2
    exit 1
fi

echo "Syncing to s3://${S3_BUCKET}/ via rclone..."
rclone sync "$DIST_DIR/" "${RCLONE_REMOTE}:${S3_BUCKET}"     --checksum --fast-list     --header-upload "Cache-Control: no-cache"     --stats=0 -v

echo ""
DIST_DIR="$DIST_DIR" bash "$SCRIPT_DIR/links.sh" "$BASE_URL"
