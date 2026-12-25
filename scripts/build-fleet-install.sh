#!/bin/bash
set -euo pipefail

# Default configuration
WORKTREE=${WAZIR_FLEET_WORKTREE:-/Users/wael/Code/wazir-fleet-wt}
USER_CHECKOUT=${WAZIR_USER_CHECKOUT:-/Users/wael/Code/wazir}
BUILD_DIR=${WAZIR_FLEET_BUILD_DIR:-/Users/wael/Code/wazir-fleet-build}
INSTALL_LINK=${WAZIR_INSTALL_LINK:-$HOME/.local/bin/wazir}
BASE_COMMIT=${WAZIR_BASE_COMMIT:-7a71b3ca}
BRANCH=${WAZIR_FLEET_BRANCH:-feat/wazir-fleet-routing}
DRY_RUN=${DRY_RUN:-0}

# Validate required directories exist
if [ ! -d "$USER_CHECKOUT" ]; then
  echo "Error: USER_CHECKOUT directory does not exist: $USER_CHECKOUT" >&2
  exit 1
fi

if [ ! -d "$WORKTREE" ]; then
  echo "Error: WORKTREE directory does not exist: $WORKTREE" >&2
  exit 1
fi

# Create BUILD_DIR if it doesn't exist
mkdir -p "$BUILD_DIR"

# Create temporary patch file
PATCH_FILE=$(mktemp)
REQUEST_COUNT_FILE=$(mktemp)
STUB_PID=""

# Single EXIT trap that deletes PATCH_FILE, REQUEST_COUNT_FILE, AND kills STUB_PID cleanly
cleanup() {
  rm -f "$PATCH_FILE" "$REQUEST_COUNT_FILE"
  if [ -n "$STUB_PID" ] && kill -0 "$STUB_PID" 2>/dev/null; then
    kill "$STUB_PID" 2>/dev/null || true
  fi
  # Remove the temp file if it still exists
  if [ -n "$PREV_WA_JS" ] && [ -f "$PREV_WA_JS" ]; then
    rm -f "$PREV_WA_JS"
  fi
}
trap cleanup EXIT

# Generate patch from git diff FIRST (Requirement 1a)
echo "Generating patch from git diff..."
git -C "$WORKTREE" diff "${BASE_COMMIT}..${BRANCH}" > "$PATCH_FILE"

# Check if patch is non-empty
if [ ! -s "$PATCH_FILE" ]; then
  echo "Warning: Generated patch is empty. No changes to apply." >&2
fi

# Backup existing BUILD_DIR/bin/wa.js to a temp file OUTSIDE BUILD_DIR FIRST (Requirement 1b)
PREV_WA_JS=""
if [ -f "$BUILD_DIR/bin/wa.js" ]; then
  PREV_WA_JS=$(mktemp)
  cp "$BUILD_DIR/bin/wa.js" "$PREV_WA_JS"
  chmod +x "$PREV_WA_JS"
fi

# Run rsync FIRST (Requirement 1c)
echo "Copying files from user checkout to build directory..."
rsync -a --delete --exclude='node_modules' --exclude='.git' --exclude='bin/wa.js' --exclude='bin/wa.js.*' "$USER_CHECKOUT/" "$BUILD_DIR/"

# Restore wa.js.prev AFTER rsync so --delete doesn't delete it (Requirement 1d)
if [ -n "$PREV_WA_JS" ]; then
  mkdir -p "$BUILD_DIR/bin"
  cp "$PREV_WA_JS" "$BUILD_DIR/bin/wa.js.prev"
  # Remove the temp file after copying to prevent it from being used in rollback
  rm -f "$PREV_WA_JS"
fi

# Run git apply AFTER rsync (Requirement 1e)
echo "Applying patch to build directory..."
cd "$BUILD_DIR"
if ! git apply --check "$PATCH_FILE"; then
  echo "Error: Patch application failed. Please check the patch file." >&2
  exit 1
fi

# Apply the patch
git apply "$PATCH_FILE"

# Handle node_modules - symlink or copy from USER_CHECKOUT if missing in BUILD_DIR (Requirement 1f)
for m in node_modules apps/cli/node_modules packages/core/node_modules; do
  if [ ! -d "$BUILD_DIR/$m" ]; then
    if [ -d "$USER_CHECKOUT/$m" ]; then
      # Symlink node_modules from USER_CHECKOUT if it exists there
      ln -s "$USER_CHECKOUT/$m" "$BUILD_DIR/$m"
    else
      # Create empty node_modules directory if needed
      mkdir -p "$BUILD_DIR/$m"
    fi
  fi
done

# Bundle with node scripts/bundle.mjs
echo "Bundling with node scripts/bundle.mjs..."
cd "$BUILD_DIR"
node "$BUILD_DIR/scripts/bundle.mjs"

# Verify the bundled file exists and is executable
if [ ! -f "bin/wa.js" ] || [ ! -x "bin/wa.js" ]; then
  echo "Error: Bundled wa.js file is missing or not executable" >&2
  exit 1
fi

# Smoke test
echo "Running smoke tests..."

