#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${ROOT_DIR}/work/deb"
OUT_DIR="${ROOT_DIR}/out/deb"
APP_ID="com.setiastro.SetiAstroSuitePro"
NAME="setiastrosuitepro"

usage() {
  cat <<'EOF'
Usage: build_deb.sh [--version VERSION] [--ref REF] [--release RELEASE]
                    [--python-bin PYTHON_BIN] [--dist-tag DIST_TAG]

Builds a .deb for Seti Astro Suite Pro into out/deb/. Run it on (or in a
container of) the distribution you are targeting: the bundled virtual
environment is tied to that distribution's Python.

Options:
  --version     Package version (default: from upstream pyproject at --ref)
  --ref         Upstream git ref (default: main)
  --release     Package revision (default: 1)
  --python-bin  Python executable used to create the venv (default: python3).
                Must be a version supported by upstream (3.10-3.14).
  --dist-tag    Suffix appended to the revision, e.g. ubuntu24.04
                (default: derived from /etc/os-release, e.g. ubuntu24.04)
EOF
}

VERSION=""
REF="main"
RELEASE="1"
PYTHON_BIN="python3"
DIST_TAG=""
MAINTAINER="${DEB_MAINTAINER:-razorbladex401 <razorbladex401@users.noreply.github.com>}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --ref) REF="$2"; shift 2 ;;
    --release) RELEASE="$2"; shift 2 ;;
    --python-bin) PYTHON_BIN="$2"; shift 2 ;;
    --dist-tag) DIST_TAG="$2"; shift 2 ;;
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
need_cmd dpkg-deb
need_cmd sed
need_cmd tar
need_cmd "$PYTHON_BIN"

if [[ -z "$DIST_TAG" ]]; then
  # shellcheck disable=SC1091
  DIST_TAG="$(. /etc/os-release && echo "${ID}${VERSION_ID}")"
fi

PY_MM="$("$PYTHON_BIN" -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
PY_PKG="python${PY_MM}"
case "$PY_MM" in
  3.1[0-4]) ;;
  *) echo "Python ${PY_MM} is not supported by upstream (3.10-3.14)" >&2; exit 1 ;;
esac

rm -rf "$WORK_DIR" "$OUT_DIR"
mkdir -p "$WORK_DIR" "$OUT_DIR"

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

SOURCE_ARCHIVE="${WORK_DIR}/${NAME}-${VERSION}.tar.gz"
"${ROOT_DIR}/scripts/fetch_upstream_source.sh" --version "$VERSION" --ref "$REF" --out "$SOURCE_ARCHIVE"
tar -xzf "$SOURCE_ARCHIVE" -C "$WORK_DIR"
SRC_DIR="${WORK_DIR}/${NAME}-${VERSION}"

# Upstream creates a user-scoped acceleration runtime venv with a plain
# `python -m venv`, which can symlink back to the system default interpreter.
# Force copied interpreter binaries so it keeps the Python it was built with.
sed -i 's|py_cmd + \["-m", "venv", str(p\["venv"\])\]|py_cmd + ["-m", "venv", "--copies", str(p["venv"])]|' \
  "${SRC_DIR}/src/setiastro/saspro/runtime_torch.py"

# Stage the package tree.
PKG_ROOT="${WORK_DIR}/pkgroot"
INSTALL_ROOT="/opt/${NAME}"
VENV="${PKG_ROOT}${INSTALL_ROOT}/venv"
mkdir -p "${PKG_ROOT}${INSTALL_ROOT}"

# Resolve to the real interpreter so pyvenv.cfg `home` is a stable directory
# such as /usr/bin rather than whatever PATH entry (e.g. /usr/sbin) matched.
PYTHON_REAL="$(readlink -f "$(command -v "$PYTHON_BIN")")"
"$PYTHON_REAL" -m venv --copies "$VENV"
"${VENV}/bin/pip" install --upgrade pip setuptools wheel
(cd "$SRC_DIR" && "${VENV}/bin/pip" install .)

# The venv was created inside the staging tree, so scripts and pyvenv.cfg
# contain that prefix. Strip it so they point at the installed location.
grep -rIl --null -F "$PKG_ROOT" "${VENV}/bin" "${VENV}/pyvenv.cfg" \
  | xargs -0 -r sed -i "s|${PKG_ROOT}||g"

# Keep the in-app version in sync with the package version.
BUILD_INFO="$("${VENV}/bin/python3" -c 'import sysconfig; print(sysconfig.get_path("purelib"))')/setiastro/saspro/_generated/build_info.py"
if [[ -f "$BUILD_INFO" ]]; then
  sed -i "s|^APP_VERSION = .*|APP_VERSION = \"${VERSION}\"|" "$BUILD_INFO"
  # Drop the bytecode compiled from the unpatched file so it is not stale.
  rm -rf "$(dirname "$BUILD_INFO")/__pycache__"
fi

if grep -rIl -F "$PKG_ROOT" "${VENV}/bin" "${VENV}/pyvenv.cfg" | grep -q .; then
  echo "Staging path leaked into the venv" >&2
  exit 1
fi

