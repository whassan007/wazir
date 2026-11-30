#!/usr/bin/env bash
set -euo pipefail

TARGET_PATH="${HOME}/.wazir/rekor-mirror/checkpoint.log"
CMD="${SSH_ORIGINAL_COMMAND:-}"

case "$CMD" in
  "scp -t ${TARGET_PATH}"|"scp -q -t ${TARGET_PATH}")
    exec /usr/bin/scp -t "${TARGET_PATH}"
    ;;
  *)
    echo "Refused by rekor-mirror-receiver: command not permitted" >&2
    exit 1
    ;;
esac
