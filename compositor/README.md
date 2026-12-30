# Compositor source layout

The base is [System76 cosmic-comp 1.12.0](https://github.com/pop-os/cosmic-comp/tree/0681eaf68324d2afd8cac175d1e10a22b7d34cdf). The patch combines shared Rust modules with one integration diff per upstream file.

| Change | Source |
| --- | --- |
| Swipe distance, velocity, easing and release | [overview_motion.rs](overlay/src/input/gestures/overview_motion.rs) |
| Animation state, reversals, page changes | [overview_gesture.rs](overlay/src/input/overview_gesture.rs) |
| Window layout and preview transforms | [overview.rs](overlay/src/backend/render/overview.rs) |
| Rendering of overview chrome | [overview_chrome.rs](overlay/src/backend/render/wayland/overview_chrome.rs) |
| App and compositor preference schema | [preferences.rs](overlay/src/input/gestures/preferences.rs) |
| Gesture routing | [input/mod.rs.patch](hooks/src/input/mod.rs.patch) |
| Preference watcher | [config/mod.rs.patch](hooks/src/config/mod.rs.patch) |
| Other changes to upstream files | [hooks/src](hooks/src/) |
| Regression tests | [overview_reversal_tests.rs](overlay/src/input/gestures/overview_reversal_tests.rs) |

Each new Rust file under `overlay/src` is copied to the same relative path in the patched source tree. Each file in `hooks/src` is a Git diff for a single existing file. Run `python3 tools/compose.py --refresh` at the repository root after changing those inputs. The [development guide](../docs/development.md) explains how to work against an isolated upstream tree.

For Pop!_OS, `tools/compose.py --commit SHA OUTPUT` selects the matching files under `compatibility/popos/src` when the revision is known. The shared overlay stays unchanged. Package compatibility is checked separately from patch applicability.
