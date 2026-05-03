#!/usr/bin/env bash
# install-launchd.sh — wire com.lord.daemon LaunchAgent (idempotent).
# Ref: ADR-145.
set -euo pipefail

LABEL="com.lord.daemon"
SKILL_DIR="${HOME}/.claude/skills/lord"
TEMPLATE="${SKILL_DIR}/com.lord.daemon.plist"
TARGET_DIR="${HOME}/Library/LaunchAgents"
TARGET="${TARGET_DIR}/${LABEL}.plist"
LOG_DIR="${HOME}/Library/Logs"
DOMAIN="gui/$(id -u)"

if [[ ! -f "${TEMPLATE}" ]]; then
  echo "install-launchd: template not found at ${TEMPLATE}" >&2
  exit 1
fi

mkdir -p "${TARGET_DIR}" "${LOG_DIR}" "${SKILL_DIR}/state"

# Substitute __HOME__ → $HOME and write the rendered plist.
sed "s|__HOME__|${HOME}|g" "${TEMPLATE}" > "${TARGET}"
chmod 0644 "${TARGET}"

# Idempotent reload: bootout if loaded (ignore failure), then bootstrap.
if launchctl print "${DOMAIN}/${LABEL}" >/dev/null 2>&1; then
  launchctl bootout "${DOMAIN}/${LABEL}" || true
fi
launchctl bootstrap "${DOMAIN}" "${TARGET}"
launchctl enable "${DOMAIN}/${LABEL}" || true
launchctl kickstart -k "${DOMAIN}/${LABEL}" || true

echo "installed: ${TARGET}"
echo "logs:      ${LOG_DIR}/lord-daemon.log (stderr: lord-daemon.err.log)"
echo "status:    launchctl print ${DOMAIN}/${LABEL}"
