// SPDX-License-Identifier: GPL-3.0-only
//! COSMIC 1.12 places live window captures in individual Wayland subsurfaces.
//! The client creates a second wl_buffer around the very same DMA-BUF, so
//! comparing the Wayland object ids would not identify the window.
use super::{
    AsGlowRenderer, CosmicElement, SurfaceRenderElement,
    wayland::{clipped_surface::ClippedSurfaceRenderElement, overview_chrome::OverviewChrome},
};
use crate::input::gestures::overview_motion::page_offset;
use crate::{
    input::gestures::overview_motion::interpolate,
    shell::{
        CosmicMappedRenderElement, CosmicSurface, Workspace, WorkspaceRenderElement, WorkspaceSet,
    },
    utils::prelude::*,
};
use smithay::{
    backend::renderer::element::{
        Element, Id, NamespacedElement, RenderElement,
        utils::{CropRenderElement, Relocate, RelocateRenderElement, RescaleRenderElement},
    },
    desktop::space::SpaceElement,
    reexports::wayland_server::protocol::wl_buffer::WlBuffer,
    utils::{Logical, Physical, Point, Rectangle, Scale, Size},
    wayland::dmabuf::get_dmabuf,
};
use std::sync::Mutex;

type Rect = Rectangle<i32, Physical>;
type Key = (u64, u64, u32);
#[derive(Default)]
struct CaptureKeys(Mutex<[Option<Key>; 4]>);

fn key(buffer: &WlBuffer) -> Option<Key> {
    let dmabuf = get_dmabuf(buffer).ok()?;
    let stat = rustix::fs::fstat(dmabuf.handles().next()?).ok()?;
    let offset = dmabuf.offsets().next()?;
    Some((stat.st_dev as u64, stat.st_ino as u64, offset))
}

pub(crate) fn note_capture(window: &CosmicSurface, buffer: &WlBuffer) {
    let Some(k) = key(buffer) else {
        return;
    };
    let recent = window
        .0
        .user_data()
        .get_or_insert_threadsafe(CaptureKeys::default);
    if let Ok(mut keys) = recent.0.lock() {
        if keys[0] != Some(k) {
            keys.rotate_right(1);
            keys[0] = Some(k);
        }
    }
}

struct Source {
    window: CosmicSurface,
    size: Size<i32, Logical>,
    rect: Rect,
    keys: [Option<Key>; 4],
}

fn source(window: CosmicSurface, rect: Rectangle<i32, Logical>, scale: f64) -> Source {
    let keys = window
        .0
        .user_data()
        .get::<CaptureKeys>()
        .and_then(|k| k.0.lock().ok().map(|keys| *keys))
        .unwrap_or_default();
    Source {
        size: window.geometry().size,
        window,
        rect: rect.to_physical_precise_round(scale),
        keys,
    }
}

fn sources(workspace: &Workspace, set: &WorkspaceSet, scale: f64) -> Vec<Source> {
    let mut result = Vec::new();
    for fs in workspace.get_fullscreen_surfaces() {
        result.push(source(
            fs.surface.clone(),
            workspace.fullscreen_geometry_for(fs).as_logical(),
            scale,
        ));
    }
    for elem in workspace.mapped().chain(set.sticky_layer.mapped()) {
        let Some(geo) = workspace
            .element_geometry(elem)
            .or_else(|| set.sticky_layer.element_geometry(elem))
        else {
            continue;
        };
        let win = elem.active_window();
        if win.is_minimized() {
            continue;
        }
        let mut rect = elem.active_window_geometry();
        rect.loc += geo.loc.as_logical();
        if !rect.is_empty() {
            result.push(source(win, rect, scale));
        }
    }
    result
}

fn coordinates(r: Rect) -> [i32; 4] {
    [r.loc.x, r.loc.y, r.size.w, r.size.h]
}

