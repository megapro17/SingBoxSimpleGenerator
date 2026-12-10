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

DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
BASE_URL="${1:-${SUB_BASE_URL:-}}"

: "${BASE_URL:?Ошибка: задайте SUB_BASE_URL в $ROOT_DIR/.env или передайте URL аргументом}"
BASE_URL="${BASE_URL%/}"

if [ ! -d "$DIST_DIR" ]; then
    echo "Ошибка: папка $DIST_DIR не найдена. Сначала запустите ./scripts/build.sh" >&2
    exit 1
fi

prev_group=""
while IFS=$'	' read -r cur_group filename; do
    if [ -n "$prev_group" ] && [ "$cur_group" != "$prev_group" ]; then
        echo ""
    fi

    printf '%s/%s
' "$BASE_URL" "$filename"
    prev_group="$cur_group"
done < <(
    find "$DIST_DIR" -maxdepth 1 -type f -name '*.json' -printf '%f
' |
        awk '{
            group = $0
            sub(/\.json$/, "", group)
            prio = (group ~ /-windows$/) ? 1 : 0
            sub(/-windows$/, "", group)
            print group "	" prio "	" $0
        }' |
        LC_ALL=C sort -t$'	' -k1,1 -k2,2n -k3,3 |
        cut -f1,3
)
