# COSMIC Gestures

Swipe up with three fingers to reveal your windows, swipe again to open the app library, or slide sideways to change workspaces. Pause or reverse direction at any point in the gesture.

**0.9 Nightly · COSMIC 1.12.0 and newer verified builds · x86_64**

[Install](#install) · [Compatibility](#compatibility) · [Roll back](#roll-back) · [Guida in italiano](manager/README.md) · [Releases](https://github.com/Federicokalik/COSMIC-Gestures/releases)

[![Three fingers move from the desktop to the workspace overview and app library, then switch to an empty workspace](docs/media/cosmic-gestures.gif)](docs/media/cosmic-gestures.mp4)

[Watch the 10-second demo at 1080p and 60 fps](https://github.com/Federicokalik/COSMIC-Gestures/raw/refs/heads/main/docs/media/cosmic-gestures.mp4) · [Roll back](#roll-back)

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

## Install

Open a terminal in your COSMIC session and run this command as your regular user.

```bash
curl -fsSL https://raw.githubusercontent.com/Federicokalik/COSMIC-Gestures/main/install.sh | bash
```

To update the launcher, run the same command again or choose **Gestione → Aggiorna gestore**. Confirm in the terminal and reopen the app. Updating only the launcher leaves the compositor unchanged and requires no sign-out. Older launchers without this button need the command once.

The [installer](install.sh) downloads the signed release catalog and checks the source archive before starting the manager installer. It requires Bash, curl, OpenSSL, Python 3.10+, tar and sha256sum. You can also inspect the script on GitHub before running it.

1. Confirm installation of **COSMIC Gestures**. At this point the compositor remains unchanged.
2. Open the app. It automatically checks for the newest compatible compositor, including Nightly builds.
3. Choose **Scarica e installa**. The download can be cancelled. Review the backup and package details in COSMIC Terminal before confirming the system change.
4. Save your work, sign out and sign back in to activate the gestures. Later preference changes apply at the next gesture.

Preferences unlock when the verified compositor is running. You can postpone an update with **Rimanda** up to three times per build and user. Each deferral lasts until you reopen the app or check again. First installation cannot be postponed. If the online check fails, preferences remain locked and offline recovery stays available.

**This replaces the system compositor for all users.** The app stores preferences per user. Keep the manager and its backup until you have tested the new session. Installing the raw compositor package directly skips the manager’s backup checks.

## Compatibility

| Desktop system | Package | Build coverage |
| --- | --- | --- |
| Arch Linux and compatible derivatives | `.pkg.tar.zst` | Rolling x86_64 |
| Pop!_OS 24.04 | `.deb` | Noble with System76 packages |
| Fedora 44 and 45 | `.rpm` | Mutable installations |

The manager compares the signed profile with your installed compositor, workspaces and app library. A matching desktop version alone is insufficient. The app only offers the newest compatible build. The Arch 1.12.0 profile also recognizes CachyOS rebuilds `1:1.12.0-2.1`, `2:1.12.0-1.1` and `1:1.12.0-1.1` respectively.

**Debian, Ubuntu and related distributions** have theoretical compatibility only. They are untested. Please [report issues](https://github.com/Federicokalik/COSMIC-Gestures/issues) with your distribution, package versions, build tag and steps to reproduce. Keep backups private.

## Nightly builds

GitHub Actions checks upstream daily and builds on changes to main. It publishes a Nightly when the source or verified package set changes. GitHub displays the **Pre-release** badge on these experimental builds. Only the maintainer promotes a tested build to stable.

A successful build covers automated checks. A live desktop test is still needed. [Release process and verification](docs/releases.md)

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

## Preferences

![COSMIC Gestures settings in Italian](docs/screenshots/manager.png)

Disabling a parent switch preserves its dependent settings. **Reimposta** resets the gesture preferences. Turning off gesture handling leaves the modified compositor installed. Closing the app does not stop gesture handling.

## Roll back

Choose **Aggiorna → Ripristina** in the manager. If the desktop does not start, switch to a text console with **Ctrl+Alt+F3**, sign in as the same user and run the offline recovery command.

```bash
cosmic-gestures-restore
```

The manager verifies and restores the exact package saved before installation. This may itself be a modified version. Start a new session afterwards. If a system update has changed the compositor, recovery stops to avoid overwriting it. Do not downgrade COSMIC to force compatibility.

Keep `$XDG_DATA_HOME/cosmic-gestures/manager` or its default location `~/.local/share/cosmic-gestures/manager`. If you installed from the older Arch source script, use the [legacy recovery instructions](docs/development.md#legacy-recovery).

## Development

- [Build the manager, test the patch and create a source archive](docs/development.md)
- [Compositor modules and integration hooks](compositor/README.md)
- [Build profiles, signing and release promotion](docs/releases.md)

## License

[MIT](LICENSE) covers the manager, shared preferences, original installer, tools, tests and documentation by Federico Calicchia. [GPL-3.0-only](LICENSES/GPL-3.0-only.txt) applies to the compositor patch, Arch recipe and modified compositor. See [NOTICE.md](NOTICE.md) for attribution and redistribution details.

Independent project. COSMIC is developed by System76 and contributors.