/// Rescale first, crop in the original coordinate space, then translate. This
/// preserves the fractional-scale viewport even when a window is partly offscreen.
pub(super) fn place<R>(
    element: WorkspaceRenderElement<R>,
    rect: Rect,
    viewport: Rect,
    scale: f64,
) -> Option<CosmicElement<R>>
where
    R: AsGlowRenderer,
    R::TextureId: Send + Clone + 'static,
    CosmicMappedRenderElement<R>: RenderElement<R>,
    WorkspaceRenderElement<R>: RenderElement<R>,
{
    let original = element.geometry(scale.into());
    if original.is_empty() || rect.is_empty() {
        return None;
    }
    let offset = rect.loc - original.loc;
    let factor = Scale {
        x: rect.size.w as f64 / original.size.w as f64,
        y: rect.size.h as f64 / original.size.h as f64,
    };
    let scaled = RescaleRenderElement::from_element(element, original.loc, factor);
    let clip = Rectangle::new(viewport.loc - offset, viewport.size);
    let cropped = CropRenderElement::from_element(scaled, scale, clip)?;
    Some(CosmicElement::Workspace(
        RelocateRenderElement::from_element(cropped, offset, Relocate::Relative),
    ))
}

/// Retain geometry only. The client owns its buffers and may release them as
/// soon as a workspace loses focus. Never keep a screenshot for a later swipe.
#[derive(Default)]
struct LastSlot(
    Mutex<
        Option<(
            crate::wayland::protocols::workspace::WorkspaceHandle,
            Size<i32, Physical>,
            usize,
            Rect,
        )>,
    >,
);

impl Source {
    fn slot(&self) -> &LastSlot {
        self.window
            .0
            .user_data()
            .get_or_insert_threadsafe(LastSlot::default)
    }
}

/// For a workspace that hasn't been displayed yet the client has not sent any
/// slots. Fit live surfaces into the available body until its first layout.
fn fit_slot(area: Rect, idx: usize, n: usize, source: Size<i32, Logical>, scale: f64) -> Rect {
    let rows = if n > 2 { 2 } else { 1 };
    let per_row = n.div_ceil(rows);
    let row = idx / per_row;
    let cols = (n - row * per_row).min(per_row);
    let w = area.size.w / cols as i32;
    let h = area.size.h / rows as i32;
    let pad = (16. * scale).round() as i32;
    let header = (36. * scale).round() as i32;
    let k = ((w - 2 * pad).max(1) as f64 / source.w.max(1) as f64)
        .min((h - 2 * pad - header).max(1) as f64 / source.h.max(1) as f64);
    let size = source.to_physical_precise_round(k);
    let offset = Point::new(
        w * (idx % per_row) as i32 + (w - size.w) / 2,
        h * row as i32 + (h + header - size.h) / 2,
    );
    Rect::new(area.loc + offset, size)
}

