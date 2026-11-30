#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 <version>" >&2
  exit 2
fi

VERSION="$1"
REQUIRED_CHECKS=("ci" "invariants")
KNOWN_FAILURES_FILE="tests/known-failures.json"

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

ERRORS=()

if [ -n "$(git status --porcelain)" ]; then
  ERRORS+=("Working tree is not clean; commit or stash changes before releasing.")
fi

git fetch origin main --quiet || ERRORS+=("Failed to fetch origin/main.")

HEAD_SHA="$(git rev-parse HEAD)"
ORIGIN_MAIN_SHA="$(git rev-parse origin/main 2>/dev/null || echo "")"
if [ -z "$ORIGIN_MAIN_SHA" ] || [ "$HEAD_SHA" != "$ORIGIN_MAIN_SHA" ]; then
  ERRORS+=("HEAD ($HEAD_SHA) does not equal origin/main ($ORIGIN_MAIN_SHA).")
fi

if git rev-parse -q --verify "refs/tags/$VERSION" >/dev/null 2>&1; then
  ERRORS+=("Tag '$VERSION' already exists locally.")
fi

if [ -n "$(git ls-remote --tags origin "refs/tags/$VERSION" 2>/dev/null || true)" ]; then
  ERRORS+=("Tag '$VERSION' already exists on origin.")
fi

REPO_SLUG="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)"
if [ -z "$REPO_SLUG" ]; then
  ERRORS+=("Unable to resolve GitHub repository slug via 'gh repo view'.")
else
  CHECK_RUNS_JSON="$(gh api "repos/${REPO_SLUG}/commits/${HEAD_SHA}/check-runs" 2>/dev/null || true)"
  if [ -z "$CHECK_RUNS_JSON" ]; then
    ERRORS+=("Failed to query GitHub check-runs for SHA ${HEAD_SHA}.")
  else
    CHECK_VERIFY="$(
      node -e '
        const data = JSON.parse(process.argv[1]);
        const required = process.argv.slice(2);
        const runs = Array.isArray(data.check_runs) ? data.check_runs : [];
        const errors = [];
        for (const req of required) {
          const matching = runs.filter((r) => r.name === req);
          if (matching.length === 0) {
            errors.push(`Missing required check-run "${req}" for SHA.`);
            continue;
          }
          const latest = matching[matching.length - 1];
          if (latest.status !== "completed" || latest.conclusion !== "success") {
            errors.push(`Required check-run "${req}" has status=${latest.status}, conclusion=${latest.conclusion} (expected completed/success).`);
          }
        }
        if (errors.length > 0) {
          console.log(errors.join("\n"));
          process.exit(1);
        }
      ' "$CHECK_RUNS_JSON" "${REQUIRED_CHECKS[@]}" 2>&1 || true
    )"
    if [ -n "$CHECK_VERIFY" ]; then
      while IFS= read -r line; do
        [ -n "$line" ] && ERRORS+=("$line")
      done <<< "$CHECK_VERIFY"
    fi
  fi
fi

if [ "${#ERRORS[@]}" -gt 0 ]; then
  echo "REFUSING TO RELEASE $VERSION at $HEAD_SHA:" >&2
  for err in "${ERRORS[@]}"; do
    echo "  - $err" >&2
  done
  exit 1
fi

NOTES="$(
  node -e '
    const fs = require("node:fs");
    const version = process.argv[1];
    const sha = process.argv[2];
    const knownPath = process.argv[3];
    const known = fs.existsSync(knownPath) ? JSON.parse(fs.readFileSync(knownPath, "utf8")) : [];
    const lines = [
      `## Release ${version}`,
      "",
      `- Verified commit: \`${sha}\``,
      "",
      "### Known Failures",
    ];
    if (known.length === 0) {
      lines.push("- None (0 known failures).");
    } else {
      for (const item of known) {
        lines.push(`- \`${item.id}\`: ${item.reason} (since \`${item.since}\`, review by ${item.reviewBy})`);
      }
    }
    console.log(lines.join("\n"));
  ' "$VERSION" "$HEAD_SHA" "$KNOWN_FAILURES_FILE"
)"

git tag -a "$VERSION" -m "Release $VERSION"
git push origin "refs/tags/$VERSION"
gh release create "$VERSION" --verify-tag --title "$VERSION" --notes "$NOTES"

TAG_SHA="$(git rev-parse "refs/tags/$VERSION")"
echo "Released $VERSION tag SHA: $TAG_SHA"
