#!/usr/bin/env bash
# SPDX-License-Identifier: MIT AND GPL-3.0-only
# Copyright (c) 2026 Federico Calicchia
# COSMIC Gestures 0.8.0-alpha. The separate compositor patch and recipe are GPL-3.0-only.
set -euo pipefail

fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'HELP'
COSMIC Gestures 0.8.0-alpha | cosmic-comp 1.12.0
  --detect              Print distribution, Linux family and architecture
  --check               Check installed versions and prerequisites without writing
  --prepare-only        Export a verified patch and PKGBUILD
  --build               Build the Arch package (default)
  --install             Back up the current package, build and install via Pacman
  --rollback DIR        Restore the package saved by --install in DIR
Options
  --workdir DIR         Use a new directory for preparation, build or install
  --jobs N              Cargo parallelism, 1 to 32 (default 2)
  --rollback-package FILE   Trusted archive of the exact installed version
  --horizontal          Opt into horizontal workspaces on install
  --dock                Add the app button to a compatible custom dock on install
  --help                Show this help
Run as a regular user. Review all source files before building.
HELP
}

# Parse only distribution identifiers. Never execute the contents of os-release.
identify() {
    local file=$1 key raw item
    local -a parents=()
    distro=unknown family=unknown
    if [[ -r $file ]]; then
        while IFS='=' read -r key raw || [[ -n $key ]]; do
            case $key in ID|ID_LIKE) ;; *) continue ;; esac
            case $raw in
                \"*\"|\'*\') raw=${raw:1:${#raw}-2} ;;
            esac
            raw=${raw,,}
            [[ $raw =~ ^[a-z0-9._[:blank:]-]+$ ]] || continue
            if [[ $key == ID ]]; then
                [[ $raw =~ ^[a-z0-9._-]+$ ]] && distro=$raw
            else
                read -ra parents <<< "$raw"
            fi
        done < "$file"
    fi
    for item in "$distro" "${parents[@]}"; do
        case $item in
            arch|archlinux|cachyos|manjaro|endeavouros|garuda|artix|steamos) family=arch ;;
            debian|ubuntu|pop|linuxmint|zorin|kali|elementary|raspbian) family=debian ;;
            fedora|rhel|centos|rocky|almalinux|nobara|bazzite|bluefin) family=fedora ;;
            suse|opensuse|opensuse-*|sles) family=suse ;;
            nixos|gentoo|alpine|void|solus) family=$item ;;
            *) continue ;;
        esac
        break
    done
    arch=$(uname -m)
}
detect() {
    local file=/etc/os-release
    [[ -r $file ]] || file=/usr/lib/os-release
    identify "$file"
    printf 'Distribution: %s\nBase: %s\nArchitecture: %s\n' "$distro" "$family" "$arch"
}

