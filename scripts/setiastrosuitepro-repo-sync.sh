#!/usr/bin/env bash
set -euo pipefail

# Keeps a local yum/dnf repository with the latest Seti Astro Suite Pro RPM for
# this Fedora release, downloaded from the GitHub releases of this project.
#
#   sudo ./setiastrosuitepro-repo-sync.sh install     set everything up (also runs one sync)
#   sudo setiastrosuitepro-repo-sync sync             download latest RPM, refresh repo (cron runs this)
#   sudo setiastrosuitepro-repo-sync uninstall        remove cron job, repo file and script
#
# After `install`, `sudo dnf install setiastrosuitepro` and `sudo dnf upgrade`
# use the local repository.

GITHUB_REPO="${GITHUB_REPO:-razorbladex401/setiastrosuitepro-builder}"
REPO_DIR="${REPO_DIR:-/opt/setiastrosuitepro-repo}"
REPO_ID="setiastrosuitepro-local"
REPO_FILE="/etc/yum.repos.d/${REPO_ID}.repo"
CRON_FILE="/etc/cron.d/setiastrosuitepro-repo-sync"
LOGROTATE_FILE="/etc/logrotate.d/setiastrosuitepro-repo-sync"
LOG_FILE="/var/log/setiastrosuitepro-repo-sync.log"
INSTALL_PATH="/usr/local/sbin/setiastrosuitepro-repo-sync"
LOCK_FILE="/run/setiastrosuitepro-repo-sync.lock"
KEEP_VERSIONS="${KEEP_VERSIONS:-5}"
PKG_NAME="setiastrosuitepro"

usage() {
  cat <<EOF
Usage: $(basename "$0") [install|sync|uninstall] [options]

Commands:
  install     Install prerequisites, copy this script to ${INSTALL_PATH},
              write ${REPO_FILE}, add a daily cron job, and run a first sync.
  sync        Download the newest RPM for this Fedora release into ${REPO_DIR}
              and refresh the repository metadata (default command).
  uninstall   Remove the cron job, logrotate config, repo file and installed
              script. The repository directory is kept unless --purge is given.

Options:
  --no-gpg    (install) Write gpgcheck=0 into the repo file and skip signature
              verification. Checksums are still verified.
  --purge     (uninstall) Also delete ${REPO_DIR}.
  -h, --help  Show this help.

Environment:
  GITHUB_REPO     owner/name of the releases to follow (default: ${GITHUB_REPO})
  REPO_DIR        repository directory (default: ${REPO_DIR})
  KEEP_VERSIONS   number of RPM files to keep (default: ${KEEP_VERSIONS})
  GITHUB_TOKEN    optional token to avoid GitHub API rate limits
EOF
}

log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

require_root() {
  [[ "$(id -u)" -eq 0 ]] || die "This script must run as root (use sudo)."
}

pkg_manager() {
  if command -v dnf >/dev/null 2>&1; then
    echo dnf
  elif command -v yum >/dev/null 2>&1; then
    echo yum
  else
    die "Neither dnf nor yum was found; this script supports RPM-based distributions only."
  fi
}

