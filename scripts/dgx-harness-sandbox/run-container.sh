#!/usr/bin/env bash
set -euo pipefail

IMAGE_TAG="${WAZIR_HARNESS_IMAGE:-wazir-harness-sandbox:v31}"
CONTAINER_NAME="${WAZIR_HARNESS_CONTAINER:-wazir-harness-sshd}"
BIND_IP="${WAZIR_HARNESS_BIND_IP:-127.0.0.1}"
BIND_PORT="${WAZIR_HARNESS_PORT:-2222}"
WORKSPACE_HOST_DIR="${WAZIR_WORKSPACE_HOST_DIR:-/var/lib/wazir/lorecraft-workspace}"
OLLAMA_BRIDGE_DIR="${WAZIR_OLLAMA_BRIDGE_DIR:-/tmp/wazir-ollama-bridge}"

docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true

# Never use --privileged or --cap-add=ALL.
# Drop all capabilities, then add only:
#   - sshd minimum: SETUID, SETGID, CHOWN, DAC_OVERRIDE, SYS_CHROOT, AUDIT_WRITE
#   - setuid bwrap minimum: SYS_ADMIN, NET_ADMIN, SYS_PTRACE, DAC_READ_SEARCH
# apparmor=unconfined and seccomp=unconfined allow bwrap to call mount(MS_SLAVE)
# and pivot_root before dropping all capabilities to 0 and setting NoNewPrivs=1.
exec docker run -d \
  --name "$CONTAINER_NAME" \
  --restart unless-stopped \
  --cap-drop=ALL \
  --cap-add=SETUID \
  --cap-add=SETGID \
  --cap-add=CHOWN \
  --cap-add=DAC_OVERRIDE \
  --cap-add=SYS_CHROOT \
  --cap-add=AUDIT_WRITE \
  --cap-add=SYS_ADMIN \
  --cap-add=NET_ADMIN \
  --cap-add=SYS_PTRACE \
  --cap-add=DAC_READ_SEARCH \
  --security-opt apparmor=unconfined \
  --security-opt seccomp=unconfined \
  -p "${BIND_IP}:${BIND_PORT}:2222" \
  -v "${WORKSPACE_HOST_DIR}:/workspace/lorecraft" \
  -v "${OLLAMA_BRIDGE_DIR}:/run/ollama-bridge:ro" \
  "$IMAGE_TAG"
