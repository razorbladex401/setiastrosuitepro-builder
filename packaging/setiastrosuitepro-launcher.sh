#!/usr/bin/env bash
set -euo pipefail

APP_ROOT="/opt/setiastrosuitepro"
VENV_BIN="${APP_ROOT}/venv/bin"

# Run the versioned interpreter (e.g. python3.14), not plain `python3`: Python
# derives the base interpreter used to create child venvs (upstream's
# acceleration runtime) from the name it was started as, and a bare `python3`
# resolves to the system default, which may be a different minor version.
VENV_PYTHON=""
for candidate in "${VENV_BIN}"/python3.[0-9]*; do
  if [[ -x "${candidate}" ]]; then
    VENV_PYTHON="${candidate}"
    break
  fi
done
VENV_PYTHON="${VENV_PYTHON:-${VENV_BIN}/python3}"

if [[ ! -x "${VENV_PYTHON}" ]]; then
  echo "Python runtime not found in ${VENV_BIN}" >&2
  exit 1
fi

# Run the module directly so startup does not depend on pip-generated wrapper
# scripts that may contain build-time absolute paths.
exec "${VENV_PYTHON}" -m setiastro.saspro "$@"
