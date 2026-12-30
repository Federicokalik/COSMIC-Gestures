// SPDX-License-Identifier: GPL-3.0-only
//! The workspaces client paints the active-window frame into the main buffer,
//! behind the independent window captures. Keep titles, close buttons and
//! workspace selection. Remove the empty slot and its halo, never window focus.
use super::super::AsGlowRenderer;
use smithay::{
    backend::renderer::{
        Frame, ImportAll, Renderer,
        element::{
            Element, Id, Kind, RenderElement,
            surface::{WaylandSurfaceRenderElement, WaylandSurfaceTexture},
        },
        utils::{CommitCounter, DamageSet},
    },
    utils::{Buffer, Physical, Rectangle, Scale, Transform, user_data::UserDataMap},
};
type Rect = Rectangle<i32, Physical>;

pub struct OverviewChrome<R: Renderer> {
    inner: WaylandSurfaceRenderElement<R>,
    holes: Vec<Rectangle<f64, Buffer>>,
    opacity: f32,
}

impl<R: Renderer + ImportAll> OverviewChrome<R> {
    pub fn new(
        inner: WaylandSurfaceRenderElement<R>,
        slots: impl Iterator<Item = Rect>,
        scale: f64,
        opacity: f32,
    ) -> Self {
        let bounds = inner.geometry(scale.into());
        let src = inner.src();
        let pad = (5.0 * scale).ceil();
        let mut holes = Vec::new();
        if inner.transform() == Transform::Normal && !bounds.is_empty() {
            let sx = src.size.w / bounds.size.w as f64;
            let sy = src.size.h / bounds.size.h as f64;
            for r in slots {
                let x = (r.loc.x - bounds.loc.x) as f64 - pad;
                let y = (r.loc.y - bounds.loc.y) as f64 - pad;
                holes.push(Rectangle::new(
                    (src.loc.x + x * sx, src.loc.y + y * sy).into(),
                    (
                        (r.size.w as f64 + 2. * pad) * sx,
                        (r.size.h as f64 + 2. * pad) * sy,
                    )
                        .into(),
                ));
            }
        }
        Self {
            inner,
            holes,
            opacity,
        }
    }
}
impl<R: Renderer + ImportAll> Element for OverviewChrome<R> {
    fn id(&self) -> &Id {
        self.inner.id()
    }
    fn current_commit(&self) -> CommitCounter {
        self.inner.current_commit()
    }
    fn geometry(&self, scale: Scale<f64>) -> Rect {
        self.inner.geometry(scale)
    }
    fn src(&self) -> Rectangle<f64, Buffer> {
        self.inner.src()
    }
    fn transform(&self) -> Transform {
        self.inner.transform()
    }
    fn alpha(&self) -> f32 {
        self.inner.alpha() * self.opacity
    }
    fn kind(&self) -> Kind {
        self.inner.kind()
    }
    fn damage_since(
        &self,
        scale: Scale<f64>,
        commit: Option<CommitCounter>,
    ) -> DamageSet<i32, Physical> {
        self.inner.damage_since(scale, commit)
    }
}
impl<R: AsGlowRenderer + Renderer + ImportAll> RenderElement<R> for OverviewChrome<R>
where
    R::TextureId: 'static,
{
    fn draw(
        &self,
        frame: &mut R::Frame<'_, '_>,
        src: Rectangle<f64, Buffer>,
        dst: Rect,
        damage: &[Rect],
        _opaque: &[Rect],
        _cache: Option<&UserDataMap>,
    ) -> Result<(), R::Error> {
        if self.alpha() <= 0. || src.is_empty() || dst.is_empty() {
            return Ok(());
        }
        let sx = dst.size.w as f64 / src.size.w;
        let sy = dst.size.h as f64 / src.size.h;
        let cuts = self.holes.iter().filter_map(|r| {
            let r = r.intersection(src)?;
            Some(Rect::new(
                (
                    ((r.loc.x - src.loc.x) * sx).round() as i32,
                    ((r.loc.y - src.loc.y) * sy).round() as i32,
                )
                    .into(),
                (
                    (r.size.w * sx).round() as i32,
                    (r.size.h * sy).round() as i32,
                )
                    .into(),
            ))
        });
        let visible = Rectangle::subtract_rects_many(damage.iter().copied(), cuts);
        if visible.is_empty() {
            return Ok(());
        }
        match self.inner.texture() {
            WaylandSurfaceTexture::Texture(tex) => frame.render_texture_from_to(
                tex,
                src,
                dst,
                &visible,
                &[],
                self.transform(),
                self.alpha(),
            ),
            WaylandSurfaceTexture::SolidColor(color) => {
                frame.draw_solid(dst, &visible, *color * self.alpha())
            }
        }
    }
}