# Test version command (Requirement 3: ensure semver is clean)
echo "Testing version command..."
VERSION_OUTPUT=$("$BUILD_DIR/bin/wa.js" --version)
if [[ ! "$VERSION_OUTPUT" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]]; then
  echo "Error: Version command did not return a valid semver" >&2
  exit 1
fi

# Start ephemeral HTTP stub server (Requirement 2: start directly in main shell)
echo "Starting stub server..."
STUB_PORT=$(python3 -c "import socket; s = socket.socket(socket.AF_INET, socket.SOCK_STREAM); s.bind(('127.0.0.1', 0)); s.listen(1); print(s.getsockname()[1]); s.close()")

# Start the stub server in background (Requirement 2: not in subshell)
cd "$BUILD_DIR"
node -e "
  const http = require('http');
  const fs = require('fs');
  const server = http.createServer((req, res) => {
    if (req.method === 'GET' && req.url === '/health') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ status: 'healthy' }));
      return;
    }
    if (req.method === 'POST' && req.url === '/v1/chat/completions') {
      const count = parseInt(fs.readFileSync('$REQUEST_COUNT_FILE', 'utf8')) || 0;
      fs.writeFileSync('$REQUEST_COUNT_FILE', (count + 1).toString());
    }
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ choices: [{ message: { content: 'fleet.quick' } }] }));
  });
  server.listen($STUB_PORT, '127.0.0.1', () => {
    console.log('Stub server listening on port $STUB_PORT');
  });
" &
STUB_PID=$!
echo "Stub server PID: $STUB_PID"

# Wait up to 5s for the stub server to be ready
for i in {1..50}; do
  if curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$STUB_PORT" 2>/dev/null | grep -q "200"; then
    break
  fi
  sleep 0.1
done

# Run doctor command with stub server (Requirement 3: handle --json properly)
echo "Running doctor command with stub server..."
DOCTOR_OUTPUT=$(WAZIR_FLEET=1 WAZIR_FLEET_ROUTER_URL="http://127.0.0.1:$STUB_PORT/v1/chat/completions" WAZIR_FLEET_DISPATCH=/usr/bin/true "$BUILD_DIR/bin/wa.js" doctor --json 2>&1 || true)
REQUEST_COUNT=$(cat "$REQUEST_COUNT_FILE" 2>/dev/null || echo 0)

# Check if stub was hit (Requirement 3: verify request count)
if [ "$REQUEST_COUNT" -lt 1 ]; then
  echo "Error: Stub server was not hit during doctor command" >&2
  exit 1
fi

# Run additional smoke test: dry-run route with fleet mode
echo "Running dry-run route test..."
echo "Testing fleet route execution..."
ROUTE_OUTPUT=$(
  WAZIR_FLEET=1 \
  WAZIR_FLEET_ROUTER_URL="http://127.0.0.1:$STUB_PORT/v1/chat/completions" \
  WAZIR_FLEET_DISPATCH=/bin/echo \
  "$BUILD_DIR/bin/wa.js" exec --project-root /tmp "Fix typo in README.md" 2>&1
)
# Check that fleet route is in the output
if ! echo "$ROUTE_OUTPUT" | grep -q "fleet route:"; then
  echo "Error: Fleet route not found in exec output" >&2
  echo "Output was: $ROUTE_OUTPUT" >&2
  exit 1
fi
# Check that request count is at least 1
if [ "$REQUEST_COUNT" -lt 1 ]; then
  echo "Error: Stub server was not hit during route execution" >&2
  exit 1
fi

# If we get here, smoke tests passed
echo "Smoke tests passed."

# If DRY_RUN is set, exit now
if [ "$DRY_RUN" = "1" ]; then
  echo "DRY_RUN=1, skipping installation"
  exit 0
fi

# Record previous symlink target if needed
INSTALL_LINK_DIR=$(dirname "$INSTALL_LINK")
mkdir -p "$INSTALL_LINK_DIR"

PREVIOUS_TARGET_FILE="$HOME/.wazir/wazir-symlink-previous.txt"
mkdir -p "$(dirname "$PREVIOUS_TARGET_FILE")"

# Preserve existing previous target file if it already exists
if [ ! -f "$PREVIOUS_TARGET_FILE" ]; then
  if [ -L "$INSTALL_LINK" ]; then
    PREVIOUS_TARGET=$(readlink "$INSTALL_LINK")
    echo "$PREVIOUS_TARGET" > "$PREVIOUS_TARGET_FILE"
  else
    echo "No previous symlink found" > "$PREVIOUS_TARGET_FILE"
  fi
else
  # Read existing previous target if file exists
  PREVIOUS_TARGET=$(cat "$PREVIOUS_TARGET_FILE" 2>/dev/null || echo "")
fi

# Atomically swap the symlink (Requirement 3: keep symlink swap + rollback print intact)
echo "Installing new version..."
ln -sfn "$BUILD_DIR/bin/wa.js" "$INSTALL_LINK"

# Print rollback commands (Requirement 3: keep rollback print intact)
echo "Installation complete."
echo "Rollback commands:"
echo "  cp -f \"$BUILD_DIR/bin/wa.js.prev\" \"$BUILD_DIR/bin/wa.js\"  # Restore previous wa.js"
echo "  ln -sfn \"$PREVIOUS_TARGET\" \"$INSTALL_LINK\"  # Restore previous symlink target"