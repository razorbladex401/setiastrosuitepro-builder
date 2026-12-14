# setiastrosuitepro-builder

Unofficial repository to build RPM, DEB, and Flatpak packages for [Seti Astro Suite Pro](https://github.com/setiastro/setiastrosuitepro). I liked the tool and wanted to make it easy to install on Fedora and Ubuntu (and anywhere else Flatpak runs).

> **The hosted Flatpak repository is retired.** The Flatpak is now a downloadable bundle attached to each release, like the RPMs and DEBs; there is no `flatpak remote` and no automatic updates. See [Migrating from the old Flatpak repository](#migrating-from-the-old-flatpak-repository).

## Supported platforms

| Distribution | Status |
|---|---|
| Fedora 45 (x86_64) | Supported (RPM) |
| Fedora 44 (x86_64) | Supported (RPM) |
| Ubuntu 26.04 (x86_64) | Supported (DEB) |
| Ubuntu 24.04 (x86_64) | Supported (DEB) |
| Other Debian-based distros | Not built; the DEB for the matching Ubuntu release may work |
| Any distribution with Flatpak (x86_64) | Supported (Flatpak bundle; best effort, optional part of each release) |

## What this does

- Clones upstream source at a selected ref
- Builds an RPM (Fedora), DEB (Ubuntu), or Flatpak bundle that installs the app and all of its Python dependencies (installed with `pip`) into a private virtual environment at `/opt/setiastrosuitepro/venv` (RPM/DEB) or `/app/venv` (Flatpak)
- Installs a launcher command: `setiastrosuitepro`
- Installs a desktop entry, icon, and AppStream metainfo (with upstream release notes)
- Patches the upstream acceleration runtime so its user-scoped venv is created with `--copies` instead of symlinking back to the system Python

The RPM and DEB depend on the system Python and on the Qt runtime libraries the PyQt6 wheels expect. The Fedora RPMs use `python3.14` rather than the system default `python3`, because Fedora 45 defaults to Python 3.15, which upstream does not support yet (upstream supports 3.10–3.14). The Ubuntu DEBs use each release's default Python: 3.12 on 24.04 and 3.14 on 26.04. The Flatpak uses the Python of the Freedesktop 26.08 runtime (3.14).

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

### Fedora: local repository with daily updates

`scripts/setiastrosuitepro-repo-sync.sh` keeps a local dnf repository in `/opt/setiastrosuitepro-repo` with the newest RPM for your Fedora release, so `sudo dnf upgrade` picks up new builds without re-running the install command:

```bash
sudo ./scripts/setiastrosuitepro-repo-sync.sh install
sudo dnf install setiastrosuitepro
```

`install` installs the prerequisites (`createrepo_c`, `cronie`, `curl`, `jq`), copies the script to `/usr/local/sbin/setiastrosuitepro-repo-sync`, writes `/etc/yum.repos.d/setiastrosuitepro-local.repo`, adds a daily cron job (`/etc/cron.d/setiastrosuitepro-repo-sync`, output in `/var/log/setiastrosuitepro-repo-sync.log`), and runs a first sync. Each sync downloads the newest RPM only if it is not already present, verifies it against the release `SHA256SUMS` and the GPG signature, keeps the newest five versions (`KEEP_VERSIONS`) and deletes older RPMs, and refreshes the repository metadata. The repo file uses `gpgcheck=1` with the release's `public.gpg` (`install --no-gpg` disables that). The cron job only downloads; it does not upgrade the installed package. Remove everything with `sudo setiastrosuitepro-repo-sync uninstall [--purge]`.

### Flatpak (any distribution)

Download the `.flatpak` bundle from the latest release and install it. The bundle points at Flathub, so the Freedesktop 26.08 runtime is fetched automatically (Flathub must be configured, see [flathub.org/setup](https://flathub.org/setup)):

```bash
URL="$(curl -fsSL https://api.github.com/repos/razorbladex401/setiastrosuitepro-builder/releases \
  | jq -r '[.[] | select(.tag_name | startswith("pkg-v")) | select(any(.assets[]; .name | endswith(".flatpak")))][0].assets[].browser_download_url | select(endswith(".flatpak"))')"
curl -fL -o /tmp/setiastrosuitepro.flatpak "$URL"
flatpak install --bundle /tmp/setiastrosuitepro.flatpak
flatpak run com.setiastro.SetiAstroSuitePro
```

The Flatpak build is optional: if it fails in CI, the release is still published without it, so the newest release may not have a bundle (the command above picks the newest release that does). To update, install the newer bundle the same way. The sandbox has home-directory access, and settings live under `~/.var/app/com.setiastro.SetiAstroSuitePro`.

### Verifying downloads

Each release has a `SHA256SUMS` file (`sha256sum -c --ignore-missing SHA256SUMS`). RPMs are also GPG-signed; to verify them:

```bash
sudo rpm --import https://raw.githubusercontent.com/razorbladex401/setiastrosuitepro-builder/main/public.gpg
rpm --checksig setiastrosuitepro-*.rpm
```

DEBs and Flatpak bundles are not signed; verify them with `SHA256SUMS`.

### Migrating from the old Flatpak repository

The `razorbladex401` Flatpak remote (GitHub Pages) is frozen and no longer updated; the Pages site now only shows a notice. It was retired because GitHub Pages rate-limits the tens of thousands of small file requests an OSTree repository needs, so installs and updates failed with `HTTP 429` errors. To switch to the downloadable bundle (or to the RPM/DEB):

```bash
flatpak uninstall com.setiastro.SetiAstroSuitePro   # add --delete-data to also remove settings
flatpak remote-delete razorbladex401
flatpak uninstall --unused
```

then install a release bundle as shown above. Existing `flatpak-v*` releases are kept as history. Settings stay in `~/.var/app/com.setiastro.SetiAstroSuitePro` unless you delete them. They are not migrated to the RPM/DEB.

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

### Flatpak

```bash
sudo dnf install flatpak flatpak-builder git sed tar jq curl   # or the apt equivalents
./scripts/build_flatpak.sh
```

Options: `--version`, `--ref`, `--release` (bundle filename suffix, default `1`), and `--branch` (Flatpak branch, default `stable`). The Freedesktop 26.08 SDK and runtime are downloaded from Flathub on first use. Output: `out/flatpak/setiastrosuitepro-<version>-<release>.flatpak`, built with `--runtime-repo` pointing at Flathub. Scratch files are under `work/flatpak/` and `.flatpak-builder/`.

The manifest (`packaging/com.setiastro.SetiAstroSuitePro.yaml.in`) builds krb5 from the release tarball, creates the app venv in `/app/venv`, patches the upstream acceleration runtime so its venv uses `--copies`, and syncs `APP_VERSION` with the upstream version. The launcher keeps models and caches in the sandbox's persistent data/cache directories.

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

- `scripts/build_rpm.sh`, `scripts/build_deb.sh`, `scripts/build_flatpak.sh`: build the RPMs / DEB / Flatpak bundle
- `scripts/fetch_upstream_source.sh`: creates the upstream source tarball
- `scripts/generate_metainfo.sh`: renders AppStream metainfo with upstream release notes
- `scripts/generate_release_notes.sh`: renders the GitHub release notes (wrapper and upstream changelogs)
- `packaging/setiastrosuitepro.spec.in`: RPM spec template
- `packaging/com.setiastro.SetiAstroSuitePro.yaml.in`, `packaging/setiastrosuitepro-flatpak-launcher.sh`: Flatpak manifest template and sandbox launcher
- `scripts/setiastrosuitepro-repo-sync.sh`: sets up and refreshes the optional local dnf repository (cron)
- `packaging/pages-index.html`: notice published on GitHub Pages (replaces the retired Flatpak repository)
- `packaging/setiastrosuitepro-launcher.sh`, `packaging/com.setiastro.SetiAstroSuitePro.desktop`, `packaging/com.setiastro.SetiAstroSuitePro.metainfo.xml.in`: files shared by the packages

## GitHub Actions CI/CD

Workflow: `.github/workflows/build-packages.yml`

- Triggers on push, merged pull request, tag, manual dispatch, and schedule. Documentation-only (`.md`) and license changes do not trigger builds.
- Scheduled runs compare upstream `updates.json` with published GitHub Releases (`pkg-v<version>` tags) and skip if that version was already built.
- RPMs are built in `fedora:44` and `fedora:45` containers and DEBs in `ubuntu:24.04` and `ubuntu:26.04` containers (matrix). The Flatpak bundle is built on a runner with `flatpak-builder`.
- Each package (and the SRPM, which contains the upstream source) is scanned with ClamAV; a detection fails the build.
- RPMs are signed with the repository GPG key when the `RPM_GPG_KEY`, `RPM_GPG_PASSPHRASE`, and `RPM_GPG_KEY_ID` secrets are set (the older `FLATPAK_GPG_*` secret names are also accepted). Otherwise unsigned RPMs are published with a warning. DEBs are not signed.
- Non-tag runs publish or update the release `pkg-v<version>`; tag-triggered runs publish to that tag's release. Assets: the RPMs, the DEBs, the Flatpak bundle, `SHA256SUMS`, and `public.gpg`.
- The Flatpak build is optional: if it fails, the RPM/DEB release is still published (an existing bundle on that release is kept).
- After publishing, a small job deploys `packaging/pages-index.html` to GitHub Pages. Nothing else is hosted there.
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

- **[Flatpak](https://flatpak.org/)**, **[Freedesktop](https://www.freedesktop.org/)** and **[Flathub](https://flathub.org/)**: sandboxing framework (LGPL-2.1+) and the runtime/SDK used for the Flatpak bundle.

- **[ClamAV](https://www.clamav.net/)**: open-source antivirus engine (GPL-2.0) used in CI/CD security scanning.

- **Python and bundled packages**: the 100+ Python packages installed into the packages' virtual environment retain their original licenses (MIT, BSD, Apache-2.0, GPL, and others). See `requirements.txt` in the upstream repository for the dependency list and license information.

- **Build tooling**: `rpmbuild`, `dpkg-deb`, `flatpak-builder`, `jq`, `curl`, `sed`, and standard GNU/Linux utilities.

## License

This repository is licensed under the GNU General Public License v3.0.
See the [LICENSE](LICENSE) file.