# Child venvs (upstream's acceleration runtime) must use the same Python minor
# version as this venv, not whatever the system default `python3` is.
CHILD_DIR="$(mktemp -d)"
"${VENV}/bin/python${PY_MM}" -m venv --copies --without-pip "${CHILD_DIR}/v"
CHILD_MM="$("${CHILD_DIR}/v/bin/python3" -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
rm -rf "$CHILD_DIR"
if [[ "$CHILD_MM" != "$PY_MM" ]]; then
  echo "Child venv uses Python ${CHILD_MM}, expected ${PY_MM}" >&2
  exit 1
fi

install -Dm0755 "${ROOT_DIR}/packaging/setiastrosuitepro-launcher.sh" "${PKG_ROOT}/usr/bin/${NAME}"
install -Dm0644 "${ROOT_DIR}/packaging/${APP_ID}.desktop" "${PKG_ROOT}/usr/share/applications/${APP_ID}.desktop"
"${ROOT_DIR}/scripts/generate_metainfo.sh" --version "$VERSION" \
  --out "${PKG_ROOT}/usr/share/metainfo/${APP_ID}.metainfo.xml"
chmod 0644 "${PKG_ROOT}/usr/share/metainfo/${APP_ID}.metainfo.xml"

ICON_DIR="${PKG_ROOT}/usr/share/icons/hicolor/512x512/apps"
mkdir -p "$ICON_DIR"
"${VENV}/bin/python3" -c "from PIL import Image; Image.open('${SRC_DIR}/src/setiastro/images/astrosuitepro.png').resize((512, 512), Image.LANCZOS).save('${ICON_DIR}/${APP_ID}.png')"
chmod 0644 "${ICON_DIR}/${APP_ID}.png"

DOC_DIR="${PKG_ROOT}/usr/share/doc/${NAME}"
mkdir -p "$DOC_DIR"
install -m0644 "${SRC_DIR}/README.md" "${DOC_DIR}/README.md"
install -m0644 "${SRC_DIR}/LICENSE" "${DOC_DIR}/copyright"

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "${PKG_ROOT}/usr/share/applications/${APP_ID}.desktop"
fi
if command -v appstreamcli >/dev/null 2>&1; then
  # Warnings come from upstream release notes (plain-text URLs); only errors are fatal.
  APPSTREAM_OUT="$(appstreamcli validate --no-net "${PKG_ROOT}/usr/share/metainfo/${APP_ID}.metainfo.xml" 2>&1 || true)"
  echo "$APPSTREAM_OUT"
  if grep -q '^E:' <<<"$APPSTREAM_OUT"; then
    echo "AppStream metainfo validation failed" >&2
    exit 1
  fi
fi

# Control file. The venv uses the system interpreter's standard library, so the
# matching python3.X must be installed. The libraries below are the ones the Qt
# platform/multimedia plugins in the PyQt6 wheels expect from the system.
INSTALLED_SIZE="$(du -sk "$PKG_ROOT" | cut -f1)"
DEB_VERSION="${VERSION}-${RELEASE}.${DIST_TAG}"
mkdir -p "${PKG_ROOT}/DEBIAN"
cat > "${PKG_ROOT}/DEBIAN/control" <<EOF
Package: ${NAME}
Version: ${DEB_VERSION}
Architecture: amd64
Maintainer: ${MAINTAINER}
Installed-Size: ${INSTALLED_SIZE}
Depends: ${PY_PKG}, libxkbcommon-x11-0, libxcb-cursor0, libxcb-icccm4, libxcb-image0, libxcb-keysyms1, libxcb-render-util0, libxcb-shape0, libxcb-xkb1, libxcb-xinerama0, libgl1, libegl1, libfontconfig1, libdbus-1-3, libwayland-cursor0, libwayland-egl1, libpulse0, libva2, libva-drm2, libglib2.0-0t64 | libglib2.0-0, libgssapi-krb5-2, libgomp1, hicolor-icon-theme
Section: science
Priority: optional
Homepage: https://github.com/setiastro/setiastrosuitepro
Description: Advanced astrophotography toolkit (wrapper package)
 Seti Astro Suite Pro is an astrophotography toolkit for image calibration,
 stacking, registration, photometry, and visualization.
 .
 This package wraps the upstream application and installs it, together with
 its Python dependencies, into a private virtual environment under
 /opt/${NAME}.
EOF

# The venv is entirely package-owned, but running the app as root can add
# __pycache__ files that dpkg does not know about. Clean up on removal.
cat > "${PKG_ROOT}/DEBIAN/postrm" <<'POSTRM'
#!/bin/sh
set -e
case "$1" in
  remove|purge) rm -rf /opt/setiastrosuitepro ;;
esac
exit 0
POSTRM
chmod 0755 "${PKG_ROOT}/DEBIAN/postrm"

DEB_FILE="${OUT_DIR}/${NAME}_${DEB_VERSION}_amd64.deb"
# The payload is mostly incompressible wheels; trade size for build speed.
dpkg-deb --root-owner-group -Zzstd -z10 --build "$PKG_ROOT" "$DEB_FILE"

echo "Build complete. Package written to ${DEB_FILE}"
