#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOPDIR="${ROOT_DIR}/work/rpm"
OUT_DIR="${ROOT_DIR}/out/rpm"
APP_ID="com.setiastro.SetiAstroSuitePro"

usage() {
  cat <<'EOF'
Usage: build_rpm.sh [--version VERSION] [--ref REF] [--release RELEASE]
                    [--python-version PYTHON_VERSION]

Builds source and binary RPMs for Seti Astro Suite Pro into out/rpm/.

Options:
  --version         Package version (default: from upstream pyproject at --ref)
  --ref             Upstream git ref (default: main)
  --release         RPM release string without dist tag (default: 1)
  --python-version  Python minor version for the bundled venv, e.g. 3.14.
                    Must be supported by upstream (3.10-3.14) and installed as
                    pythonX.Y (default: 3.14)
EOF
}

VERSION=""
REF="main"
RELEASE="1"
PYTHON_VERSION="3.14"
MAINTAINER="${RPM_MAINTAINER:-razorbladex401 <razorbladex401@users.noreply.github.com>}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --ref) REF="$2"; shift 2 ;;
    --release) RELEASE="$2"; shift 2 ;;
    --python-version) PYTHON_VERSION="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required command: $1" >&2
    exit 1
  fi
}

need_cmd git
need_cmd rpmbuild
need_cmd sed
need_cmd grep
need_cmd tar
need_cmd "python${PYTHON_VERSION}"

rm -rf "$TOPDIR" "$OUT_DIR"
mkdir -p "${TOPDIR}"/{SOURCES,SPECS,BUILD,RPMS,SRPMS} "$OUT_DIR"

if [[ -z "$VERSION" ]]; then
  TMP_CLONE="$(mktemp -d)"
  trap 'rm -rf "$TMP_CLONE"' EXIT

  git clone --depth 1 --branch "$REF" https://github.com/setiastro/setiastrosuitepro.git "$TMP_CLONE" 2>/dev/null || {
    git clone --depth 1 https://github.com/setiastro/setiastrosuitepro.git "$TMP_CLONE"
    git -C "$TMP_CLONE" checkout "$REF"
  }

  VERSION="$(grep -E '^version\s*=\s*"' "$TMP_CLONE/pyproject.toml" | head -n1 | sed -E 's/.*"([^"]+)".*/\1/')"
  if [[ -z "$VERSION" ]]; then
    echo "Unable to determine version from upstream pyproject.toml" >&2
    exit 1
  fi
fi

"${ROOT_DIR}/scripts/fetch_upstream_source.sh" \
  --version "$VERSION" \
  --ref "$REF" \
  --out "${TOPDIR}/SOURCES/setiastrosuitepro-${VERSION}.tar.gz"

cp "${ROOT_DIR}/packaging/${APP_ID}.desktop" "${TOPDIR}/SOURCES/"
cp "${ROOT_DIR}/packaging/setiastrosuitepro-launcher.sh" "${TOPDIR}/SOURCES/"
"${ROOT_DIR}/scripts/generate_metainfo.sh" \
  --version "$VERSION" \
  --out "${TOPDIR}/SOURCES/${APP_ID}.metainfo.xml"

SPEC_FILE="${TOPDIR}/SPECS/setiastrosuitepro.spec"
sed \
  -e "s|@VERSION@|${VERSION}|g" \
  -e "s|@RELEASE@|${RELEASE}|g" \
  -e "s|@PYTHON_VERSION@|${PYTHON_VERSION}|g" \
  -e "s|@CHANGELOG_DATE@|$(LC_ALL=C date -u '+%a %b %d %Y')|g" \
  -e "s|@MAINTAINER@|${MAINTAINER}|g" \
  "${ROOT_DIR}/packaging/setiastrosuitepro.spec.in" > "$SPEC_FILE"

rpmbuild -ba --define "_topdir ${TOPDIR}" "$SPEC_FILE"

find "${TOPDIR}/RPMS" "${TOPDIR}/SRPMS" -type f -name '*.rpm' -exec cp -v {} "$OUT_DIR/" \;

echo "Build complete. RPMs copied to ${OUT_DIR}/"