fn slide_windows<R>(
    renderer: &mut R,
    namespace: usize,
    set: &WorkspaceSet,
    size: Size<i32, Physical>,
    body: Rect,
    radius: i32,
    scale: f64,
    slide: crate::shell::OverviewSlide,
    q: f32,
    native_side: Option<usize>,
    elements: &mut Vec<CosmicElement<R>>,
) -> Vec<Rect>
where
    R: AsGlowRenderer,
    R::TextureId: Send + Clone + 'static,
    CosmicMappedRenderElement<R>: RenderElement<R>,
    WorkspaceRenderElement<R>: RenderElement<R>,
{
    use crate::input::gestures::overview_motion::{slide_offsets, smooth};
    let mut glass = Vec::new();
    if body.is_empty() {
        return glass;
    }

    let offsets = slide_offsets(size.w, slide.forward, q);
    let mut area = body;
    area.size.h = (area.size.h - (76. * scale).round() as i32).max(1);
    for (side, handle) in [slide.from, slide.to].into_iter().enumerate() {
        if slide.pages.at(side == 1) || native_side == Some(side) {
            continue;
        }
        let Some(space) = set.workspaces.iter().find(|w| w.handle == handle) else {
            continue;
        };
        let windows = sources(space, set, scale);
        let ns = namespace ^ ((side + 1) << (usize::BITS - 2));
        for (i, src) in windows.iter().enumerate() {
            if src.size.w <= 0 || src.size.h <= 0 {
                continue;
            }
            let fallback = fit_slot(area, i, windows.len(), src.size, scale);
            let mut slot = src
                .slot()
                .0
                .lock()
                .ok()
                .and_then(|s| *s)
                .filter(|(id, output, count, _)| {
                    *id == handle && *output == size && *count == windows.len()
                })
                .map_or(fallback, |(_, _, _, r)| r);
            // The first native layout can reach us after a drag has started.
            // If that happens ease out the remaining difference during release.
            if side == 1
                && slide.motion.flight.is_some()
                && slot != fallback
                && q > slide.motion.position
            {
                let t = (q - slide.motion.position) / (1. - slide.motion.position).max(0.001);
                if let Some(first) = src.window.0.user_data().get::<FirstSlot>() {
                    if let Some((id, old)) = first.0.lock().ok().and_then(|s| *s)
                        && id == slide.motion.id
                    {
                        let [x, y, w, h] =
                            interpolate(coordinates(old), coordinates(slot), smooth(t));
                        slot = Rect::new((x, y).into(), (w, h).into());
                    }
                }
            } else if side == 1 && slide.motion.flight.is_none() {
                let first = src
                    .window
                    .0
                    .user_data()
                    .get_or_insert_threadsafe(FirstSlot::default);
                if let Ok(mut s) = first.0.lock() {
                    *s = Some((slide.motion.id, slot));
                }
            }
            slot.loc.x += offsets[side];
            let Some(clip) = slot.intersection(body) else {
                continue;
            };
            let sx = slot.size.w as f64 / src.size.w as f64;
            let sy = slot.size.h as f64 / src.size.h as f64;
            let r = ((radius as f64 * scale) / sx.max(sy).max(0.01))
                .round()
                .clamp(1., 255.) as u8;
            let geo = src.window.geometry();
            let mut tree = Vec::new();
            src.window.push_render_elements(
                renderer,
                (-geo.loc.x, -geo.loc.y).into(),
                Scale::from(1.),
                1.,
                Some(false),
                None,
                true,
                [r; 4],
                0,
                &mut |e| tree.push(e),
                None,
            );
            if !tree.is_empty() {
                glass.push(slot);
            }
            for elem in tree {
                let raw = elem.geometry(1.0.into());
                let x = (raw.loc.x as f64 * sx).round() as i32;
                let y = (raw.loc.y as f64 * sy).round() as i32;
                let w = ((raw.loc.x + raw.size.w) as f64 * sx).round() as i32 - x;
                let h = ((raw.loc.y + raw.size.h) as f64 * sy).round() as i32 - y;
                let target = Rect::new(slot.loc + Point::new(x, y), (w, h).into());
                let element: WorkspaceRenderElement<R> = NamespacedElement::new(elem, ns).into();
                elements.extend(place(element, target, clip, scale));
            }
        }
    }
    glass
}

#[derive(Default)]
struct FirstSlot(Mutex<Option<(std::time::Instant, Rect)>>);

