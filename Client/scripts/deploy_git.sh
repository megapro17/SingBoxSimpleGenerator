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

REMOTE_URL="${GIT_REMOTE:-}"
BRANCH="${GIT_BRANCH:-master}"
SRC_DIST=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        -d|--dist)
            SRC_DIST="${2:?Ошибка: укажите путь к папке после $1}"
            shift 2
            ;;
        --no-build)
            SRC_DIST="$ROOT_DIR/dist"
            shift
            ;;
        *)
            REMOTE_URL="$1"
            shift
            ;;
    esac
done

: "${REMOTE_URL:?Ошибка: задайте GIT_REMOTE в $ROOT_DIR/.env или передайте URL аргументом}"

WORK_DIR="$(mktemp -d /tmp/sing-box-deploy.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT
DIST_DIR="$WORK_DIR/dist"

if [ -n "$SRC_DIST" ]; then
    if [ ! -d "$SRC_DIST" ]; then
        echo "Ошибка: папка $SRC_DIST не найдена." >&2
        exit 1
    fi
    mkdir -p "$DIST_DIR"
    cp -a "$SRC_DIST/." "$DIST_DIR/"
else
    bash "$SCRIPT_DIR/build.sh" "$DIST_DIR"
fi

if ! compgen -G "$DIST_DIR/*.json" > /dev/null; then
    echo "Ошибка: в $DIST_DIR нет .json файлов для публикации." >&2
    exit 1
fi

cat > "$WORK_DIR/.gitlab-ci.yml" <<EOF
pages:
  stage: deploy
  script:
    - mkdir -p public
    - cp -r dist/* public/
  artifacts:
    paths:
      - public
  only:
    - $BRANCH
EOF

echo "Pushing to $REMOTE_URL ($BRANCH)..."
git -C "$WORK_DIR" init -q
git -C "$WORK_DIR" checkout -q -b "$BRANCH"

git -C "$WORK_DIR" config user.name >/dev/null 2>&1 || git -C "$WORK_DIR" config user.name "Config Deploy"
git -C "$WORK_DIR" config user.email >/dev/null 2>&1 || git -C "$WORK_DIR" config user.email "deploy@localhost"

git -C "$WORK_DIR" add dist .gitlab-ci.yml
git -C "$WORK_DIR" commit -q -m "Deploy configs ($(date -u +'%Y-%m-%d %H:%M:%S UTC'))"
git -C "$WORK_DIR" remote add origin "$REMOTE_URL"
git -C "$WORK_DIR" push --force -u origin "$BRANCH"

echo ""
DIST_DIR="$DIST_DIR" bash "$SCRIPT_DIR/links.sh"
