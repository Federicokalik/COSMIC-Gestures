# Development and source builds

## Build and test without changing your desktop

Run these commands from the repository root. The patch test needs a Git checkout of cosmic-comp containing commit `0681eaf68324d2afd8cac175d1e10a22b7d34cdf`. It exports a temporary tree.

```bash
cargo fmt --manifest-path manager/Cargo.toml -- --check
cargo test --locked --manifest-path manager/Cargo.toml -j 2
cargo build --locked --manifest-path manager/Cargo.toml -j 2
./manager/target/debug/cosmic-gestures --status
bash tests/check.sh
bash tests/patch.sh /path/to/cosmic-comp
python3 tools/bundle.py
```

The output is `dist/cosmic-gestures.tar.gz`. Extract it before running the tools. The Rust modules, scripts, patch, packaging recipes and licenses remain separate files. The archive excludes the local build tree, private user data and signing secrets.

For the Pop!_OS variant pass the exact commit from `compatibility/popos/revisions.json` as the second argument to `tests/patch.sh`. The Arch ABI patch is applied by `tools/ci-user.sh` only for the pinned upstream revision on systems with libdisplay-info 0.4.

To run the graphical manager locally, omit `--status`. Use `python3 manager/menu.py` to register the debug build for the current user or `python3 manager/menu.py --remove` to remove that entry. Installed packages supply their own desktop entry.

## Legacy Arch compatibility check

```bash
# From the root of this development checkout
bash cosmic-gestures.sh --detect
bash cosmic-gestures.sh --check
```

The source installer in the checkout uses Python 3 to assemble the compositor patch. The modular archive keeps sources and scripts separate. The v8 installer remains available under its original tag.

`--detect` reads `ID` and `ID_LIKE` from `/etc/os-release` with a fallback to `/usr/lib/os-release`. It reports both the installed distribution and its Linux family. For example, CachyOS maps to `arch` and Pop!_OS maps to `debian`. Both checks are read-only.

| Environment | Support |
| --- | --- |
| CachyOS x86_64 | Development platform |
| Arch Linux and mutable Arch derivatives | Experimental Pacman build, subject to the version checks below |
| Other distributions | Detection only in this legacy Arch script |
| SteamOS, unrecognized systems and other architectures | Installation disabled |

The legacy Arch source recipe requires `cosmic-comp`, `cosmic-workspaces` and `cosmic-app-library` **1.12.0**. It preserves the package epoch and targets revision `1.10`. A newer compositor revision stops the build. Do not downgrade COSMIC to use this patch. Use a mutable installation where Pacman owns the desktop packages.

## Legacy Arch source build and installation

Run the script as your regular user. Review the [compositor modules and hooks](../compositor/) and [PKGBUILD](../packaging/arch/PKGBUILD) first. On an up-to-date supported installation, install `base-devel` if needed. The build downloads the pinned upstream source and Cargo dependencies. Makepkg may ask to install missing build dependencies.

```bash
sudo pacman -S --needed base-devel
bash cosmic-gestures.sh --prepare-only
```

Choose one command after inspecting the generated files.

```bash
# Build the package without replacing the compositor
bash cosmic-gestures.sh --build --jobs 2

# Or build and install, keeping a rollback directory in your home folder
bash cosmic-gestures.sh --install --workdir "$HOME/cosmic-gestures-v9"
```

**Keep the rollback directory.** Choose a new path for each installation. The script looks for an exact copy of your current package in Pacman's cache and compares the embedded executable with the installed binary. If it is missing, provide a trusted original package using `--rollback-package /absolute/path/to/package.pkg.tar.zst`. These checks do not establish the publisher's identity. Pacman's signature policy remains in effect.

Optional install flags are `--horizontal` for horizontal workspaces and `--dock` to add the Applications button to a compatible custom dock. Both require Python 3. By default the installer leaves your settings alone.

Save your work, log out and log back in after a successful install. A distribution update may replace the modified package. Avoid holding back compositor updates.

## Legacy recovery

For backups made by the original Arch manager use the first command. For a manually chosen build directory use the second with your actual path.

```bash
bash cosmic-gestures.sh --rollback "${XDG_DATA_HOME:-$HOME/.local/share}/cosmic-gestures/manager/current"
bash cosmic-gestures.sh --rollback "$HOME/cosmic-gestures-v9"
```

The current manager uses `cosmic-gestures-restore` or `python3 installer/cli.py restore` from a checkout.

## Capture screenshots

Hide private content on every monitor and workspace. Open one or two example windows, run `bash tools/capture.sh` and leave the terminal visible for the demo or minimize it within 12 seconds. The helper opens the two native COSMIC views and saves full-screen images under `captures/`. Review them locally before sharing. The capture directory is ignored by Git.

After reviewing the two PNG files for private information, run `bash tools/screenshots.sh /path/to/overview.png /path/to/apps.png` to put the pair into the README. This step only updates the local checkout.
