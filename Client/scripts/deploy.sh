#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

WORK_DIR="$(mktemp -d /tmp/sing-box-all-deploy.XXXXXX)"
trap 'rm -rf "$WORK_DIR"' EXIT

bash "$SCRIPT_DIR/build.sh" "$WORK_DIR/dist"

echo ""
bash "$SCRIPT_DIR/deploy_git.sh" --dist "$WORK_DIR/dist"

echo ""
bash "$SCRIPT_DIR/deploy_s3.sh" --dist "$WORK_DIR/dist"
