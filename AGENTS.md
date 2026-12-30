# COSMIC Gestures development

This repository is the source of truth for the desktop manager and compositor changes. The current development line targets COSMIC 1.12.0. The v0.8.0-alpha tag preserves the earlier standalone release.

## Where to work

- `manager/src/main.rs` contains the native Rust / libcosmic settings view, dialog handling and application state. `manager/src/backend.rs` holds the settings store, dependency rules and package status. `manager/transaction.sh` runs through COSMIC Terminal for confirmation. `manager/menu.py` manages the current user's desktop entry.
- `compositor/overlay/src/input/gestures/preferences.rs` is a single shared Rust module imported by the app and compiled into the patched compositor. Keep existing keys compatible and preserve the enabled v8 defaults for missing fields. Changing the schema incompatibly requires a migration.
- `compositor/overlay/src/input/overview_gesture.rs` drives the transitions. Physics and trajectory tests live under `input/gestures/`. Frame layout and dock rendering live under `backend/render/`. Paths here mirror upstream `src/`.
- `compositor/hooks/src/` has one integration diff per existing upstream file. Config monitoring is in `config/mod.rs.patch` and input routing in `input/mod.rs.patch`. Each gesture snapshots its preferences once. Keep file access out of gesture updates and rendering. Leave native four-finger actions and shortcuts alone.
- `cosmic-gestures.sh` is the short source installer. `packaging/arch/PKGBUILD` pins upstream. `tools/settings.py` handles optional workspace and dock settings. The checkout needs Python 3 to compose a patch. `dist/` and `build/` are generated or machine-local.

## Local workflow

From the repository root, build and test without changing the system.

```bash
cargo fmt --manifest-path manager/Cargo.toml -- --check
cargo test --locked --manifest-path manager/Cargo.toml -j 2
cargo build --locked --manifest-path manager/Cargo.toml -j 2
./manager/target/debug/cosmic-gestures --status
bash tests/check.sh
bash tests/patch.sh /path/to/cosmic-comp
```

For the patch test use a Git checkout containing commit `0681eaf68324d2afd8cac175d1e10a22b7d34cdf`. It exports a fresh tree and never patches the supplied checkout. Use `python3 tools/compose.py --refresh` after intentional edits to hooks, overlay modules, the PKGBUILD or settings helper. Inspect the checksum changes, then run `python3 tools/bundle.py` and repeat the tests. Do not edit the generated installer or turn off integrity checks to make tests pass.

To adjust an existing upstream file in an isolated tree, set `UPSTREAM` to that checkout. The following example changes only the temporary export.

```bash
repo="$PWD"
tree=$(mktemp -d)
git -C "$UPSTREAM" archive 0681eaf68324d2afd8cac175d1e10a22b7d34cdf | tar -xf - -C "$tree"
python3 tools/compose.py "$tree/gestures.patch"
cd "$tree"
git init -q
git add src
git apply --check gestures.patch
git apply gestures.patch
cargo check --locked -j 2
```

Edit the desired existing file in that tree, for example `src/input/mod.rs`. Regenerate its integration diff with `git diff --binary -- src/input/mod.rs > "$repo/compositor/hooks/src/input/mod.rs.patch"`. New files belong directly in the overlay. Return to the repository root before refreshing checksums.

## Handoff and safety

The launcher is a settings app. Running it never installs a package automatically. The 0.9 manager can save preferences while v8 is running. Activation requires installing a compatible compositor once and starting a new session. Runtime preferences are per user. Package replacement affects the system. Restore returns to the exact previously installed package, which can itself be v8.

Check the live desktop separately after an intentional install. Verify three-finger tracking, reversal, app grid, adaptive empty spaces, dock reveal, switching spaces in both views, and the unchanged four-finger behavior. Check the transition in both directions. Keep backups private. Do not publish, install, replace packages or trigger logout as part of tests. Use the user's configured Git identity only, with no assistant attribution or co-author trailers. Preserve MIT and GPL provenance as documented in NOTICE.md.