need() { local exe; for exe in "$@"; do command -v "$exe" >/dev/null || fail "Missing $exe"; done; }
platform() {
    [[ $family == arch && $distro != steamos && $distro != unknown ]] ||
        fail "Detected $distro ($family). Packaging is available only for mutable Arch systems."
    [[ $arch == x86_64 ]] || fail 'The Arch package requires x86_64.'
    ((EUID != 0)) || fail 'Run as a regular user, without sudo.'
    need pacman vercmp sha256sum bsdtar realpath awk
}
versions() {
    local name record version
    for name in cosmic-comp cosmic-workspaces cosmic-app-library; do
        record=$(pacman -Q "$name") || fail "Missing $name"
        version=${record#* }
        [[ $record == "$name "* && $version =~ ^([0-9]+:)?1\.12\.0-[0-9]+(\.[0-9]+)?$ ]] ||
            fail "$record is outside the supported 1.12.0 series."
        printf '%s\n' "$record"
        if [[ $name == cosmic-comp ]]; then current=$version; fi
    done
    epoch=0
    [[ $current != *:* ]] || epoch=${current%%:*}
    target=1.12.0-1.9
    [[ $epoch == 0 ]] || target=$epoch:$target
    [[ $(vercmp "$target" "$current") != -1 ]] || fail 'A newer revision is installed. Refusing to downgrade.'
}
copy_sources() {
    cat > "$work/PKGBUILD" <<'CG_END_1'
# SPDX-License-Identifier: GPL-3.0-only
pkgname=cosmic-comp
pkgver=1.12.0
pkgrel=1.9
pkgdesc='COSMIC compositor with experimental three-finger workspace and overview gestures'
arch=('x86_64')
url='https://github.com/pop-os/cosmic-comp'
license=('GPL-3.0-only')
groups=('cosmic')
depends=('fontconfig' 'libgcc' 'glibc' 'libdisplay-info' 'libseat.so=1-64'
         'libinput' 'libxcb' 'libxkbcommon' 'mesa' 'pixman' 'systemd-libs' 'wayland')
makedepends=('rust' 'git' 'just' 'lld')
options=('!lto' '!debug')
source=('cosmic-comp::git+https://github.com/pop-os/cosmic-comp.git#commit=0681eaf68324d2afd8cac175d1e10a22b7d34cdf'
        'overview-gestures-v8.patch')
sha256sums=('SKIP'
            '9326a8ffaf76e4d21fae3b7e2482b87394b2774ee834f3e1345fa6ae8e12f437')
prepare() {
    cd "$srcdir/cosmic-comp"
    [[ "$(git rev-parse HEAD)" == 0681eaf68324d2afd8cac175d1e10a22b7d34cdf ]]
    [[ "$(git hash-object src/input/mod.rs)" == 496fa07660166c461aa7bbfc7e96e78cc2b021fe ]]
    git apply --check "$srcdir/overview-gestures-v8.patch"
    git apply "$srcdir/overview-gestures-v8.patch"
}
build() {
    cd "$srcdir/cosmic-comp"
    export CARGO_BUILD_JOBS="${COSMIC_BUILD_JOBS:-2}"
    export CARGO_PROFILE_RELEASE_LTO=false
    export CARGO_TARGET_DIR="$srcdir/cosmic-comp/target"
    export CARGO_NET_GIT_FETCH_WITH_CLI=true
    rustc --edition 2024 --test src/input/gestures/overview_reversal_tests.rs -o "$srcdir/gesture-tests"
    "$srcdir/gesture-tests"
    just build-release --locked
}
package() {
    cd "$srcdir/cosmic-comp"
    export CARGO_TARGET_DIR="$srcdir/cosmic-comp/target"
    just rootdir="$pkgdir" install
}
CG_END_1
    cat > "$work/overview-gestures-v8.patch" <<'CG_END_2'
diff --git a/src/backend/render/mod.rs b/src/backend/render/mod.rs
index 9ad61588..2a8c383c 100644
--- a/src/backend/render/mod.rs
+++ b/src/backend/render/mod.rs
@@ -35,7 +35,10 @@ use crate::{
         layout::tiling::ANIMATION_DURATION,
         zoom::ZoomState,
     },
-    utils::{prelude::*, quirks::workspace_overview_is_open},
+    utils::{
+        prelude::*,
+        quirks::{WORKSPACE_OVERVIEW_NAMESPACE, workspace_overview_is_open},
+    },
     wayland::{
         handlers::{
             compositor::FRAME_TIME_FILTER,
@@ -90,6 +93,7 @@ use smithay_egui::EguiState;
 pub mod animations;
 pub mod cursor;
 pub mod element;
+pub(crate) mod overview;
 pub mod shadow;
 pub mod wayland;
 use self::element::{AsGlowRenderer, CosmicElement};
@@ -617,6 +621,7 @@ pub enum ElementFilter {
     All,
     ExcludeWorkspaceOverview,
     LayerShellOnly,
+    OverviewGesture,
 }
 
 pub fn output_elements<R>(
@@ -683,7 +688,13 @@ where
 
     std::mem::drop(shell_guard);
 
-    let element_filter = if workspace_overview_is_open(output) {
+    let interactive_overview = {
+        let shell = shell.read();
+        shell.session_lock.is_none() && shell.workspace_overview_progress.is_some()
+    };
+    let element_filter = if interactive_overview {
+        ElementFilter::OverviewGesture
+    } else if crate::utils::quirks::overview_scene_is_open(output) {
         ElementFilter::LayerShellOnly
     } else {
         ElementFilter::All
@@ -763,6 +774,26 @@ where
     );
 
     let shell = shell.read();
+    let transition =
+        if element_filter == ElementFilter::OverviewGesture && shell.session_lock.is_none() {
+            shell.workspace_overview_progress
+        } else {
+            None
+        };
+    // The visible page moves on the first input frame, even if its peer
+    // has not yet committed. Map the peer directly at the shared seam.
+    let ready = transition.is_some() && workspace_overview_is_open(output);
+    let apps_ready =
+        transition.is_some_and(|s| s.grid) && crate::utils::quirks::app_grid_is_open(output);
+    let (p, mut grid) = transition.map_or((0., None), |s| s.frame(Instant::now()));
+    if grid.is_some() && !apps_ready && shell.seats.last_active().active_output() != *output {
+        grid = Some(0.);
+    }
+    let mut desktop_alpha = if (grid.is_some() && (ready || apps_ready)) || (ready && p >= 1.) {
+        0.0
+    } else {
+        1.0
+    };
     let overview = shell.overview_mode();
     let (resize_mode, resize_indicator) = shell.resize_mode();
     let resize_indicator = resize_indicator.map(|indicator| (resize_mode, indicator));
@@ -798,7 +829,7 @@ where
         .find(|w| w.handle == current.0)
         .ok_or(OutputNoMode)?;
     let is_active_space = workspace.output == focused_output;
-    let active_hint = if shell.active_hint {
+    let active_hint = if shell.active_hint && transition.is_none() {
         theme.cosmic().active_hint as u8
     } else {
         0
@@ -818,6 +849,30 @@ where
         })
         .unwrap_or_else(|| ((0., 0.).into(), 1.));
 
+    // Always clip the moving pages below the actual reserved top edge,
+    // including transparent panels, fractional scales and floating margins.
+    let top = if matches!(
+        element_filter,
+        ElementFilter::OverviewGesture | ElementFilter::LayerShellOnly
+    ) {
+        let map = smithay::desktop::layer_map_for_output(output);
+        let edge = map.non_exclusive_zone().loc.y;
+        ((edge as f64 * scale).round() as i32).clamp(0, output_size.h)
+    } else {
+        0
+    };
+    // A lateral handoff has two real pages sharing one pixel edge. Sample
+    // both once per output, even if a layer commits during this frame.
+    let slide = set
+        .overview_slide
+        .filter(|s| {
+            shell.session_lock.is_none()
+                && zoom_scale == 1.
+                && (element_filter == ElementFilter::LayerShellOnly
+                    || transition.is_some_and(|t| t.lateral || (t.next_swipe_ready() && p >= 1.)))
+                && (s.motion.flight.is_none() || s.motion.animating())
+        })
+        .map(|s| (s, s.motion.sample()));
     let crop_to_output = |element: WorkspaceRenderElement<R>| {
         CropRenderElement::from_element(
             RescaleRenderElement::from_element(
@@ -833,6 +888,30 @@ where
         )
     };
 
+    let crop_desktop = |element: WorkspaceRenderElement<R>| {
+        let p = if ready && grid.is_none() {
+            p as f64
+        } else {
+            0.0
+        };
+        let (anchor, factor) = if zoom_scale == 1.0 && p > 0.0 {
+            (
+                Point::from((output_size.w / 2, -4 * output_size.h)),
+                1.0 - 0.25 * p,
+            )
+        } else {
+            (
+                focal_point.as_logical().to_physical(scale).to_i32_round(),
+                zoom_scale,
+            )
+        };
+        CropRenderElement::from_element(
+            RescaleRenderElement::from_element(element, anchor, factor),
+            scale,
+            Rectangle::from_size(output_size),
+        )
+    };
+
     render_input_order::<()>(&shell, output, previous, current, element_filter, |stage| {
         match stage {
             Stage::ZoomUI => {
@@ -847,6 +926,7 @@ where
             }
             Stage::LayerPopup {
                 popup,
+                layer,
                 location,
                 workspace_idx,
                 ..
@@ -859,6 +939,15 @@ where
                 })
                 .unwrap_or([0; 4]);
 
+                let interactive_layer = transition.is_some()
+                    && (layer.namespace() == WORKSPACE_OVERVIEW_NAMESPACE
+                        || (grid.is_some()
+                            && layer.namespace() == crate::utils::quirks::GRID_NAMESPACE));
+                // Popups are not part of the preview layout.
+                if interactive_layer && zoom_scale == 1.0 {
+                    return ControlFlow::Continue(());
+                }
+                let layer_alpha = 1.0;
                 let namespace = output
                     .user_data()
                     .get::<OutputId>()
@@ -874,7 +963,7 @@ where
                         .to_physical_precise_round(scale),
                     geometry.to_local(output).as_logical().to_f64(),
                     Scale::from(scale),
-                    1.0,
+                    layer_alpha,
                     false,
                     radii,
                     None,
@@ -884,7 +973,7 @@ where
                         elements.extend(
                             crop_to_output(NamespacedElement::new(elem, namespace).into())
                                 .map(Into::into),
-                        )
+                        );
                     },
                     None,
                 )
@@ -894,6 +983,44 @@ where
                 location,
                 workspace_idx,
             } => {
+                let mut location = location;
+                let mut dock_opacity = 1.;
+                if layer.namespace() == "Dock"
+                    && set.dock_hidden > 0
+                    && zoom_scale == 1.
+                    && transition.is_some_and(|s| s.revealing_dock())
+                {
+                    let current = crate::utils::quirks::dock_hidden_distance(output);
+                    let reveal = if transition.is_some_and(|s| s.direct_apps) {
+                        if apps_ready { grid.unwrap_or(0.) } else { 0. }
+                    } else if ready {
+                        p
+                    } else {
+                        0.
+                    };
+                    let reveal = if transition.is_some_and(|s| !s.grid) {
+                        let space = set.dock_clearance.lock().ok().and_then(|v| *v);
+                        crate::input::gestures::overview_motion::dock_reveal(
+                            set.dock_hidden,
+                            space,
+                            reveal,
+                        )
+                    } else {
+                        reveal
+                    };
+                    // Preserve the activation handle. Only soften the first
+                    // exposed pixels when a hidden dock has been raised.
+                    dock_opacity = crate::input::gestures::overview_motion::dock_opacity(
+                        set.dock_hidden,
+                        current,
+                        reveal,
+                    );
+                    location.y += crate::input::gestures::overview_motion::dock_offset(
+                        set.dock_hidden,
+                        current,
+                        reveal,
+                    );
+                }
                 let mut geometry = layer.geometry().as_global();
                 geometry.loc += location;
                 let geometry = geometry.to_local(output).as_logical();
@@ -907,37 +1034,109 @@ where
                 })
                 .unwrap_or([0; 4]);
 
+                let interactive_layer = transition.is_some()
+                    && (layer.namespace() == WORKSPACE_OVERVIEW_NAMESPACE
+                        || (grid.is_some()
+                            && layer.namespace() == crate::utils::quirks::GRID_NAMESPACE));
+                let moving = interactive_layer && zoom_scale == 1.0;
+                let is_grid = layer.namespace() == crate::utils::quirks::GRID_NAMESPACE;
+                if moving && grid.is_none() && p <= 0.0 {
+                    return ControlFlow::Continue(());
+                }
+                if moving && grid.is_none() && p >= 1.0 && ready {
+                    desktop_alpha = 0.0;
+                }
+                let compose_page = moving
+                    || (element_filter == ElementFilter::LayerShellOnly
+                        && shell.session_lock.is_none()
+                        && zoom_scale == 1.0
+                        && (layer.namespace() == WORKSPACE_OVERVIEW_NAMESPACE || is_grid));
+                // app-library creates a fullscreen layer before it supplies
+                // the panel padding. Never blur the whole display in between.
+                let page_blur = if is_grid && padded.size == geometry.size {
+                    0
+                } else {
+                    blur_strength
+                };
+                let layer_alpha = if is_grid && moving && !transition.is_some_and(|t| t.lateral) {
+                    grid.map_or(1., |q| {
+                        crate::input::gestures::overview_motion::smooth(q / 0.10)
+                    })
+                } else {
+                    1.
+                };
+                let layer_alpha = layer_alpha * dock_opacity;
                 let namespace = output
                     .user_data()
                     .get::<OutputId>()
                     .map(|id| id.namespace_for_workspace(workspace_idx))
                     .unwrap_or(workspace_idx);
 
-                push_render_elements_from_surface_tree(
-                    renderer,
-                    layer.wl_surface(),
-                    location
-                        .to_local(output)
-                        .as_logical()
-                        .to_physical_precise_round(scale),
-                    geometry.to_f64(),
-                    Scale::from(scale),
-                    1.0,
-                    false,
-                    radii,
-                    padded.to_f64(),
-                    blur_strength,
-                    FRAME_TIME_FILTER,
-                    &mut |elem| {
-                        elements.extend(
-                            crop_to_output(NamespacedElement::new(elem, namespace).into())
-                                .map(Into::into),
+                // Two adjacent empty workspaces can use the same live app grid.
+                // Give each side a distinct render id and scissor.
+                let double_grid = is_grid
+                    && compose_page
+                    && slide.is_some_and(|(s, _)| s.pages.from_apps && s.pages.to_apps);
+                for copy in 0..=usize::from(double_grid) {
+                    let namespace = namespace ^ (copy << (usize::BITS - 3));
+                    let mut tree = Vec::new();
+                    push_render_elements_from_surface_tree(
+                        renderer,
+                        layer.wl_surface(),
+                        location
+                            .to_local(output)
+                            .as_logical()
+                            .to_physical_precise_round(scale),
+                        geometry.to_f64(),
+                        Scale::from(scale),
+                        layer_alpha,
+                        false,
+                        radii,
+                        padded.to_f64(),
+                        page_blur,
+                        FRAME_TIME_FILTER,
+                        &mut |elem| {
+                            if compose_page {
+                                tree.push(elem);
+                            } else {
+                                elements.extend(
+                                    crop_to_output(NamespacedElement::new(elem, namespace).into())
+                                        .map(Into::into),
+                                );
+                            }
+                        },
+                        None,
+                    );
+                    if !tree.is_empty()
+                        && overview::render(
+                            renderer,
+                            tree,
+                            layer.wl_surface(),
+                            namespace,
+                            workspace,
+                            set,
+                            output_size,
+                            top,
+                            theme.cosmic().radius_m()[0].round().clamp(8., 20.) as i32,
+                            scale,
+                            if moving { p } else { 1.0 },
+                            if slide.is_some() { None } else { grid },
+                            slide,
+                            copy,
+                            is_grid,
+                            shell.workspaces.layout
+                                == cosmic_comp_config::workspace::WorkspaceLayout::Horizontal,
+                            &mut elements,
                         )
-                    },
-                    None,
-                );
+                    {
+                        desktop_alpha = 0.0;
+                    }
+                }
             }
             Stage::OverrideRedirect { surface, location } => {
+                if desktop_alpha <= 0.0 {
+                    return ControlFlow::Continue(());
+                }
                 if let Some(wl_surface) = surface.wl_surface() {
                     let mut geometry = surface.geometry().as_global();
                     geometry.loc += location;
@@ -951,18 +1150,21 @@ where
                             .to_physical_precise_round(scale),
                         geometry.to_local(output).as_logical().to_f64(),
                         Scale::from(scale),
-                        1.0,
+                        desktop_alpha,
                         false,
                         [0; 4],
                         None,
                         blur_strength,
                         FRAME_TIME_FILTER,
-                        &mut |elem| elements.extend(crop_to_output(elem.into()).map(Into::into)),
+                        &mut |elem| elements.extend(crop_desktop(elem.into()).map(Into::into)),
                         None,
                     );
                 }
             }
             Stage::StickyPopups(layout) => {
+                if desktop_alpha <= 0.0 {
+                    return ControlFlow::Continue(());
+                }
                 let alpha = match &overview.0 {
                     OverviewMode::Started(_, started) => {
                         (1.0 - (Instant::now().duration_since(*started).as_millis()
@@ -981,13 +1183,16 @@ where
                     OverviewMode::None => 1.0,
                 };
 
-                layout.render_popups(renderer, alpha, scanout_node, &mut |elem| {
-                    if let Some(elem) = crop_to_output(elem.into()) {
+                layout.render_popups(renderer, alpha * desktop_alpha, scanout_node, &mut |elem| {
+                    if let Some(elem) = crop_desktop(elem.into()) {
                         elements.push(elem.into())
                     }
                 });
             }
             Stage::Sticky(layout) => {
+                if desktop_alpha <= 0.0 {
+                    return ControlFlow::Continue(());
+                }
                 let alpha = match &overview.0 {
                     OverviewMode::Started(_, started) => {
                         (1.0 - (Instant::now().duration_since(*started).as_millis()
@@ -1020,26 +1225,30 @@ where
                     }),
                     resize_indicator.clone(),
                     active_hint,
-                    alpha,
+                    alpha * desktop_alpha,
                     theme.cosmic(),
                     scanout_node,
                     &mut |elem| {
-                        if let Some(elem) = crop_to_output(elem.into()) {
+                        if let Some(elem) = crop_desktop(elem.into()) {
                             elements.push(elem.into())
                         }
                     },
                 );
             }
             Stage::WorkspacePopups { workspace, offset } => {
+                if desktop_alpha <= 0.0 {
+                    return ControlFlow::Continue(());
+                }
                 workspace.render_popups(
                     renderer,
                     last_active_seat,
                     !move_active && is_active_space,
+                    desktop_alpha,
                     overview.clone(),
                     theme.cosmic(),
                     scanout_node,
                     &mut |elem| {
-                        if let Some(elem) = crop_to_output(elem) {
+                        if let Some(elem) = crop_desktop(elem) {
                             elements.push(CosmicElement::Workspace(
                                 RelocateRenderElement::from_element(
                                     elem,
@@ -1052,17 +1261,21 @@ where
                 );
             }
             Stage::Workspace { workspace, offset } => {
+                if desktop_alpha <= 0.0 {
+                    return ControlFlow::Continue(());
+                }
                 workspace.render(
                     renderer,
                     last_active_seat,
                     !move_active && is_active_space,
+                    desktop_alpha,
                     overview.clone(),
                     resize_indicator.clone(),
                     active_hint,
                     theme.cosmic(),
                     scanout_node,
                     &mut |elem| {
-                        if let Some(elem) = crop_to_output(elem) {
+                        if let Some(elem) = crop_desktop(elem) {
                             elements.push(CosmicElement::Workspace(
                                 RelocateRenderElement::from_element(
                                     elem,
@@ -1273,7 +1486,13 @@ where
     let zoom_state = shell_ref.zoom_state().cloned();
     std::mem::drop(shell_ref);
 
-    let element_filter = if workspace_overview_is_open(output) {
+    let interactive_overview = {
+        let shell = shell.read();
+        shell.session_lock.is_none() && shell.workspace_overview_progress.is_some()
+    };
+    let element_filter = if interactive_overview {
+        ElementFilter::OverviewGesture
+    } else if crate::utils::quirks::overview_scene_is_open(output) {
         ElementFilter::LayerShellOnly
     } else {
         ElementFilter::All
diff --git a/src/backend/render/overview.rs b/src/backend/render/overview.rs
new file mode 100644
index 00000000..69251707
--- /dev/null
+++ b/src/backend/render/overview.rs
@@ -0,0 +1,716 @@
+// SPDX-License-Identifier: GPL-3.0-only
+//! COSMIC 1.12 places live window captures in individual Wayland subsurfaces.
+//! The client creates a second wl_buffer around the very same DMA-BUF, so
+//! comparing the Wayland object ids would not identify the window.
+use super::{
+    AsGlowRenderer, CosmicElement, SurfaceRenderElement,
+    wayland::{clipped_surface::ClippedSurfaceRenderElement, overview_chrome::OverviewChrome},
+};
+use crate::input::gestures::overview_motion::page_offset;
+use crate::{
+    input::gestures::overview_motion::interpolate,
+    shell::{
+        CosmicMappedRenderElement, CosmicSurface, Workspace, WorkspaceRenderElement, WorkspaceSet,
+    },
+    utils::prelude::*,
+};
+use smithay::{
+    backend::renderer::element::{
+        Element, Id, NamespacedElement, RenderElement,
+        utils::{CropRenderElement, Relocate, RelocateRenderElement, RescaleRenderElement},
+    },
+    desktop::space::SpaceElement,
+    reexports::wayland_server::protocol::wl_buffer::WlBuffer,
+    utils::{Logical, Physical, Point, Rectangle, Scale, Size},
+    wayland::dmabuf::get_dmabuf,
+};
+use std::sync::Mutex;
+
+type Rect = Rectangle<i32, Physical>;
+type Key = (u64, u64, u32);
+#[derive(Default)]
+struct CaptureKeys(Mutex<[Option<Key>; 4]>);
+
+fn key(buffer: &WlBuffer) -> Option<Key> {
+    let dmabuf = get_dmabuf(buffer).ok()?;
+    let stat = rustix::fs::fstat(dmabuf.handles().next()?).ok()?;
+    let offset = dmabuf.offsets().next()?;
+    Some((stat.st_dev as u64, stat.st_ino as u64, offset))
+}
+
+pub(crate) fn note_capture(window: &CosmicSurface, buffer: &WlBuffer) {
+    let Some(k) = key(buffer) else {
+        return;
+    };
+    let recent = window
+        .0
+        .user_data()
+        .get_or_insert_threadsafe(CaptureKeys::default);
+    if let Ok(mut keys) = recent.0.lock() {
+        if keys[0] != Some(k) {
+            keys.rotate_right(1);
+            keys[0] = Some(k);
+        }
+    }
+}
+
+struct Source {
+    window: CosmicSurface,
+    size: Size<i32, Logical>,
+    rect: Rect,
+    keys: [Option<Key>; 4],
+}
+
+fn source(window: CosmicSurface, rect: Rectangle<i32, Logical>, scale: f64) -> Source {
+    let keys = window
+        .0
+        .user_data()
+        .get::<CaptureKeys>()
+        .and_then(|k| k.0.lock().ok().map(|keys| *keys))
+        .unwrap_or_default();
+    Source {
+        size: window.geometry().size,
+        window,
+        rect: rect.to_physical_precise_round(scale),
+        keys,
+    }
+}
+
+fn sources(workspace: &Workspace, set: &WorkspaceSet, scale: f64) -> Vec<Source> {
+    let mut result = Vec::new();
+    for fs in workspace.get_fullscreen_surfaces() {
+        result.push(source(
+            fs.surface.clone(),
+            workspace.fullscreen_geometry_for(fs).as_logical(),
+            scale,
+        ));
+    }
+    for elem in workspace.mapped().chain(set.sticky_layer.mapped()) {
+        let Some(geo) = workspace
+            .element_geometry(elem)
+            .or_else(|| set.sticky_layer.element_geometry(elem))
+        else {
+            continue;
+        };
+        let win = elem.active_window();
+        if win.is_minimized() {
+            continue;
+        }
+        let mut rect = elem.active_window_geometry();
+        rect.loc += geo.loc.as_logical();
+        if !rect.is_empty() {
+            result.push(source(win, rect, scale));
+        }
+    }
+    result
+}
+
+fn coordinates(r: Rect) -> [i32; 4] {
+    [r.loc.x, r.loc.y, r.size.w, r.size.h]
+}
+
+/// Rescale first, crop in the original coordinate space, then translate. This
+/// preserves the fractional-scale viewport even when a window is partly offscreen.
+pub(super) fn place<R>(
+    element: WorkspaceRenderElement<R>,
+    rect: Rect,
+    viewport: Rect,
+    scale: f64,
+) -> Option<CosmicElement<R>>
+where
+    R: AsGlowRenderer,
+    R::TextureId: Send + Clone + 'static,
+    CosmicMappedRenderElement<R>: RenderElement<R>,
+    WorkspaceRenderElement<R>: RenderElement<R>,
+{
+    let original = element.geometry(scale.into());
+    if original.is_empty() || rect.is_empty() {
+        return None;
+    }
+    let offset = rect.loc - original.loc;
+    let factor = Scale {
+        x: rect.size.w as f64 / original.size.w as f64,
+        y: rect.size.h as f64 / original.size.h as f64,
+    };
+    let scaled = RescaleRenderElement::from_element(element, original.loc, factor);
+    let clip = Rectangle::new(viewport.loc - offset, viewport.size);
+    let cropped = CropRenderElement::from_element(scaled, scale, clip)?;
+    Some(CosmicElement::Workspace(
+        RelocateRenderElement::from_element(cropped, offset, Relocate::Relative),
+    ))
+}
+
+/// Retain geometry only. The client owns its buffers and may release them as
+/// soon as a workspace loses focus. Never keep a screenshot for a later swipe.
+#[derive(Default)]
+struct LastSlot(
+    Mutex<
+        Option<(
+            crate::wayland::protocols::workspace::WorkspaceHandle,
+            Size<i32, Physical>,
+            usize,
+            Rect,
+        )>,
+    >,
+);
+
+impl Source {
+    fn slot(&self) -> &LastSlot {
+        self.window
+            .0
+            .user_data()
+            .get_or_insert_threadsafe(LastSlot::default)
+    }
+}
+
+/// For a workspace that hasn't been displayed yet the client has not sent any
+/// slots. Fit live surfaces into the available body until its first layout.
+fn fit_slot(area: Rect, idx: usize, n: usize, source: Size<i32, Logical>, scale: f64) -> Rect {
+    let rows = if n > 2 { 2 } else { 1 };
+    let per_row = n.div_ceil(rows);
+    let row = idx / per_row;
+    let cols = (n - row * per_row).min(per_row);
+    let w = area.size.w / cols as i32;
+    let h = area.size.h / rows as i32;
+    let pad = (16. * scale).round() as i32;
+    let header = (36. * scale).round() as i32;
+    let k = ((w - 2 * pad).max(1) as f64 / source.w.max(1) as f64)
+        .min((h - 2 * pad - header).max(1) as f64 / source.h.max(1) as f64);
+    let size = source.to_physical_precise_round(k);
+    let offset = Point::new(
+        w * (idx % per_row) as i32 + (w - size.w) / 2,
+        h * row as i32 + (h + header - size.h) / 2,
+    );
+    Rect::new(area.loc + offset, size)
+}
+
+fn slide_windows<R>(
+    renderer: &mut R,
+    namespace: usize,
+    set: &WorkspaceSet,
+    size: Size<i32, Physical>,
+    body: Rect,
+    radius: i32,
+    scale: f64,
+    slide: crate::shell::OverviewSlide,
+    q: f32,
+    native_side: Option<usize>,
+    elements: &mut Vec<CosmicElement<R>>,
+) -> Vec<Rect>
+where
+    R: AsGlowRenderer,
+    R::TextureId: Send + Clone + 'static,
+    CosmicMappedRenderElement<R>: RenderElement<R>,
+    WorkspaceRenderElement<R>: RenderElement<R>,
+{
+    use crate::input::gestures::overview_motion::{slide_offsets, smooth};
+    let mut glass = Vec::new();
+    if body.is_empty() {
+        return glass;
+    }
+
+    let offsets = slide_offsets(size.w, slide.forward, q);
+    let mut area = body;
+    area.size.h = (area.size.h - (76. * scale).round() as i32).max(1);
+    for (side, handle) in [slide.from, slide.to].into_iter().enumerate() {
+        if slide.pages.at(side == 1) || native_side == Some(side) {
+            continue;
+        }
+        let Some(space) = set.workspaces.iter().find(|w| w.handle == handle) else {
+            continue;
+        };
+        let windows = sources(space, set, scale);
+        let ns = namespace ^ ((side + 1) << (usize::BITS - 2));
+        for (i, src) in windows.iter().enumerate() {
+            if src.size.w <= 0 || src.size.h <= 0 {
+                continue;
+            }
+            let fallback = fit_slot(area, i, windows.len(), src.size, scale);
+            let mut slot = src
+                .slot()
+                .0
+                .lock()
+                .ok()
+                .and_then(|s| *s)
+                .filter(|(id, output, count, _)| {
+                    *id == handle && *output == size && *count == windows.len()
+                })
+                .map_or(fallback, |(_, _, _, r)| r);
+            // The first native layout can reach us after a drag has started.
+            // If that happens ease out the remaining difference during release.
+            if side == 1
+                && slide.motion.flight.is_some()
+                && slot != fallback
+                && q > slide.motion.position
+            {
+                let t = (q - slide.motion.position) / (1. - slide.motion.position).max(0.001);
+                if let Some(first) = src.window.0.user_data().get::<FirstSlot>() {
+                    if let Some((id, old)) = first.0.lock().ok().and_then(|s| *s)
+                        && id == slide.motion.id
+                    {
+                        let [x, y, w, h] =
+                            interpolate(coordinates(old), coordinates(slot), smooth(t));
+                        slot = Rect::new((x, y).into(), (w, h).into());
+                    }
+                }
+            } else if side == 1 && slide.motion.flight.is_none() {
+                let first = src
+                    .window
+                    .0
+                    .user_data()
+                    .get_or_insert_threadsafe(FirstSlot::default);
+                if let Ok(mut s) = first.0.lock() {
+                    *s = Some((slide.motion.id, slot));
+                }
+            }
+            slot.loc.x += offsets[side];
+            let Some(clip) = slot.intersection(body) else {
+                continue;
+            };
+            let sx = slot.size.w as f64 / src.size.w as f64;
+            let sy = slot.size.h as f64 / src.size.h as f64;
+            let r = ((radius as f64 * scale) / sx.max(sy).max(0.01))
+                .round()
+                .clamp(1., 255.) as u8;
+            let geo = src.window.geometry();
+            let mut tree = Vec::new();
+            src.window.push_render_elements(
+                renderer,
+                (-geo.loc.x, -geo.loc.y).into(),
+                Scale::from(1.),
+                1.,
+                Some(false),
+                None,
+                true,
+                [r; 4],
+                0,
+                &mut |e| tree.push(e),
+                None,
+            );
+            if !tree.is_empty() {
+                glass.push(slot);
+            }
+            for elem in tree {
+                let raw = elem.geometry(1.0.into());
+                let x = (raw.loc.x as f64 * sx).round() as i32;
+                let y = (raw.loc.y as f64 * sy).round() as i32;
+                let w = ((raw.loc.x + raw.size.w) as f64 * sx).round() as i32 - x;
+                let h = ((raw.loc.y + raw.size.h) as f64 * sy).round() as i32 - y;
+                let target = Rect::new(slot.loc + Point::new(x, y), (w, h).into());
+                let element: WorkspaceRenderElement<R> = NamespacedElement::new(elem, ns).into();
+                elements.extend(place(element, target, clip, scale));
+            }
+        }
+    }
+    glass
+}
+
+#[derive(Default)]
+struct FirstSlot(Mutex<Option<(std::time::Instant, Rect)>>);
+
+/// A preview already has its exact destination and full resolution backing.
+/// Move that image rather than blending it with a second image of the desktop.
+pub(super) fn render<R>(
+    renderer: &mut R,
+    mut tree: Vec<SurfaceRenderElement<R>>,
+    root_surface: &smithay::reexports::wayland_server::protocol::wl_surface::WlSurface,
+    namespace: usize,
+    workspace: &Workspace,
+    set: &WorkspaceSet,
+    size: Size<i32, Physical>,
+    top: i32,
+    radius: i32,
+    scale: f64,
+    p: f32,
+    grid: Option<f32>,
+    lateral: Option<(crate::shell::OverviewSlide, f32)>,
+    copy: usize,
+    is_grid: bool,
+    horizontal: bool,
+    elements: &mut Vec<CosmicElement<R>>,
+) -> bool
+where
+    R: AsGlowRenderer,
+    R::TextureId: Send + Clone + 'static,
+    CosmicMappedRenderElement<R>: RenderElement<R>,
+    WorkspaceRenderElement<R>: RenderElement<R>,
+{
+    let root = Id::from_wayland_resource(root_surface);
+    let mut origins = vec![None; tree.len()];
+    let mut verified = false;
+    let mut morph = false;
+    let q = lateral.map_or(0., |(_, q)| q);
+    let mut slide = lateral.map(|(s, _)| s);
+    let page_x = slide.map_or(0, |s| {
+        let dx = crate::input::gestures::overview_motion::slide_offsets(size.w, s.forward, q);
+        if is_grid {
+            if s.pages.mixed() {
+                dx[usize::from(s.pages.to_apps)]
+            } else {
+                dx[copy]
+            }
+        } else if s.pages.mixed() {
+            dx[usize::from(s.pages.from_apps)]
+        } else {
+            0
+        }
+    });
+    if is_grid {
+        slide = None;
+    }
+    if !is_grid && p > 0. {
+        let sources = sources(workspace, set, scale);
+        let mut used = vec![false; sources.len()];
+        for (index, elem) in tree.iter().enumerate() {
+            let SurfaceRenderElement::Wayland(surface) = elem else {
+                continue;
+            };
+            if surface.id() == &root {
+                continue;
+            }
+            let dst = surface.geometry(scale.into());
+            if dst.is_empty() {
+                continue;
+            }
+            let id = key(surface.buffer());
+            // Workspace thumbnails share the tree with window previews. Only
+            // allow an unambiguous size fallback outside the workspace strip.
+            let outside_strip = if horizontal {
+                dst.loc.y + dst.size.h / 2 > size.h / 5
+            } else {
+                dst.loc.x + dst.size.w / 2 > size.w / 5
+            };
+            let matching = sources
+                .iter()
+                .enumerate()
+                .filter(|(_, src)| src.size == surface.buffer_size());
+            let exact = matching
+                .clone()
+                .find(|(_, src)| id.is_some() && src.keys.contains(&id));
+            let candidate = exact.or_else(|| {
+                // An incoming layout may still refer to the outgoing desktop.
+                // Two maximized windows often have exactly the same dimensions.
+                if !outside_strip || slide.is_some() {
+                    return None;
+                }
+                let mut same_size = matching;
+                let one = same_size.next()?;
+                same_size.next().is_none().then_some(one)
+            });
+            if let Some((j, src)) = candidate
+                && !used[j]
+            {
+                if let Ok(mut cached) = src.slot().0.lock() {
+                    *cached = Some((workspace.handle, size, sources.len(), dst));
+                }
+                origins[index] = Some(src.rect);
+                used[j] = true;
+            }
+        }
+        // Never show a partial desktop while a capture is being negotiated.
+        let complete = !sources.is_empty() && used.iter().all(|v| *v);
+        morph = p < 1. && complete;
+        verified = complete;
+    }
+    let mut viewport = Rect::new((0, top).into(), (size.w, size.h - top).into());
+    let mut shift = Point::<i32, Physical>::default();
+    let page_y = grid.map_or(0, |q| page_offset(size.h, top, q, is_grid));
+    if is_grid {
+        viewport.loc.y += page_y;
+        viewport.size.h -= page_y;
+    } else {
+        viewport.size.h += page_y;
+    }
+    if morph {
+        let gap = (1. - crate::input::gestures::overview_motion::smooth(p)) as f64;
+        if horizontal {
+            shift.y = -(size.h as f64 * gap * 0.25).round() as i32;
+        } else {
+            shift.x = -(size.w as f64 * gap * 0.25).round() as i32;
+        }
+    } else if !is_grid && p < 1. {
+        shift.y = page_offset(size.h, top, p, true);
+    }
+    if viewport.is_empty() {
+        return morph;
+    }
+    let mut previews = Vec::new();
+    let mut chrome = Vec::new();
+    let mut frames = vec![None; tree.len()];
+    let mut children = vec![false; tree.len()];
+    let mut window_preview = vec![false; tree.len()];
+    let mut strip = viewport;
+    if horizontal {
+        strip.size.h = viewport.size.h / 5;
+    } else {
+        strip.size.w = viewport.size.w / 5;
+    }
+    if !is_grid {
+        for (i, elem) in tree.iter().enumerate() {
+            let SurfaceRenderElement::Wayland(surface) = elem else {
+                continue;
+            };
+            if surface.id() == &root {
+                continue;
+            }
+            let dst = surface.geometry(scale.into());
+            if dst.is_empty() {
+                continue;
+            }
+            children[i] = true;
+            // Keep selection of the current desktop in the strip. Only
+            // remove the separate activation ring around a window capture.
+            let outside = if horizontal {
+                dst.loc.y + dst.size.h / 2 > top + (size.h - top) / 5
+            } else {
+                dst.loc.x + dst.size.w / 2 > size.w / 5
+            };
+            if !outside && origins[i].is_none() {
+                // Include the workspace caption below the thumbnail.
+                let pad = (36. * scale).round() as i32;
+                if horizontal {
+                    strip.size.h = strip
+                        .size
+                        .h
+                        .max(dst.loc.y + dst.size.h - top + pad)
+                        .min(viewport.size.h);
+                } else {
+                    strip.size.w = strip.size.w.max(dst.loc.x + dst.size.w + pad).min(size.w);
+                }
+                continue;
+            }
+            window_preview[i] = true;
+            let mut target = dst;
+            if morph && let Some(src) = origins[i] {
+                let [x, y, w, h] = interpolate(coordinates(src), coordinates(dst), p);
+                target = Rect::new((x, y).into(), (w, h).into());
+                frames[i] = Some(target);
+            } else if morph {
+                target.loc += shift;
+            }
+            previews.push((dst, target));
+        }
+    }
+    if !is_grid
+        && p < 1.
+        && grid.is_none()
+        && set.dock_hidden > 0
+        && let Ok(mut free) = set.dock_clearance.lock()
+    {
+        // Panel is drawn before previews. Remember the clearance from the
+        // latest actual layout, in logical pixels, for the next redraw.
+        *free = if morph {
+            previews
+                .iter()
+                .map(|(_, r)| ((size.h - r.loc.y - r.size.h).max(0) as f64 / scale).floor() as i32)
+                .min()
+        } else {
+            None
+        };
+    }
+
+    // Before activation the visible page belongs to the source even with
+    // SHM or identically sized captures. When the destination is empty,
+    // its window list can only be empty: any surviving slots are outgoing.
+    if let Some(s) = slide
+        && s.pages.mixed()
+        && !previews.is_empty()
+        && (!s.pages.from_apps
+            || (workspace.handle == s.to
+                && (verified
+                    || set
+                        .workspaces
+                        .iter()
+                        .find(|w| w.handle == s.from)
+                        .is_none_or(|w| w.is_empty()))))
+    {
+        slide = None;
+    }
+    let native_side = slide.and_then(|s| {
+        if s.pages.mixed() || previews.is_empty() {
+            return None;
+        }
+        if workspace.handle == s.from {
+            Some(0)
+        } else if workspace.handle == s.to && verified {
+            Some(1)
+        } else {
+            None
+        }
+    });
+    let native_dx = slide.zip(native_side).map(|(s, side)| {
+        crate::input::gestures::overview_motion::slide_offsets(size.w, s.forward, q)[side]
+    });
+    let mut body = viewport;
+    if horizontal {
+        body.loc.y += strip.size.h;
+        body.size.h -= strip.size.h;
+    } else {
+        body.loc.x += strip.size.w;
+        body.size.w -= strip.size.w;
+    }
+    let glass = slide.map(|s| {
+        let mut glass = slide_windows(
+            renderer,
+            namespace,
+            set,
+            size,
+            body,
+            radius,
+            scale,
+            s,
+            q,
+            native_side,
+            elements,
+        );
+        if let Some(dx) = native_dx {
+            glass.extend(previews.iter().map(|(r, _)| {
+                let mut area = *r;
+                area.loc.x += dx;
+                area
+            }));
+        }
+        glass
+    });
+    for (i, elem) in tree.drain(..).enumerate() {
+        let native_window = window_preview[i] && native_dx.is_some();
+        if slide.is_some() && window_preview[i] && !native_window {
+            continue;
+        }
+        let local_glass = glass.is_some() && matches!(&elem, SurfaceRenderElement::Blur(_));
+        let clip = if native_window {
+            body
+        } else if slide.is_some() && !local_glass {
+            let mut shifted_strip = strip;
+            shifted_strip.loc.x += page_x;
+            let Some(clip) = shifted_strip.intersection(viewport) else {
+                continue;
+            };
+            clip
+        } else {
+            viewport
+        };
+        let dst = elem.geometry(scale.into());
+        if dst.is_empty() {
+            continue;
+        }
+        let mut rect = dst;
+        if native_window {
+            rect.loc.x += native_dx.unwrap_or(0);
+        }
+        rect.loc += shift;
+        if let Some(target) = frames[i] {
+            rect = target;
+        }
+        if rect.is_empty() {
+            continue;
+        }
+        let elem = match elem {
+            SurfaceRenderElement::Wayland(surface) if children[i] => {
+                let zoom = (rect.size.w as f64 / dst.size.w as f64)
+                    .max(rect.size.h as f64 / dst.size.h as f64);
+                let geo = dst.to_f64().to_logical(scale);
+                let limit = geo.size.w.min(geo.size.h) * 0.5;
+                let r = (radius as f64 / zoom).min(limit).round().max(1.) as u8;
+                ClippedSurfaceRenderElement::new(renderer, surface, scale.into(), geo, [r; 4])
+                    .into()
+            }
+            SurfaceRenderElement::Wayland(surface)
+                if !is_grid && surface.id() == &root && !previews.is_empty() =>
+            {
+                // Crop the same root texture into a stationary strip and a
+                // moving title area. No screenshot, extra blur pass or second
+                // window image is needed.
+                if let Some(dx) = native_dx
+                    && !body.is_empty()
+                {
+                    use smithay::backend::renderer::element::surface::WaylandSurfaceRenderElement;
+                    let labels =
+                        smithay::wayland::compositor::with_states(root_surface, |states| {
+                            WaylandSurfaceRenderElement::from_surface(
+                                renderer,
+                                root_surface,
+                                states,
+                                dst.loc.to_f64(),
+                                surface.alpha(),
+                                surface.kind(),
+                            )
+                            .ok()
+                            .flatten()
+                        });
+                    if let Some(labels) = labels {
+                        let labels: SurfaceRenderElement<R> = OverviewChrome::new(
+                            labels,
+                            previews.iter().map(|(slot, _)| *slot),
+                            scale,
+                            1.,
+                        )
+                        .into();
+                        let layer: WorkspaceRenderElement<R> = NamespacedElement::new(
+                            labels,
+                            namespace ^ (1usize << (usize::BITS - 4)),
+                        )
+                        .into();
+                        let mut target = dst;
+                        target.loc.x += dx;
+                        chrome.extend(place(layer, target, body, scale));
+                    }
+                }
+                // Only the native labels and controls settle in. Never fade
+                // the window textures or cross-fade a copy of the desktop.
+                let t = if morph {
+                    ((p - 0.65) / 0.35).clamp(0., 1.)
+                } else {
+                    1.
+                };
+                OverviewChrome::new(
+                    surface,
+                    previews.iter().map(|(slot, _)| *slot),
+                    scale,
+                    t * t * (3. - 2. * t),
+                )
+                .into()
+            }
+            SurfaceRenderElement::Blur(mut blur) if glass.is_some() => {
+                blur.slide_previews(
+                    scale,
+                    strip,
+                    glass.as_deref().unwrap_or_default(),
+                    radius,
+                    page_x,
+                );
+                SurfaceRenderElement::Blur(blur)
+            }
+            SurfaceRenderElement::Blur(mut blur) if !is_grid && !previews.is_empty() => {
+                if morph {
+                    rect = dst;
+                }
+                blur.track_previews(
+                    scale,
+                    if morph { shift } else { Point::default() },
+                    &previews,
+                    radius,
+                    morph,
+                );
+                SurfaceRenderElement::Blur(blur)
+            }
+            other => other,
+        };
+        let element: WorkspaceRenderElement<R> = NamespacedElement::new(elem, namespace).into();
+        // Apply the shared page offset last, including the previous
+        // motion's remaining frames and the native blur mask.
+        rect.loc.y += page_y;
+        if !local_glass {
+            rect.loc.x += page_x;
+        }
+        if let Some(placed) = place(element, rect, clip, scale) {
+            if window_preview[i] {
+                elements.push(placed);
+            } else {
+                chrome.push(placed);
+            }
+        }
+    }
+    elements.extend(chrome);
+    morph
+}
diff --git a/src/backend/render/wayland/blur_effect.rs b/src/backend/render/wayland/blur_effect.rs
index b8a7935a..0234ffe6 100644
--- a/src/backend/render/wayland/blur_effect.rs
+++ b/src/backend/render/wayland/blur_effect.rs
@@ -146,6 +146,7 @@ impl Default for BlurState {
 }
 
 pub struct BlurElement {
+    preview_motion: bool,
     id: Id,
     commit: CommitCounter,
     src: Size<f64, Buffer>,
@@ -160,6 +161,97 @@ pub struct BlurElement {
 }
 
 impl BlurElement {
+    /// Reuse the client's one framebuffer pass. Replacing only the window
+    /// rectangles keeps the strip's native blur and avoids one FBO per window.
+    pub(crate) fn track_previews(
+        &mut self,
+        scale: f64,
+        shift: Point<i32, Physical>,
+        slots: &[(Rectangle<i32, Physical>, Rectangle<i32, Physical>)],
+        radius: i32,
+        moving: bool,
+    ) {
+        use crate::input::gestures::overview_motion::rounded_bands;
+        if slots.is_empty() || self.region.is_empty() {
+            return;
+        }
+        let anchor = self.geometry.loc;
+        let local = |r: Rectangle<i32, Physical>| {
+            let mut r = r.to_f64().to_logical(scale);
+            r.loc -= anchor;
+            r.to_i32_round::<i32>()
+        };
+        let mut trims = Vec::new();
+        let mut glass = Vec::new();
+        for &(slot, target) in slots {
+            let r = local(slot);
+            let center = r.loc + Point::new(r.size.w / 2, r.size.h / 2);
+            if !self.region.iter().any(|area| area.contains(center)) {
+                continue;
+            }
+            let mut trim = r;
+            trim.loc -= Point::new(2, 2);
+            trim.size += Size::new(4, 4);
+            trims.push(trim);
+            let r = local(target);
+            rounded_bands(r.size.w, r.size.h, radius, |[x, y, w, h]| {
+                glass.push(Rectangle::new(r.loc + Point::new(x, y), Size::new(w, h)));
+            });
+        }
+        let mut other =
+            Rectangle::subtract_rects_many_in_place(std::mem::take(&mut self.region), trims);
+        let offset = shift.to_f64().to_logical(scale).to_i32_round::<i32>();
+        for r in &mut other {
+            r.loc += offset;
+        }
+        other.extend(glass);
+        self.region = other;
+        self.preview_motion = moving;
+    }
+
+    pub(crate) fn slide_previews(
+        &mut self,
+        scale: f64,
+        strip: Rectangle<i32, Physical>,
+        slots: &[Rectangle<i32, Physical>],
+        radius: i32,
+        page_x: i32,
+    ) {
+        use crate::input::gestures::overview_motion::rounded_bands;
+        let anchor = self.geometry.loc;
+        let local = |r: Rectangle<i32, Physical>| {
+            let mut r = r.to_f64().to_logical(scale);
+            r.loc -= anchor;
+            r.to_i32_round::<i32>()
+        };
+        let strip = local(strip);
+        self.region = self
+            .region
+            .iter()
+            .filter_map(|r| r.intersection(strip))
+            .collect();
+        let bounds = Rectangle::from_size(self.geometry.size.to_i32_round());
+        if page_x != 0 {
+            self.region = self
+                .region
+                .iter()
+                .filter_map(|r| {
+                    let mut area = *r;
+                    area.loc.x += (page_x as f64 / scale).round() as i32;
+                    area.intersection(bounds)
+                })
+                .collect();
+        }
+        for slot in slots {
+            let r = local(*slot);
+            rounded_bands(r.size.w, r.size.h, radius, |[x, y, w, h]| {
+                let band = Rectangle::new(r.loc + Point::new(x, y), Size::new(w, h));
+                self.region.extend(band.intersection(bounds));
+            });
+        }
+        self.preview_motion = true;
+    }
+
     pub fn from_state<R: ImportAll + AsGlowRenderer>(
         renderer: &mut R,
         state: &mut BlurState,
@@ -289,6 +381,7 @@ impl BlurElement {
         }
 
         Ok(Some(BlurElement {
+            preview_motion: false,
             id: state.id.clone(),
             commit: state.commit,
             src,
@@ -337,7 +430,7 @@ impl Element for BlurElement {
         scale: Scale<f64>,
         commit: Option<CommitCounter>,
     ) -> DamageSet<i32, Physical> {
-        if self.commit.distance(commit).is_none_or(|d| d > 0) {
+        if self.preview_motion || self.commit.distance(commit).is_none_or(|d| d > 0) {
             DamageSet::from_slice(&[Rectangle::new(
                 self.extended_offset.to_physical_precise_round(scale),
                 self.geometry.size.to_physical_precise_round(scale)
diff --git a/src/backend/render/wayland/mod.rs b/src/backend/render/wayland/mod.rs
index c2b7d4ec..15ef5f8d 100644
--- a/src/backend/render/wayland/mod.rs
+++ b/src/backend/render/wayland/mod.rs
@@ -18,10 +18,12 @@ use crate::backend::render::{
 
 pub mod blur_effect;
 pub mod clipped_surface;
+pub mod overview_chrome;
 
 render_elements! {
     pub SurfaceRenderElement<R> where R: AsGlowRenderer + ImportAll, R::TextureId: Send;
     Blur=BlurElement,
+    OverviewChrome=overview_chrome::OverviewChrome<R>,
     Clipped=ClippedSurfaceRenderElement<R>,
     Wayland=WaylandSurfaceRenderElement<R>,
 }
diff --git a/src/backend/render/wayland/overview_chrome.rs b/src/backend/render/wayland/overview_chrome.rs
new file mode 100644
index 00000000..ec1e83ff
--- /dev/null
+++ b/src/backend/render/wayland/overview_chrome.rs
@@ -0,0 +1,141 @@
+// SPDX-License-Identifier: GPL-3.0-only
+//! The workspaces client paints the active-window frame into the main buffer,
+//! behind the independent window captures. Keep titles, close buttons and
+//! workspace selection. Remove the empty slot and its halo, never window focus.
+use super::super::AsGlowRenderer;
+use smithay::{
+    backend::renderer::{
+        Frame, ImportAll, Renderer,
+        element::{
+            Element, Id, Kind, RenderElement,
+            surface::{WaylandSurfaceRenderElement, WaylandSurfaceTexture},
+        },
+        utils::{CommitCounter, DamageSet},
+    },
+    utils::{Buffer, Physical, Rectangle, Scale, Transform, user_data::UserDataMap},
+};
+type Rect = Rectangle<i32, Physical>;
+
+pub struct OverviewChrome<R: Renderer> {
+    inner: WaylandSurfaceRenderElement<R>,
+    holes: Vec<Rectangle<f64, Buffer>>,
+    opacity: f32,
+}
+
+impl<R: Renderer + ImportAll> OverviewChrome<R> {
+    pub fn new(
+        inner: WaylandSurfaceRenderElement<R>,
+        slots: impl Iterator<Item = Rect>,
+        scale: f64,
+        opacity: f32,
+    ) -> Self {
+        let bounds = inner.geometry(scale.into());
+        let src = inner.src();
+        let pad = (5.0 * scale).ceil();
+        let mut holes = Vec::new();
+        if inner.transform() == Transform::Normal && !bounds.is_empty() {
+            let sx = src.size.w / bounds.size.w as f64;
+            let sy = src.size.h / bounds.size.h as f64;
+            for r in slots {
+                let x = (r.loc.x - bounds.loc.x) as f64 - pad;
+                let y = (r.loc.y - bounds.loc.y) as f64 - pad;
+                holes.push(Rectangle::new(
+                    (src.loc.x + x * sx, src.loc.y + y * sy).into(),
+                    (
+                        (r.size.w as f64 + 2. * pad) * sx,
+                        (r.size.h as f64 + 2. * pad) * sy,
+                    )
+                        .into(),
+                ));
+            }
+        }
+        Self {
+            inner,
+            holes,
+            opacity,
+        }
+    }
+}
+impl<R: Renderer + ImportAll> Element for OverviewChrome<R> {
+    fn id(&self) -> &Id {
+        self.inner.id()
+    }
+    fn current_commit(&self) -> CommitCounter {
+        self.inner.current_commit()
+    }
+    fn geometry(&self, scale: Scale<f64>) -> Rect {
+        self.inner.geometry(scale)
+    }
+    fn src(&self) -> Rectangle<f64, Buffer> {
+        self.inner.src()
+    }
+    fn transform(&self) -> Transform {
+        self.inner.transform()
+    }
+    fn alpha(&self) -> f32 {
+        self.inner.alpha() * self.opacity
+    }
+    fn kind(&self) -> Kind {
+        self.inner.kind()
+    }
+    fn damage_since(
+        &self,
+        scale: Scale<f64>,
+        commit: Option<CommitCounter>,
+    ) -> DamageSet<i32, Physical> {
+        self.inner.damage_since(scale, commit)
+    }
+}
+impl<R: AsGlowRenderer + Renderer + ImportAll> RenderElement<R> for OverviewChrome<R>
+where
+    R::TextureId: 'static,
+{
+    fn draw(
+        &self,
+        frame: &mut R::Frame<'_, '_>,
+        src: Rectangle<f64, Buffer>,
+        dst: Rect,
+        damage: &[Rect],
+        _opaque: &[Rect],
+        _cache: Option<&UserDataMap>,
+    ) -> Result<(), R::Error> {
+        if self.alpha() <= 0. || src.is_empty() || dst.is_empty() {
+            return Ok(());
+        }
+        let sx = dst.size.w as f64 / src.size.w;
+        let sy = dst.size.h as f64 / src.size.h;
+        let cuts = self.holes.iter().filter_map(|r| {
+            let r = r.intersection(src)?;
+            Some(Rect::new(
+                (
+                    ((r.loc.x - src.loc.x) * sx).round() as i32,
+                    ((r.loc.y - src.loc.y) * sy).round() as i32,
+                )
+                    .into(),
+                (
+                    (r.size.w * sx).round() as i32,
+                    (r.size.h * sy).round() as i32,
+                )
+                    .into(),
+            ))
+        });
+        let visible = Rectangle::subtract_rects_many(damage.iter().copied(), cuts);
+        if visible.is_empty() {
+            return Ok(());
+        }
+        match self.inner.texture() {
+            WaylandSurfaceTexture::Texture(tex) => frame.render_texture_from_to(
+                tex,
+                src,
+                dst,
+                &visible,
+                &[],
+                self.transform(),
+                self.alpha(),
+            ),
+            WaylandSurfaceTexture::SolidColor(color) => {
+                frame.draw_solid(dst, &visible, *color * self.alpha())
+            }
+        }
+    }
+}
diff --git a/src/dbus/mod.rs b/src/dbus/mod.rs
index 89204d03..5ecb4451 100644
--- a/src/dbus/mod.rs
+++ b/src/dbus/mod.rs
@@ -88,6 +88,61 @@ impl DBusState {
         self.0.system_conn.as_ref().map_err(|err| err.clone())
     }
 
+    /// Reuse the compositor's connection to the two resident COSMIC clients.
+    /// No synchronous roundtrip or process launch on the normal input path.
+    pub(crate) fn overview_request(&self, grid: bool, show: bool, id: std::time::Instant) {
+        let bus = self.clone();
+        self.spawn(async move {
+            let result = async {
+                let conn = bus.session_conn().await?;
+                if grid {
+                    // Same JSON command and (s, as, a{sv}) signature as
+                    // cosmic-app-library input / close. Activate would toggle.
+                    let action = if show {
+                        r#"{"Input":{"input":null}}"#
+                    } else {
+                        r#""Close""#
+                    };
+                    conn.call_method(
+                        Some("com.system76.CosmicAppLibrary"),
+                        "/com/system76/CosmicAppLibrary",
+                        Some("org.freedesktop.DbusActivation"),
+                        "ActivateAction",
+                        &(
+                            action,
+                            Vec::<&str>::new(),
+                            HashMap::<&str, zbus::Variant<'_>>::new(),
+                        ),
+                    )
+                    .await
+                } else {
+                    conn.call_method(
+                        Some("com.system76.CosmicWorkspaces"),
+                        "/com/system76/CosmicWorkspaces",
+                        Some("com.system76.CosmicWorkspaces"),
+                        if show { "Show" } else { "Hide" },
+                        &(),
+                    )
+                    .await
+                }
+            }
+            .await;
+            if let Err(err) = result {
+                tracing::debug!(?err, "Using fallback for COSMIC overview request");
+                bus.0.evlh.insert_idle(move |state| {
+                    let shell = state.common.shell.read();
+                    if shell.session_lock.is_some()
+                        || shell.workspace_overview_progress.is_none_or(|s| s.id != id)
+                    {
+                        return;
+                    }
+                    drop(shell);
+                    state.overview_command_fallback(grid, show);
+                });
+            }
+        });
+    }
+
     fn spawn(&self, fut: impl Future<Output = ()> + 'static) {
         let _ = self.0.executor.schedule(fut);
     }
diff --git a/src/input/actions.rs b/src/input/actions.rs
index 6015ff85..adf9dc5f 100644
--- a/src/input/actions.rs
+++ b/src/input/actions.rs
@@ -142,6 +142,17 @@ impl State {
                     &mut self.common.workspace_state.update(),
                 );
             }
+            SwipeAction::OverviewNext | SwipeAction::OverviewPrev => {
+                self.begin_space_slide(
+                    &seat.active_output(),
+                    matches!(action, SwipeAction::OverviewNext),
+                    wraparound,
+                );
+            }
+            SwipeAction::ShowOverview => self.begin_overview_swipe(false, false),
+            SwipeAction::HideOverview => self.begin_overview_swipe(false, true),
+            SwipeAction::ShowGrid => self.begin_overview_swipe(true, false),
+            SwipeAction::HideGrid => self.begin_overview_swipe(true, true),
         }
     }
 
diff --git a/src/input/gestures/mod.rs b/src/input/gestures/mod.rs
index 6c9c2f38..ec6c83ba 100644
--- a/src/input/gestures/mod.rs
+++ b/src/input/gestures/mod.rs
@@ -1,3 +1,5 @@
+pub mod overview_motion;
+
 use cosmic_settings_config::shortcuts::action::Direction;
 use smithay::utils::{Logical, Point};
 use std::{collections::VecDeque, time::Duration};
@@ -16,14 +18,24 @@ pub struct SwipeEvent {
 pub enum SwipeAction {
     NextWorkspace,
     PrevWorkspace,
+    OverviewNext,
+    OverviewPrev,
+    ShowOverview,
+    HideOverview,
+    ShowGrid,
+    HideGrid,
 }
 
 #[derive(Debug, Clone)]
 pub struct GestureState {
     pub fingers: u32,
+    pub overview_open: bool,
+    pub grid_open: bool,
+    pub reverse_settle: bool,
     pub direction: Option<Direction>,
     pub action: Option<SwipeAction>,
     pub delta: f64,
+    pending: Point<f64, Logical>,
     // Delta tracking inspired by Niri (GPL-3.0) https://github.com/YaLTeR/niri/tree/v0.1.3
     pub history: VecDeque<SwipeEvent>,
 }
@@ -32,17 +44,30 @@ impl GestureState {
     pub fn new(fingers: u32) -> Self {
         GestureState {
             fingers,
+            overview_open: false,
+            grid_open: false,
+            reverse_settle: false,
             direction: None,
             action: None,
             delta: 0.0,
+            pending: (0.0, 0.0).into(),
             history: VecDeque::new(),
         }
     }
 
-    pub fn update(&mut self, movement: Point<f64, Logical>, timestamp: Duration) -> bool {
+    pub fn update(&mut self, mut movement: Point<f64, Logical>, timestamp: Duration) -> bool {
         let first_update = self.direction.is_none();
 
         if first_update {
+            // Accumulate small diagonal noise before committing a three-finger axis.
+            // Keep the native four-finger path unchanged.
+            if self.fingers == 3 {
+                self.pending += movement;
+                if self.pending.x.abs().max(self.pending.y.abs()) < overview_motion::LOCK_SLOP {
+                    return false;
+                }
+                movement = self.pending;
+            }
             // Find proper direction
             self.direction = if movement.x.abs() > movement.y.abs() {
                 if movement.x > 0.0 {
@@ -104,6 +129,29 @@ impl GestureState {
         total_delta / total_time
     }
 
+    /// Release-time velocity: omit the first delta (it precedes its timestamp),
+    /// and do not fling when the user has stopped before lifting their fingers.
+    pub fn overview_release_velocity(&self, now: Duration) -> f64 {
+        let Some(last) = self.history.back() else {
+            return 0.0;
+        };
+        if now.saturating_sub(last.timestamp) >= overview_motion::STALE {
+            return 0.0;
+        }
+        let mut recent = self
+            .history
+            .iter()
+            .filter(|e| now.saturating_sub(e.timestamp) <= overview_motion::HISTORY);
+        let Some(first) = recent.next() else {
+            return 0.0;
+        };
+        let duration = now.saturating_sub(first.timestamp).as_secs_f64();
+        if duration < 0.008 {
+            return 0.0;
+        }
+        recent.map(|e| e.delta).sum::<f64>() / duration
+    }
+
     /// Computes the gesture end position after decelerating to a halt.
     pub fn projected_end_pos(&self) -> f64 {
         let vel = self.velocity();
diff --git a/src/input/gestures/overview_motion.rs b/src/input/gestures/overview_motion.rs
new file mode 100644
index 00000000..366cda00
--- /dev/null
+++ b/src/input/gestures/overview_motion.rs
@@ -0,0 +1,445 @@
+// SPDX-License-Identifier: GPL-3.0-only
+//! Gesture physics independent of the compositor and its external overview client.
+use std::time::{Duration, Instant};
+
+pub const LENGTH: f64 = 150.0;
+pub const LOCK_SLOP: f64 = 5.0;
+pub const HISTORY: Duration = Duration::from_millis(150);
+pub const STALE: Duration = Duration::from_millis(100);
+
+pub fn completes(delta: f64, velocity: f64, cancelled: bool) -> bool {
+    !cancelled && delta >= 15.0 && (delta + velocity.clamp(-1700.0, 1700.0) * 0.14) >= LENGTH * 0.5
+}
+
+pub fn progress(delta: f64, closing: bool) -> f32 {
+    let fraction = (delta / LENGTH).clamp(0.0, 1.0) as f32;
+    if closing { 1.0 - fraction } else { fraction }
+}
+
+/// sample() is evaluated once per output frame. The main thread only schedules
+/// a wake-up at the end of a flight or while waiting for a client to map.
+#[derive(Clone, Copy, Debug)]
+pub struct Transition {
+    pub id: Instant,
+    pub grid: bool,
+    /// On a genuinely empty desktop, Apps is the first and only level.
+    pub direct_apps: bool,
+    /// A lateral page exchange has no vertical displacement.
+    pub lateral: bool,
+    pub closing: bool,
+    pub position: f32,
+    drag: f64,
+    last_delta: f64,
+    cancel_upper: bool,
+    resumed: bool,
+    pub retiring: bool,
+    parent: Option<(Instant, Settle)>,
+    pub flight: Option<(Instant, Settle)>,
+}
+
+impl Transition {
+    pub fn new(grid: bool, closing: bool) -> Self {
+        Self {
+            id: Instant::now(),
+            grid,
+            direct_apps: false,
+            lateral: false,
+            closing,
+            position: progress(0., closing),
+            drag: if closing { 1. } else { 0. },
+            last_delta: 0.,
+            cancel_upper: closing,
+            resumed: false,
+            retiring: false,
+            parent: None,
+            flight: None,
+        }
+    }
+
+    /// A second stroke may begin while the prior one is settling. Sample
+    /// that motion first so no endpoint is inserted at the handoff.
+    pub fn from_gesture(grid: bool, closing: bool, previous: Option<Self>) -> Self {
+        let mut next = Self::new(grid, closing);
+        if let Some(old) = previous {
+            if grid && old.grid && old.reversible() {
+                next.position = old.sample();
+                next.drag = next.position as f64;
+                next.cancel_upper = old.flight.is_some_and(|(_, s)| s.to == 1.);
+                next.parent = old.parent;
+                next.direct_apps = old.direct_apps;
+                next.resumed = true;
+            } else if grid && old.next_swipe_ready() {
+                next.parent = old.flight;
+            } else if !grid && closing && old.next_swipe_ready() {
+                next.position = old.sample();
+                next.drag = next.position as f64;
+                next.resumed = true;
+            }
+        }
+        next
+    }
+
+    pub fn revealing_dock(self) -> bool {
+        ((!self.grid || self.direct_apps) && !self.closing) || self.parent.is_some()
+    }
+
+    pub fn reversible(self) -> bool {
+        self.grid && !self.lateral && self.flight.is_some() && !self.retiring
+    }
+
+    /// Integrate signed travel, dropping overshoot at the endpoints. Once
+    /// clamped, moving back by one unit immediately moves the page again.
+    pub fn track(&mut self, delta: f64) -> bool {
+        if self.flight.is_some() || !delta.is_finite() {
+            return false;
+        }
+        let travel = delta - self.last_delta;
+        self.last_delta = delta;
+        let old = self.position;
+        self.drag =
+            (self.drag + (if self.closing { -travel } else { travel }) / LENGTH).clamp(0., 1.);
+        self.position = self.drag as f32;
+        old != self.position
+    }
+
+    pub fn release(self, signed_velocity: f64, cancelled: bool, default_upper: bool) -> bool {
+        if cancelled {
+            return self.cancel_upper;
+        }
+        if self.resumed {
+            return self.position as f64 * LENGTH + signed_velocity.clamp(-1700., 1700.) * 0.14
+                >= LENGTH / 2.;
+        }
+        if self.grid {
+            let amount = if self.closing {
+                1. - self.drag
+            } else {
+                self.drag
+            };
+            let speed = if self.closing {
+                -signed_velocity
+            } else {
+                signed_velocity
+            };
+            return completes(amount * LENGTH, speed, false) != self.closing;
+        }
+        default_upper
+    }
+
+    /// One clock for both pages and for the optional tail of an earlier
+    /// desktop-to-overview settlement. Buffer arrivals never reset the seam.
+    pub fn frame(self, now: Instant) -> (f32, Option<f32>) {
+        let sample = |(t, s): (Instant, Settle)| s.sample(now.saturating_duration_since(t)).0;
+        let p = self.flight.map_or(self.position, sample);
+        if self.grid {
+            (self.parent.map_or(1., sample), Some(p))
+        } else {
+            (p, None)
+        }
+    }
+
+    pub fn sample(self) -> f32 {
+        self.flight
+            .map_or(self.position, |(t, s)| s.sample(t.elapsed()).0)
+    }
+
+    pub fn animating(self) -> bool {
+        self.flight.is_some_and(|(t, s)| t.elapsed() < s.duration)
+            || self.parent.is_some_and(|(t, s)| t.elapsed() < s.duration)
+    }
+
+    pub fn next_swipe_ready(self) -> bool {
+        !self.grid && !self.retiring && self.flight.is_some_and(|(_, s)| s.to == 1.)
+    }
+}
+
+pub fn interpolate(source: [i32; 4], dest: [i32; 4], progress: f32) -> [i32; 4] {
+    let p = f64::from(progress.clamp(0.0, 1.0));
+    std::array::from_fn(|i| {
+        (f64::from(source[i]) * (1.0 - p) + f64::from(dest[i]) * p).round() as i32
+    })
+}
+
+#[derive(Clone, Copy, Debug)]
+pub struct Settle {
+    from: f32,
+    to: f32,
+    pub duration: Duration,
+    tangent: f32,
+}
+
+impl Settle {
+    pub fn new(from: f32, to: f32, velocity: f64) -> Self {
+        let distance = (to - from).abs();
+        let speed = (velocity as f32 * (to - from).signum()).max(0.0);
+        let seconds = (distance * 2.4 / speed.max(2.4)).clamp(0.09, 0.26);
+        let tangent = if distance > 0.0001 {
+            (speed * seconds / distance).clamp(0.0, 3.0)
+        } else {
+            0.0
+        };
+        Self {
+            from,
+            to,
+            duration: Duration::from_secs_f32(seconds),
+            tangent,
+        }
+    }
+
+    pub fn sample(self, elapsed: Duration) -> (f32, bool) {
+        if elapsed >= self.duration {
+            return (self.to, true);
+        }
+        let t = (elapsed.as_secs_f32() / self.duration.as_secs_f32()).clamp(0.0, 1.0);
+        let e = t * t * (3.0 - 2.0 * t) + self.tangent * t * (1.0 - t).powi(2);
+        (
+            self.from + (self.to - self.from) * e.clamp(0.0, 1.0),
+            t >= 1.0,
+        )
+    }
+}
+
+#[cfg(test)]
+mod tests {
+    use super::*;
+    #[test]
+    fn tracking_and_reversal() {
+        assert_eq!(progress(75.0, false), 0.5);
+        assert_eq!(progress(75.0, true), 0.5);
+        assert_eq!(progress(-10.0, false), 0.0);
+        assert_eq!(progress(200.0, true), 0.0);
+        assert!(!completes(50.0, -800.0, false));
+        assert!(completes(50.0, 500.0, false));
+        assert!(!completes(150.0, 800.0, true));
+        assert!(!completes(5.0, 1700.0, false));
+    }
+    #[test]
+    fn settle_monotone_no_overshoot() {
+        for from in [0.0, 0.01, 0.25, 0.5, 0.9, 1.0] {
+            for target in [0.0, 1.0] {
+                for velocity in [-20.0, -2.0, 0.0, 2.0, 20.0] {
+                    let s = Settle::new(from, target, velocity);
+                    let mut last = from;
+                    for ms in 0..=400 {
+                        let (p, _) = s.sample(Duration::from_millis(ms));
+                        assert!((0.0..=1.0).contains(&p));
+                        assert!((p - last) * (target - from) >= -1e-6);
+                        last = p;
+                    }
+                    assert!((last - target).abs() < 1e-6);
+                }
+            }
+        }
+    }
+    #[test]
+    fn linear_geometry_in_both_directions() {
+        let start = [-100, 50, 900, 600];
+        let end = [300, 150, 300, 200];
+        assert_eq!(interpolate(start, end, progress(0., false)), start);
+        assert_eq!(
+            interpolate(start, end, progress(75., false)),
+            [100, 100, 600, 400]
+        );
+        assert_eq!(interpolate(start, end, progress(150., false)), end);
+        for i in 0..=150 {
+            let up = progress(i as f64, false);
+            let down = progress((150 - i) as f64, true);
+            assert!((up - down).abs() < 1e-6);
+            assert_eq!(interpolate(start, end, up), interpolate(start, end, down));
+        }
+    }
+
+    #[test]
+    fn state_can_be_advanced_only_from_an_opening_overview() {
+        for grid in [false, true] {
+            for closing in [false, true] {
+                let mut s = Transition::new(grid, closing);
+                assert!(!s.animating());
+                assert_eq!(s.sample(), if closing { 1.0 } else { 0.0 });
+                s.flight = Some((Instant::now(), Settle::new(0.5, 1., 1.)));
+                assert_eq!(s.next_swipe_ready(), !grid);
+                s.flight = Some((Instant::now(), Settle::new(0.5, 0., -1.)));
+                assert!(!s.next_swipe_ready());
+            }
+        }
+    }
+}
+
+/// Both pages share one integer edge below the reserved top bar.
+pub fn page_offset(height: i32, top: i32, progress: f32, apps: bool) -> i32 {
+    let span = (height - top).max(0);
+    let seam = ((1. - progress.clamp(0., 1.)) * span as f32).round() as i32;
+    if apps { seam } else { seam - span }
+}
+
+/// Rasterize only the narrow corner bands of the native blur mask. The
+/// central area remains one rectangle, even on a large display.
+pub fn rounded_bands(w: i32, h: i32, radius: i32, mut emit: impl FnMut([i32; 4])) {
+    if w <= 0 || h <= 0 {
+        return;
+    }
+    let r = radius.clamp(0, w.min(h) / 2);
+    let mut previous = r;
+    let mut start = 0;
+    for y in 0..=r {
+        let inset = if y == r {
+            0
+        } else {
+            let d = (r - y) as f64 - 0.5;
+            (r as f64 - ((r as f64).powi(2) - d * d).max(0.).sqrt()).round() as i32
+        };
+        if inset != previous {
+            if y > start && w > 2 * previous {
+                emit([previous, start, w - 2 * previous, y - start]);
+                emit([previous, h - y, w - 2 * previous, y - start]);
+            }
+            start = y;
+            previous = inset;
+        }
+    }
+    if h > 2 * start {
+        emit([0, start, w, h - 2 * start]);
+    }
+}
+
+#[cfg(test)]
+mod page_tests {
+    use super::*;
+    #[test]
+    fn seam_is_reversible_and_never_crosses_topbar() {
+        for (height, top) in [(1080, 42), (900, 0), (1171, 53), (10, 10)] {
+            for i in 0..=150 {
+                let p = i as f32 / 150.;
+                let old = page_offset(height, top, p, false);
+                let new = page_offset(height, top, p, true);
+                assert_eq!(height + old, top + new);
+                assert!((top..=height).contains(&(top + new)));
+            }
+            assert_eq!(page_offset(height, top, 0., false), 0);
+            assert_eq!(page_offset(height, top, 1., true), 0);
+        }
+    }
+    #[test]
+    fn glass_has_one_non_overlapping_band_per_row() {
+        for (w, h, r) in [
+            (37, 15, 12),
+            (640, 480, 12),
+            (5, 5, 0),
+            (8, 9, 25),
+            (1, 4, 8),
+        ] {
+            let mut rows = vec![None; h as usize];
+            rounded_bands(w, h, r, |[x, y, width, height]| {
+                assert!(x >= 0 && width > 0 && width + 2 * x == w && height > 0);
+                for i in y..y + height {
+                    assert!(rows[i as usize].replace(x).is_none());
+                }
+            });
+            assert!(rows.iter().all(Option::is_some));
+            assert!(rows.iter().eq(rows.iter().rev()));
+            assert_eq!(rows[h as usize / 2], Some(0));
+            if r == 12 {
+                assert_ne!(rows[0], Some(0));
+            }
+        }
+    }
+}
+
+pub fn smooth(t: f32) -> f32 {
+    let t = t.clamp(0., 1.);
+    t * t * (3. - 2. * t)
+}
+
+/// Only apply the missing displacement. A partially hidden native panel
+/// must never be translated by the same amount twice.
+pub fn dock_offset(initial: i32, current: i32, progress: f32) -> i32 {
+    let visible = smooth((progress - 0.03) / 0.88);
+    ((initial as f32 * (1. - visible)).round() as i32 - current).max(0)
+}
+
+pub fn neighbor(active: usize, n: usize, forward: bool, wrap: bool) -> Option<usize> {
+    if n < 2 || active >= n {
+        return None;
+    }
+    match (forward, active) {
+        (true, i) if i + 1 < n => Some(i + 1),
+        (false, i) if i > 0 => Some(i - 1),
+        (true, _) if wrap => Some(0),
+        (false, _) if wrap => Some(n - 1),
+        _ => None,
+    }
+}
+
+pub fn slide_offsets(width: i32, forward: bool, q: f32) -> [i32; 2] {
+    let span = if forward { width } else { -width };
+    let dx = -(span as f32 * q.clamp(0., 1.)).round() as i32;
+    [dx, dx + span]
+}
+
+/// Resolve the current bottom panel input band, newest operations first.
+/// Panel reuses wl_region, erasing *all* old adds before each layout.
+pub fn dock_band(height: i32, operations: impl Iterator<Item = (bool, i32, i32)>) -> i32 {
+    if height <= 0 {
+        return 0;
+    }
+    let mut top = None::<i32>;
+    for (add, y, h) in operations {
+        if h <= 0 {
+            continue;
+        }
+        if add {
+            if y.saturating_add(h) > 0 {
+                top = Some(top.map_or(y, |prev| prev.min(y)));
+            }
+        } else if y <= 0 && y.saturating_add(h) >= height {
+            return top.unwrap_or(height).clamp(0, height);
+        }
+    }
+    top.unwrap_or(0).clamp(0, height)
+}
+
+#[derive(Clone, Copy, Debug, PartialEq, Eq)]
+pub struct Pages {
+    pub from_apps: bool,
+    pub to_apps: bool,
+}
+
+impl Pages {
+    pub fn mixed(self) -> bool {
+        self.from_apps != self.to_apps
+    }
+    pub fn at(self, commit: bool) -> bool {
+        if commit { self.to_apps } else { self.from_apps }
+    }
+}
+
+pub fn empty_desktop(empty: bool, sticky: bool, minimized_sticky: bool) -> bool {
+    empty && !sticky && !minimized_sticky
+}
+
+impl Pages {
+    /// Dynamic workspaces can disappear immediately after activation. Apps
+    /// still owns a live layer. No window handle from that desktop is needed.
+    pub fn keep_sources(self, from_exists: bool, to_exists: bool, released: bool) -> bool {
+        (from_exists || (released && self.from_apps)) && (to_exists || (released && self.to_apps))
+    }
+}
+
+pub fn dock_opacity(initial: i32, current: i32, progress: f32) -> f32 {
+    if initial <= 0 || current >= initial {
+        return 1.;
+    }
+    let amount = (initial - current.max(0)) as f32 / initial as f32;
+    1. - amount * (1. - smooth(progress / 0.53))
+}
+
+/// Cap the panel reveal to the actual clearance below the lowest preview.
+/// Finish the last part even if a custom workspace layout reserves no dock.
+pub fn dock_reveal(initial: i32, clearance: Option<i32>, p: f32) -> f32 {
+    let Some(space) = clearance.filter(|_| initial > 0) else {
+        return p;
+    };
+    let allowed = (space.max(0) as f32 / initial as f32).min(1.);
+    let limit = allowed.max(smooth((p - 0.75) / 0.25));
+    p.min(limit)
+}
diff --git a/src/input/gestures/overview_reversal_tests.rs b/src/input/gestures/overview_reversal_tests.rs
new file mode 100644
index 00000000..47f885d8
--- /dev/null
+++ b/src/input/gestures/overview_reversal_tests.rs
@@ -0,0 +1,321 @@
+// SPDX-License-Identifier: GPL-3.0-only
+// Standalone test crate. No compositor, D-Bus service or GPU required.
+#[allow(dead_code)]
+#[path = "overview_motion.rs"]
+mod motion;
+use motion::*;
+use std::time::{Duration, Instant};
+
+fn seam(s: Transition, t: Instant, height: i32, top: i32) -> i32 {
+    let q = s.frame(t).1.unwrap();
+    let boundary = top + page_offset(height, top, q, true);
+    assert_eq!(height + page_offset(height, top, q, false), boundary);
+    boundary
+}
+
+#[test]
+fn reverse_replays_each_physical_pixel() {
+    let t = Instant::now();
+    for (height, top) in [(1080, 40), (1200, 54), (933, 37), (2160, 96)] {
+        let mut forward = Transition::new(true, false);
+        let mut backward = Transition::new(true, true);
+        let mut path = Vec::new();
+        for n in 0..=600 {
+            forward.track(n as f64 / 4.);
+            path.push(seam(forward, t, height, top));
+        }
+        for n in 0..=600 {
+            backward.track(n as f64 / 4.);
+            assert_eq!(path[600 - n], seam(backward, t, height, top));
+        }
+    }
+}
+
+#[test]
+fn held_fingers_ignore_client_arrival_and_time() {
+    for closing in [false, true] {
+        let mut s = Transition::new(true, closing);
+        let t = Instant::now();
+        assert!(s.track(39.));
+        let y = seam(s, t, 980, 80);
+        assert_eq!(y, if closing { 314 } else { 746 });
+        for ms in [1, 8, 17, 100, 150, 500, 5000] {
+            assert_eq!(seam(s, t + Duration::from_millis(ms), 980, 80), y);
+        }
+        assert!(!s.animating());
+        assert!(!s.track(39.));
+        assert!(s.track(33.));
+        assert_eq!(seam(s, t, 980, 80) - y, if closing { -36 } else { 36 });
+    }
+}
+
+#[test]
+fn both_ends_reverse_immediately_without_dead_travel() {
+    for closing in [false, true] {
+        let mut s = Transition::new(true, closing);
+        s.track(246.);
+        let y = seam(s, s.id, 980, 80);
+        assert!(s.track(245.));
+        assert_eq!((seam(s, s.id, 980, 80) - y).abs(), 6);
+        s.track(142.);
+        assert_eq!(s.release(0., false, !closing), closing);
+        assert_eq!(s.release(2700., true, !closing), closing);
+        s.track(-42.);
+        assert!(s.track(-41.));
+        assert!(!s.track(f64::NAN));
+    }
+}
+
+#[test]
+fn second_swipe_inherits_first_release_continuously() {
+    let mut old = Transition::new(false, false);
+    let time = Instant::now();
+    old.flight = Some((time, Settle::new(0.62, 1., 2.)));
+    let mut next = Transition::from_gesture(true, false, Some(old));
+    next.track(15.);
+    for ms in 0..=270 {
+        let now = time + Duration::from_millis(ms);
+        let (p, q) = next.frame(now);
+        assert_eq!(p, old.frame(now).0);
+        assert_eq!(q, Some(0.1));
+    }
+}
+
+#[test]
+fn regrab_and_cancel_during_inertia() {
+    for upper in [true, false] {
+        let mut old = Transition::new(true, !upper);
+        let goal = if upper { 1. } else { 0. };
+        old.flight = Some((Instant::now(), Settle::new(0.5, goal, 0.)));
+        assert!(old.reversible());
+        let before = old.sample();
+        let mut new = Transition::from_gesture(true, upper, Some(old));
+        let after = old.sample();
+        assert!((before.min(after)..=before.max(after)).contains(&new.position));
+        let first = new.position;
+        new.track(15.);
+        let distance = if upper { -0.1 } else { 0.1 };
+        assert!((new.position - first - distance).abs() < 0.00001);
+        assert_eq!(new.release(0., true, !upper), upper);
+        old.retiring = true;
+        assert!(!old.reversible());
+    }
+}
+
+#[test]
+fn mirrored_release_with_identical_velocity() {
+    let t = Instant::now();
+    for speed in [0., 1.4, 4., 10.] {
+        let mut a = Transition::new(true, false);
+        let mut b = Transition::new(true, true);
+        a.flight = Some((t, Settle::new(0.375, 1., speed)));
+        b.flight = Some((t, Settle::new(0.625, 0., -speed)));
+        for us in (0..=300_000).step_by(1000) {
+            let time = t + Duration::from_micros(us);
+            let sum = seam(a, time, 1171, 37) + seam(b, time, 1171, 37);
+            assert!((sum - 1208).abs() <= 1);
+        }
+    }
+}
+
+#[test]
+fn dock_never_displaces_a_visible_panel() {
+    for step in 0..=150 {
+        let p = step as f32 / 150.;
+        assert_eq!(dock_offset(0, 0, p), 0);
+        assert_eq!(dock_offset(57, 57, p), 0);
+        assert_eq!(dock_offset(57, 30, p), (dock_offset(57, 0, p) - 30).max(0));
+    }
+}
+
+#[test]
+fn dock_follows_progress_and_stops_before_landing() {
+    let mut last = 64;
+    assert_eq!(dock_offset(64, 0, 0.), 64);
+    for step in 0..=150 {
+        let p = step as f32 / 150.;
+        let y = dock_offset(64, 0, p);
+        assert!(y <= last && last - y <= 1);
+        assert_eq!(y, dock_offset(64, 0, p));
+        last = y;
+    }
+    assert_eq!(dock_offset(64, 0, 0.92), 0);
+    assert_eq!(last, 0);
+    assert!(Transition::new(false, false).revealing_dock());
+    assert!(!Transition::new(false, true).revealing_dock());
+    assert!(!Transition::new(true, false).revealing_dock());
+}
+
+#[test]
+fn workspace_bounds_and_wraparound() {
+    for wrap in [false, true] {
+        for forward in [true, false] {
+            assert_eq!(neighbor(0, 0, forward, wrap), None);
+            assert_eq!(neighbor(0, 1, forward, wrap), None);
+            assert_eq!(neighbor(4, 4, forward, wrap), None);
+        }
+        assert_eq!(neighbor(2, 4, true, wrap), Some(3));
+        assert_eq!(neighbor(2, 4, false, wrap), Some(1));
+        assert_eq!(neighbor(3, 4, true, wrap), wrap.then_some(0));
+        assert_eq!(neighbor(0, 4, false, wrap), wrap.then_some(3));
+    }
+}
+
+#[test]
+fn adjacent_workspaces_share_one_moving_edge() {
+    for width in [1366, 1920, 2257, 2560, 3840] {
+        for i in 0..=150 {
+            let p = i as f32 / 150.;
+            let [a, b] = slide_offsets(width, true, p);
+            assert_eq!(a + width, b);
+            assert_eq!(slide_offsets(width, false, p), [-a, -b]);
+            assert_eq!(slide_offsets(width, true, 0.), [0, width]);
+            assert_eq!(slide_offsets(width, false, 1.), [width, 0]);
+        }
+    }
+}
+
+#[test]
+fn exact_endpoints_with_late_frames() {
+    for from in [0.002, 0.17, 0.57, 0.991] {
+        for target in [0., 1.] {
+            for hz in [60, 90, 120, 144] {
+                let s = Settle::new(from, target, 2.);
+                assert_eq!(s.sample(s.duration), (target, true));
+                assert_eq!(
+                    s.sample(s.duration + Duration::from_secs_f64(1. / hz as f64)),
+                    (target, true)
+                );
+            }
+        }
+    }
+}
+
+#[test]
+fn lateral_cancel_returns_to_same_workspace() {
+    let mut m = Transition::new(false, false);
+    assert!(m.track(110.));
+    assert!(!completes(m.position as f64 * LENGTH, 800., true));
+    assert!(m.track(39.));
+    assert_eq!(m.position, progress(39., false));
+    assert!(!completes(39., -400., false));
+    assert!(completes(39., 400., false));
+    let flight = Settle::new(m.position, 0., -400. / LENGTH);
+    assert_eq!(flight.sample(Duration::ZERO).0, m.position);
+    assert_eq!(flight.sample(flight.duration).0, 0.);
+}
+
+#[test]
+fn dock_ignores_erased_input_regions() {
+    // Operations are in reverse order, like RegionAttributes.rects.iter().rev().
+    let reset = (false, 0, i32::MAX);
+    let shown = (true, 0, 68);
+    let hidden = (true, 64, 68);
+    let middle = (true, 29, 68);
+    assert_eq!(dock_band(68, [hidden, reset, shown].into_iter()), 64);
+    assert_eq!(dock_band(68, [shown, reset, hidden].into_iter()), 0);
+    assert_eq!(
+        dock_band(68, [middle, reset, hidden, reset, shown].into_iter()),
+        29
+    );
+    assert_eq!(dock_band(68, [reset, shown].into_iter()), 68);
+    assert_eq!(dock_band(68, [hidden, middle, reset].into_iter()), 29);
+    assert_eq!(dock_band(68, [].into_iter()), 0);
+}
+
+#[test]
+fn adaptive_desktop_respects_minimized_and_sticky_windows() {
+    assert!(empty_desktop(true, false, false));
+    assert!(!empty_desktop(false, false, false));
+    assert!(!empty_desktop(true, false, true));
+    assert!(!empty_desktop(true, true, false));
+}
+
+#[test]
+fn lateral_destination_and_cancel_preserve_original_page() {
+    for from_apps in [false, true] {
+        for to_apps in [false, true] {
+            let pages = Pages { from_apps, to_apps };
+            assert_eq!(pages.mixed(), from_apps != to_apps);
+            assert_eq!(pages.at(true), to_apps);
+            assert_eq!(pages.at(false), from_apps);
+            if pages.mixed() {
+                let mut exchange = Transition::new(true, from_apps);
+                exchange.lateral = true;
+                let mut slide = Transition::new(false, false);
+                for i in [3., 15., 74., 100., 180., 125., 0., 11., 150.] {
+                    slide.track(i);
+                    exchange.track(i);
+                    let apps_q = if from_apps {
+                        1. - slide.position
+                    } else {
+                        slide.position
+                    };
+                    assert!((exchange.position - apps_q).abs() < 0.00001);
+                }
+                exchange.flight = Some((Instant::now(), Settle::new(exchange.position, 0., 0.)));
+                assert!(!exchange.reversible());
+            }
+        }
+    }
+}
+
+#[test]
+fn direct_apps_reverse_without_an_intermediate_page() {
+    let mut m = Transition::new(true, false);
+    m.direct_apps = true;
+    m.track(100.);
+    assert!(m.revealing_dock());
+    assert_eq!(m.frame(Instant::now()).1, Some(progress(100., false)));
+    assert!(m.release(0., false, true));
+    assert!(!m.release(0., true, true));
+    m.flight = Some((Instant::now(), Settle::new(m.position, 1., 2.)));
+    let reverse = Transition::from_gesture(true, true, Some(m));
+    assert!(reverse.direct_apps);
+    assert!(reverse.release(0., true, false));
+    assert!(!reverse.revealing_dock());
+}
+
+#[test]
+fn dynamic_workspace_collection_does_not_change_axis_midflight() {
+    let pages = Pages {
+        from_apps: true,
+        to_apps: false,
+    };
+    assert!(pages.keep_sources(true, true, false));
+    assert!(pages.keep_sources(false, true, true));
+    assert!(!pages.keep_sources(false, true, false));
+    assert!(!pages.keep_sources(true, false, true));
+    let pages = Pages {
+        from_apps: false,
+        to_apps: true,
+    };
+    assert!(pages.keep_sources(true, false, true));
+    assert!(!pages.keep_sources(false, true, true));
+    assert!(!pages.keep_sources(true, false, false));
+}
+
+#[test]
+fn dock_exposure_never_flashes_after_an_instant_native_show() {
+    let mut last = 0.;
+    for i in 0..=150 {
+        let q = i as f32 / 150.;
+        assert_eq!(dock_opacity(0, 0, q), 1.);
+        assert_eq!(dock_opacity(64, 64, q), 1.);
+        let opacity = dock_opacity(64, 0, q);
+        assert!(opacity >= last && opacity - last < 0.02);
+        last = opacity;
+    }
+    assert_eq!(dock_opacity(64, 0, 0.), 0.);
+    assert_eq!(dock_opacity(64, 0, 0.54), 1.);
+    assert_eq!(dock_opacity(64, 32, 0.), 0.5);
+}
+
+#[test]
+fn dock_waits_for_real_space_even_if_panel_is_ready_first() {
+    assert_eq!(dock_reveal(64, Some(0), 0.38), 0.);
+    assert_eq!(dock_reveal(64, Some(16), 0.45), 0.25);
+    assert_eq!(dock_reveal(64, Some(60), 0.65), 0.65);
+    assert_eq!(dock_reveal(64, None, 0.2), 0.2);
+    assert_eq!(dock_reveal(64, Some(0), 1.), 1.);
+}
diff --git a/src/input/mod.rs b/src/input/mod.rs
index 496fa076..a139395d 100644
--- a/src/input/mod.rs
+++ b/src/input/mod.rs
@@ -95,6 +95,7 @@ use std::{
 
 pub mod actions;
 pub mod gestures;
+mod overview_gesture;
 pub mod tablet_emu;
 
 /// Identifies the input backend instance an event came from, used to disambiguate device ids
@@ -1202,8 +1203,35 @@ impl State {
                     .cloned();
                 if let Some(seat) = maybe_seat {
                     self.common.idle_notifier_state.notify_activity(&seat);
-                    if event.fingers() >= 3 && !workspace_overview_is_open(&seat.active_output()) {
-                        self.common.gesture_state = Some(GestureState::new(event.fingers()));
+                    let open = workspace_overview_is_open(&seat.active_output());
+                    let grid = crate::utils::quirks::app_grid_is_open(&seat.active_output());
+                    // Keep the current flight until vertical direction is
+                    // known. A tap or horizontal movement cannot snap a page.
+                    let (can_interact, reverse_settle) = {
+                        let shell = self.common.shell.read();
+                        let prev = shell.workspace_overview_progress;
+                        let reverse = event.fingers() == 3
+                            && grid
+                            && prev.is_some_and(|s| s.reversible() && (open || s.direct_apps));
+                        let chain = event.fingers() == 3
+                            && open
+                            && !grid
+                            && prev.is_some_and(|s| s.next_swipe_ready());
+                        (
+                            shell.session_lock.is_none()
+                                && (prev.is_none() || reverse || chain)
+                                && seat
+                                    .get_pointer()
+                                    .is_some_and(|pointer| !pointer.is_grabbed()),
+                            reverse,
+                        )
+                    };
+                    if can_interact && (event.fingers() == 3 || (event.fingers() >= 4 && !open)) {
+                        let mut gesture = GestureState::new(event.fingers());
+                        gesture.overview_open = open;
+                        gesture.grid_open = grid;
+                        gesture.reverse_settle = reverse_settle;
+                        self.common.gesture_state = Some(gesture);
                     } else {
                         let serial = SERIAL_COUNTER.next_serial();
                         let pointer = seat.get_pointer().unwrap();
@@ -1245,7 +1273,55 @@ impl State {
                                 true
                             };
                             activate_action = match gesture_state.fingers {
-                                3 => None, // TODO: 3 finger gestures
+                                3 if gesture_state.reverse_settle => {
+                                    match gesture_state.direction {
+                                        Some(Direction::Down) => Some(SwipeAction::HideGrid),
+                                        Some(Direction::Up) => Some(SwipeAction::ShowGrid),
+                                        _ => None,
+                                    }
+                                }
+                                3 if gesture_state.grid_open => match gesture_state.direction {
+                                    Some(Direction::Down) => Some(SwipeAction::HideGrid),
+                                    Some(Direction::Left) => Some(if natural_scroll {
+                                        SwipeAction::OverviewNext
+                                    } else {
+                                        SwipeAction::OverviewPrev
+                                    }),
+                                    Some(Direction::Right) => Some(if natural_scroll {
+                                        SwipeAction::OverviewPrev
+                                    } else {
+                                        SwipeAction::OverviewNext
+                                    }),
+                                    _ => None,
+                                },
+                                3 => match (gesture_state.direction, gesture_state.overview_open) {
+                                    (Some(Direction::Up), true) => Some(SwipeAction::ShowGrid),
+                                    (Some(Direction::Up), false) => Some(SwipeAction::ShowOverview),
+                                    (Some(Direction::Down), true) => {
+                                        Some(SwipeAction::HideOverview)
+                                    }
+                                    (Some(Direction::Left), true) => Some(if natural_scroll {
+                                        SwipeAction::OverviewNext
+                                    } else {
+                                        SwipeAction::OverviewPrev
+                                    }),
+                                    (Some(Direction::Right), true) => Some(if natural_scroll {
+                                        SwipeAction::OverviewPrev
+                                    } else {
+                                        SwipeAction::OverviewNext
+                                    }),
+                                    (Some(Direction::Left), false) => Some(if natural_scroll {
+                                        SwipeAction::NextWorkspace
+                                    } else {
+                                        SwipeAction::PrevWorkspace
+                                    }),
+                                    (Some(Direction::Right), false) => Some(if natural_scroll {
+                                        SwipeAction::PrevWorkspace
+                                    } else {
+                                        SwipeAction::NextWorkspace
+                                    }),
+                                    _ => None,
+                                },
                                 4 => {
                                     if self.common.config.cosmic_conf.workspaces.workspace_layout
                                         == WorkspaceLayout::Horizontal
@@ -1318,6 +1394,24 @@ impl State {
                     if let Some(action) = activate_action {
                         self.handle_swipe_action(action, &seat);
                     }
+                    if let Some(gesture) = self.common.gesture_state.as_ref()
+                        && let Some(
+                            action @ (SwipeAction::ShowOverview
+                            | SwipeAction::HideOverview
+                            | SwipeAction::ShowGrid
+                            | SwipeAction::HideGrid),
+                        ) = gesture.action
+                    {
+                        let delta = gesture.delta;
+                        self.update_overview_swipe(action, delta);
+                    } else if let Some(gesture) = self.common.gesture_state.as_ref()
+                        && matches!(
+                            gesture.action,
+                            Some(SwipeAction::OverviewNext | SwipeAction::OverviewPrev)
+                        )
+                    {
+                        self.update_space_slide(&seat.active_output(), gesture.delta);
+                    }
                 }
             }
             InputEvent::GestureSwipeEnd { event, .. } => {
@@ -1332,6 +1426,16 @@ impl State {
                     self.common.idle_notifier_state.notify_activity(&seat);
                     if let Some(ref gesture_state) = self.common.gesture_state {
                         match gesture_state.action {
+                            Some(SwipeAction::OverviewNext | SwipeAction::OverviewPrev) => {
+                                let velocity = gesture_state.overview_release_velocity(
+                                    Duration::from_millis(event.time().millis() as u64),
+                                );
+                                self.finish_space_slide(
+                                    &seat.active_output(),
+                                    velocity,
+                                    event.cancelled(),
+                                );
+                            }
                             Some(SwipeAction::NextWorkspace) | Some(SwipeAction::PrevWorkspace) => {
                                 let velocity = gesture_state.velocity();
                                 let norm_velocity =
@@ -1348,6 +1452,49 @@ impl State {
                                     &mut self.common.workspace_state.update(),
                                 );
                             }
+                            Some(
+                                action @ (SwipeAction::ShowOverview
+                                | SwipeAction::HideOverview
+                                | SwipeAction::ShowGrid
+                                | SwipeAction::HideGrid),
+                            ) => {
+                                // The projected end position allows a deliberate quick swipe;
+                                // reversing the fingers before release still cancels it.
+                                let velocity = gesture_state.overview_release_velocity(
+                                    Duration::from_millis(event.time().millis() as u64),
+                                );
+                                let complete = gestures::overview_motion::completes(
+                                    gesture_state.delta,
+                                    velocity,
+                                    event.cancelled(),
+                                );
+                                let target_open = match action {
+                                    SwipeAction::ShowOverview | SwipeAction::ShowGrid => complete,
+                                    SwipeAction::HideOverview | SwipeAction::HideGrid => !complete,
+                                    _ => unreachable!(),
+                                };
+                                let signed_velocity = if matches!(
+                                    action,
+                                    SwipeAction::HideOverview | SwipeAction::HideGrid
+                                ) {
+                                    -velocity
+                                } else {
+                                    velocity
+                                };
+                                let target_open = self
+                                    .common
+                                    .shell
+                                    .read()
+                                    .workspace_overview_progress
+                                    .map_or(target_open, |s| {
+                                        s.release(signed_velocity, event.cancelled(), target_open)
+                                    });
+                                self.finish_overview_swipe(
+                                    target_open,
+                                    signed_velocity,
+                                    seat.active_output(),
+                                );
+                            }
                             _ => {}
                         }
                         self.common.gesture_state = None;
@@ -2821,7 +2968,7 @@ impl State {
             .zip(previous_idx)
             .map(|((w, start), idx)| (w.handle, idx, start));
         let workspace = (workspace.handle, idx);
-        let element_filter = if workspace_overview_is_open(output) {
+        let element_filter = if crate::utils::quirks::overview_scene_is_open(output) {
             ElementFilter::LayerShellOnly
         } else {
             ElementFilter::All
@@ -2950,7 +3097,7 @@ impl State {
             .map(|((w, start), idx)| (w.handle, idx, start));
         let workspace = (workspace.handle, idx);
 
-        let element_filter = if workspace_overview_is_open(output) {
+        let element_filter = if crate::utils::quirks::overview_scene_is_open(output) {
             ElementFilter::LayerShellOnly
         } else {
             ElementFilter::All
diff --git a/src/input/overview_gesture.rs b/src/input/overview_gesture.rs
new file mode 100644
index 00000000..58769fb5
--- /dev/null
+++ b/src/input/overview_gesture.rs
@@ -0,0 +1,362 @@
+// SPDX-License-Identifier: GPL-3.0-only
+use crate::{
+    input::gestures::{
+        SwipeAction,
+        overview_motion::{self, Settle, Transition},
+    },
+    shell::SeatExt,
+    state::State,
+    utils::quirks::{app_grid_is_open, workspace_overview_is_open},
+};
+use calloop::timer::{TimeoutAction, Timer};
+use smithay::output::Output;
+use std::time::{Duration, Instant};
+
+const BUS: &str = "busctl --user --timeout=1s call com.system76.CosmicWorkspaces /com/system76/CosmicWorkspaces com.system76.CosmicWorkspaces";
+const POLL: Duration = Duration::from_millis(12);
+const TIMEOUT: Duration = Duration::from_secs(2);
+
+impl State {
+    fn schedule_overview_render(&mut self) {
+        let shell = self.common.shell.read();
+        for output in shell.outputs() {
+            self.backend.schedule_render(output);
+        }
+    }
+
+    pub(crate) fn overview_command_fallback(&mut self, grid: bool, show: bool) {
+        if grid {
+            self.spawn_command(
+                if show {
+                    "cosmic-app-library input"
+                } else {
+                    "cosmic-app-library close"
+                }
+                .to_owned(),
+            );
+        } else if show {
+            self.spawn_command(format!("{BUS} Show >/dev/null 2>&1 || cosmic-workspaces"));
+        } else {
+            self.spawn_command(format!("{BUS} Hide >/dev/null 2>&1"));
+        }
+    }
+
+    pub(super) fn begin_overview_swipe(&mut self, grid: bool, closing: bool) {
+        let (next, already_present) = {
+            let mut shell = self.common.shell.write();
+            let previous = shell.workspace_overview_progress;
+            if shell.session_lock.is_some()
+                || previous.is_some_and(|s| !(s.next_swipe_ready() || (grid && s.reversible())))
+            {
+                return;
+            }
+            let out = shell.seats.last_active().active_output();
+            let overview = workspace_overview_is_open(&out);
+            let apps = app_grid_is_open(&out);
+            // The previous release can finish between gesture begin and
+            // direction lock. Never re-open a page in the wrong direction.
+            let empty = shell
+                .workspaces
+                .sets
+                .get(&out)
+                .is_some_and(|s| s.opens_apps(s.active));
+            let direct = previous.filter(|s| s.reversible()).map_or(
+                empty && !overview && ((!closing && !apps) || (grid && closing && apps)),
+                |s| s.direct_apps,
+            );
+            let grid = grid || direct;
+            if grid && ((closing && !apps) || (!closing && !overview && !direct)) {
+                return;
+            }
+            for (output, set) in shell.workspaces.sets.iter_mut() {
+                set.overview_slide = None;
+                if !closing && !overview && !apps {
+                    set.dock_hidden = crate::utils::quirks::dock_hidden_distance(output);
+                    if let Ok(value) = set.dock_clearance.get_mut() {
+                        *value = None;
+                    }
+                }
+            }
+            let mut next = Transition::from_gesture(grid, closing, previous);
+            next.direct_apps = direct;
+            shell.workspace_overview_progress = Some(next);
+            (next, if grid && !closing { apps } else { overview })
+        };
+        let grid = next.grid;
+        if (!closing || (grid && !next.direct_apps)) && !already_present {
+            self.common
+                .dbus_state
+                .overview_request(grid && !closing, true, next.id);
+        }
+        self.schedule_overview_render();
+    }
+
+    pub(super) fn update_overview_swipe(&mut self, action: SwipeAction, delta: f64) {
+        let closing = matches!(action, SwipeAction::HideOverview | SwipeAction::HideGrid);
+        {
+            let mut shell = self.common.shell.write();
+            if shell.session_lock.is_some() {
+                return;
+            }
+            let Some(s) = &mut shell.workspace_overview_progress else {
+                return;
+            };
+            if s.closing != closing || !s.track(delta) {
+                return;
+            }
+        }
+        self.schedule_overview_render();
+    }
+
+    pub(super) fn finish_overview_swipe(&mut self, upper: bool, velocity: f64, output: Output) {
+        let issued = Instant::now();
+        let (transition, delay) = {
+            let mut shell = self.common.shell.write();
+            let Some(s) = &mut shell.workspace_overview_progress else {
+                return;
+            };
+            if s.flight.is_some() {
+                return;
+            }
+            let goal = if upper { 1. } else { 0. };
+            let flight = Settle::new(s.position, goal, velocity / overview_motion::LENGTH);
+            let delay = if s.position == goal {
+                Duration::ZERO
+            } else {
+                flight.duration
+            };
+            // Start the spring-free release at the input timestamp, without
+            // waiting for an IPC callback or the next 32 ms poll.
+            s.flight = Some((issued, flight));
+            (*s, delay)
+        };
+        self.schedule_overview_render();
+        let grid = transition.grid;
+        let mut presented = false;
+        let mut hide_sent = false;
+        let mut requested = false;
+        let mut saw_unwanted = false;
+        let result = self.common.event_loop_handle.insert_source(
+            Timer::from_duration(delay),
+            move |_, _, state| {
+                let invalid = {
+                    let shell = state.common.shell.read();
+                    if shell
+                        .workspace_overview_progress
+                        .is_none_or(|s| s.id != transition.id)
+                    {
+                        return TimeoutAction::Drop;
+                    }
+                    shell.session_lock.is_some() || !shell.outputs().any(|o| o == &output)
+                };
+                if invalid || issued.elapsed() >= TIMEOUT {
+                    state.common.shell.write().workspace_overview_progress = None;
+                    state.schedule_overview_render();
+                    return TimeoutAction::Drop;
+                }
+                let overview = workspace_overview_is_open(&output);
+                let apps = grid && app_grid_is_open(&output);
+                let wanted = match (grid, upper) {
+                    (true, true) => apps,
+                    (true, false) if transition.direct_apps => true,
+                    (true, false) | (false, true) => overview,
+                    (false, false) => true,
+                };
+                let unwanted = if grid && !upper {
+                    apps
+                } else if transition.direct_apps {
+                    false
+                } else {
+                    (!upper || grid) && overview
+                };
+                saw_unwanted |= unwanted;
+                // The native app client can ignore activation within 100ms
+                // of a close. One idempotent retry covers rapid reversals.
+                if !wanted && !hide_sent {
+                    if !requested && issued.elapsed() >= Duration::from_millis(120) {
+                        requested = true;
+                        state.common.dbus_state.overview_request(
+                            grid && upper,
+                            true,
+                            transition.id,
+                        );
+                    }
+                    return TimeoutAction::ToDuration(POLL);
+                }
+                // Give the endpoint its own refresh before unmapping either
+                // client or switching back to the settled composition path.
+                if !presented && (upper || grid) {
+                    presented = true;
+                    state.schedule_overview_render();
+                    let hz = output
+                        .current_mode()
+                        .map_or(60000, |m| m.refresh)
+                        .clamp(24000, 360000);
+                    return TimeoutAction::ToDuration(Duration::from_secs_f64(1000. / hz as f64));
+                }
+                if unwanted && !hide_sent {
+                    // Invalidate takeover before a close is in flight.
+                    if let Some(s) = &mut state.common.shell.write().workspace_overview_progress {
+                        s.retiring = true;
+                    }
+                    hide_sent = true;
+                    state
+                        .common
+                        .dbus_state
+                        .overview_request(grid && !upper, false, transition.id);
+                    state.schedule_overview_render();
+                }
+                // A cancelled stroke in either direction can outrun initial
+                // mapping. Give the incoming client time to appear and close.
+                let cancelled = transition.closing == upper;
+                let late = !saw_unwanted
+                    && cancelled
+                    && (grid || !upper)
+                    && !(transition.direct_apps && upper)
+                    && issued.elapsed() < Duration::from_millis(450);
+                if unwanted || late {
+                    return TimeoutAction::ToDuration(POLL);
+                }
+                state.common.shell.write().workspace_overview_progress = None;
+                state.schedule_overview_render();
+                TimeoutAction::Drop
+            },
+        );
+        if result.is_err() {
+            self.common.shell.write().workspace_overview_progress = None;
+            self.schedule_overview_render();
+        }
+    }
+}
+
+impl State {
+    pub(super) fn begin_space_slide(&mut self, output: &Output, forward: bool, wrap: bool) {
+        let mut shell = self.common.shell.write();
+        let from_apps = app_grid_is_open(output);
+        let spaces = workspace_overview_is_open(output);
+        if shell.session_lock.is_some()
+            || (!spaces && !from_apps)
+            || shell
+                .workspace_overview_progress
+                .is_some_and(|s| !s.next_swipe_ready())
+        {
+            return;
+        }
+        let Some(set) = shell.workspaces.sets.get_mut(output) else {
+            return;
+        };
+        let Some(idx) = overview_motion::neighbor(set.active, set.workspaces.len(), forward, wrap)
+        else {
+            return;
+        };
+        let pages = overview_motion::Pages {
+            from_apps,
+            to_apps: set.opens_apps(idx),
+        };
+        let mut motion = Transition::new(false, false);
+        motion.lateral = true;
+        set.overview_slide = Some(crate::shell::OverviewSlide {
+            from: set.workspaces[set.active].handle,
+            to: set.workspaces[idx].handle,
+            forward,
+            pages,
+            motion,
+        });
+        if pages.mixed() {
+            // The same retirement protocol as the vertical grid swipe,
+            // but only the horizontal gesture owns the position.
+            let mut exchange = Transition::new(true, from_apps);
+            exchange.lateral = true;
+            shell.workspace_overview_progress = Some(exchange);
+            drop(shell);
+            if pages.to_apps || !spaces {
+                self.common
+                    .dbus_state
+                    .overview_request(pages.to_apps, true, exchange.id);
+            }
+        }
+    }
+
+    pub(super) fn update_space_slide(&mut self, output: &Output, delta: f64) {
+        let mut shell = self.common.shell.write();
+        if shell.session_lock.is_some() {
+            return;
+        }
+        if let Some(slide) = shell
+            .workspaces
+            .sets
+            .get_mut(output)
+            .and_then(|set| set.overview_slide.as_mut())
+            && slide.motion.track(delta)
+        {
+            if slide.pages.mixed()
+                && let Some(s) = &mut shell.workspace_overview_progress
+                && s.lateral
+            {
+                s.track(delta);
+            }
+            drop(shell);
+            self.backend.schedule_render(output);
+        }
+    }
+
+    pub(super) fn finish_space_slide(&mut self, output: &Output, velocity: f64, cancelled: bool) {
+        let mut shell = self.common.shell.write();
+        if shell.session_lock.is_some() {
+            return;
+        }
+        let Some(set) = shell.workspaces.sets.get_mut(output) else {
+            return;
+        };
+        let Some(slide) = set.overview_slide.filter(|s| s.motion.flight.is_none()) else {
+            // The output, the overview or its destination may disappear mid-drag.
+            let cancel = shell
+                .workspace_overview_progress
+                .filter(|s| s.lateral && s.flight.is_none());
+            drop(shell);
+            if let Some(s) = cancel {
+                self.finish_overview_swipe(s.closing, 0., output.clone());
+            }
+            return;
+        };
+        let pages = slide.pages;
+        let idx = set.workspaces.iter().position(|w| w.handle == slide.to);
+        let valid = idx.is_some_and(|i| set.opens_apps(i) == pages.to_apps)
+            && set.workspaces[set.active].handle == slide.from
+            && if pages.from_apps {
+                app_grid_is_open(output)
+            } else {
+                workspace_overview_is_open(output)
+            };
+        let p = slide.motion.position;
+        let commit = valid
+            && overview_motion::completes(p as f64 * overview_motion::LENGTH, velocity, cancelled);
+        let target = if commit { 1. } else { 0. };
+        if let Some(s) = &mut set.overview_slide {
+            s.motion.flight = Some((
+                Instant::now(),
+                Settle::new(p, target, velocity / overview_motion::LENGTH),
+            ));
+        }
+        let changed = commit
+            && idx.is_some_and(|idx| {
+                shell
+                    .activate(
+                        output,
+                        idx,
+                        crate::shell::WorkspaceDelta::new_shortcut(),
+                        &mut self.common.workspace_state.update(),
+                    )
+                    .is_ok()
+            });
+        drop(shell);
+        if pages.mixed() {
+            self.finish_overview_swipe(
+                pages.at(changed),
+                if pages.from_apps { -velocity } else { velocity },
+                output.clone(),
+            );
+        }
+        self.schedule_overview_render();
+    }
+}
diff --git a/src/shell/focus/order.rs b/src/shell/focus/order.rs
index 937fa311..0c6b3dec 100644
--- a/src/shell/focus/order.rs
+++ b/src/shell/focus/order.rs
@@ -20,7 +20,7 @@ use crate::{
     utils::{
         geometry::*,
         prelude::OutputExt,
-        quirks::{WORKSPACE_OVERVIEW_NAMESPACE, workspace_overview_is_open},
+        quirks::{WORKSPACE_OVERVIEW_NAMESPACE, overview_scene_is_open},
     },
     wayland::protocols::{session_lock_layer::layer_show_on_lock, workspace::WorkspaceHandle},
 };
@@ -219,13 +219,13 @@ fn render_input_order_internal<R: 'static>(
         .last()
         .zip(fullscreen)
         .is_some_and(|(target, fullscreen)| target == &fullscreen.surface);
-    let overview_is_open = workspace_overview_is_open(output);
-    let has_focused_fullscreen = if is_active_workspace {
+    let overview_is_open = overview_scene_is_open(output);
+    let has_focused_fullscreen = if overview_is_open {
+        false
+    } else if is_active_workspace {
         let current_focus = seat.get_keyboard().unwrap().current_focus();
         matches!(current_focus, Some(KeyboardFocusTarget::Fullscreen(_)))
-            || (current_focus.is_none()
-                && focus_stack_is_valid_fullscreen
-                && !workspace_overview_is_open(output))
+            || (current_focus.is_none() && focus_stack_is_valid_fullscreen && !overview_is_open)
     } else {
         focus_stack_is_valid_fullscreen && !overview_is_open
     };
@@ -516,7 +516,7 @@ fn layer_surfaces(
     element_filter: ElementFilter,
 ) -> impl Iterator<Item = (LayerSurface, Point<i32, Global>)> + '_ {
     // we want to avoid deadlocks on the layer-map in callbacks, so we need to clone the layer surfaces
-    let layers = {
+    let mut layers = {
         let layer_map = layer_map_for_output(output);
         layer_map
             .layers_on(layer)
@@ -525,11 +525,36 @@ fn layer_surfaces(
             .collect::<Vec<_>>()
     };
 
+    // Top surfaces are traversed front to back for drawing and hit testing.
+    // Preserve all unrelated ordering, including notifications and overlays.
+    if layer == Layer::Top
+        && matches!(
+            element_filter,
+            ElementFilter::LayerShellOnly | ElementFilter::OverviewGesture
+        )
+    {
+        for name in ["Dock", "Panel"] {
+            if let Some(page) = layers.iter().position(|(s, _)| {
+                matches!(
+                    s.namespace(),
+                    WORKSPACE_OVERVIEW_NAMESPACE | crate::utils::quirks::GRID_NAMESPACE
+                )
+            }) && let Some(panel) = layers.iter().position(|(s, _)| s.namespace() == name)
+                && panel > page
+            {
+                let item = layers.remove(panel);
+                layers.insert(page, item);
+            }
+        }
+    }
     layers
         .into_iter()
         .filter(move |(s, _)| {
             !(element_filter == ElementFilter::ExcludeWorkspaceOverview
-                && s.namespace() == WORKSPACE_OVERVIEW_NAMESPACE)
+                && matches!(
+                    s.namespace(),
+                    WORKSPACE_OVERVIEW_NAMESPACE | crate::utils::quirks::GRID_NAMESPACE
+                ))
         })
         .map(|(surface, geometry)| (surface, geometry.loc.as_local().to_global(output)))
 }
diff --git a/src/shell/layout/tiling/mod.rs b/src/shell/layout/tiling/mod.rs
index 12f7e40a..4553f1b4 100644
--- a/src/shell/layout/tiling/mod.rs
+++ b/src/shell/layout/tiling/mod.rs
@@ -3907,6 +3907,7 @@ impl TilingLayout {
         seat: Option<&Seat<State>>,
         focused: Option<&CosmicMapped>,
         non_exclusive_zone: Rectangle<i32, Local>,
+        desktop_alpha: f32,
         overview: (OverviewMode, Option<(SwapIndicator, Option<&Tree<Data>>)>),
         resize_indicator: Option<(ResizeMode, ResizeIndicator)>,
         indicator_thickness: u8,
@@ -3990,6 +3991,7 @@ impl TilingLayout {
 
             // all old windows we want to fade out
             render_old_tree_windows(
+                desktop_alpha,
                 reference_tree,
                 target_tree,
                 renderer,
@@ -4031,6 +4033,7 @@ impl TilingLayout {
 
         // all alive windows
         render_new_tree_windows(
+            desktop_alpha,
             target_tree,
             reference_tree,
             renderer,
@@ -4075,6 +4078,7 @@ impl TilingLayout {
         renderer: &mut R,
         seat: Option<&Seat<State>>,
         non_exclusive_zone: Rectangle<i32, Local>,
+        desktop_alpha: f32,
         overview: (OverviewMode, Option<(SwapIndicator, Option<&Tree<Data>>)>),
         theme: &cosmic::theme::CosmicTheme,
         scanout_node: Option<DrmNode>,
@@ -4147,6 +4151,7 @@ impl TilingLayout {
 
             // all old windows we want to fade out
             render_old_tree_popups(
+                desktop_alpha,
                 reference_tree,
                 target_tree,
                 renderer,
@@ -4185,6 +4190,7 @@ impl TilingLayout {
 
         // all alive windows
         render_new_tree_popups(
+            desktop_alpha,
             target_tree,
             reference_tree,
             renderer,
@@ -4865,6 +4871,7 @@ where
 }
 
 fn render_old_tree_popups<R>(
+    desktop_alpha: f32,
     reference_tree: &Tree<Data>,
     target_tree: &Tree<Data>,
     renderer: &mut R,
@@ -4889,6 +4896,7 @@ fn render_old_tree_popups<R>(
         percentage,
         is_swap_mode,
         |mapped, elem_geometry, geo, alpha, _| {
+            let alpha = alpha * desktop_alpha;
             mapped.push_popup_render_elements(
                 renderer,
                 geo.loc.as_logical().to_physical_precise_round(output_scale) - elem_geometry.loc,
@@ -4902,6 +4910,7 @@ fn render_old_tree_popups<R>(
 }
 
 fn render_old_tree_windows<R>(
+    desktop_alpha: f32,
     reference_tree: &Tree<Data>,
     target_tree: &Tree<Data>,
     renderer: &mut R,
@@ -4959,6 +4968,7 @@ fn render_old_tree_windows<R>(
         percentage,
         is_swap_mode,
         |mapped, elem_geometry, geo, alpha, is_minimizing| {
+            let alpha = alpha * desktop_alpha;
             let radius = mapped.corner_radius(geo.size.as_logical(), indicator_thickness);
             if is_minimizing && indicator_thickness > 0 {
                 push(CosmicMappedRenderElement::FocusIndicator(
@@ -5096,6 +5106,7 @@ fn render_old_tree(
 }
 
 fn render_new_tree_popups<R>(
+    desktop_alpha: f32,
     target_tree: &Tree<Data>,
     reference_tree: Option<&Tree<Data>>,
     renderer: &mut R,
@@ -5132,6 +5143,7 @@ fn render_new_tree_popups<R>(
         swap_tree,
         swap_desc.as_ref(),
         |_node_id, data, geo, _original_geo, alpha, _| {
+            let alpha = alpha * desktop_alpha;
             if let Data::Mapped { mapped, .. } = data {
                 let elem_geometry = mapped.geometry().to_physical_precise_round(output_scale);
 
@@ -5150,6 +5162,7 @@ fn render_new_tree_popups<R>(
 }
 
 fn render_new_tree_windows<R>(
+    desktop_alpha: f32,
     target_tree: &Tree<Data>,
     reference_tree: Option<&Tree<Data>>,
     renderer: &mut R,
@@ -5334,6 +5347,7 @@ fn render_new_tree_windows<R>(
         swap_tree,
         swap_desc.as_ref(),
         |node_id, data, geo, original_geo, alpha, animating| {
+            let alpha = alpha * desktop_alpha;
             if swap_desc.as_ref().map(|desc| &desc.node) == Some(&node_id)
                 || focused.as_ref() == Some(&node_id)
             {
diff --git a/src/shell/mod.rs b/src/shell/mod.rs
index be53df4e..baec73e7 100644
--- a/src/shell/mod.rs
+++ b/src/shell/mod.rs
@@ -291,6 +291,8 @@ pub struct Shell {
     pub pending_activations: HashMap<ActivationKey, ActivationContext>,
     pub override_redirect_windows: Vec<X11Surface>,
     pub session_lock: Option<SessionLock>,
+    // Interactive progress of the external cosmic-workspaces overview.
+    pub workspace_overview_progress: Option<crate::input::gestures::overview_motion::Transition>,
     pub seats: Seats,
     pub previous_workspace_idx: Option<(Serial, WeakOutput, usize)>,
     pub xwayland_keyboard_grab: Option<XWaylandKeyboardGrab<State>>,
@@ -382,8 +384,20 @@ impl WorkspaceDelta {
     }
 }
 
+#[derive(Debug, Clone, Copy)]
+pub(crate) struct OverviewSlide {
+    pub from: WorkspaceHandle,
+    pub to: WorkspaceHandle,
+    pub forward: bool,
+    pub pages: crate::input::gestures::overview_motion::Pages,
+    pub motion: crate::input::gestures::overview_motion::Transition,
+}
+
 #[derive(Debug)]
 pub struct WorkspaceSet {
+    pub(crate) dock_hidden: i32,
+    pub(crate) dock_clearance: Mutex<Option<i32>>,
+    pub(crate) overview_slide: Option<OverviewSlide>,
     previously_active: Option<(usize, WorkspaceDelta)>,
     pub active: usize,
     pub group: WorkspaceGroupHandle,
@@ -508,6 +522,16 @@ fn merge_workspaces(
 */
 
 impl WorkspaceSet {
+    pub(crate) fn opens_apps(&self, idx: usize) -> bool {
+        self.workspaces.get(idx).is_some_and(|workspace| {
+            crate::input::gestures::overview_motion::empty_desktop(
+                workspace.is_empty(),
+                self.sticky_layer.mapped().next().is_some(),
+                !self.minimized_windows.is_empty(),
+            )
+        })
+    }
+
     fn new(
         state: &mut WorkspaceUpdateGuard<'_, State>,
         output: &Output,
@@ -519,6 +543,9 @@ impl WorkspaceSet {
         let sticky_layer = FloatingLayout::new(theme.clone(), appearance, output);
 
         WorkspaceSet {
+            dock_hidden: 0,
+            dock_clearance: Mutex::new(None),
+            overview_slide: None,
             previously_active: None,
             active: 0,
             group: group_handle,
@@ -550,12 +577,43 @@ impl WorkspaceSet {
 
         // Animate if workspaces overview isn't open
         let layer_map = layer_map_for_output(&self.output);
-        let animate = !layer_map
-            .layers()
-            .any(|l| l.namespace() == WORKSPACE_OVERVIEW_NAMESPACE);
+        let animate = !layer_map.layers().any(|l| {
+            matches!(
+                l.namespace(),
+                WORKSPACE_OVERVIEW_NAMESPACE | crate::utils::quirks::GRID_NAMESPACE
+            )
+        });
 
         if self.active != idx {
             let old_active = self.active;
+            let from = self.workspaces[old_active].handle;
+            let to = self.workspaces[idx].handle;
+            let show_slide = !animate
+                && matches!(workspace_delta, WorkspaceDelta::Shortcut(_))
+                && !layer_map
+                    .layers()
+                    .any(|l| l.namespace() == crate::utils::quirks::GRID_NAMESPACE);
+            let keep_swipe = self.overview_slide.is_some_and(|s| {
+                s.from == from && s.to == to && s.motion.flight.is_some() && s.motion.animating()
+            });
+            if !show_slide && !keep_swipe {
+                self.overview_slide = None;
+            } else if !keep_swipe {
+                // A click, key binding or wheel activation starts from rest.
+                use crate::input::gestures::overview_motion::{Settle, Transition};
+                let mut motion = Transition::new(false, false);
+                motion.flight = Some((Instant::now(), Settle::new(0., 1., 0.)));
+                self.overview_slide = Some(OverviewSlide {
+                    from,
+                    to,
+                    forward: idx > old_active,
+                    pages: crate::input::gestures::overview_motion::Pages {
+                        from_apps: false,
+                        to_apps: false,
+                    },
+                    motion,
+                });
+            }
             state.remove_workspace_state(&self.workspaces[old_active].handle, WState::Active);
             state.remove_workspace_state(&self.workspaces[old_active].handle, WState::Urgent);
             state.remove_workspace_state(&self.workspaces[idx].handle, WState::Urgent);
@@ -620,6 +678,16 @@ impl WorkspaceSet {
     }
 
     fn refresh(&mut self) {
+        if self.overview_slide.is_some_and(|s| {
+            (s.motion.flight.is_some() && !s.motion.animating())
+                || !s.pages.keep_sources(
+                    self.workspaces.iter().any(|w| w.handle == s.from),
+                    self.workspaces.iter().any(|w| w.handle == s.to),
+                    s.motion.flight.is_some(),
+                )
+        }) {
+            self.overview_slide = None;
+        }
         if let Some((_, start)) = self.previously_active {
             match start {
                 WorkspaceDelta::Shortcut(st) => {
@@ -1743,6 +1811,7 @@ impl Shell {
             pending_activations: HashMap::new(),
             override_redirect_windows: Vec::new(),
             session_lock: None,
+            workspace_overview_progress: None,
             previous_workspace_idx: None,
             xwayland_keyboard_grab: None,
 
@@ -2422,10 +2491,19 @@ impl Shell {
     }
 
     pub fn animations_going(&self) -> bool {
+        if self.session_lock.is_none()
+            && self
+                .workspace_overview_progress
+                .is_some_and(|s| s.animating())
+        {
+            return true;
+        }
         self.workspaces.sets.values().any(|set| {
-            set.previously_active
-                .as_ref()
-                .is_some_and(|(_, delta)| delta.is_animating())
+            set.overview_slide.is_some_and(|s| s.motion.animating())
+                || set
+                    .previously_active
+                    .as_ref()
+                    .is_some_and(|(_, delta)| delta.is_animating())
                 || set.sticky_layer.animations_going()
         }) || !matches!(
             self.overview_mode,
@@ -3234,7 +3312,14 @@ impl Shell {
             workspace.tiling_layer.recalculate();
         }
 
-        wants_focus.then(|| pending.surface.into())
+        // The app library destroys its layer on Unfocused. During a reverse
+        // swipe keep it focused until the last frame. When its layer unmaps,
+        // normal exclusive-layer focus recovery selects the workspace client.
+        let defer_workspace_focus = self.session_lock.is_none()
+            && self.workspace_overview_progress.is_some_and(|s| s.grid)
+            && pending.surface.namespace() == crate::utils::quirks::WORKSPACE_OVERVIEW_NAMESPACE
+            && crate::utils::quirks::app_grid_is_open(&self.seats.last_active().active_output());
+        (wants_focus && !defer_workspace_focus).then(|| pending.surface.into())
     }
 
     pub fn unmap_surface<S>(
diff --git a/src/shell/workspace.rs b/src/shell/workspace.rs
index 5c03f3f8..bce4e9b2 100644
--- a/src/shell/workspace.rs
+++ b/src/shell/workspace.rs
@@ -1623,6 +1623,7 @@ impl Workspace {
         renderer: &mut R,
         last_active_seat: &Seat<State>,
         render_focus: bool,
+        desktop_alpha: f32,
         overview: (OverviewMode, Option<(SwapIndicator, Option<&Tree<Data>>)>),
         resize_indicator: Option<(ResizeMode, ResizeIndicator)>,
         indicator_thickness: u8,
@@ -1717,7 +1718,7 @@ impl Workspace {
                     renderer,
                     render_loc,
                     output_scale.into(),
-                    alpha,
+                    alpha * desktop_alpha,
                     Some(true),
                     scanout_node,
                     false,
@@ -1785,7 +1786,7 @@ impl Workspace {
                     .flatten(),
                 resize_indicator.clone(),
                 indicator_thickness,
-                alpha,
+                alpha * desktop_alpha,
                 theme,
                 scanout_node,
                 &mut |elem| push(elem.into()),
@@ -1820,6 +1821,7 @@ impl Workspace {
                     })
                     .flatten(),
                 zone,
+                desktop_alpha,
                 overview,
                 resize_indicator,
                 indicator_thickness,
@@ -1854,6 +1856,7 @@ impl Workspace {
         renderer: &mut R,
         last_active_seat: &Seat<State>,
         render_focus: bool,
+        desktop_alpha: f32,
         overview: (OverviewMode, Option<(SwapIndicator, Option<&Tree<Data>>)>),
         theme: &CosmicTheme,
         scanout_node: Option<DrmNode>,
@@ -1924,7 +1927,7 @@ impl Workspace {
                 renderer,
                 render_loc,
                 output_scale.into(),
-                alpha,
+                alpha * desktop_alpha,
                 scanout_node,
                 0,
                 &mut |elem| push(WorkspaceRenderElement::FullscreenPopup(elem.into())),
@@ -1961,14 +1964,19 @@ impl Workspace {
                 OverviewMode::None => 1.0,
             };
 
-            self.floating_layer
-                .render_popups(renderer, alpha, scanout_node, &mut |elem| push(elem.into()));
+            self.floating_layer.render_popups(
+                renderer,
+                alpha * desktop_alpha,
+                scanout_node,
+                &mut |elem| push(elem.into()),
+            );
 
             //tiling surfaces
             self.tiling_layer.render_popups(
                 renderer,
                 render_focus.then_some(last_active_seat),
                 zone,
+                desktop_alpha,
                 overview,
                 theme,
                 scanout_node,
diff --git a/src/utils/quirks.rs b/src/utils/quirks.rs
index e0954fd4..f9e464c9 100644
--- a/src/utils/quirks.rs
+++ b/src/utils/quirks.rs
@@ -11,9 +11,31 @@ pub const WORKSPACE_OVERVIEW_NAMESPACE: &str = "cosmic-workspace-overview";
 
 /// Check if a workspace overview shell surface is open on the output
 pub fn workspace_overview_is_open(output: &Output) -> bool {
+    namespace_ready(output, WORKSPACE_OVERVIEW_NAMESPACE)
+}
+
+pub const GRID_NAMESPACE: &str = "app-library";
+
+pub fn app_grid_is_open(output: &Output) -> bool {
+    namespace_ready(output, GRID_NAMESPACE)
+}
+
+fn namespace_ready(output: &Output, namespace: &str) -> bool {
+    scene_ready(output, |name| name == namespace)
+}
+
+/// Both native pages replace the desktop, even after the swipe settles.
+/// Only use committed surfaces on this particular output.
+pub fn overview_scene_is_open(output: &Output) -> bool {
+    scene_ready(output, |name| {
+        matches!(name, WORKSPACE_OVERVIEW_NAMESPACE | GRID_NAMESPACE)
+    })
+}
+
+fn scene_ready(output: &Output, matches_name: impl Fn(&str) -> bool) -> bool {
     layer_map_for_output(output)
         .layers()
-        .filter(|s| s.namespace() == WORKSPACE_OVERVIEW_NAMESPACE)
+        .filter(|s| matches_name(s.namespace()))
         // Only consider the overview open once it has committed a buffer. The
         // surface is inserted into the layer map on its initial (bufferless)
         // commit, so checking for the namespace alone hides all toplevels for a
@@ -24,3 +46,42 @@ pub fn workspace_overview_is_open(output: &Output) -> bool {
                 .unwrap_or(false)
         })
 }
+
+/// COSMIC Panel keeps the layer anchored and moves its input strip when
+/// autohidden. Read that displacement before Show promotes it to Overlay.
+pub(crate) fn dock_hidden_distance(output: &Output) -> i32 {
+    use smithay::wayland::compositor::{RectangleKind, SurfaceAttributes, with_states};
+    let map = layer_map_for_output(output);
+    let Some(layer) = map.layers().find(|l| l.namespace() == "Dock") else {
+        return 0;
+    };
+    let Some(geo) = map.layer_geometry(layer) else {
+        return 0;
+    };
+    if geo.size.w <= geo.size.h || geo.loc.y <= 0 {
+        return 0;
+    }
+    with_states(layer.wl_surface(), |states| {
+        let mut attrs = states.cached_state.get::<SurfaceAttributes>();
+        attrs
+            .current()
+            .input_region
+            .as_ref()
+            .map(|region| {
+                crate::input::gestures::overview_motion::dock_band(
+                    geo.size.h,
+                    region
+                        .rects
+                        .iter()
+                        .rev()
+                        .filter(|(_, r)| {
+                            !r.is_empty()
+                                && r.loc.x < geo.size.w
+                                && r.loc.x.saturating_add(r.size.w) > 0
+                        })
+                        .map(|(kind, r)| (matches!(kind, RectangleKind::Add), r.loc.y, r.size.h)),
+                )
+            })
+            .unwrap_or(0)
+    })
+}
diff --git a/src/wayland/handlers/image_copy_capture/mod.rs b/src/wayland/handlers/image_copy_capture/mod.rs
index 57ef9500..c0b0c89e 100644
--- a/src/wayland/handlers/image_copy_capture/mod.rs
+++ b/src/wayland/handlers/image_copy_capture/mod.rs
@@ -307,6 +307,18 @@ impl ImageCopyCaptureHandler for State {
                     return;
                 };
 
+                // Keep only backing identifiers, never pixels or live buffers.
+                let capture_overview = {
+                    let shell = self.common.shell.read();
+                    shell.session_lock.is_none()
+                        && (shell.workspace_overview_progress.is_some()
+                            || shell
+                                .outputs()
+                                .any(crate::utils::quirks::workspace_overview_is_open))
+                };
+                if capture_overview {
+                    crate::backend::render::overview::note_capture(&toplevel, &frame.buffer());
+                }
                 render_window_to_buffer(self, session, frame, &toplevel)
             }
             ImageCaptureSourceKind::Destroyed => {
diff --git a/src/wayland/handlers/layer_shell.rs b/src/wayland/handlers/layer_shell.rs
index 9653557d..77771430 100644
--- a/src/wayland/handlers/layer_shell.rs
+++ b/src/wayland/handlers/layer_shell.rs
@@ -72,6 +72,11 @@ impl WlrLayerShellHandler for State {
                     .layer_for_surface(surface.wl_surface(), WindowSurfaceType::TOPLEVEL)
                     .unwrap()
                     .clone();
+                if layer.namespace() == crate::utils::quirks::WORKSPACE_OVERVIEW_NAMESPACE
+                    && let Some(set) = shell.workspaces.sets.get_mut(&output)
+                {
+                    set.overview_slide = None;
+                }
                 map.unmap_layer(&layer);
             }
 
diff --git a/src/wayland/handlers/session_lock.rs b/src/wayland/handlers/session_lock.rs
index c4e93ec5..43533316 100644
--- a/src/wayland/handlers/session_lock.rs
+++ b/src/wayland/handlers/session_lock.rs
@@ -32,6 +32,12 @@ impl SessionLockHandler for State {
 
         let ext_session_lock = locker.ext_session_lock().clone();
         locker.lock();
+        shell.workspace_overview_progress = None;
+        for set in shell.workspaces.sets.values_mut() {
+            set.overview_slide = None;
+            set.dock_hidden = 0;
+        }
+        self.common.gesture_state = None;
         shell.session_lock = Some(SessionLock {
             ext_session_lock,
             surfaces: HashMap::new(),
diff --git a/src/wayland/protocols/overlap_notify.rs b/src/wayland/protocols/overlap_notify.rs
index 6bdbd47c..aefaf110 100644
--- a/src/wayland/protocols/overlap_notify.rs
+++ b/src/wayland/protocols/overlap_notify.rs
@@ -95,6 +95,9 @@ impl OverlapNotifyState {
     {
         let active_workspaces: Vec<_> = state.active_workspaces().collect();
         for output in state.outputs() {
+            // Query this before locking the layer map (non-reentrant). Hidden
+            // windows must not send an OnOverlap dock back off screen.
+            let grid_visible = crate::utils::quirks::app_grid_is_open(&output);
             let map = layer_map_for_output(&output);
 
             for layer_surface in map.layers() {
@@ -113,23 +116,24 @@ impl OverlapNotifyState {
                             .as_local()
                             .to_global(&output);
 
-                        for window in
-                            state
-                                .toplevel_info_state()
-                                .registered_toplevels()
-                                .filter(|w| {
-                                    let state = w
-                                        .user_data()
-                                        .get::<ToplevelState>()
-                                        .unwrap()
-                                        .lock()
-                                        .unwrap();
-
-                                    w.is_sticky()
-                                        || active_workspaces.iter().any(|active_workspace| {
-                                            state.in_workspace(active_workspace)
-                                        })
-                                })
+                        let keep_dock = grid_visible && layer_surface.namespace() == "Dock";
+                        for window in state
+                            .toplevel_info_state()
+                            .registered_toplevels()
+                            .filter(|_| !keep_dock)
+                            .filter(|w| {
+                                let state = w
+                                    .user_data()
+                                    .get::<ToplevelState>()
+                                    .unwrap()
+                                    .lock()
+                                    .unwrap();
+
+                                w.is_sticky()
+                                    || active_workspaces.iter().any(|active_workspace| {
+                                        state.in_workspace(active_workspace)
+                                    })
+                            })
                         {
                             if let Some(window_geo) = window.global_geometry()
                                 && let Some(intersection) = layer_geo.intersection(window_geo)
@@ -145,6 +149,15 @@ impl OverlapNotifyState {
                         }
 
                         for other_surface in map.layers().filter(|s| *s != layer_surface) {
+                            if keep_dock
+                                && matches!(
+                                    other_surface.namespace(),
+                                    crate::utils::quirks::GRID_NAMESPACE
+                                        | crate::utils::quirks::WORKSPACE_OVERVIEW_NAMESPACE
+                                )
+                            {
+                                continue;
+                            }
                             if other_surface.wl_surface().id() == layer_surface.wl_surface().id() {
                                 continue;
                             }
CG_END_2
    cat > "$work/settings.py" <<'CG_END_3'
#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Apply optional COSMIC settings, restoring only our own changes."""
import json
import os
from pathlib import Path
import re
import sys
import tempfile

ROOT = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "cosmic"
FILES = {
    "horizontal": ROOT / "com.system76.CosmicComp/v1/workspaces",
    "dock": ROOT / "com.system76.CosmicPanel.Dock/v1/plugins_center",
}
BUTTON = '"com.system76.CosmicPanelAppButton"'


def read(path):
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError(f"Unexpected file type at {path}")
    return path.read_bytes().decode() if path.exists() else None


def write(path, expected, updated):
    path.parent.mkdir(parents=True, exist_ok=True)
    if updated is None:
        if read(path) == expected:
            path.unlink()
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as fp:
        temp = Path(fp.name)
        fp.write(updated.encode())
    try:
        if read(path) != expected:
            raise RuntimeError(f"Changed concurrently: {path}")
        if expected is not None:
            temp.chmod(path.stat().st_mode & 0o777)
        temp.replace(path)
    finally:
        temp.unlink(missing_ok=True)


def edit(key, text):
    if key == "horizontal":
        if text is None:
            return ("(workspace_mode: OutputBound, workspace_layout: Horizontal, "
                    "action_on_typing: None, workspace_wraparound: true)\n")
        pattern = r"(\bworkspace_layout\s*:\s*)Vertical\b"
        if len(re.findall(pattern, text)) == 1 and "//" not in text and "/*" not in text:
            return re.sub(pattern, r"\1Horizontal", text)
    elif text and '"com.system76.CosmicAppList"' in text:
        wings = read(FILES[key].with_name("plugins_wings")) or ""
        if BUTTON not in text + wings and re.fullmatch(
            r'\s*Some\s*\(\s*\[\s*(?:"[\w.@+-]+"\s*,\s*)*(?:"[\w.@+-]+"\s*)?\]\s*\)\s*',
            text,
        ):
            left, right = text.rsplit("]", 1)
            separator = "" if left.rstrip().endswith(",") else ","
            return left.rstrip() + separator + "\n    " + BUTTON + ",\n]" + right
    return text


def main():
    action, folder, *flags = sys.argv[1:]
    log = Path(folder) / "settings.json"
    if action == "restore":
        changes = json.loads(log.read_bytes())
        for key, (before, after) in changes.items():
            path = FILES[key]
            if read(path) == after:
                write(path, after, before)
            else:
                print(f"Leaving {key} unchanged. It has been edited since installation.")
    elif action == "apply" and len(flags) == 2:
        changes = {}
        for (key, path), enabled in zip(FILES.items(), flags):
            if enabled == "1":
                before = read(path)
                after = edit(key, before)
                if before != after:
                    changes[key] = [before, after]
                else:
                    print(f"Leaving {key} unchanged. Already set or an unsupported layout.")
        if changes:
            write(log, None, json.dumps(changes))
            for key, pair in changes.items():
                write(FILES[key], *pair)
    else:
        raise SystemExit("Use the installer to manage settings.")


if __name__ == "__main__":
    main()
CG_END_3
    cat > "$work/LICENSE" <<'CG_END_4'
MIT License

Copyright (c) 2026 Federico Calicchia

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
CG_END_4
    cat > "$work/GPL-3.0-only.txt" <<'CG_END_5'
                    GNU GENERAL PUBLIC LICENSE
                       Version 3, 29 June 2007

 Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>
 Everyone is permitted to copy and distribute verbatim copies
 of this license document, but changing it is not allowed.

                            Preamble

  The GNU General Public License is a free, copyleft license for
software and other kinds of works.

  The licenses for most software and other practical works are designed
to take away your freedom to share and change the works.  By contrast,
the GNU General Public License is intended to guarantee your freedom to
share and change all versions of a program--to make sure it remains free
software for all its users.  We, the Free Software Foundation, use the
GNU General Public License for most of our software; it applies also to
any other work released this way by its authors.  You can apply it to
your programs, too.

  When we speak of free software, we are referring to freedom, not
price.  Our General Public Licenses are designed to make sure that you
have the freedom to distribute copies of free software (and charge for
them if you wish), that you receive source code or can get it if you
want it, that you can change the software or use pieces of it in new
free programs, and that you know you can do these things.

  To protect your rights, we need to prevent others from denying you
these rights or asking you to surrender the rights.  Therefore, you have
certain responsibilities if you distribute copies of the software, or if
you modify it: responsibilities to respect the freedom of others.

  For example, if you distribute copies of such a program, whether
gratis or for a fee, you must pass on to the recipients the same
freedoms that you received.  You must make sure that they, too, receive
or can get the source code.  And you must show them these terms so they
know their rights.

  Developers that use the GNU GPL protect your rights with two steps:
(1) assert copyright on the software, and (2) offer you this License
giving you legal permission to copy, distribute and/or modify it.

  For the developers' and authors' protection, the GPL clearly explains
that there is no warranty for this free software.  For both users' and
authors' sake, the GPL requires that modified versions be marked as
changed, so that their problems will not be attributed erroneously to
authors of previous versions.

  Some devices are designed to deny users access to install or run
modified versions of the software inside them, although the manufacturer
can do so.  This is fundamentally incompatible with the aim of
protecting users' freedom to change the software.  The systematic
pattern of such abuse occurs in the area of products for individuals to
use, which is precisely where it is most unacceptable.  Therefore, we
have designed this version of the GPL to prohibit the practice for those
products.  If such problems arise substantially in other domains, we
stand ready to extend this provision to those domains in future versions
of the GPL, as needed to protect the freedom of users.

  Finally, every program is threatened constantly by software patents.
States should not allow patents to restrict development and use of
software on general-purpose computers, but in those that do, we wish to
avoid the special danger that patents applied to a free program could
make it effectively proprietary.  To prevent this, the GPL assures that
patents cannot be used to render the program non-free.

  The precise terms and conditions for copying, distribution and
modification follow.

                       TERMS AND CONDITIONS

  0. Definitions.

  "This License" refers to version 3 of the GNU General Public License.

  "Copyright" also means copyright-like laws that apply to other kinds of
works, such as semiconductor masks.

  "The Program" refers to any copyrightable work licensed under this
License.  Each licensee is addressed as "you".  "Licensees" and
"recipients" may be individuals or organizations.

  To "modify" a work means to copy from or adapt all or part of the work
in a fashion requiring copyright permission, other than the making of an
exact copy.  The resulting work is called a "modified version" of the
earlier work or a work "based on" the earlier work.

  A "covered work" means either the unmodified Program or a work based
on the Program.

  To "propagate" a work means to do anything with it that, without
permission, would make you directly or secondarily liable for
infringement under applicable copyright law, except executing it on a
computer or modifying a private copy.  Propagation includes copying,
distribution (with or without modification), making available to the
public, and in some countries other activities as well.

  To "convey" a work means any kind of propagation that enables other
parties to make or receive copies.  Mere interaction with a user through
a computer network, with no transfer of a copy, is not conveying.

  An interactive user interface displays "Appropriate Legal Notices"
to the extent that it includes a convenient and prominently visible
feature that (1) displays an appropriate copyright notice, and (2)
tells the user that there is no warranty for the work (except to the
extent that warranties are provided), that licensees may convey the
work under this License, and how to view a copy of this License.  If
the interface presents a list of user commands or options, such as a
menu, a prominent item in the list meets this criterion.

  1. Source Code.

  The "source code" for a work means the preferred form of the work
for making modifications to it.  "Object code" means any non-source
form of a work.

  A "Standard Interface" means an interface that either is an official
standard defined by a recognized standards body, or, in the case of
interfaces specified for a particular programming language, one that
is widely used among developers working in that language.

  The "System Libraries" of an executable work include anything, other
than the work as a whole, that (a) is included in the normal form of
packaging a Major Component, but which is not part of that Major
Component, and (b) serves only to enable use of the work with that
Major Component, or to implement a Standard Interface for which an
implementation is available to the public in source code form.  A
"Major Component", in this context, means a major essential component
(kernel, window system, and so on) of the specific operating system
(if any) on which the executable work runs, or a compiler used to
produce the work, or an object code interpreter used to run it.

  The "Corresponding Source" for a work in object code form means all
the source code needed to generate, install, and (for an executable
work) run the object code and to modify the work, including scripts to
control those activities.  However, it does not include the work's
System Libraries, or general-purpose tools or generally available free
programs which are used unmodified in performing those activities but
which are not part of the work.  For example, Corresponding Source
includes interface definition files associated with source files for
the work, and the source code for shared libraries and dynamically
linked subprograms that the work is specifically designed to require,
such as by intimate data communication or control flow between those
subprograms and other parts of the work.

  The Corresponding Source need not include anything that users
can regenerate automatically from other parts of the Corresponding
Source.

  The Corresponding Source for a work in source code form is that
same work.

  2. Basic Permissions.

  All rights granted under this License are granted for the term of
copyright on the Program, and are irrevocable provided the stated
conditions are met.  This License explicitly affirms your unlimited
permission to run the unmodified Program.  The output from running a
covered work is covered by this License only if the output, given its
content, constitutes a covered work.  This License acknowledges your
rights of fair use or other equivalent, as provided by copyright law.

  You may make, run and propagate covered works that you do not
convey, without conditions so long as your license otherwise remains
in force.  You may convey covered works to others for the sole purpose
of having them make modifications exclusively for you, or provide you
with facilities for running those works, provided that you comply with
the terms of this License in conveying all material for which you do
not control copyright.  Those thus making or running the covered works
for you must do so exclusively on your behalf, under your direction
and control, on terms that prohibit them from making any copies of
your copyrighted material outside their relationship with you.

  Conveying under any other circumstances is permitted solely under
the conditions stated below.  Sublicensing is not allowed; section 10
makes it unnecessary.

  3. Protecting Users' Legal Rights From Anti-Circumvention Law.

  No covered work shall be deemed part of an effective technological
measure under any applicable law fulfilling obligations under article
11 of the WIPO copyright treaty adopted on 20 December 1996, or
similar laws prohibiting or restricting circumvention of such
measures.

  When you convey a covered work, you waive any legal power to forbid
circumvention of technological measures to the extent such circumvention
is effected by exercising rights under this License with respect to
the covered work, and you disclaim any intention to limit operation or
modification of the work as a means of enforcing, against the work's
users, your or third parties' legal rights to forbid circumvention of
technological measures.

  4. Conveying Verbatim Copies.

  You may convey verbatim copies of the Program's source code as you
receive it, in any medium, provided that you conspicuously and
appropriately publish on each copy an appropriate copyright notice;
keep intact all notices stating that this License and any
non-permissive terms added in accord with section 7 apply to the code;
keep intact all notices of the absence of any warranty; and give all
recipients a copy of this License along with the Program.

  You may charge any price or no price for each copy that you convey,
and you may offer support or warranty protection for a fee.

  5. Conveying Modified Source Versions.

  You may convey a work based on the Program, or the modifications to
produce it from the Program, in the form of source code under the
terms of section 4, provided that you also meet all of these conditions:

    a) The work must carry prominent notices stating that you modified
    it, and giving a relevant date.

    b) The work must carry prominent notices stating that it is
    released under this License and any conditions added under section
    7.  This requirement modifies the requirement in section 4 to
    "keep intact all notices".

    c) You must license the entire work, as a whole, under this
    License to anyone who comes into possession of a copy.  This
    License will therefore apply, along with any applicable section 7
    additional terms, to the whole of the work, and all its parts,
    regardless of how they are packaged.  This License gives no
    permission to license the work in any other way, but it does not
    invalidate such permission if you have separately received it.

    d) If the work has interactive user interfaces, each must display
    Appropriate Legal Notices; however, if the Program has interactive
    interfaces that do not display Appropriate Legal Notices, your
    work need not make them do so.

  A compilation of a covered work with other separate and independent
works, which are not by their nature extensions of the covered work,
and which are not combined with it such as to form a larger program,
in or on a volume of a storage or distribution medium, is called an
"aggregate" if the compilation and its resulting copyright are not
used to limit the access or legal rights of the compilation's users
beyond what the individual works permit.  Inclusion of a covered work
in an aggregate does not cause this License to apply to the other
parts of the aggregate.

  6. Conveying Non-Source Forms.

  You may convey a covered work in object code form under the terms
of sections 4 and 5, provided that you also convey the
machine-readable Corresponding Source under the terms of this License,
in one of these ways:

    a) Convey the object code in, or embodied in, a physical product
    (including a physical distribution medium), accompanied by the
    Corresponding Source fixed on a durable physical medium
    customarily used for software interchange.

    b) Convey the object code in, or embodied in, a physical product
    (including a physical distribution medium), accompanied by a
    written offer, valid for at least three years and valid for as
    long as you offer spare parts or customer support for that product
    model, to give anyone who possesses the object code either (1) a
    copy of the Corresponding Source for all the software in the
    product that is covered by this License, on a durable physical
    medium customarily used for software interchange, for a price no
    more than your reasonable cost of physically performing this
    conveying of source, or (2) access to copy the
    Corresponding Source from a network server at no charge.

    c) Convey individual copies of the object code with a copy of the
    written offer to provide the Corresponding Source.  This
    alternative is allowed only occasionally and noncommercially, and
    only if you received the object code with such an offer, in accord
    with subsection 6b.

    d) Convey the object code by offering access from a designated
    place (gratis or for a charge), and offer equivalent access to the
    Corresponding Source in the same way through the same place at no
    further charge.  You need not require recipients to copy the
    Corresponding Source along with the object code.  If the place to
    copy the object code is a network server, the Corresponding Source
    may be on a different server (operated by you or a third party)
    that supports equivalent copying facilities, provided you maintain
    clear directions next to the object code saying where to find the
    Corresponding Source.  Regardless of what server hosts the
    Corresponding Source, you remain obligated to ensure that it is
    available for as long as needed to satisfy these requirements.

    e) Convey the object code using peer-to-peer transmission, provided
    you inform other peers where the object code and Corresponding
    Source of the work are being offered to the general public at no
    charge under subsection 6d.

  A separable portion of the object code, whose source code is excluded
from the Corresponding Source as a System Library, need not be
included in conveying the object code work.

  A "User Product" is either (1) a "consumer product", which means any
tangible personal property which is normally used for personal, family,
or household purposes, or (2) anything designed or sold for incorporation
into a dwelling.  In determining whether a product is a consumer product,
doubtful cases shall be resolved in favor of coverage.  For a particular
product received by a particular user, "normally used" refers to a
typical or common use of that class of product, regardless of the status
of the particular user or of the way in which the particular user
actually uses, or expects or is expected to use, the product.  A product
is a consumer product regardless of whether the product has substantial
commercial, industrial or non-consumer uses, unless such uses represent
the only significant mode of use of the product.

  "Installation Information" for a User Product means any methods,
procedures, authorization keys, or other information required to install
and execute modified versions of a covered work in that User Product from
a modified version of its Corresponding Source.  The information must
suffice to ensure that the continued functioning of the modified object
code is in no case prevented or interfered with solely because
modification has been made.

  If you convey an object code work under this section in, or with, or
specifically for use in, a User Product, and the conveying occurs as
part of a transaction in which the right of possession and use of the
User Product is transferred to the recipient in perpetuity or for a
fixed term (regardless of how the transaction is characterized), the
Corresponding Source conveyed under this section must be accompanied
by the Installation Information.  But this requirement does not apply
if neither you nor any third party retains the ability to install
modified object code on the User Product (for example, the work has
been installed in ROM).

  The requirement to provide Installation Information does not include a
requirement to continue to provide support service, warranty, or updates
for a work that has been modified or installed by the recipient, or for
the User Product in which it has been modified or installed.  Access to a
network may be denied when the modification itself materially and
adversely affects the operation of the network or violates the rules and
protocols for communication across the network.

  Corresponding Source conveyed, and Installation Information provided,
in accord with this section must be in a format that is publicly
documented (and with an implementation available to the public in
source code form), and must require no special password or key for
unpacking, reading or copying.

  7. Additional Terms.

  "Additional permissions" are terms that supplement the terms of this
License by making exceptions from one or more of its conditions.
Additional permissions that are applicable to the entire Program shall
be treated as though they were included in this License, to the extent
that they are valid under applicable law.  If additional permissions
apply only to part of the Program, that part may be used separately
under those permissions, but the entire Program remains governed by
this License without regard to the additional permissions.

  When you convey a copy of a covered work, you may at your option
remove any additional permissions from that copy, or from any part of
it.  (Additional permissions may be written to require their own
removal in certain cases when you modify the work.)  You may place
additional permissions on material, added by you to a covered work,
for which you have or can give appropriate copyright permission.

  Notwithstanding any other provision of this License, for material you
add to a covered work, you may (if authorized by the copyright holders of
that material) supplement the terms of this License with terms:

    a) Disclaiming warranty or limiting liability differently from the
    terms of sections 15 and 16 of this License; or

    b) Requiring preservation of specified reasonable legal notices or
    author attributions in that material or in the Appropriate Legal
    Notices displayed by works containing it; or

    c) Prohibiting misrepresentation of the origin of that material, or
    requiring that modified versions of such material be marked in
    reasonable ways as different from the original version; or

    d) Limiting the use for publicity purposes of names of licensors or
    authors of the material; or

    e) Declining to grant rights under trademark law for use of some
    trade names, trademarks, or service marks; or

    f) Requiring indemnification of licensors and authors of that
    material by anyone who conveys the material (or modified versions of
    it) with contractual assumptions of liability to the recipient, for
    any liability that these contractual assumptions directly impose on
    those licensors and authors.

  All other non-permissive additional terms are considered "further
restrictions" within the meaning of section 10.  If the Program as you
received it, or any part of it, contains a notice stating that it is
governed by this License along with a term that is a further
restriction, you may remove that term.  If a license document contains
a further restriction but permits relicensing or conveying under this
License, you may add to a covered work material governed by the terms
of that license document, provided that the further restriction does
not survive such relicensing or conveying.

  If you add terms to a covered work in accord with this section, you
must place, in the relevant source files, a statement of the
additional terms that apply to those files, or a notice indicating
where to find the applicable terms.

  Additional terms, permissive or non-permissive, may be stated in the
form of a separately written license, or stated as exceptions;
the above requirements apply either way.

  8. Termination.

  You may not propagate or modify a covered work except as expressly
provided under this License.  Any attempt otherwise to propagate or
modify it is void, and will automatically terminate your rights under
this License (including any patent licenses granted under the third
paragraph of section 11).

  However, if you cease all violation of this License, then your
license from a particular copyright holder is reinstated (a)
provisionally, unless and until the copyright holder explicitly and
finally terminates your license, and (b) permanently, if the copyright
holder fails to notify you of the violation by some reasonable means
prior to 60 days after the cessation.

  Moreover, your license from a particular copyright holder is
reinstated permanently if the copyright holder notifies you of the
violation by some reasonable means, this is the first time you have
received notice of violation of this License (for any work) from that
copyright holder, and you cure the violation prior to 30 days after
your receipt of the notice.

  Termination of your rights under this section does not terminate the
licenses of parties who have received copies or rights from you under
this License.  If your rights have been terminated and not permanently
reinstated, you do not qualify to receive new licenses for the same
material under section 10.

  9. Acceptance Not Required for Having Copies.

  You are not required to accept this License in order to receive or
run a copy of the Program.  Ancillary propagation of a covered work
occurring solely as a consequence of using peer-to-peer transmission
to receive a copy likewise does not require acceptance.  However,
nothing other than this License grants you permission to propagate or
modify any covered work.  These actions infringe copyright if you do
not accept this License.  Therefore, by modifying or propagating a
covered work, you indicate your acceptance of this License to do so.

  10. Automatic Licensing of Downstream Recipients.

  Each time you convey a covered work, the recipient automatically
receives a license from the original licensors, to run, modify and
propagate that work, subject to this License.  You are not responsible
for enforcing compliance by third parties with this License.

  An "entity transaction" is a transaction transferring control of an
organization, or substantially all assets of one, or subdividing an
organization, or merging organizations.  If propagation of a covered
work results from an entity transaction, each party to that
transaction who receives a copy of the work also receives whatever
licenses to the work the party's predecessor in interest had or could
give under the previous paragraph, plus a right to possession of the
Corresponding Source of the work from the predecessor in interest, if
the predecessor has it or can get it with reasonable efforts.

  You may not impose any further restrictions on the exercise of the
rights granted or affirmed under this License.  For example, you may
not impose a license fee, royalty, or other charge for exercise of
rights granted under this License, and you may not initiate litigation
(including a cross-claim or counterclaim in a lawsuit) alleging that
any patent claim is infringed by making, using, selling, offering for
sale, or importing the Program or any portion of it.

  11. Patents.

  A "contributor" is a copyright holder who authorizes use under this
License of the Program or a work on which the Program is based.  The
work thus licensed is called the contributor's "contributor version".

  A contributor's "essential patent claims" are all patent claims
owned or controlled by the contributor, whether already acquired or
hereafter acquired, that would be infringed by some manner, permitted
by this License, of making, using, or selling its contributor version,
but do not include claims that would be infringed only as a
consequence of further modification of the contributor version.  For
purposes of this definition, "control" includes the right to grant
patent sublicenses in a manner consistent with the requirements of
this License.

  Each contributor grants you a non-exclusive, worldwide, royalty-free
patent license under the contributor's essential patent claims, to
make, use, sell, offer for sale, import and otherwise run, modify and
propagate the contents of its contributor version.

  In the following three paragraphs, a "patent license" is any express
agreement or commitment, however denominated, not to enforce a patent
(such as an express permission to practice a patent or covenant not to
sue for patent infringement).  To "grant" such a patent license to a
party means to make such an agreement or commitment not to enforce a
patent against the party.

  If you convey a covered work, knowingly relying on a patent license,
and the Corresponding Source of the work is not available for anyone
to copy, free of charge and under the terms of this License, through a
publicly available network server or other readily accessible means,
then you must either (1) cause the Corresponding Source to be so
available, or (2) arrange to deprive yourself of the benefit of the
patent license for this particular work, or (3) arrange, in a manner
consistent with the requirements of this License, to extend the patent
license to downstream recipients.  "Knowingly relying" means you have
actual knowledge that, but for the patent license, your conveying the
covered work in a country, or your recipient's use of the covered work
in a country, would infringe one or more identifiable patents in that
country that you have reason to believe are valid.

  If, pursuant to or in connection with a single transaction or
arrangement, you convey, or propagate by procuring conveyance of, a
covered work, and grant a patent license to some of the parties
receiving the covered work authorizing them to use, propagate, modify
or convey a specific copy of the covered work, then the patent license
you grant is automatically extended to all recipients of the covered
work and works based on it.

  A patent license is "discriminatory" if it does not include within
the scope of its coverage, prohibits the exercise of, or is
conditioned on the non-exercise of one or more of the rights that are
specifically granted under this License.  You may not convey a covered
work if you are a party to an arrangement with a third party that is
in the business of distributing software, under which you make payment
to the third party based on the extent of your activity of conveying
the work, and under which the third party grants, to any of the
parties who would receive the covered work from you, a discriminatory
patent license (a) in connection with copies of the covered work
conveyed by you (or copies made from those copies), or (b) primarily
for and in connection with specific products or compilations that
contain the covered work, unless you entered into that arrangement,
or that patent license was granted, prior to 28 March 2007.

  Nothing in this License shall be construed as excluding or limiting
any implied license or other defenses to infringement that may
otherwise be available to you under applicable patent law.

  12. No Surrender of Others' Freedom.

  If conditions are imposed on you (whether by court order, agreement or
otherwise) that contradict the conditions of this License, they do not
excuse you from the conditions of this License.  If you cannot convey a
covered work so as to satisfy simultaneously your obligations under this
License and any other pertinent obligations, then as a consequence you may
not convey it at all.  For example, if you agree to terms that obligate you
to collect a royalty for further conveying from those to whom you convey
the Program, the only way you could satisfy both those terms and this
License would be to refrain entirely from conveying the Program.

  13. Use with the GNU Affero General Public License.

  Notwithstanding any other provision of this License, you have
permission to link or combine any covered work with a work licensed
under version 3 of the GNU Affero General Public License into a single
combined work, and to convey the resulting work.  The terms of this
License will continue to apply to the part which is the covered work,
but the special requirements of the GNU Affero General Public License,
section 13, concerning interaction through a network will apply to the
combination as such.

  14. Revised Versions of this License.

  The Free Software Foundation may publish revised and/or new versions of
the GNU General Public License from time to time.  Such new versions will
be similar in spirit to the present version, but may differ in detail to
address new problems or concerns.

  Each version is given a distinguishing version number.  If the
Program specifies that a certain numbered version of the GNU General
Public License "or any later version" applies to it, you have the
option of following the terms and conditions either of that numbered
version or of any later version published by the Free Software
Foundation.  If the Program does not specify a version number of the
GNU General Public License, you may choose any version ever published
by the Free Software Foundation.

  If the Program specifies that a proxy can decide which future
versions of the GNU General Public License can be used, that proxy's
public statement of acceptance of a version permanently authorizes you
to choose that version for the Program.

  Later license versions may give you additional or different
permissions.  However, no additional obligations are imposed on any
author or copyright holder as a result of your choosing to follow a
later version.

  15. Disclaimer of Warranty.

  THERE IS NO WARRANTY FOR THE PROGRAM, TO THE EXTENT PERMITTED BY
APPLICABLE LAW.  EXCEPT WHEN OTHERWISE STATED IN WRITING THE COPYRIGHT
HOLDERS AND/OR OTHER PARTIES PROVIDE THE PROGRAM "AS IS" WITHOUT WARRANTY
OF ANY KIND, EITHER EXPRESSED OR IMPLIED, INCLUDING, BUT NOT LIMITED TO,
THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
PURPOSE.  THE ENTIRE RISK AS TO THE QUALITY AND PERFORMANCE OF THE PROGRAM
IS WITH YOU.  SHOULD THE PROGRAM PROVE DEFECTIVE, YOU ASSUME THE COST OF
ALL NECESSARY SERVICING, REPAIR OR CORRECTION.

  16. Limitation of Liability.

  IN NO EVENT UNLESS REQUIRED BY APPLICABLE LAW OR AGREED TO IN WRITING
WILL ANY COPYRIGHT HOLDER, OR ANY OTHER PARTY WHO MODIFIES AND/OR CONVEYS
THE PROGRAM AS PERMITTED ABOVE, BE LIABLE TO YOU FOR DAMAGES, INCLUDING ANY
GENERAL, SPECIAL, INCIDENTAL OR CONSEQUENTIAL DAMAGES ARISING OUT OF THE
USE OR INABILITY TO USE THE PROGRAM (INCLUDING BUT NOT LIMITED TO LOSS OF
DATA OR DATA BEING RENDERED INACCURATE OR LOSSES SUSTAINED BY YOU OR THIRD
PARTIES OR A FAILURE OF THE PROGRAM TO OPERATE WITH ANY OTHER PROGRAMS),
EVEN IF SUCH HOLDER OR OTHER PARTY HAS BEEN ADVISED OF THE POSSIBILITY OF
SUCH DAMAGES.

  17. Interpretation of Sections 15 and 16.

  If the disclaimer of warranty and limitation of liability provided
above cannot be given local legal effect according to their terms,
reviewing courts shall apply local law that most closely approximates
an absolute waiver of all civil liability in connection with the
Program, unless a warranty or assumption of liability accompanies a
copy of the Program in return for a fee.

                     END OF TERMS AND CONDITIONS

            How to Apply These Terms to Your New Programs

  If you develop a new program, and you want it to be of the greatest
possible use to the public, the best way to achieve this is to make it
free software which everyone can redistribute and change under these terms.

  To do so, attach the following notices to the program.  It is safest
to attach them to the start of each source file to most effectively
state the exclusion of warranty; and each file should have at least
the "copyright" line and a pointer to where the full notice is found.

    <one line to give the program's name and a brief idea of what it does.>
    Copyright (C) <year>  <name of author>

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <https://www.gnu.org/licenses/>.

Also add information on how to contact you by electronic and paper mail.

  If the program does terminal interaction, make it output a short
notice like this when it starts in an interactive mode:

    <program>  Copyright (C) <year>  <name of author>
    This program comes with ABSOLUTELY NO WARRANTY; for details type `show w'.
    This is free software, and you are welcome to redistribute it
    under certain conditions; type `show c' for details.

The hypothetical commands `show w' and `show c' should show the appropriate
parts of the General Public License.  Of course, your program's commands
might be different; for a GUI interface, you would use an "about box".

  You should also get your employer (if you work as a programmer) or school,
if any, to sign a "copyright disclaimer" for the program, if necessary.
For more information on this, and how to apply and follow the GNU GPL, see
<https://www.gnu.org/licenses/>.

  The GNU General Public License does not permit incorporating your program
into proprietary programs.  If your program is a subroutine library, you
may consider it more useful to permit linking proprietary applications with
the library.  If this is what you want to do, use the GNU Lesser General
Public License instead of this License.  But first, please read
<https://www.gnu.org/licenses/why-not-lgpl.html>.
CG_END_5
    cat > "$work/NOTICE.md" <<'CG_END_6'
# Licensing and provenance

Copyright © 2026 Federico Calicchia. The original installer, helper tools,
tests and documentation are available under the [MIT License](LICENSE).

The patch in `patches/` modifies [System76's COSMIC compositor](https://github.com/pop-os/cosmic-comp/tree/0681eaf68324d2afd8cac175d1e10a22b7d34cdf).
Upstream authors retain their rights. The patch and the Arch recipe in
`packaging/arch/` use [GPL-3.0-only](LICENSES/GPL-3.0-only.txt). The resulting
modified compositor is distributed under GPL-3.0-only. The standalone shell
archive contains both sets of files and preserves their respective terms.
The GPL text in the extracted archive is named `GPL-3.0-only.txt`.

Federico Calicchia modified the compositor on 16 December 2026 to implement
interactive three-finger gestures, overview and app-library transitions,
adaptive workspace switching, dock rendering and motion tests. Apply the
patch to commit `0681eaf68324d2afd8cac175d1e10a22b7d34cdf` of `pop-os/cosmic-comp`.

COSMIC Gestures is an independent project. The names, desktop artwork and
application icons shown in screenshots belong to their respective owners.
CG_END_6
}
verify_sources() {
    (
        cd -- "$work"
        printf '%s  %s\n' '9326a8ffaf76e4d21fae3b7e2482b87394b2774ee834f3e1345fa6ae8e12f437' "$patch" \
            'ea2109f957b9dec768f91908b92e598347b640c184071408de3efc6a81c3b2c1' PKGBUILD '7d13460b95bf683a049d2bc857e299f6c44c3b1cf157a062ab8a22ead2f6d9ca' settings.py | sha256sum -c -
    )
}

file_sha() { sha256sum < "$1" | awk '{print $1}'; }
binary_sha() {
    bsdtar -xOf "$1" usr/bin/cosmic-comp | sha256sum | awk '{print $1}'
}
valid_archive() {
    local f=$1 expected=$2 metadata cpu
    [[ -f $f ]] || return 1
    metadata=$(pacman -Qp "$f" 2>/dev/null) || return 1
    [[ $metadata == "cosmic-comp $expected" ]] || return 1
    cpu=$(LC_ALL=C pacman -Qip "$f" | awk -F ': *' '/^Architecture[[:space:]]*:/ {print $2}') || return 1
    [[ $cpu == x86_64 ]] || return 1
    bsdtar -tf "$f" | grep -Fx 'usr/bin/cosmic-comp' >/dev/null
}
matches_installed() {
    local sha
    valid_archive "$1" "$current" || return 1
    sha=$(binary_sha "$1") || return 1
    [[ $sha == "$(file_sha "$binary")" ]]
}
find_original() {
    local cache archive
    if [[ -n $provided ]]; then
        matches_installed "$provided" || fail 'Supplied package differs from the installed compositor.'
        original=$provided
        return
    fi
    while IFS= read -r cache; do
        [[ -d $cache ]] || continue
        for archive in "$cache"/cosmic-comp-"$current"-x86_64.pkg.tar*; do
            [[ $archive != *.sig ]] || continue
            if matches_installed "$archive"; then original=$archive; return; fi
        done
    done < <(pacman-conf CacheDir)
    fail "No exact backup in Pacman's cache. Supply --rollback-package FILE from a trusted source."
}
save_original() {
    local dest=$work/rollback
    mkdir -m700 -- "$dest"
    cp -- "$original" "$dest/original.pkg.tar"
    if [[ -f $original.sig ]]; then cp -- "$original.sig" "$dest/original.pkg.tar.sig"; fi
    matches_installed "$dest/original.pkg.tar" || fail 'Backup verification failed.'
    file_sha "$dest/original.pkg.tar" > "$dest/original.sha256"
    printf '%s\n' "$current" > "$dest/original.version"
    printf '%s\n' "$target" > "$dest/target.version"
    printf 'Emergency recovery from a TTY: sudo pacman -U %q\n' "$dest/original.pkg.tar"
}
restore() {
    local dest=$work/rollback pkg old new expected
    pkg=$dest/original.pkg.tar
    [[ -f $dest/target.binary && -f $pkg ]] || fail 'Missing installation record or backup.'
    old=$(<"$dest/original.version")
    new=$(<"$dest/target.version")
    expected=$(<"$dest/target.binary")
    [[ ${new#*:} == 1.12.0-1.9 && ${old#*:} == 1.12.0-* ]] || fail 'Unexpected rollback versions.'
    [[ $(file_sha "$pkg") == "$(<"$dest/original.sha256")" ]] || fail 'Backup checksum mismatch.'
    valid_archive "$pkg" "$old" || fail 'Unexpected backup metadata.'
    if [[ $(pacman -Q cosmic-comp) == "cosmic-comp $new" && $(file_sha "$binary") == "$expected" ]]; then
        sudo pacman -U "$pkg"
    fi
    [[ $(pacman -Q cosmic-comp) == "cosmic-comp $old" && $(file_sha "$binary") == "$(binary_sha "$pkg")" ]] ||
        fail 'Compositor changed or restore cancelled. No settings restored.'
    if [[ -e $dest/settings.json ]]; then
        need python3
        [[ $(file_sha "$work/settings.py") == '7d13460b95bf683a049d2bc857e299f6c44c3b1cf157a062ab8a22ead2f6d9ca' ]] || fail 'Settings helper checksum mismatch.'
        python3 "$work/settings.py" restore "$dest"
    fi
    echo 'Original compositor restored. Save your work and log out, then log back in.'
}

main() {
    local action='' work='' provided='' jobs=2 horizontal=0 dock=0 original='' opt
    local patch=overview-gestures-v8.patch base binary=/usr/bin/cosmic-comp
    local distro family arch current epoch target
    local -a files
    while (($#)); do
        opt=$1; shift
        case $opt in
            -h|--help) usage; return ;;
            --detect|--check|--prepare-only|--install|--build|--rollback)
                [[ -z $action ]] || fail 'Choose one action.'
                action=$opt
                if [[ $action == --rollback ]]; then
                    [[ -z $work && -n ${1:-} ]] || fail 'Use --rollback DIR alone.'
                    work=$1; shift
                fi ;;
            --jobs|--workdir|--rollback-package)
                [[ -n ${1:-} ]] || fail "$opt requires a value."
                case $opt in
                    --jobs) jobs=$1 ;;
                    --workdir) [[ -z $work ]] || fail 'Specify only one directory.'; work=$1 ;;
                    --rollback-package) provided=$1 ;;
                esac
                shift ;;
            --horizontal) horizontal=1 ;;
            --dock) dock=1 ;;
            *) fail "Unknown option $opt (see --help)." ;;
        esac
    done
    action=${action:---build}
    [[ $jobs =~ ^[1-9][0-9]?$ ]] && ((jobs <= 32)) || fail 'Use --jobs 1 to 32.'
    [[ $action == --install || ( $dock == 0 && $horizontal == 0 && -z $provided ) ]] || fail 'This option requires --install.'
    detect
    if [[ $action == --detect ]]; then return 0; fi
    platform
    if [[ $action == --rollback ]]; then
        need sudo
        work=$(realpath -e -- "$work")
        restore
        return
    fi
    versions
    need makepkg pacman-conf busctl
    if [[ $action != --prepare-only ]]; then
        pacman -Q base-devel >/dev/null || fail 'Install base-devel first.'
    fi
    if [[ $action == --check ]]; then
        echo 'Platform checks passed. Installation also requires an exact rollback archive.'
        return 0
    fi
    if [[ $action == --install ]]; then
        need sudo
        if ((dock || horizontal)); then need python3; fi
        if [[ -n $provided ]]; then provided=$(realpath -e -- "$provided"); fi
        find_original
    fi
    base=$(cd -- "$(dirname -- "$0")" && pwd -P)
    if [[ -z $work ]]; then
        local parent=${XDG_DATA_HOME:-"$HOME/.local/share"}/cosmic-gestures
        mkdir -p -- "$parent"
        work=$(mktemp -d "$parent/v8.XXXXXXXX")
    else
        mkdir -m700 -- "$work" || fail 'Choose a new working directory.'
    fi
    work=$(realpath -e -- "$work")
    printf 'Working directory: %s\n' "$work"
    copy_sources
    verify_sources
    cd -- "$work"
    printf '\nepoch=%s\n' "$epoch" >> PKGBUILD
    makepkg --printsrcinfo > .SRCINFO
    if [[ $action == --prepare-only ]]; then return 0; fi
    if [[ $action == --install ]]; then save_original; fi
    export COSMIC_BUILD_JOBS=$jobs
    export PKGDEST=$work
    echo 'Building with makepkg. Pacman may ask to install build dependencies.'
    makepkg -s --log
    mapfile -t files < <(makepkg --packagelist)
    (("${#files[@]}" == 1)) || fail 'Expected one package.'
    local pkg=${files[0]}
    valid_archive "$pkg" "$target" || fail 'Unexpected build output.'
    pacman -U --print --print-format '%n %v' "$pkg"
    sha256sum "$pkg"
    if [[ $action == --build ]]; then echo 'Build complete. Compositor unchanged.'; return 0; fi
    [[ $(pacman -Q cosmic-comp) == "cosmic-comp $current" ]] && matches_installed rollback/original.pkg.tar ||
        fail 'Installed compositor changed during build.'
    [[ $(file_sha rollback/original.pkg.tar) == "$(<rollback/original.sha256)" ]] || fail 'Backup changed.'
    binary_sha "$pkg" > rollback/target.binary
    printf 'Recovery command: bash %q --rollback %q\n' "$base/${0##*/}" "$work"
    sudo pacman -U "$pkg"
    [[ $(pacman -Q cosmic-comp) == "cosmic-comp $target" && $(file_sha "$binary") == "$(<rollback/target.binary)" ]] ||
        fail 'Installation cancelled or installed binary differs.'
    if ((horizontal || dock)); then
        [[ $(file_sha settings.py) == '7d13460b95bf683a049d2bc857e299f6c44c3b1cf157a062ab8a22ead2f6d9ca' ]] || fail 'Settings helper checksum mismatch.'
        python3 settings.py apply "$work/rollback" "$horizontal" "$dock"
    fi
    echo 'Keep the working directory for rollback. Save your work, log out and log back in.'
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