/// A preview already has its exact destination and full resolution backing.
/// Move that image rather than blending it with a second image of the desktop.
pub(super) fn render<R>(
    renderer: &mut R,
    mut tree: Vec<SurfaceRenderElement<R>>,
    root_surface: &smithay::reexports::wayland_server::protocol::wl_surface::WlSurface,
    namespace: usize,
    workspace: &Workspace,
    set: &WorkspaceSet,
    size: Size<i32, Physical>,
    top: i32,
    radius: i32,
    scale: f64,
    p: f32,
    grid: Option<f32>,
    lateral: Option<(crate::shell::OverviewSlide, f32)>,
    copy: usize,
    is_grid: bool,
    horizontal: bool,
    elements: &mut Vec<CosmicElement<R>>,
) -> bool
where
    R: AsGlowRenderer,
    R::TextureId: Send + Clone + 'static,
    CosmicMappedRenderElement<R>: RenderElement<R>,
    WorkspaceRenderElement<R>: RenderElement<R>,
{
    let root = Id::from_wayland_resource(root_surface);
    let mut origins = vec![None; tree.len()];
    let mut verified = false;
    let mut morph = false;
    let q = lateral.map_or(0., |(_, q)| q);
    let mut slide = lateral.map(|(s, _)| s);
    let page_x = slide.map_or(0, |s| {
        let dx = crate::input::gestures::overview_motion::slide_offsets(size.w, s.forward, q);
        if is_grid {
            if s.pages.mixed() {
                dx[usize::from(s.pages.to_apps)]
            } else {
                dx[copy]
            }
        } else if s.pages.mixed() {
            dx[usize::from(s.pages.from_apps)]
        } else {
            0
        }
    });
    if is_grid {
        slide = None;
    }
    if !is_grid && p > 0. {
        let sources = sources(workspace, set, scale);
        let mut used = vec![false; sources.len()];
        for (index, elem) in tree.iter().enumerate() {
            let SurfaceRenderElement::Wayland(surface) = elem else {
                continue;
            };
            if surface.id() == &root {
                continue;
            }
            let dst = surface.geometry(scale.into());
            if dst.is_empty() {
                continue;
            }
            let id = key(surface.buffer());
            // Workspace thumbnails share the tree with window previews. Only
            // allow an unambiguous size fallback outside the workspace strip.
            let outside_strip = if horizontal {
                dst.loc.y + dst.size.h / 2 > size.h / 5
            } else {
                dst.loc.x + dst.size.w / 2 > size.w / 5
            };
            let matching = sources
                .iter()
                .enumerate()
                .filter(|(_, src)| src.size == surface.buffer_size());
            let exact = matching
                .clone()
                .find(|(_, src)| id.is_some() && src.keys.contains(&id));
            let candidate = exact.or_else(|| {
                // An incoming layout may still refer to the outgoing desktop.
                // Two maximized windows often have exactly the same dimensions.
                if !outside_strip || slide.is_some() {
                    return None;
                }
                let mut same_size = matching;
                let one = same_size.next()?;
                same_size.next().is_none().then_some(one)
            });
            if let Some((j, src)) = candidate
                && !used[j]
            {
                if let Ok(mut cached) = src.slot().0.lock() {
                    *cached = Some((workspace.handle, size, sources.len(), dst));
                }
                origins[index] = Some(src.rect);
                used[j] = true;
            }
        }
        // Never show a partial desktop while a capture is being negotiated.
        let complete = !sources.is_empty() && used.iter().all(|v| *v);
        morph = p < 1. && complete;
        verified = complete;
    }
    let mut viewport = Rect::new((0, top).into(), (size.w, size.h - top).into());
    let mut shift = Point::<i32, Physical>::default();
    let page_y = grid.map_or(0, |q| page_offset(size.h, top, q, is_grid));
    if is_grid {
        viewport.loc.y += page_y;
        viewport.size.h -= page_y;
    } else {
        viewport.size.h += page_y;
    }
    if morph {
        let gap = (1. - crate::input::gestures::overview_motion::smooth(p)) as f64;
        if horizontal {
            shift.y = -(size.h as f64 * gap * 0.25).round() as i32;
        } else {
            shift.x = -(size.w as f64 * gap * 0.25).round() as i32;
        }
    } else if !is_grid && p < 1. {
        shift.y = page_offset(size.h, top, p, true);
    }
    if viewport.is_empty() {
        return morph;
    }
    let mut previews = Vec::new();
    let mut chrome = Vec::new();
    let mut frames = vec![None; tree.len()];
    let mut children = vec![false; tree.len()];
    let mut window_preview = vec![false; tree.len()];
    let mut strip = viewport;
    if horizontal {
        strip.size.h = viewport.size.h / 5;
    } else {
        strip.size.w = viewport.size.w / 5;
    }
    if !is_grid {
        for (i, elem) in tree.iter().enumerate() {
            let SurfaceRenderElement::Wayland(surface) = elem else {
                continue;
            };
            if surface.id() == &root {
                continue;
            }
            let dst = surface.geometry(scale.into());
            if dst.is_empty() {
                continue;
            }
            children[i] = true;
            // Keep selection of the current desktop in the strip. Only
            // remove the separate activation ring around a window capture.
            let outside = if horizontal {
                dst.loc.y + dst.size.h / 2 > top + (size.h - top) / 5
            } else {
                dst.loc.x + dst.size.w / 2 > size.w / 5
            };
            if !outside && origins[i].is_none() {
                // Include the workspace caption below the thumbnail.
                let pad = (36. * scale).round() as i32;
                if horizontal {
                    strip.size.h = strip
                        .size
                        .h
                        .max(dst.loc.y + dst.size.h - top + pad)
                        .min(viewport.size.h);
                } else {
                    strip.size.w = strip.size.w.max(dst.loc.x + dst.size.w + pad).min(size.w);
                }
                continue;
            }
            window_preview[i] = true;
            let mut target = dst;
            if morph && let Some(src) = origins[i] {
                let [x, y, w, h] = interpolate(coordinates(src), coordinates(dst), p);
                target = Rect::new((x, y).into(), (w, h).into());
                frames[i] = Some(target);
            } else if morph {
                target.loc += shift;
            }
            previews.push((dst, target));
        }
    }
    if !is_grid
        && p < 1.
        && grid.is_none()
        && set.dock_hidden > 0
        && let Ok(mut free) = set.dock_clearance.lock()
    {
        // Panel is drawn before previews. Remember the clearance from the
        // latest actual layout, in logical pixels, for the next redraw.
        *free = if morph {
            previews
                .iter()
                .map(|(_, r)| ((size.h - r.loc.y - r.size.h).max(0) as f64 / scale).floor() as i32)
                .min()
        } else {
            None
        };
    }

    // Before activation the visible page belongs to the source even with
    // SHM or identically sized captures. When the destination is empty,
    // its window list can only be empty: any surviving slots are outgoing.
    if let Some(s) = slide
        && s.pages.mixed()
        && !previews.is_empty()
        && (!s.pages.from_apps
            || (workspace.handle == s.to
                && (verified
                    || set
                        .workspaces
                        .iter()
                        .find(|w| w.handle == s.from)
                        .is_none_or(|w| w.is_empty()))))
    {
        slide = None;
    }
    let native_side = slide.and_then(|s| {
        if s.pages.mixed() || previews.is_empty() {
            return None;
        }
        if workspace.handle == s.from {
            Some(0)
        } else if workspace.handle == s.to && verified {
            Some(1)
        } else {
            None
        }
    });
    let native_dx = slide.zip(native_side).map(|(s, side)| {
        crate::input::gestures::overview_motion::slide_offsets(size.w, s.forward, q)[side]
    });
    let mut body = viewport;
    if horizontal {
        body.loc.y += strip.size.h;
        body.size.h -= strip.size.h;
    } else {
        body.loc.x += strip.size.w;
        body.size.w -= strip.size.w;
    }
    let glass = slide.map(|s| {
        let mut glass = slide_windows(
            renderer,
            namespace,
            set,
            size,
            body,
            radius,
            scale,
            s,
            q,
            native_side,
            elements,
        );
        if let Some(dx) = native_dx {
            glass.extend(previews.iter().map(|(r, _)| {
                let mut area = *r;
                area.loc.x += dx;
                area
            }));
        }
        glass
    });
    for (i, elem) in tree.drain(..).enumerate() {
        let native_window = window_preview[i] && native_dx.is_some();
        if slide.is_some() && window_preview[i] && !native_window {
            continue;
        }
        let local_glass = glass.is_some() && matches!(&elem, SurfaceRenderElement::Blur(_));
        let clip = if native_window {
            body
        } else if slide.is_some() && !local_glass {
            let mut shifted_strip = strip;
            shifted_strip.loc.x += page_x;
            let Some(clip) = shifted_strip.intersection(viewport) else {
                continue;
            };
            clip
        } else {
            viewport
        };
        let dst = elem.geometry(scale.into());
        if dst.is_empty() {
            continue;
        }
        let mut rect = dst;
        if native_window {
            rect.loc.x += native_dx.unwrap_or(0);
        }
        rect.loc += shift;
        if let Some(target) = frames[i] {
            rect = target;
        }
        if rect.is_empty() {
            continue;
        }
        let elem = match elem {
            SurfaceRenderElement::Wayland(surface) if children[i] => {
                let zoom = (rect.size.w as f64 / dst.size.w as f64)
                    .max(rect.size.h as f64 / dst.size.h as f64);
                let geo = dst.to_f64().to_logical(scale);
                let limit = geo.size.w.min(geo.size.h) * 0.5;
                let r = (radius as f64 / zoom).min(limit).round().max(1.) as u8;
                ClippedSurfaceRenderElement::new(renderer, surface, scale.into(), geo, [r; 4])
                    .into()
            }
            SurfaceRenderElement::Wayland(surface)
                if !is_grid && surface.id() == &root && !previews.is_empty() =>
            {
                // Crop the same root texture into a stationary strip and a
                // moving title area. No screenshot, extra blur pass or second
                // window image is needed.
                if let Some(dx) = native_dx
                    && !body.is_empty()
                {
                    use smithay::backend::renderer::element::surface::WaylandSurfaceRenderElement;
                    let labels =
                        smithay::wayland::compositor::with_states(root_surface, |states| {
                            WaylandSurfaceRenderElement::from_surface(
                                renderer,
                                root_surface,
                                states,
                                dst.loc.to_f64(),
                                surface.alpha(),
                                surface.kind(),
                            )
                            .ok()
                            .flatten()
                        });
                    if let Some(labels) = labels {
                        let labels: SurfaceRenderElement<R> = OverviewChrome::new(
                            labels,
                            previews.iter().map(|(slot, _)| *slot),
                            scale,
                            1.,
                        )
                        .into();
                        let layer: WorkspaceRenderElement<R> = NamespacedElement::new(
                            labels,
                            namespace ^ (1usize << (usize::BITS - 4)),
                        )
                        .into();
                        let mut target = dst;
                        target.loc.x += dx;
                        chrome.extend(place(layer, target, body, scale));
                    }
                }
                // Only the native labels and controls settle in. Never fade
                // the window textures or cross-fade a copy of the desktop.
                let t = if morph {
                    ((p - 0.65) / 0.35).clamp(0., 1.)
                } else {
                    1.
                };
                OverviewChrome::new(
                    surface,
                    previews.iter().map(|(slot, _)| *slot),
                    scale,
                    t * t * (3. - 2. * t),
                )
                .into()
            }
            SurfaceRenderElement::Blur(mut blur) if glass.is_some() => {
                blur.slide_previews(
                    scale,
                    strip,
                    glass.as_deref().unwrap_or_default(),
                    radius,
                    page_x,
                );
                SurfaceRenderElement::Blur(blur)
            }
            SurfaceRenderElement::Blur(mut blur) if !is_grid && !previews.is_empty() => {
                if morph {
                    rect = dst;
                }
                blur.track_previews(
                    scale,
                    if morph { shift } else { Point::default() },
                    &previews,
                    radius,
                    morph,
                );
                SurfaceRenderElement::Blur(blur)
            }
            other => other,
        };
        let element: WorkspaceRenderElement<R> = NamespacedElement::new(elem, namespace).into();
        // Apply the shared page offset last, including the previous
        // motion's remaining frames and the native blur mask.
        rect.loc.y += page_y;
        if !local_glass {
            rect.loc.x += page_x;
        }
        if let Some(placed) = place(element, rect, clip, scale) {
            if window_preview[i] {
                elements.push(placed);
            } else {
                chrome.push(placed);
            }
        }
    }
    elements.extend(chrome);
    morph
}