# Installs the given packages when the matching command is missing.
# Arguments are "command:package" pairs.
ensure_prereqs() {
  local missing=() pair cmd pkg pm
  for pair in "$@"; do
    cmd="${pair%%:*}"
    pkg="${pair##*:}"
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$pkg")
  done
  if (( ${#missing[@]} )); then
    pm="$(pkg_manager)"
    log "Installing prerequisites: ${missing[*]}"
    "$pm" -y install "${missing[@]}"
  fi
}

SYNC_PREREQS=(createrepo_c:createrepo_c curl:curl jq:jq rpmkeys:rpm sha256sum:coreutils flock:util-linux)

api_get() {
  local auth=()
  [[ -n "${GITHUB_TOKEN:-}" ]] && auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
  curl -fsSL --retry 3 --retry-delay 5 -H 'Accept: application/vnd.github+json' "${auth[@]}" "$1"
}

write_repo_file() {
  local gpgcheck="$1"
  cat > "$REPO_FILE" <<EOF
[${REPO_ID}]
name=Seti Astro Suite Pro (local repository)
baseurl=file://${REPO_DIR}
enabled=1
gpgcheck=${gpgcheck}
repo_gpgcheck=0
gpgkey=file://${REPO_DIR}/public.gpg
metadata_expire=0
skip_if_unavailable=False
EOF
  chmod 0644 "$REPO_FILE"
}

repo_gpgcheck_enabled() {
  [[ -f "$REPO_FILE" ]] && grep -qE '^gpgcheck=1$' "$REPO_FILE"
}

verify_signature() {
  local rpm_file="$1" key_file="$2" db out
  db="$(mktemp -d)"
  rpmkeys --dbpath "$db" --import "$key_file"
  out="$(rpmkeys --dbpath "$db" --checksig "$rpm_file" 2>&1)" || {
    rm -rf "$db"
    log "Signature check output: $out" >&2
    return 1
  }
  rm -rf "$db"
}

sync_repo() {
  require_root
  exec 9>"$LOCK_FILE"
  flock -n 9 || die "Another sync is already running."

  ensure_prereqs "${SYNC_PREREQS[@]}"

  [[ "$(uname -m)" == "x86_64" ]] || die "Only x86_64 packages are published."
  local fedora dist
  fedora="$(rpm -E %fedora)"
  [[ "$fedora" =~ ^[0-9]+$ ]] || die "Could not determine the Fedora release (rpm -E %fedora gave '${fedora}')."
  dist="fc${fedora}"

  log "Looking for the latest ${dist} RPM in ${GITHUB_REPO} releases"
  local releases rel
  releases="$(api_get "https://api.github.com/repos/${GITHUB_REPO}/releases?per_page=30")"
  rel="$(jq -c --arg d ".${dist}.x86_64.rpm" '
      [ .[] | select((.draft | not) and (.prerelease | not) and (.tag_name | startswith("pkg-v")))
        | select(any(.assets[]; .name | endswith($d))) ][0] // empty' <<<"$releases")"
  [[ -n "$rel" ]] || die "No published release has an RPM for ${dist}."

  local tag name url sums_url key_url
  tag="$(jq -r '.tag_name' <<<"$rel")"
  name="$(jq -r --arg d ".${dist}.x86_64.rpm" '.assets[] | select(.name | endswith($d)) | .name' <<<"$rel" | head -n1)"
  url="$(jq -r --arg n "$name" '.assets[] | select(.name == $n) | .browser_download_url' <<<"$rel")"
  sums_url="$(jq -r '.assets[] | select(.name == "SHA256SUMS") | .browser_download_url' <<<"$rel")"
  key_url="$(jq -r '.assets[] | select(.name == "public.gpg") | .browser_download_url' <<<"$rel")"
  [[ -n "$sums_url" ]] || die "Release ${tag} has no SHA256SUMS asset."

  mkdir -p "$REPO_DIR"
  chmod 0755 "$REPO_DIR"

  local gpg_on=0
  repo_gpgcheck_enabled && gpg_on=1

  if [[ -f "${REPO_DIR}/${name}" && -d "${REPO_DIR}/repodata" ]]; then
    log "${name} is already in ${REPO_DIR}; nothing to do."
    return 0
  fi

  if [[ ! -f "${REPO_DIR}/${name}" ]]; then
    local expected part sums
    sums="$(api_get "$sums_url")"
    expected="$(awk -v n="$name" '$2 == n || $2 == "*" n {print $1; exit}' <<<"$sums")"
    [[ -n "$expected" ]] || die "No checksum for ${name} in SHA256SUMS."

    part="${REPO_DIR}/.${name}.part"
    log "Downloading ${name} (release ${tag})"
    # Show progress only on an interactive terminal so cron logs stay readable.
    local progress=(-sS)
    [[ -t 1 ]] && progress=()
    curl -fL "${progress[@]}" --retry 5 --retry-delay 10 -C - -o "$part" "$url" \
      || { rm -f "$part"; die "Download failed."; }

    if [[ "$(sha256sum "$part" | awk '{print $1}')" != "$expected" ]]; then
      rm -f "$part"
      die "Checksum mismatch for ${name}; discarded the download."
    fi

    if (( gpg_on )); then
      [[ -n "$key_url" ]] || { rm -f "$part"; die "Release ${tag} has no public.gpg asset; cannot verify the signature."; }
      local key_tmp
      key_tmp="$(mktemp)"
      curl -fsSL --retry 3 -o "$key_tmp" "$key_url"
      if ! verify_signature "$part" "$key_tmp"; then
        rm -f "$part" "$key_tmp"
        die "GPG signature check failed for ${name}; discarded the download."
      fi
      install -m 0644 "$key_tmp" "${REPO_DIR}/public.gpg"
      rm -f "$key_tmp"
    elif [[ -n "$key_url" ]]; then
      curl -fsSL --retry 3 -o "${REPO_DIR}/public.gpg" "$key_url" || true
    fi

    chmod 0644 "$part"
    mv -f "$part" "${REPO_DIR}/${name}"
    log "Saved ${REPO_DIR}/${name}"
  fi

  # Keep only the newest KEEP_VERSIONS RPMs.
  local old
  while IFS= read -r old; do
    [[ -n "$old" ]] || continue
    log "Removing old package ${old}"
    rm -f "${REPO_DIR}/${old}"
  done < <(cd "$REPO_DIR" && ls -1 "${PKG_NAME}"-*.rpm 2>/dev/null | sort -V | head -n "-${KEEP_VERSIONS}")

  log "Refreshing repository metadata"
  createrepo_c --quiet --update "$REPO_DIR"
  log "Done. Run 'sudo dnf upgrade ${PKG_NAME}' (or 'dnf install') to use it."
}

install_all() {
  require_root
  local gpgcheck=1
  [[ "${1:-}" == "--no-gpg" ]] && gpgcheck=0

  ensure_prereqs cron:cronie "${SYNC_PREREQS[@]}"

  mkdir -p "$REPO_DIR"
  chmod 0755 "$REPO_DIR"

  local self
  self="$(readlink -f "${BASH_SOURCE[0]}")"
  if [[ "$self" != "$INSTALL_PATH" ]]; then
    install -m 0755 "$self" "$INSTALL_PATH"
  fi

  write_repo_file "$gpgcheck"

  # Staggered start so many machines don't hit GitHub at the same minute.
  local minute=$(( RANDOM % 60 ))
  cat > "$CRON_FILE" <<EOF
# Download the latest Seti Astro Suite Pro RPM into ${REPO_DIR} daily.
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
${minute} 4 * * * root ${INSTALL_PATH} sync >> ${LOG_FILE} 2>&1
EOF
  chmod 0644 "$CRON_FILE"

  if [[ -d "$(dirname "$LOGROTATE_FILE")" ]]; then
    cat > "$LOGROTATE_FILE" <<EOF
${LOG_FILE} {
    weekly
    rotate 4
    compress
    missingok
    notifempty
}
EOF
    chmod 0644 "$LOGROTATE_FILE"
  fi

  if [[ -d /run/systemd/system ]]; then
    systemctl enable --now crond.service >/dev/null 2>&1 \
      || log "WARNING: could not enable crond.service; make sure a cron daemon is running."
  else
    log "WARNING: systemd not detected; make sure a cron daemon is running."
  fi

  log "Installed: ${INSTALL_PATH}, ${REPO_FILE}, ${CRON_FILE} (daily at 04:$(printf '%02d' "$minute"))"
  sync_repo
}

uninstall_all() {
  require_root
  rm -f "$CRON_FILE" "$LOGROTATE_FILE" "$REPO_FILE" "$INSTALL_PATH"
  log "Removed cron job, logrotate config, repo file and ${INSTALL_PATH}."
  if [[ "${1:-}" == "--purge" ]]; then
    rm -rf "$REPO_DIR"
    rm -f "$LOG_FILE"
    log "Removed ${REPO_DIR} and ${LOG_FILE}."
  else
    log "Kept ${REPO_DIR}; delete it manually or rerun with --purge."
  fi
}

COMMAND="${1:-sync}"
case "$COMMAND" in
  install) install_all "${2:-}" ;;
  sync) sync_repo ;;
  uninstall) uninstall_all "${2:-}" ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
