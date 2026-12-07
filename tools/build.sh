#!/bin/zsh
# Developer build of Thrum (this Mac's architecture, signed, not notarized).
#   tools/build.sh            build into build/Thrum.app
#   tools/build.sh --check    build, then run --selftest from the bundle
#   tools/build.sh --run      build and (re)start it in the background
# Release builds (universal, notarized, disk image): tools/release.sh
set -euo pipefail
cd "${0:A:h}/.."
source tools/common.sh

ARCHS=${ARCHS:-$(uname -m)} assemble_app build/Thrum.app
sign_app build/Thrum.app
echo "→ built build/Thrum.app $VERSION ($BUILD_NUMBER), signed: ${IDENTITY%%:*}"

case "${1:-}" in
  --check) build/Thrum.app/Contents/MacOS/Thrum --selftest ;;
  --run)
    pkill -x Thrum || true
    for _ in {1..50}; do pgrep -x Thrum >/dev/null || break; sleep 0.1; done
    sleep 0.5
    open -g build/Thrum.app || { sleep 1; open -g build/Thrum.app; }
    ;;
esac
