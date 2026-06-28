#!/usr/bin/env bash
# Ficus Ave release script
# Usage: ./scripts/release.sh [patch|minor|major] [--dry-run]
#
# Requires:
#   - git (clean working tree)
#   - gh (authenticated)
#   - jq
#   - npm OR pip (detected from project type)
#
# Env vars:
#   REGISTRY  npm | pypi | none  (default: auto-detect)

set -euo pipefail

# ── arguments ─────────────────────────────────────────────────────────────────

BUMP="${1:-patch}"
DRY_RUN=false

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=true ;;
    patch|minor|major) BUMP="$arg" ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

log()  { echo "[release] $*"; }
die()  { echo "[release] ERROR: $*" >&2; exit 1; }
run()  { if $DRY_RUN; then echo "[dry-run] $*"; else "$@"; fi; }

# ── pre-flight ─────────────────────────────────────────────────────────────────

command -v git >/dev/null 2>&1 || die "git not found"
command -v gh  >/dev/null 2>&1 || die "gh not found"
command -v jq  >/dev/null 2>&1 || die "jq not found"

# Must be run from repo root
[[ -d .git ]] || die "Not in a git repository root"

# Clean working tree required
if [[ -n "$(git status --porcelain)" ]]; then
  die "Working tree is dirty. Commit or stash changes before releasing."
fi

# Must be on main
CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [[ "$CURRENT_BRANCH" != "main" ]]; then
  die "Must release from main branch (currently on '$CURRENT_BRANCH')"
fi

# Pull latest
run git pull --ff-only origin main

# ── detect registry ────────────────────────────────────────────────────────────

REGISTRY="${REGISTRY:-}"
if [[ -z "$REGISTRY" ]]; then
  if [[ -f package.json ]]; then
    REGISTRY="npm"
  elif [[ -f pyproject.toml ]] || [[ -f setup.py ]]; then
    REGISTRY="pypi"
  else
    REGISTRY="none"
  fi
fi

log "Registry: $REGISTRY"

# ── bump version ───────────────────────────────────────────────────────────────

bump_semver() {
  local version="$1" bump="$2"
  local major minor patch
  IFS='.' read -r major minor patch <<< "${version#v}"
  case "$bump" in
    major) echo "$((major + 1)).0.0" ;;
    minor) echo "${major}.$((minor + 1)).0" ;;
    patch) echo "${major}.${minor}.$((patch + 1))" ;;
    *) die "Unknown bump type: $bump" ;;
  esac
}

case "$REGISTRY" in
  npm)
    CURRENT_VERSION=$(jq -r .version package.json)
    NEW_VERSION=$(bump_semver "$CURRENT_VERSION" "$BUMP")
    log "Bumping $CURRENT_VERSION -> $NEW_VERSION (package.json)"
    run jq --arg v "$NEW_VERSION" '.version = $v' package.json > package.json.tmp
    if ! $DRY_RUN; then mv package.json.tmp package.json; fi
    ;;

  pypi)
    # Supports pyproject.toml [tool.poetry] or [project] tables
    if grep -q '^\[tool\.poetry\]' pyproject.toml 2>/dev/null; then
      CURRENT_VERSION=$(grep '^version' pyproject.toml | head -1 | sed 's/version = "\(.*\)"/\1/')
      NEW_VERSION=$(bump_semver "$CURRENT_VERSION" "$BUMP")
      log "Bumping $CURRENT_VERSION -> $NEW_VERSION (pyproject.toml)"
      run sed -i.bak "0,/^version = \".*\"/s//version = \"$NEW_VERSION\"/" pyproject.toml
      if ! $DRY_RUN; then rm -f pyproject.toml.bak; fi
    elif grep -q '^\[project\]' pyproject.toml 2>/dev/null; then
      CURRENT_VERSION=$(grep '^version' pyproject.toml | head -1 | sed 's/version = "\(.*\)"/\1/')
      NEW_VERSION=$(bump_semver "$CURRENT_VERSION" "$BUMP")
      log "Bumping $CURRENT_VERSION -> $NEW_VERSION (pyproject.toml)"
      run sed -i.bak "0,/^version = \".*\"/s//version = \"$NEW_VERSION\"/" pyproject.toml
      if ! $DRY_RUN; then rm -f pyproject.toml.bak; fi
    else
      die "Cannot parse version from pyproject.toml. Set version manually."
    fi
    ;;

  none)
    # Read/write a plain VERSION file
    if [[ -f VERSION ]]; then
      CURRENT_VERSION=$(cat VERSION | tr -d '[:space:]')
    else
      CURRENT_VERSION="0.0.0"
    fi
    NEW_VERSION=$(bump_semver "$CURRENT_VERSION" "$BUMP")
    log "Bumping $CURRENT_VERSION -> $NEW_VERSION (VERSION file)"
    run bash -c "echo '$NEW_VERSION' > VERSION"
    ;;
