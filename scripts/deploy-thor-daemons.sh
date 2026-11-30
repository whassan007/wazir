#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
THOR_SSH="${WAZIR_THOR_SSH:-wael@100.83.18.14}"
THOR_HOST="${WAZIR_THOR_HOST:-100.83.18.14}"
BUNDLE_OUT="/tmp/run-v3-principal-daemon.mjs"

cd "$REPO_ROOT"
npx tsc -b packages/core
npx esbuild scripts/run-v3-principal-daemon.ts \
  --bundle \
  --platform=node \
  --format=esm \
  --external:better-sqlite3 \
  --banner:js='import { createRequire as __wazirCreateRequire } from "node:module"; const require = __wazirCreateRequire(import.meta.url);' \
  --outfile="$BUNDLE_OUT"

scp -q "$BUNDLE_OUT" "${THOR_SSH}:/tmp/run-v3-principal-daemon.mjs"

ssh -o BatchMode=yes "$THOR_SSH" "
  set -euo pipefail
  sudo -n mv /tmp/run-v3-principal-daemon.mjs /opt/wazir/run-v3-principal-daemon.mjs
  sudo -n chown root:root /opt/wazir/run-v3-principal-daemon.mjs
  sudo -n chmod 644 /opt/wazir/run-v3-principal-daemon.mjs
  sudo -n systemctl restart wazir-rekor wazir-gov wazir-orch wazir-ver
  sleep 2
  sudo -n systemctl is-active wazir-rekor wazir-gov wazir-orch wazir-ver
  TOKEN=\$(sudo -n cat /etc/wazir/operator.token | tr -d '[:space:]')
  for port in 3100 4800 4801 4802; do
    code=\$(curl -s -o /dev/null -w '%{http_code}' -H \"Authorization: Bearer \$TOKEN\" \"http://${THOR_HOST}:\${port}/health\")
    echo \"health port=\${port} http=\${code}\"
    if [[ \"\$code\" != \"200\" ]]; then
      echo \"Smoke check failed on port \${port} (http=\${code})\" >&2
      exit 1
    fi
  done
"
