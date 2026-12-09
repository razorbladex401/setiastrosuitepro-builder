# setiastrosuitepro-builder

Unofficial repository to build RPM and DEB packages for [Seti Astro Suite Pro](https://github.com/setiastro/setiastrosuitepro). I liked the tool and wanted to make it easy to install on Fedora and Ubuntu.

> **The Flatpak is retired.** This project used to publish a Flatpak; it now ships RPMs (Fedora) and DEBs (Ubuntu). See [Migrating from the Flatpak](#migrating-from-the-flatpak).

## Supported platforms

| Distribution | Status |
|---|---|
| Fedora 45 (x86_64) | Supported (RPM) |
| Fedora 44 (x86_64) | Supported (RPM) |
| Ubuntu 26.04 (x86_64) | Supported (DEB) |
| Ubuntu 24.04 (x86_64) | Supported (DEB) |
| Other Debian-based distros | Not built; the DEB for the matching Ubuntu release may work |

## What this does

- Clones upstream source at a selected ref
- Builds an RPM (Fedora) or DEB (Ubuntu) that installs the app and all of its Python dependencies (installed with `pip`) into a private virtual environment at `/opt/setiastrosuitepro/venv`
- Installs a launcher command: `setiastrosuitepro`
- Installs a desktop entry, icon, and AppStream metainfo (with upstream release notes)
- Patches the upstream acceleration runtime so its user-scoped venv is created with `--copies` instead of symlinking back to the system Python

The package depends on the system Python and on the Qt runtime libraries the PyQt6 wheels expect. The Fedora RPMs use `python3.14` rather than the system default `python3`, because Fedora 45 defaults to Python 3.15, which upstream does not support yet (upstream supports 3.10–3.14). The Ubuntu DEBs use each release's default Python: 3.12 on 24.04 and 3.14 on 26.04.

## Install

Packages are attached to the [Releases page](https://github.com/razorbladex401/setiastrosuitepro-builder/releases) (releases tagged `pkg-v<version>`). The commands below pick the newest release automatically; `jq` and `curl` are required.

### Fedora (RPM)

```bash
URL="$(curl -fsSL https://api.github.com/repos/razorbladex401/setiastrosuitepro-builder/releases \
  | jq -r --arg d "fc$(rpm -E %fedora)" '[.[] | select(.tag_name | startswith("pkg-v"))][0].assets[].browser_download_url | select(contains($d + ".x86_64.rpm"))')"
sudo dnf install "$URL"
```

### Ubuntu (DEB)

```bash
URL="$(curl -fsSL https://api.github.com/repos/razorbladex401/setiastrosuitepro-builder/releases \
  | jq -r --arg d "ubuntu$(. /etc/os-release && echo "$VERSION_ID")" '[.[] | select(.tag_name | startswith("pkg-v"))][0].assets[].browser_download_url | select(contains($d + "_amd64.deb"))')"
curl -fL -o /tmp/setiastrosuitepro.deb "$URL"
sudo apt install /tmp/setiastrosuitepro.deb
```

Releases only: there is no dnf or apt repository, so there are no automatic updates. To update, run the same commands again; the package manager upgrades to the newer build. The scheduled build publishes a new release when upstream publishes a new version.

The packages are about 750 MB and install to about 2 GB, because they bundle all Python dependencies (including `onnxruntime-gpu`).

### Verifying downloads

Each release has a `SHA256SUMS` file (`sha256sum -c --ignore-missing SHA256SUMS`). RPMs are also GPG-signed; to verify them:

```bash
sudo rpm --import https://raw.githubusercontent.com/razorbladex401/setiastrosuitepro-builder/main/public.gpg
rpm --checksig setiastrosuitepro-*.rpm
```

DEBs are not signed; verify them with `SHA256SUMS`.

### Migrating from the Flatpak

```bash
flatpak uninstall com.setiastro.SetiAstroSuitePro
flatpak remote-delete razorbladex401
flatpak uninstall --unused
```

The existing Flatpak repository on GitHub Pages and the `flatpak-v*` releases are frozen and will not be updated. User settings from the Flatpak live in `~/.var/app/com.setiastro.SetiAstroSuitePro` and are not migrated automatically.

## Building locally

The build needs internet access (pip, GitHub). `gcc` is needed because some Python dependencies (for example `sep`) have no wheel for new Python versions and are compiled during the build. Packages must be built on (or in a container of) the target distribution, since the bundled venv is tied to that distribution's Python.

### RPM (Fedora)

```bash
sudo dnf install rpm-build git sed tar gzip jq curl which gcc \
  python3.14 python3.14-devel desktop-file-utils libappstream-glib
./scripts/build_rpm.sh
```

Options:

- `--version VERSION`: package version (default: read from upstream `pyproject.toml` at `--ref`)
- `--ref REF`: upstream git ref (default: `main`)
- `--release RELEASE`: RPM release string without the dist tag (default: `1`)
- `--python-version X.Y`: Python used for the bundled venv (default: `3.14`)

Output goes to `out/rpm/` (binary and source RPMs). Scratch files are under `work/rpm/`.

### DEB (Ubuntu)

```bash
sudo apt install ca-certificates git curl jq sed tar python3 python3-venv python3-dev \
  build-essential desktop-file-utils appstream
./scripts/build_deb.sh
```

Options:

- `--version VERSION`, `--ref REF`: as above
- `--release RELEASE`: package revision (default: `1`); the final version is `<version>-<release>.<dist-tag>`
- `--python-bin PYTHON_BIN`: Python used for the bundled venv (default: `python3`; must be 3.10–3.14)
- `--dist-tag TAG`: dist suffix (default: from `/etc/os-release`, e.g. `ubuntu24.04`)

Output goes to `out/deb/`. Scratch files are under `work/deb/`.

### Building for another release in a container

```bash
podman run --rm -v "$PWD":/src -w /src fedora:45 bash -c '
  dnf -y install rpm-build git sed tar gzip jq curl which gcc python3.14 python3.14-devel desktop-file-utils libappstream-glib &&
  git config --global --add safe.directory /src &&
  ./scripts/build_rpm.sh'

podman run --rm -e DEBIAN_FRONTEND=noninteractive -v "$PWD":/src -w /src ubuntu:24.04 bash -c '
  apt-get update && apt-get install -y ca-certificates git curl jq sed tar python3 python3-venv python3-dev build-essential desktop-file-utils appstream &&
  git config --global --add safe.directory /src &&
  ./scripts/build_deb.sh'
```

## Repository layout

- `scripts/build_rpm.sh`, `scripts/build_deb.sh`: build the RPMs / DEB
- `scripts/fetch_upstream_source.sh`: creates the upstream source tarball
- `scripts/generate_metainfo.sh`: renders AppStream metainfo with upstream release notes
- `scripts/generate_release_notes.sh`: renders the GitHub release notes (wrapper and upstream changelogs)
- `packaging/setiastrosuitepro.spec.in`: RPM spec template
- `packaging/setiastrosuitepro-launcher.sh`, `packaging/com.setiastro.SetiAstroSuitePro.desktop`, `packaging/com.setiastro.SetiAstroSuitePro.metainfo.xml.in`: files installed by both package formats

## GitHub Actions CI/CD

Workflow: `.github/workflows/build-packages.yml`

- Triggers on push, merged pull request, tag, manual dispatch, and schedule. Documentation-only (`.md`) and license changes do not trigger builds.
- Scheduled runs compare upstream `updates.json` with published GitHub Releases (`pkg-v<version>` tags) and skip if that version was already built.
- RPMs are built in `fedora:44` and `fedora:45` containers and DEBs in `ubuntu:24.04` and `ubuntu:26.04` containers (matrix).
- Each package (and the SRPM, which contains the upstream source) is scanned with ClamAV; a detection fails the build.
- RPMs are signed with the repository GPG key when the `RPM_GPG_KEY`, `RPM_GPG_PASSPHRASE`, and `RPM_GPG_KEY_ID` secrets are set (the older `FLATPAK_GPG_*` secret names are also accepted). Otherwise unsigned RPMs are published with a warning. DEBs are not signed.
- Non-tag runs publish or update the release `pkg-v<version>`; tag-triggered runs publish to that tag's release. Assets: the RPMs, the DEBs, `SHA256SUMS`, and `public.gpg`.
- Release notes contain two changelogs, generated by `scripts/generate_release_notes.sh`: **Wrapper changes** (commit subjects touching `packaging/`, `scripts/`, or `.github/workflows/` since the previous `pkg-v*` release; use clear commit subjects) and **Upstream changes** (the Seti Astro Suite Pro release notes for every upstream version newer than the previous package, newest expanded, up to 5, each truncated to 15,000 characters). The notes are regenerated on every publish, so wrapper changes accumulate until the next upstream version is released.

Trigger a tagged release build:

```bash
git tag v2.2.2
git push origin v2.2.2
```

### Workflow settings

- `UPSTREAM_REF` (workflow env, default `main`): upstream git ref to build. Overridable with the `upstream_ref` input on manual runs.
- `package_release` (manual input): package release component (default: build date `YYYYMMDD`, UTC).
- `PYTHON_VERSION` (workflow env, default `3.14`): Python version used for the bundled venv in the RPMs. DEBs use the distribution's default Python.

## Acknowledgments & Attribution

This wrapper and build infrastructure includes or depends on the following projects:

- **[Seti Astro Suite Pro](https://github.com/setiastro/setiastrosuitepro)**: the original application, licensed under GNU General Public License v3.0. This project builds and packages the upstream source into RPM and DEB packages.

- **[ClamAV](https://www.clamav.net/)**: open-source antivirus engine (GPL-2.0) used in CI/CD security scanning.

- **Python and bundled packages**: the 100+ Python packages installed into the packages' virtual environment retain their original licenses (MIT, BSD, Apache-2.0, GPL, and others). See `requirements.txt` in the upstream repository for the dependency list and license information.

- **Build tooling**: `rpmbuild`, `dpkg-deb`, `jq`, `curl`, `sed`, and standard GNU/Linux utilities.

## License

This repository is licensed under the GNU General Public License v3.0.
See the [LICENSE](LICENSE) file.
