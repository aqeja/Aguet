#!/usr/bin/env bash
set -euo pipefail

REMOTE_HOST="${AGUET_REMOTE_HOST:-your-build-host}"
REMOTE_DIR="${AGUET_REMOTE_DIR:-~/Aguet}"
LOCAL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

REMOTE_ENV="${AGUET_REMOTE_ENV:-export PATH=\"\$HOME/flutter/bin:\$HOME/Library/Android/sdk/platform-tools:\$HOME/Library/Android/sdk/emulator:/opt/homebrew/bin:\$PATH\"; export ANDROID_HOME=\"\$HOME/Library/Android/sdk\"}"

bump_version() {
  local level="${1:-patch}"
  python3 - "${LOCAL_DIR}/pubspec.yaml" "${level}" <<'PY'
import re
import sys
from pathlib import Path

pubspec_path = Path(sys.argv[1])
level = sys.argv[2]
content = pubspec_path.read_text(encoding="utf-8")

match = re.search(r"^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$", content, re.MULTILINE)
if not match:
    sys.stderr.write("ERROR: Could not find 'version: X.Y.Z+B' in pubspec.yaml\n")
    sys.exit(1)

major, minor, patch, build = map(int, match.groups())
old_ver = f"{major}.{minor}.{patch}+{build}"

if level == "major":
    major += 1
    minor = 0
    patch = 0
elif level == "minor":
    minor += 1
    patch = 0
elif level == "patch":
    patch += 1
else:
    sys.stderr.write(f"ERROR: Unknown bump level '{level}' (use patch|minor|major)\n")
    sys.exit(1)

build += 1
new_ver = f"{major}.{minor}.{patch}+{build}"
updated = content[:match.start()] + f"version: {new_ver}" + content[match.end():]
pubspec_path.write_text(updated, encoding="utf-8")
print(f"==> Auto-bumped version: {old_ver} -> {new_ver}")
PY
}

sync_to_remote() {
  echo "==> Syncing ${LOCAL_DIR} -> ${REMOTE_HOST}:${REMOTE_DIR}"
  ssh -o BatchMode=yes "${REMOTE_HOST}" "mkdir -p ${REMOTE_DIR}"
  rsync -az --delete \
    --exclude='.git/' \
    --exclude='.dart_tool/' \
    --exclude='build/' \
    --exclude='dist/' \
    --exclude='.idea/' \
    --exclude='.gradle/' \
    --exclude='android/.gradle/' \
    --exclude='android/local.properties' \
    --exclude='*.iml' \
    "${LOCAL_DIR}/" "${REMOTE_HOST}:${REMOTE_DIR}/"
}

run_remote() {
  local cmd="$1"
  ssh -o BatchMode=yes "${REMOTE_HOST}" "${REMOTE_ENV}; cd ${REMOTE_DIR} && ${cmd}"
}

pull_lockfile() {
  rsync -az "${REMOTE_HOST}:${REMOTE_DIR}/pubspec.lock" "${LOCAL_DIR}/pubspec.lock"
}

prune_remote_apks() {
  ssh -o BatchMode=yes "${REMOTE_HOST}" \
    "rm -rf ${REMOTE_DIR}/build/app/outputs/flutter-apk ${REMOTE_DIR}/build/app/outputs/apk ${REMOTE_DIR}/build/app/outputs/symbols"
}

pull_apk() {
  local remote_apk_name="$1"
  local local_apk_name="$2"
  mkdir -p "${LOCAL_DIR}/dist"
  echo "==> Pulling ${remote_apk_name} -> ${LOCAL_DIR}/dist/${local_apk_name}"
  rsync -az \
    "${REMOTE_HOST}:${REMOTE_DIR}/build/app/outputs/flutter-apk/${remote_apk_name}" \
    "${LOCAL_DIR}/dist/${local_apk_name}"
  # Keep only the single latest APK on both local dist/ and remote flutter-apk/
  find "${LOCAL_DIR}/dist" -maxdepth 1 -type f -name '*.apk' ! -name "${local_apk_name}" -delete
  ssh -o BatchMode=yes "${REMOTE_HOST}" \
    "rm -rf ${REMOTE_DIR}/build/app/outputs/apk"
  ls -lh "${LOCAL_DIR}/dist/${local_apk_name}"
}

