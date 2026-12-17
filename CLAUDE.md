# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repository Is

A custom [bootc](https://github.com/bootc-dev/bootc) OS image (`bazzite-dx-qoo`) derived from the Universal Blue `image-template`. It builds on top of `ghcr.io/ublue-os/bazzite-dx-nvidia:latest` and adds:

- **CoolerControl** (installed from the `codifryed/CoolerControl` COPR, which is enabled only for the install and disabled again)
- **Agentty** (terminal for AI coding agents, [empty-user77/Agentty](https://github.com/empty-user77/Agentty)): the Linux RPM of the latest GitHub release, installed by `build_files/install-agentty.sh`
- **nct6687 out-of-tree kernel module** (MSI NCT6687D-R fan control), compiled against the image's kernel and signed with a MOK key for Secure Boot
- **NVIDIA DisplayPort fix** (temporary): while the base image ships NVIDIA 615.71.09, the NVIDIA kernel modules are rebuilt with the fix from [open-gpu-kernel-modules#1406](https://github.com/NVIDIA/open-gpu-kernel-modules/pull/1406) (monitors staying black after DPMS wake) and signed with the same MOK key

The result is published to GHCR by CI; end users consume it via `sudo bootc switch ghcr.io/q-sharp/bazzite-dx-qoo`.

## Build Architecture

The build is a single pipeline: `Containerfile` → `build_files/build.sh` → `bootc container lint`.

- **`Containerfile`**: takes the base image from `ARG BASE_IMAGE` (default `ghcr.io/ublue-os/bazzite-dx-nvidia:latest`. The Justfile reads it from there and no other code names it), bind-mounts `build_files/` and `system_files/` as `/ctx` from a scratch stage (they are never copied into the final image) and runs `/ctx/build.sh`.
- **`build_files/build.sh`**: the place to install packages or make image modifications. It first copies `system_files/` onto `/`, then installs packages, then builds the kernel module. The module build queries the image's kernel version via `rpm -q kernel`, installs whichever build deps are missing (`kernel-devel-matched`, `gcc`, `gcc-c++`, `make`, `git`), clones nct6687d from upstream master, compiles, signs with `/ctx/MOK.priv` + `/ctx/MOK.der`, installs to `/usr/lib/modules/<kver>/extra/`, runs `depmod`, ships `MOK.der` to `/etc/pki/mok/MOK.der`, calls `nvidia-dp-fix.sh`, writes the NVIDIA option file, removes exactly the build deps it installed, and rebuilds the initramfs.
- **`build_files/install-agentty.sh`**: `build.sh` calls it after CoolerControl. It reads the tag of the latest Agentty release from the redirect of `/releases/latest`. This redirect is not part of the GitHub API, so the API rate limit does not apply. Each curl call tries again up to 3 times on an error. It fetches `Agentty-<version>-linux-x86_64.rpm` and `Agentty-<version>-SHA256SUMS.txt` of that release. It checks the RPM against the list and installs the RPM with `dnf5`.
- **`build_files/nvidia-dp-fix.sh`**: called by `build.sh` with the kernel version. Does nothing unless the stock NVIDIA module reports version 615.71.09 and `/ctx/MOK.priv` exists. Otherwise it clones NVIDIA's `open-gpu-kernel-modules` at that tag, applies the patches the stock Bazzite kmod is built with (negativo17 `nvidia-kmod.spec` and `ublue-os/akmods` `patches/ogc`, fetched from commit-pinned URLs), then every patch in `build_files/nvidia-patches/`, builds all modules and replaces the stock `extra/nvidia/*.ko.xz` with stripped, MOK-signed, xz-compressed builds.
- **NVIDIA VRAM accounting switch**: `build.sh` writes `/usr/lib/modprobe.d/zz-nvidia-memacct.conf`, which appends `RmMemacctMode=0` to whatever `NVreg_RegistryDwords` the base image sets. Driver 615 added cgroup-based VRAM accounting; together with Bazzite's `dmemcg-booster` it makes games see only about 4 GB of VRAM.
- **Initramfs rebuild**: the last build step in `build.sh` regenerates the initramfs with the same dracut call as bazzite-dx. The initramfs contains the NVIDIA modules and `modprobe.d` and loads the modules before the root filesystem is mounted, so module or option changes have no effect without it.
- **`system_files/`**: overlay copied verbatim onto the image root (`usr/lib/modules-load.d/nct6687.conf` loads the module at boot; `usr/lib/modprobe.d/nct6687.conf` sets `force=true`; `usr/share/ublue-os/just/60-custom.just` adds the `ujust enroll-nct6687-signing-key` recipe via bazzite's optional import hook).
- **`system_files/etc/{coolercontrol,lact,cardwire}`**: snapshots of the configs these apps write themselves (no `.passwd`, `.tokens`, TLS key/cert or backups). They are only the start state of a fresh install: in the ostree 3-way merge of `/etc` the local file wins.
- **`lactd.service`** (`system_files/usr/lib/systemd/system/`): runs the daemon of the system-wide LACT Flatpak as root; the image has no LACT package. `build.sh` enables it together with `coolercontrold.service`. It fails until the Flatpak is installed (chezmoi Brewfile).
- **NVIDIA Flatpak runtimes without pins**: at boot, Bazzite's `ublue-nvidia-flatpak-runtime-sync` installs `org.freedesktop.Platform.GL.nvidia-<version>` and `GL32.nvidia-<version>` for a new driver with an explicit `flatpak install`. Flatpak pins each runtime that a user or script installs explicitly, and `flatpak uninstall --unused` never removes a pinned runtime. Each driver update thus left about 1.6 GB behind. `build.sh` adds `--no-auto-pin` to that call. Without the pin, the platform rule `autoprune-unless = active-gl-driver` keeps the runtime of the running driver, and `--unused` (uupd runs it) removes the others.
- **Kept out on purpose** (public repo): the FritzBox CA (contains the MyFRITZ hostname) and the login-screen wallpaper with `/etc/plasmalogin.conf` come from the private dotfiles repo (`run_onchange_after_25-system-files`).
- **`image-template.env`**: image parameters (`IMAGE_NAME`, `REPO_ORGANIZATION`, `BIB_IMAGE`, …) loaded by the Justfile via dotenv. Change names/metadata here, not in the Justfile.

## Common Commands

All recipes come from the `Justfile` (defaults are filled from `image-template.env`, so bare invocations work):

```bash
just build              # Build the container image with podman
just rechunk            # Rechunk with Chunkah (what CI uses)
just ostree-rechunk     # Classic rpm-ostree rechunker (requires root)
just new-base-digest    # Print the base digest if the published :latest was built from another base, else nothing

just check              # Validate Justfile syntax (CI runs this)
just fix                # Auto-format Justfile
just lint               # shellcheck on all *.sh
just format             # shfmt on all *.sh

just build-qcow2        # Build a VM disk image via bootc-image-builder (also: build-raw, build-iso)
just run-vm-qcow2       # Boot the built image in a QEMU container, web console on localhost:8006
just spawn-vm           # Boot via systemd-vmspawn instead
just clean              # Remove build artifacts (output/, _build*, …)
```

To test a locally built image on a bootc host, the image must be in root's container storage (build with `sudo just build`, or the `_rootful_load_image` recipe copies it), then:

```bash
sudo bootc switch --transport containers-storage localhost/bazzite-dx-qoo:latest
```

## CI (GitHub Actions)

- **`build.yml`**: runs on push to main, PRs, daily at 10:37 UTC, and manual dispatch. `build-on-new-base.yml` dispatches it with the input `base_digest`, which names the run `Build for base <digest>`. Pipeline: `just check` → `just lint` (shellcheck) → write `MOK.priv` from secret → `sudo just build` (resolves the base tag to a digest with `skopeo`, builds `FROM` that digest and stores it in the label `org.opencontainers.image.base.digest`) → `just rechunk` (Chunkah) → tag → push to GHCR → cosign sign. Push/sign steps only run on the default branch, never on PRs.
- **`build-on-new-base.yml`**: hourly at minute 41. Runs `just new-base-digest`. If it prints a digest, it dispatches `build.yml` on main, but not while a `build.yml` run on main is unfinished (a dispatched run would cancel it through `cancel-in-progress`) and not if a run `Build for base <digest>` that was not cancelled exists. A base that breaks the build is therefore tried once by this workflow and then only by the daily build. A new base reaches the image after about one hour plus GitHub's schedule delay plus the build time.
- **`build-disk.yml`**: builds qcow2/anaconda-iso disk images via bootc-image-builder, optionally uploading to S3. Its `IMAGE_NAME` env is hardcoded to `bazzite-dx-qoo` and must be kept in sync with `IMAGE_NAME` in `image-template.env`.

## Known Gotchas

- GitHub delays scheduled runs at busy minutes. With the template default `05 10 * * *` (shared by many ublue images) the daily build started up to about 21 hours late (Nov/Dec 2026). Keep cron minutes away from the full hour and from :05.
- A published image without the `org.opencontainers.image.base.digest` label counts as built from another base: `just new-base-digest` prints the current digest and the hourly check starts a build.
- The Renovate rule that never pins the dockerfile base image is now required. A pinned `ARG BASE_IMAGE=…:latest@sha256:…` has tag and digest, which `skopeo inspect` rejects, so `just build` and the hourly check both fail.
- `just build` asks the registry for the base digest first, so it no longer works offline.
- GitHub disables scheduled workflows in public repos after 60 days without repository activity. Each run of `build-on-new-base.yml` sends the REST call `enable` for both scheduled workflows. This call restarts the 60-day count. GitHub does not document this effect. keepalive-workflow v2 uses the same call. If the hourly check stops, look for disabled workflows under Actions first.
- `build.sh` runs with `set -ouex pipefail`, so any failing command aborts the whole image build — guard genuinely optional steps with `|| true` (as done for `modinfo`).
- `just rechunk` gives the `podman inspect` output to chunkah as a file (`--config`). Do not use `CHUNKAH_CONFIG_STR` for this output. Linux limits one environment variable to 128 KiB. The base image has 256 layers, and its output is larger than this limit. Then `podman` does not start (`Argument list too long`).
- `just check` runs `just --fmt --check` on every `*.just` file in the repo, including `system_files/usr/share/ublue-os/just/60-custom.just` — new ujust recipes must be fmt-clean or CI fails.
- `nvidia-dp-fix.sh` replaces the NVIDIA modules with MOK-signed ones. A machine without the MOK enrolled gets no display under Secure Boot; a build without `MOK.priv` (local builds, fork PRs) keeps the stock modules and therefore the DisplayPort bug.
- The stock patch list in `nvidia-dp-fix.sh` is a snapshot of what negativo17 and ublue-os/akmods applied to 615.71.09 on 2026-10-06; patches they add later for the same driver version are not picked up. Delete the script, `nvidia-patches/`, its call in `build.sh` and `gcc-c++` from the dep list once Bazzite ships a driver with the fix.
- `NVreg_RegistryDwords` is a single string and the last `options nvidia` line wins. Add further NVIDIA registry keys to the line generated in `build.sh`, not in a separate file. The value is `;`-separated, so it is set through `modprobe.d` plus the initramfs rebuild rather than as a kernel argument.
- In uupd 1.5.10, the Brew module of uupd runs `brew update` and `brew upgrade -y`, also in the nightly `uupd.timer` run. It starts brew through `pkexec`, and `pkexec` clears the environment. Thus shell or `environment.d` variables have no effect there. Put `HOMEBREW_*` settings into `~/.homebrew/brew.env`.
- `build.sh` fails if `/usr/libexec/ublue-nvidia-flatpak-runtime-sync` no longer contains `flatpak install --system --noninteractive -y flathub`. This failure is on purpose. If upstream added `--no-auto-pin`, delete the patch. Otherwise adapt it to the new line. The patch does not remove pins that older installs set: run `sudo flatpak pin --remove …` once on such machines.
- Agentty is not pinned: each image build installs the release that is latest at that moment, so the daily build delivers new Agentty versions. On Linux, Agentty only reports a new version and does not update itself. The RPM is not signed, and the checksum list comes from the same release. The check therefore catches a broken download, not a manipulated release. If upstream renames the RPM or the checksum file, the build fails at `install-agentty.sh`.
- The kickstart in `disk_config/iso.toml` hardcodes the published image URL (`ghcr.io/q-sharp/bazzite-dx-qoo:latest`) — update it if the image name or organization changes.
