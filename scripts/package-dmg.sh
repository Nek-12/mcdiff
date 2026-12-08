#!/bin/bash
set -euo pipefail
APP="${1:?Expected McDiff.app}"
IMAGE="${2:?Expected output DMG path}"
[[ ! -e "$IMAGE" ]] || { echo "Disk image already exists: $IMAGE" >&2; exit 1; }
WORK="$(mktemp -d)"
MOUNT="$WORK/mount"
mkdir "$MOUNT"
attached=false
cleanup() {
    if "$attached"; then hdiutil detach "$MOUNT" || return 1; fi
    if [[ "${GITHUB_ACTIONS:-}" == true ]]; then /bin/rm -rf -- "$WORK"; else trash "$WORK"; fi
}
trap cleanup EXIT
python3 -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install --disable-pip-version-check 'dmgbuild==1.6.7'
"$WORK/venv/bin/dmgbuild" -s "$(dirname "$0")/dmg-settings.py" -D "app=$APP" McDiff "$WORK/McDiff.dmg"
hdiutil verify "$WORK/McDiff.dmg"
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT" "$WORK/McDiff.dmg"
attached=true
[[ "$(readlink "$MOUNT/Applications")" == /Applications && -s "$MOUNT/.DS_Store" ]]
codesign --verify --deep --strict "$MOUNT/McDiff.app"
diff -qr "$APP" "$MOUNT/McDiff.app"
hdiutil detach "$MOUNT"
attached=false
mv "$WORK/McDiff.dmg" "$IMAGE"