usage() {
  cat <<'EOF'
Usage: ./scripts/remote.sh <command> [args...]

Commands:
  sync            Incrementally rsync local project to the remote build host
  bump [level]    Bump pubspec.yaml version (patch|minor|major, default: patch) and build number
  pub-get         Sync, run `flutter pub get`, and pull updated pubspec.lock
  analyze         Sync and run `flutter analyze`
  test [args]     Sync and run `flutter test`
  build-apk       Auto-bump version, sync, build slim arm64-v8a Release APK -> dist/aguet-arm64-release.apk
  build-release   Alias for build-apk
  build-debug     Sync and build debug APK -> dist/aguet-debug.apk
  web-preview     Sync, build Flutter Web remotely, pull dist/web, and serve locally on http://localhost:8088/
  web-stop        Stop the local Web preview server
  clean-remote    Remove remote build/ directory to reclaim disk space
  doctor          Run `flutter doctor` on the remote build host
  exec <cmd>      Sync and execute an arbitrary shell command in remote project dir
EOF
}

cmd="${1:-help}"
shift || true

case "${cmd}" in
  sync)
    sync_to_remote
    ;;
  bump)
    bump_version "${1:-patch}"
    ;;
  pub-get)
    sync_to_remote
    run_remote "flutter pub get"
    pull_lockfile
    ;;
  analyze)
    sync_to_remote
    run_remote "flutter analyze"
    ;;
  test)
    sync_to_remote
    run_remote "flutter test $*"
    ;;
  build-apk|build-release)
    if [[ "${AGUET_NO_BUMP:-0}" != "1" ]]; then
      bump_version "${1:-patch}"
    fi
    sync_to_remote
    prune_remote_apks
    run_remote "flutter build apk --release --target-platform android-arm64 --obfuscate --split-debug-info=build/app/outputs/symbols"
    pull_apk "app-release.apk" "aguet-arm64-release.apk"
    ;;
  build-debug)
    sync_to_remote
    prune_remote_apks
    run_remote "flutter build apk --debug --target-platform android-arm64"
    pull_apk "app-debug.apk" "aguet-debug.apk"
    ;;
  web-preview)
    WEB_PORT="${AGUET_WEB_PORT:-8088}"
    sync_to_remote
    run_remote "flutter build web --release"
    mkdir -p "${LOCAL_DIR}/dist/web"
    rsync -az --delete "${REMOTE_HOST}:${REMOTE_DIR}/build/web/" "${LOCAL_DIR}/dist/web/"
    ssh -o BatchMode=yes "${REMOTE_HOST}" "pkill -f 'web_preview_server.py.*${WEB_PORT}' 2>/dev/null || true"
    pkill -f "web_preview_server.py.*${WEB_PORT}" 2>/dev/null || true
    nohup python3 "${LOCAL_DIR}/scripts/web_preview_server.py" \
      --host 0.0.0.0 \
      --port "${WEB_PORT}" \
      --directory "${LOCAL_DIR}/dist/web" \
      >/tmp/aguet-web-preview.log 2>&1 </dev/null &
    sleep 1
    echo "==> Web UI preview (with local Frigate LAN proxy) ready at: http://localhost:${WEB_PORT}/"
    ;;
  web-stop)
    WEB_PORT="${AGUET_WEB_PORT:-8088}"
    pkill -f "web_preview_server.py.*${WEB_PORT}" 2>/dev/null || true
    ssh -o BatchMode=yes "${REMOTE_HOST}" "pkill -f 'web_preview_server.py.*${WEB_PORT}' 2>/dev/null || true"
    echo "==> Stopped Web preview server on port ${WEB_PORT}"
    ;;
  clean-remote)
    ssh -o BatchMode=yes "${REMOTE_HOST}" "rm -rf ${REMOTE_DIR}/build"
    echo "==> Cleaned ${REMOTE_HOST}:${REMOTE_DIR}/build"
    ;;
  doctor)
    ssh -o BatchMode=yes "${REMOTE_HOST}" "${REMOTE_ENV}; flutter doctor"
    ;;
  exec)
    sync_to_remote
    run_remote "$*"
    ;;
  *)
    usage
    exit 1
    ;;
esac
