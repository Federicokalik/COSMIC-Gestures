# COSMIC Gestures

Move from your desktop to open windows and installed apps with three fingers. The compositor tracks your swipe, so you can pause halfway, change direction or let go to finish the transition.

**0.9.0-dev · COSMIC 1.12.0+ · x86_64**

Developed on CachyOS. This experimental patch replaces the system `cosmic-comp` package. It runs inside the compositor and adds no background service.

[![Three fingers move from the desktop to the workspace overview and app library, then switch to an empty workspace](docs/media/cosmic-gestures.gif)](docs/media/cosmic-gestures.mp4)

[Watch the 10-second demo at 1080p and 60 fps](https://github.com/Federicokalik/COSMIC-Gestures/raw/refs/heads/main/docs/media/cosmic-gestures.mp4) · [Download the v8 installer](https://raw.githubusercontent.com/Federicokalik/COSMIC-Gestures/v0.8.0-alpha/standalone/cosmic-gestures.sh) · [Roll back](#roll-back)

> **Recording artifact.** Around 1.6 seconds, a duplicate window briefly appears in the background of the video and GIF. It was never visible on the actual desktop during the swipe.

<details>
<summary>Full-resolution screenshots</summary>

<!-- screens:start -->
| Workspace overview | App library |
| --- | --- |
| [![Open windows below the workspace strip](docs/screenshots/overview.png)](docs/screenshots/overview.png) | [![Installed apps in the COSMIC app library](docs/screenshots/apps.png)](docs/screenshots/apps.png) |
<!-- screens:end -->

*Recorded on CachyOS with COSMIC Gestures v8. A private window in the first workspace thumbnail has been obscured.*

</details>

## Automated releases

GitHub Actions monitors stable COSMIC tags and tests each distribution independently. Successful profiles can publish **automatic prereleases**. These builds may have passed automated checks without a live desktop test. Only the maintainer promotes a prerelease to stable. See [release setup and validation](docs/releases.md).

Find signed builds under [Releases](https://github.com/Federicokalik/COSMIC-Gestures/releases). Download `install.sh` from the prerelease to install only the manager. Avoid installing the raw compositor package directly, since doing so skips backup and compatibility checks. The manager verifies the catalog against the [public key](compatibility/release.pem) and checks package hashes before installation.

The Arch 1.12.0 profile also recognizes the matching CachyOS rebuilds of cosmic-comp 1:1.12.0-2.1, cosmic-workspaces 2:1.12.0-1.1 and cosmic-app-library 1:1.12.0-1.1. This combination is experimental. Keep the matching original package in the Pacman cache for backup.

| Target | Package | Validation |
| --- | --- | --- |
| Arch Linux and compatible derivatives | `.pkg.tar.zst` | Development on CachyOS. Exact distro revisions required. |
| Pop!_OS 24.04 | `.deb` | Native recipe pending validation on Pop!_OS |
| Fedora 44 and 45, mutable installations | `.rpm` | Native recipe pending validation on Fedora |
| Debian, Ubuntu and related distributions | DEB family | Theoretical compatibility only, untested. No automatic fallback to Pop packages. |

[Report a bug](https://github.com/Federicokalik/COSMIC-Gestures/issues) with distribution, COSMIC package versions, release tag and steps to reproduce. Keep backups private.

Download the manager package or review and run `bash install.sh` from a trusted release. The small bootstrap downloads the matching source archive and checks its pinned hash. The archive and checkout also include a local installer. Run the manager without sudo. Installing or opening it leaves the compositor unchanged.

Select **Cerca su GitHub** to browse the signed builds. The newest compatible release is selected even if it is a prerelease. **Scarica e installa** starts a cancellable download after confirmation. COSMIC Terminal checks the backup and asks before replacing the compositor. Start a new session yourself. To recover offline, run `cosmic-gestures-restore` from a TTY as the same user.

## Native settings manager

This development branch includes a Rust / libcosmic app with an Italian interface. Open the **repository root** in Codex or Claude Code. The [development guide](AGENTS.md) maps the modules, verification steps and upstream workflow. See [the Italian quick start](manager/README.md) for installation, recovery and desktop integration.

```bash
cargo build --locked --manifest-path manager/Cargo.toml -j 2
./manager/target/debug/cosmic-gestures
```

Run `python3 manager/menu.py` to register the local binary with the desktop, or `python3 manager/menu.py --remove` to remove that entry. Both commands affect only the current user. Keep the checkout in place.

![The libcosmic settings view rendered by the headless test with a v8 package](docs/screenshots/manager.png)

**Upgrading from v8** requires a one-time compositor update and a fresh session. The app can store preferences in advance. A compatible build and the exact installed package are required for replacement. Run the manager without sudo. **Aggiorna** refreshes the package status after the terminal finishes.

The master switch releases three-finger gestures to clients. Separate controls cover horizontal swipes on the desktop and in the overview, vertical overview gestures, the app grid, adaptive empty workspaces and dock reveal. Disabling a parent preserves dependent choices. **Reimposta** returns to the defaults below. The compositor watches a single COSMIC configuration key and takes a snapshot at swipe begin. Closing the manager does not stop gesture handling.

**Ripristina** reinstalls the exact package saved by the manager. For a v8 user this brings back v8. The master switch does not remove compositor code or keyboard-triggered visual changes. The independent settings helpers for horizontal workspace layout and the dock app button remain CLI options.

## Gestures

| Three fingers | Starting view | Result |
| --- | --- | --- |
| Swipe up | Desktop with windows | Open the workspace overview |
| Swipe up again | Workspace overview | Show the app library |
| Swipe up | Empty desktop | Go straight to the app library |
| Swipe down | App library | Return to the overview, or directly to the desktop on an empty workspace |
| Swipe down | Workspace overview | Return to the desktop |
| Swipe sideways | Desktop | Switch workspaces |
| Swipe sideways | Overview or app library | Show windows on occupied workspaces and apps on empty ones |

Reverse a horizontal swipe before release to cancel the move. Minimized windows and windows visible on all workspaces count as open. Four-finger gestures and keyboard shortcuts keep their existing behavior.

The workspace strip moves underneath the top panel. A hidden bottom dock moves into view as space opens up. A visible dock stays in place. On the first visit to a workspace, the compositor estimates preview positions until COSMIC reports the layout. If a preview cannot be matched to its window, the pages slide together.

## Check compatibility

```bash
# From the root of this development checkout
bash cosmic-gestures.sh --detect
bash cosmic-gestures.sh --check
```

The source installer in the checkout uses Python 3 to assemble the compositor patch. The [modular archive](#build-the-source-archive) keeps sources and scripts separate. The v8 download above predates the preferences manager.

`--detect` reads `ID` and `ID_LIKE` from `/etc/os-release` with a fallback to `/usr/lib/os-release`. It reports both the installed distribution and its Linux family. For example, CachyOS maps to `arch` and Pop!_OS maps to `debian`. Both checks are read-only.

| Environment | Support |
| --- | --- |
| CachyOS x86_64 | Development platform |
| Arch Linux and mutable Arch derivatives | Experimental Pacman build, subject to the version checks below |
| Other distributions | Detection only in this legacy Arch script |
| SteamOS, unrecognized systems and other architectures | Installation disabled |

The legacy Arch source recipe requires `cosmic-comp`, `cosmic-workspaces` and `cosmic-app-library` **1.12.0**. It preserves the package epoch and targets revision `1.10`. A newer compositor revision stops the build. Do not downgrade COSMIC to use this patch. Use a mutable installation where Pacman owns the desktop packages.

## Legacy Arch source build and installation

Run the script as your regular user. Review the [compositor modules and hooks](compositor/) and [PKGBUILD](packaging/arch/PKGBUILD) first. On an up-to-date supported installation, install `base-devel` if needed. The build downloads the pinned upstream source and Cargo dependencies. Makepkg may ask to install missing build dependencies.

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

## Roll back

For an installation made by the manager, use **Ripristina** or this recovery command from the checkout.

```bash
bash cosmic-gestures.sh --rollback "${XDG_DATA_HOME:-$HOME/.local/share}/cosmic-gestures/manager/current"
```

For the CLI example above, run the following from the checkout or use the absolute path to the extracted cosmic-gestures.sh. If the desktop fails to start, switch to a text console with Ctrl+Alt+F3 and sign in first.

```bash
bash cosmic-gestures.sh --rollback "$HOME/cosmic-gestures-v9"
```

The installer checks the backup hash and the current binary before restoring. It leaves settings you have edited since installation in place. The original package is also available for manual recovery with `sudo pacman -U "$HOME/cosmic-gestures-v9/rollback/original.pkg.tar"`. Log out and back in after recovery.

## Capture screenshots

Hide private content on every monitor and workspace. Open one or two example windows, run `bash tools/capture.sh` and leave the terminal visible for the demo or minimize it within 12 seconds. The helper opens the two native COSMIC views and saves full-screen images under `captures/`. Review them locally before sharing. The capture directory is ignored by Git.

After reviewing the two PNG files for private information, run `bash tools/screenshots.sh /path/to/overview.png /path/to/apps.png` to put the pair into the README. This step only updates the local checkout.

## Build the source archive

```bash
python3 tools/bundle.py
tar -tzf dist/cosmic-gestures.tar.gz
bash tests/check.sh
bash tests/patch.sh /path/to/cosmic-comp
```

The archive includes the patch, native recipes, manager sources, tests, helper scripts and license notices. Keep the extracted tree together. Building COSMIC still needs network access or cached sources. The patch test reads [the pinned upstream commit](https://github.com/pop-os/cosmic-comp/tree/0681eaf68324d2afd8cac175d1e10a22b7d34cdf) from a local Git checkout, checks application and reversal, and runs the Rust motion tests in a temporary directory.

## License

[MIT](LICENSE) covers the manager, shared preferences, original installer, tools, tests and documentation by Federico Calicchia. [GPL-3.0-only](LICENSES/GPL-3.0-only.txt) applies to the compositor patch, Arch recipe and modified compositor. See [NOTICE.md](NOTICE.md) for attribution and redistribution details.

Independent project. COSMIC is developed by System76 and contributors.
