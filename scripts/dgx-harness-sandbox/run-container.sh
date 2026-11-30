#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE_TAG="${WAZIR_HARNESS_IMAGE:-wazir-harness-sandbox:v31}"
CONTAINER_NAME="${WAZIR_HARNESS_CONTAINER:-wazir-harness-sshd}"
BIND_IP="${WAZIR_HARNESS_BIND_IP:-127.0.0.1}"
BIND_PORT="${WAZIR_HARNESS_PORT:-2222}"
WORKSPACE_HOST_DIR="${WAZIR_WORKSPACE_HOST_DIR:-/var/lib/wazir/lorecraft-workspace}"
OLLAMA_BRIDGE_DIR="${WAZIR_OLLAMA_BRIDGE_DIR:-/tmp/wazir-ollama-bridge}"
SECCOMP_PROFILE="${WAZIR_HARNESS_SECCOMP:-${SCRIPT_DIR}/seccomp-bwrap-userns.json}"

docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true

# Zero added capabilities, non-root USER 990:990, non-setuid bwrap (--unshare-user),
# no-new-privileges enabled, AppArmor userns-only profile (flatpak), and seccomp enabled.
exec docker run -d \
  --name "$CONTAINER_NAME" \
  --restart unless-stopped \
  --user 990:990 \
  --cap-drop=ALL \
  --security-opt no-new-privileges:true \
  --security-opt apparmor=flatpak \
  --security-opt "seccomp=${SECCOMP_PROFILE}" \
  -p "${BIND_IP}:${BIND_PORT}:2222" \
  -v "${WORKSPACE_HOST_DIR}:/workspace/lorecraft" \
  -v "${OLLAMA_BRIDGE_DIR}:/run/ollama-bridge:ro" \
  "$IMAGE_TAG"