esac

TAG="v${NEW_VERSION}"

# ── generate changelog ─────────────────────────────────────────────────────────

PREV_TAG=$(git describe --tags --abbrev=0 2>/dev/null || echo "")

if [[ -n "$PREV_TAG" ]]; then
  RAW_LOG=$(git log --pretty=format:"%s" "${PREV_TAG}..HEAD")
else
  RAW_LOG=$(git log --pretty=format:"%s" HEAD)
fi

# Categorize by conventional commit prefix
section() {
  local prefix="$1" label="$2"
  local lines
  lines=$(echo "$RAW_LOG" | grep -E "^${prefix}(\(.+\))?!?: " || true)
  if [[ -n "$lines" ]]; then
    echo ""
    echo "### $label"
    echo "$lines" | sed "s/^${prefix}[^:]*: /- /"
  fi
}

BREAKING=$(echo "$RAW_LOG" | grep -E "^[a-z]+(\(.+\))?!: " || true)
CHANGELOG=""
if [[ -n "$BREAKING" ]]; then
  CHANGELOG+=$'\n### Breaking Changes\n'
  CHANGELOG+=$(echo "$BREAKING" | sed 's/^[^:]*: /- /')
fi
CHANGELOG+=$(section "feat"     "Features")
CHANGELOG+=$(section "fix"      "Bug Fixes")
CHANGELOG+=$(section "perf"     "Performance")
CHANGELOG+=$(section "refactor" "Refactoring")
CHANGELOG+=$(section "docs"     "Documentation")
CHANGELOG+=$(section "chore"    "Maintenance")

# Fallback: list all commits if no conventional format found
if [[ -z "$(echo "$CHANGELOG" | tr -d '[:space:]')" ]]; then
  CHANGELOG=$(echo "$RAW_LOG" | sed 's/^/- /')
fi

log "Changelog:"
echo "$CHANGELOG"

# ── commit, tag, push ──────────────────────────────────────────────────────────

case "$REGISTRY" in
  npm)
    run git add package.json
    ;;
  pypi)
    run git add pyproject.toml
    ;;
  none)
    run git add VERSION
    ;;
esac

run git commit -m "chore: release ${TAG}"
run git tag -a "$TAG" -m "Release ${TAG}"
run git push origin main
run git push origin "$TAG"

# ── create GitHub release ──────────────────────────────────────────────────────

RELEASE_NOTES="## What's Changed${CHANGELOG}"

if [[ -n "$PREV_TAG" ]]; then
  COMPARE_URL="$(gh repo view --json url -q .url)/compare/${PREV_TAG}...${TAG}"
  RELEASE_NOTES+=$'\n\n'"**Full Changelog:** ${COMPARE_URL}"
fi

log "Creating GitHub release $TAG"
if $DRY_RUN; then
  echo "[dry-run] gh release create $TAG --title \"$TAG\" --notes \"...\""
else
  gh release create "$TAG" \
    --title "$TAG" \
    --notes "$RELEASE_NOTES"
fi

# ── publish to registry ────────────────────────────────────────────────────────

case "$REGISTRY" in
  npm)
    log "Publishing to npm"
    run npm publish --access public
    ;;

  pypi)
    log "Publishing to PyPI"
    if command -v uv >/dev/null 2>&1; then
      run uv build
      run uv publish
    elif command -v python >/dev/null 2>&1; then
      run python -m build
      run python -m twine upload dist/*
    else
      die "Neither uv nor python found for PyPI publish"
    fi
    ;;

  none)
    log "No registry configured — skipping publish"
    ;;
esac

# ── done ──────────────────────────────────────────────────────────────────────

log "Released ${TAG} successfully."
if $DRY_RUN; then
  log "(dry-run mode — no changes were made)"
fi
