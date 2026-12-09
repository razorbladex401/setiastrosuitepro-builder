#!/usr/bin/env bash
set -euo pipefail

UPSTREAM_REPO="setiastro/setiastrosuitepro"
MAX_UPSTREAM_RELEASES=5
MAX_BODY_CHARS=15000
WRAPPER_PATHS=(packaging scripts .github/workflows)

usage() {
  cat <<'EOF'
Usage: generate_release_notes.sh --version VERSION --tag TAG --out OUTFILE
                                 [--previous-tag REF] [--previous-version VERSION]

Writes GitHub release notes with two changelogs:
  - Upstream: release notes of Seti Astro Suite Pro versions newer than the
    previously published package, up to VERSION.
  - Wrapper: commits to packaging, scripts, and workflows since the previous
    package release.

The previous release is looked up with `gh` (pkg-v* releases other than TAG).
Requires: gh (authenticated), jq, git with full history and tags.

Environment:
  GH_REPO   this repository as owner/name (default: $GITHUB_REPOSITORY)
EOF
}

VERSION=""
TAG=""
OUTFILE=""
PREV_TAG=""
PREV_VERSION=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --tag) TAG="$2"; shift 2 ;;
    --out) OUTFILE="$2"; shift 2 ;;
    --previous-tag) PREV_TAG="$2"; shift 2 ;;
    --previous-version) PREV_VERSION="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$VERSION" || -z "$TAG" || -z "$OUTFILE" ]]; then
  usage >&2
  exit 2
fi

SELF_REPO="${GH_REPO:-${GITHUB_REPOSITORY:-}}"

if [[ -z "$PREV_TAG" && -n "$SELF_REPO" ]]; then
  PREV_TAG="$(gh release list -R "$SELF_REPO" --limit 100 --json tagName,createdAt \
    | jq -r --arg tag "$TAG" '[.[] | select((.tagName | startswith("pkg-v")) and .tagName != $tag)] | sort_by(.createdAt) | reverse | .[0].tagName // empty')"
fi
if [[ -z "$PREV_VERSION" && "$PREV_TAG" == pkg-v* ]]; then
  PREV_VERSION="${PREV_TAG#pkg-v}"
fi

# True when $1 is a strictly newer version than $2.
version_gt() {
  [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$1" ]]
}

# Upstream tags are plain releases (V2.2.2); packages may carry a .postN suffix.
BASE_VERSION="${VERSION%%.post*}"

trim_body() {
  local body="$1" url="$2"
  if (( ${#body} > MAX_BODY_CHARS )); then
    printf '%s\n\n_(truncated; see the [full release notes](%s))_' "${body:0:MAX_BODY_CHARS}" "$url"
  else
    printf '%s' "$body"
  fi
}

UPSTREAM_JSON="$(gh api "repos/${UPSTREAM_REPO}/releases?per_page=30" 2>/dev/null || echo '[]')"

{
  PACKAGES="RPMs for Fedora 44 and 45, DEBs for Ubuntu 24.04 and 26.04"
  if compgen -G "out/flatpak/*.flatpak" >/dev/null; then
    PACKAGES+=", and a Flatpak bundle"
  fi
  echo "Packages: ${PACKAGES} (x86_64). See the [README](https://github.com/${SELF_REPO:-razorbladex401/setiastrosuitepro-builder}#install) for install instructions and verify downloads with \`SHA256SUMS\`."
  echo

  echo "## Wrapper changes"
  echo
  if [[ -n "$PREV_TAG" ]] && git rev-parse --verify --quiet "${PREV_TAG}^{commit}" >/dev/null; then
    RANGE="${PREV_TAG}..HEAD"
    LOG_LIMIT=30
    echo "Packaging changes since ${PREV_TAG}:"
  else
    RANGE="HEAD"
    LOG_LIMIT=10
    echo "Recent packaging changes:"
  fi
  echo
  WRAPPER_LOG="$(git log --no-merges -n "$LOG_LIMIT" --pretty='- %s (`%h`)' "$RANGE" -- "${WRAPPER_PATHS[@]}")"
  if [[ -n "$WRAPPER_LOG" ]]; then
    echo "$WRAPPER_LOG"
  else
    echo "- No packaging changes."
  fi
  echo

  echo "## Upstream changes (Seti Astro Suite Pro)"
  echo

  # Releases newer than the previous package, up to this version (newest first).
  MATCHES="$(printf '%s' "$UPSTREAM_JSON" | jq -c '.[] | select(.draft | not)' | {
    count=0
    while IFS= read -r rel; do
    (( count < MAX_UPSTREAM_RELEASES )) || continue
    v="$(printf '%s' "$rel" | jq -r '.tag_name | sub("^[vV]"; "")')"
    if version_gt "$v" "$BASE_VERSION"; then
      continue
    fi
    if [[ -n "$PREV_VERSION" ]]; then
      version_gt "$v" "${PREV_VERSION%%.post*}" || continue
    else
      [[ "$v" == "$BASE_VERSION" ]] || continue
    fi
    printf '%s\n' "$rel"
    count=$((count + 1))
    done
  })"

  FALLBACK=""
  if [[ -z "$MATCHES" ]]; then
    FALLBACK="yes"
    MATCHES="$(printf '%s' "$UPSTREAM_JSON" | jq -c '[.[] | select(.draft | not)][0] // empty')"
  fi

  if [[ -z "$MATCHES" ]]; then
    echo "Upstream release notes are unavailable. See https://github.com/${UPSTREAM_REPO}/releases."
  else
    if [[ -n "$FALLBACK" ]]; then
      echo "_No upstream release matched ${VERSION}; showing the latest upstream release._"
      echo
    fi
    FIRST=1
    while IFS= read -r rel; do
      [[ -n "$rel" ]] || continue
      name="$(printf '%s' "$rel" | jq -r '.tag_name')"
      url="$(printf '%s' "$rel" | jq -r '.html_url')"
      date="$(printf '%s' "$rel" | jq -r '(.published_at // .created_at) | split("T")[0]')"
      body="$(printf '%s' "$rel" | jq -r '.body // ""' | tr -d '\r')"
      if (( FIRST )); then
        echo "### [${name}](${url}) (${date})"
        echo
        trim_body "$body" "$url"
        echo
        FIRST=0
      else
        echo
        echo "<details><summary>${name} (${date})</summary>"
        echo
        trim_body "$body" "$url"
        echo
        echo
        echo "</details>"
      fi
    done <<< "$MATCHES"
  fi
} > "$OUTFILE"

echo "Wrote release notes to ${OUTFILE} ($(wc -c < "$OUTFILE") bytes)"
