#!/bin/sh
set -eu

# === Настройки ===
REPO="SagerNet/sing-box"
ARCH="linux-amd64"            # формат архива: sing-box-<версия>-linux-amd64.tar.gz
BIN_PATH="/usr/local/bin/sing-box"
SERVICE_NAME="sing-box"
INCLUDE_PRERELEASE="true"    # true — брать Pre-release (alpha/beta), false — только стабильные
# =================

if [ "$(id -u)" -ne 0 ]; then
    echo "Ошибка: запустите скрипт от имени root (через sudo)." >&2
    exit 1
fi

for cmd in curl tar install systemctl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Ошибка: не найдена утилита '$cmd'." >&2
        exit 1
    fi
done

if [ "$INCLUDE_PRERELEASE" = "true" ]; then
    API_URL="https://api.github.com/repos/${REPO}/releases?per_page=1"
else
    API_URL="https://api.github.com/repos/${REPO}/releases/latest"
fi

echo "Проверка последнего релиза ${REPO}..."
RELEASE_JSON=$(curl -fsSL -H "Accept: application/vnd.github+json" "$API_URL")

TAG=$(printf '%s\n' "$RELEASE_JSON" \
    | grep -oE '"tag_name":[[:space:]]*"[^"]+"' \
    | head -n 1 \
    | sed -E 's/.*"([^"]+)"$/\1/' || true)

if [ -z "$TAG" ]; then
    echo "Ошибка: не удалось определить тег последнего релиза." >&2
    exit 1
fi

VERSION="${TAG#v}"
ARCHIVE_NAME="sing-box-${VERSION}-${ARCH}.tar.gz"
DOWNLOAD_URL="https://github.com/${REPO}/releases/download/${TAG}/${ARCHIVE_NAME}"

# Пропуск обновления, если уже установлена актуальная версия
if [ -x "$BIN_PATH" ]; then
    CURRENT_VERSION=$("$BIN_PATH" version 2>/dev/null | awk 'NR==1 {print $3}')
    if [ "$CURRENT_VERSION" = "$VERSION" ]; then
        echo "Уже установлена последняя версия: ${VERSION}."
        exit 0
    fi
    echo "Обновление: ${CURRENT_VERSION:-неизвестно} -> ${VERSION}"
else
    echo "Установка версии: ${VERSION}"
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

echo "Скачивание ${ARCHIVE_NAME}..."
curl -fL --progress-bar "$DOWNLOAD_URL" -o "${TMP_DIR}/${ARCHIVE_NAME}"

echo "Распаковка..."
tar -xzf "${TMP_DIR}/${ARCHIVE_NAME}" -C "$TMP_DIR"

EXTRACTED_BIN=$(find "$TMP_DIR" -type f -name "sing-box" | head -n 1)
if [ -z "$EXTRACTED_BIN" ] || [ ! -f "$EXTRACTED_BIN" ]; then
    echo "Ошибка: бинарный файл sing-box не найден внутри архива." >&2
    exit 1
fi

# Проверка работоспособности бинарника до замены рабочего файла
chmod +x "$EXTRACTED_BIN"
if ! "$EXTRACTED_BIN" version >/dev/null 2>&1; then
    echo "Ошибка: скачанный файл поврежден или не подходит для этой системы." >&2
    exit 1
fi

# Атомарная замена бинарника (избегает ошибки "Text file busy")
mkdir -p "$(dirname "$BIN_PATH")"
install -m 0755 "$EXTRACTED_BIN" "${BIN_PATH}.new"
mv -f "${BIN_PATH}.new" "$BIN_PATH"

echo "Перезапуск службы ${SERVICE_NAME}..."
systemctl restart "$SERVICE_NAME"

if systemctl is-active --quiet "$SERVICE_NAME"; then
    echo "Готово: ${SERVICE_NAME} обновлен до ${VERSION} и успешно работает."
else
    echo "Ошибка: служба ${SERVICE_NAME} не запустилась. Логи: journalctl -u ${SERVICE_NAME} -n 30" >&2
    exit 1
fi
