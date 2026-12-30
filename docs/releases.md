# Building and releasing COSMIC Gestures

The minimum upstream series is 1.12.0. A tag alone does not establish compatibility. The installer compares the OS profile, architecture, distribution release and all three COSMIC package versions with each signed build. A package from another distribution or a newer system revision stays disabled. On derivatives of Arch a different package revision can leave the list empty.

## Maintainer setup

1. Pin the SHA-256 digest of the public PEM in `install.sh`. Commit the public RSA verification key as `compatibility/release.pem`. Keep the matching private PEM outside the checkout and store it as the Actions secret `CG_SIGNING_KEY`. Never distribute a private key. The release job verifies the signature against the committed key. A checkout without the key supports local development and fails closed on downloads.
2. By default CI uses an Ubuntu 24.04 container with the signed Pop!_OS repository and the exact compositor commit listed in `compatibility/popos/revisions.json`. This is a package build check, not a live Pop!_OS session. Optionally set `POP_OS_IMAGE` to a trusted, publicly pullable Pop!_OS 24.04 container image pinned with `@sha256:<digest>`. It needs the Pop repositories, signing keys, Python 3.10+, bash and a matching os-release. Plain Ubuntu does not qualify. The Fedora jobs use 44 and 45. The Arch job uses rolling repositories. Profiles without all three matching COSMIC packages fail separately.
3. Protect main and the GitHub environment `stable`. Restrict approval to the maintainer. Enable Actions, artifact uploads and issue creation. Run Native packages manually first. Set repository variable `CG_PUBLISH` to `true` only when ready for public Nightly builds. Leave it unset during testing.
4. COSMIC updates runs at 05:37 UTC, on main pushes and on demand. It checks the newest stable upstream tag separately from distro builds. Arch and Fedora resolve the matching epoch tag. Pop!_OS maps the distribution revision to an exact commit. Inspect the patch diagnostics in the linked Actions run if a compatibility issue opens. Fix hooks or overlay modules and refresh checksums in a reviewed change. Never blindly update the source pins.
5. The release job accepts successful matrix artifacts only. It signs the catalog, publishes the archive and bootstrap script, and skips an identical source commit and set of profiles. A temporarily missing profile does not remove previously published downloads. Use the Release workflow with an existing Nightly tag on main to verify its assets and promote them in place. Only the repository owner can initiate promotion. Verify actual desktop behavior before approval.

## Adding a distribution

Add an ID mapping and archive extension to `compatibility/profiles.json`, implement the four functions in `installer/<profile>/native.py`, add a packaging recipe in `packaging/<profile>/native.sh`, and declare the matrix image and build dependencies. Extend binary extraction and manager installation for any new archive format. Profile code must return exact versions including epochs, enumerate local or downloadable originals and supply a local recovery command.

Use a disposable native VM. Check install cancellation, missing backups, interrupted transactions, an offline TTY restore, file ownership, dependencies and the display manager after a fresh login. Test tracking and reversal, app grid, adaptive empty spaces, dock reveal, workspace changes in both views and native four-finger actions. CI build success does not replace these checks.

## Recovery

Run `cosmic-gestures-restore` as the same user from a TTY. The package includes its own recovery tools under `/usr/lib/cosmic-gestures`. Keep the manager installed until recovery is complete. For local builds run `python3 installer/cli.py restore`. Legacy Arch v9 backups still use `bash cosmic-gestures.sh --rollback DIR`.

The private backup directory under `$XDG_DATA_HOME/cosmic-gestures/manager` defaults to `~/.local/share/cosmic-gestures/manager`. Preserve it. Each installation requires the exact package and matching binary. Recovery checks the system snapshot and refuses to overwrite a different package after a system update. Offline recovery assumes the required system dependencies are still installed.
