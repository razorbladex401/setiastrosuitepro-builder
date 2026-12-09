#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
  cat <<'EOF'
Usage: generate_metainfo.sh --version VERSION --out OUTFILE

Renders packaging/com.setiastro.SetiAstroSuitePro.metainfo.xml.in with release
notes taken from the latest upstream GitHub releases. Falls back to a single
generic release entry when the GitHub API is unavailable.
EOF
}

VERSION=""
OUTFILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --out) OUTFILE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$VERSION" || -z "$OUTFILE" ]]; then
  usage >&2
  exit 2
fi

TEMPLATE="${ROOT_DIR}/packaging/com.setiastro.SetiAstroSuitePro.metainfo.xml.in"
RELEASES_XML=""

if command -v jq >/dev/null 2>&1 && command -v curl >/dev/null 2>&1; then
  echo "[Metainfo] Fetching upstream releases for changelog..."
  RELEASES_JSON="$(curl --fail --silent --show-error 'https://api.github.com/repos/setiastro/setiastrosuitepro/releases?per_page=10' 2>/dev/null || echo '[]')"

  while IFS= read -r release_line; do
    [[ -n "$release_line" ]] || continue
    TAG="$(printf '%s' "$release_line" | jq -r '.tag_name')"
    DATE="$(printf '%s' "$release_line" | jq -r '.published_at // .created_at' | cut -d'T' -f1)"
    BODY="$(printf '%s' "$release_line" | jq -r '.body // "" | split("\n")[:5] | join(" ")' | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"

    if [[ -n "$TAG" && -n "$DATE" ]]; then
      RELEASES_XML+="    <release version=\"${TAG#V}\" date=\"${DATE}\">"
      if [[ -n "$BODY" && "$BODY" != "null" ]]; then
        RELEASES_XML+="
      <description><p>${BODY}</p></description>"
      fi
      RELEASES_XML+="
    </release>
"
    fi
  done < <(printf '%s' "$RELEASES_JSON" | jq -c '.[]' 2>/dev/null || true)
fi

if [[ -z "$RELEASES_XML" ]]; then
  RELEASES_XML="    <release version=\"${VERSION}\" date=\"$(date -u +%Y-%m-%d)\">
      <description><p>Build of Seti Astro Suite Pro version ${VERSION}</p></description>
    </release>
"
fi

mkdir -p "$(dirname "$OUTFILE")"
RELEASES_FILE="$(mktemp)"
trap 'rm -f "$RELEASES_FILE"' EXIT
printf '%s' "$RELEASES_XML" > "$RELEASES_FILE"

# sed's `r` copies the file verbatim, avoiding `&` replacement pitfalls.
sed -e "/@RELEASES_XML@/{r ${RELEASES_FILE}" -e 'd}' "$TEMPLATE" > "$OUTFILE"
echo "[Metainfo] Wrote ${OUTFILE}"
