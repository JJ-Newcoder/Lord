#!/usr/bin/env bash
# uninstall-launchd.sh — remove com.lord.daemon LaunchAgent (idempotent).
# Ref: ADR-145.
set -euo pipefail

LABEL="com.lord.daemon"
TARGET="${HOME}/Library/LaunchAgents/${LABEL}.plist"
DOMAIN="gui/$(id -u)"

if launchctl print "${DOMAIN}/${LABEL}" >/dev/null 2>&1; then
  launchctl bootout "${DOMAIN}/${LABEL}" || true
fi

if [[ -f "${TARGET}" ]]; then
  rm -f "${TARGET}"
  echo "removed: ${TARGET}"
else
  echo "no plist at ${TARGET}; nothing to remove"
fi
