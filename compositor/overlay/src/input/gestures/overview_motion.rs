// SPDX-License-Identifier: GPL-3.0-only
//! Gesture physics independent of the compositor and its external overview client.
use std::time::{Duration, Instant};

pub const LENGTH: f64 = 150.0;
pub const LOCK_SLOP: f64 = 5.0;
pub const HISTORY: Duration = Duration::from_millis(150);
pub const STALE: Duration = Duration::from_millis(100);

pub fn completes(delta: f64, velocity: f64, cancelled: bool) -> bool {
    !cancelled && delta >= 15.0 && (delta + velocity.clamp(-1700.0, 1700.0) * 0.14) >= LENGTH * 0.5
}

pub fn progress(delta: f64, closing: bool) -> f32 {
    let fraction = (delta / LENGTH).clamp(0.0, 1.0) as f32;
    if closing { 1.0 - fraction } else { fraction }
}

/// sample() is evaluated once per output frame. The main thread only schedules
/// a wake-up at the end of a flight or while waiting for a client to map.
#[derive(Clone, Copy, Debug)]
pub struct Transition {
    pub id: Instant,
    pub grid: bool,
    /// On a genuinely empty desktop, Apps is the first and only level.
    pub direct_apps: bool,
    /// A lateral page exchange has no vertical displacement.
    pub lateral: bool,
    pub closing: bool,
    pub position: f32,
    drag: f64,
    last_delta: f64,
    cancel_upper: bool,
    resumed: bool,
    pub retiring: bool,
    parent: Option<(Instant, Settle)>,
    pub flight: Option<(Instant, Settle)>,
}

impl Transition {
    pub fn new(grid: bool, closing: bool) -> Self {
        Self {
            id: Instant::now(),
            grid,
            direct_apps: false,
            lateral: false,
            closing,
            position: progress(0., closing),
            drag: if closing { 1. } else { 0. },
            last_delta: 0.,
            cancel_upper: closing,
            resumed: false,
            retiring: false,
            parent: None,
            flight: None,
        }
    }

    /// A second stroke may begin while the prior one is settling. Sample
    /// that motion first so no endpoint is inserted at the handoff.
    pub fn from_gesture(grid: bool, closing: bool, previous: Option<Self>) -> Self {
        let mut next = Self::new(grid, closing);
        if let Some(old) = previous {
            if grid && old.grid && old.reversible() {
                next.position = old.sample();
                next.drag = next.position as f64;
                next.cancel_upper = old.flight.is_some_and(|(_, s)| s.to == 1.);
                next.parent = old.parent;
                next.direct_apps = old.direct_apps;
                next.resumed = true;
            } else if grid && old.next_swipe_ready() {
                next.parent = old.flight;
            } else if !grid && closing && old.next_swipe_ready() {
                next.position = old.sample();
                next.drag = next.position as f64;
                next.resumed = true;
            }
        }
        next
    }

    pub fn revealing_dock(self) -> bool {
        ((!self.grid || self.direct_apps) && !self.closing) || self.parent.is_some()
    }

    pub fn reversible(self) -> bool {
        self.grid && !self.lateral && self.flight.is_some() && !self.retiring
    }

    /// Integrate signed travel, dropping overshoot at the endpoints. Once
    /// clamped, moving back by one unit immediately moves the page again.
    pub fn track(&mut self, delta: f64) -> bool {
        if self.flight.is_some() || !delta.is_finite() {
            return false;
        }
        let travel = delta - self.last_delta;
        self.last_delta = delta;
        let old = self.position;
        self.drag =
            (self.drag + (if self.closing { -travel } else { travel }) / LENGTH).clamp(0., 1.);
        self.position = self.drag as f32;
        old != self.position
    }

    pub fn release(self, signed_velocity: f64, cancelled: bool, default_upper: bool) -> bool {
        if cancelled {
            return self.cancel_upper;
        }
        if self.resumed {
            return self.position as f64 * LENGTH + signed_velocity.clamp(-1700., 1700.) * 0.14
                >= LENGTH / 2.;
        }
        if self.grid {
            let amount = if self.closing {
                1. - self.drag
            } else {
                self.drag
            };
            let speed = if self.closing {
                -signed_velocity
            } else {
                signed_velocity
            };
            return completes(amount * LENGTH, speed, false) != self.closing;
        }
        default_upper
    }

    /// One clock for both pages and for the optional tail of an earlier
    /// desktop-to-overview settlement. Buffer arrivals never reset the seam.
    pub fn frame(self, now: Instant) -> (f32, Option<f32>) {
        let sample = |(t, s): (Instant, Settle)| s.sample(now.saturating_duration_since(t)).0;
        let p = self.flight.map_or(self.position, sample);
        if self.grid {
            (self.parent.map_or(1., sample), Some(p))
        } else {
            (p, None)
        }
    }

    pub fn sample(self) -> f32 {
        self.flight
            .map_or(self.position, |(t, s)| s.sample(t.elapsed()).0)
    }

    pub fn animating(self) -> bool {
        self.flight.is_some_and(|(t, s)| t.elapsed() < s.duration)
            || self.parent.is_some_and(|(t, s)| t.elapsed() < s.duration)
    }

    pub fn next_swipe_ready(self) -> bool {
        !self.grid && !self.retiring && self.flight.is_some_and(|(_, s)| s.to == 1.)
    }
}

pub fn interpolate(source: [i32; 4], dest: [i32; 4], progress: f32) -> [i32; 4] {
    let p = f64::from(progress.clamp(0.0, 1.0));
    std::array::from_fn(|i| {
        (f64::from(source[i]) * (1.0 - p) + f64::from(dest[i]) * p).round() as i32
    })
}

#[derive(Clone, Copy, Debug)]
pub struct Settle {
    from: f32,
    to: f32,
    pub duration: Duration,
    tangent: f32,
}

impl Settle {
    pub fn new(from: f32, to: f32, velocity: f64) -> Self {
        let distance = (to - from).abs();
        let speed = (velocity as f32 * (to - from).signum()).max(0.0);
        let seconds = (distance * 2.4 / speed.max(2.4)).clamp(0.09, 0.26);
        let tangent = if distance > 0.0001 {
            (speed * seconds / distance).clamp(0.0, 3.0)
        } else {
            0.0
        };
        Self {
            from,
            to,
            duration: Duration::from_secs_f32(seconds),
            tangent,
        }
    }

    pub fn sample(self, elapsed: Duration) -> (f32, bool) {
        if elapsed >= self.duration {
            return (self.to, true);
        }
        let t = (elapsed.as_secs_f32() / self.duration.as_secs_f32()).clamp(0.0, 1.0);
        let e = t * t * (3.0 - 2.0 * t) + self.tangent * t * (1.0 - t).powi(2);
        (
            self.from + (self.to - self.from) * e.clamp(0.0, 1.0),
            t >= 1.0,
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn tracking_and_reversal() {
        assert_eq!(progress(75.0, false), 0.5);
        assert_eq!(progress(75.0, true), 0.5);
        assert_eq!(progress(-10.0, false), 0.0);
        assert_eq!(progress(200.0, true), 0.0);
        assert!(!completes(50.0, -800.0, false));
        assert!(completes(50.0, 500.0, false));
        assert!(!completes(150.0, 800.0, true));
        assert!(!completes(5.0, 1700.0, false));
    }
    #[test]
    fn settle_monotone_no_overshoot() {
        for from in [0.0, 0.01, 0.25, 0.5, 0.9, 1.0] {
            for target in [0.0, 1.0] {
                for velocity in [-20.0, -2.0, 0.0, 2.0, 20.0] {
                    let s = Settle::new(from, target, velocity);
                    let mut last = from;
                    for ms in 0..=400 {
                        let (p, _) = s.sample(Duration::from_millis(ms));
                        assert!((0.0..=1.0).contains(&p));
                        assert!((p - last) * (target - from) >= -1e-6);
                        last = p;
                    }
                    assert!((last - target).abs() < 1e-6);
                }
            }
        }
    }
    #[test]
    fn linear_geometry_in_both_directions() {
        let start = [-100, 50, 900, 600];
        let end = [300, 150, 300, 200];
        assert_eq!(interpolate(start, end, progress(0., false)), start);
        assert_eq!(
            interpolate(start, end, progress(75., false)),
            [100, 100, 600, 400]
        );
        assert_eq!(interpolate(start, end, progress(150., false)), end);
        for i in 0..=150 {
            let up = progress(i as f64, false);
            let down = progress((150 - i) as f64, true);
            assert!((up - down).abs() < 1e-6);
            assert_eq!(interpolate(start, end, up), interpolate(start, end, down));
        }
    }

    #[test]
    fn state_can_be_advanced_only_from_an_opening_overview() {
        for grid in [false, true] {
            for closing in [false, true] {
                let mut s = Transition::new(grid, closing);
                assert!(!s.animating());
                assert_eq!(s.sample(), if closing { 1.0 } else { 0.0 });
                s.flight = Some((Instant::now(), Settle::new(0.5, 1., 1.)));
                assert_eq!(s.next_swipe_ready(), !grid);
                s.flight = Some((Instant::now(), Settle::new(0.5, 0., -1.)));
                assert!(!s.next_swipe_ready());
            }
        }
    }
}

/// Both pages share one integer edge below the reserved top bar.
pub fn page_offset(height: i32, top: i32, progress: f32, apps: bool) -> i32 {
    let span = (height - top).max(0);
    let seam = ((1. - progress.clamp(0., 1.)) * span as f32).round() as i32;
    if apps { seam } else { seam - span }
}

/// Rasterize only the narrow corner bands of the native blur mask. The
/// central area remains one rectangle, even on a large display.
pub fn rounded_bands(w: i32, h: i32, radius: i32, mut emit: impl FnMut([i32; 4])) {
    if w <= 0 || h <= 0 {
        return;
    }
    let r = radius.clamp(0, w.min(h) / 2);
    let mut previous = r;
    let mut start = 0;
    for y in 0..=r {
        let inset = if y == r {
            0
        } else {
            let d = (r - y) as f64 - 0.5;
            (r as f64 - ((r as f64).powi(2) - d * d).max(0.).sqrt()).round() as i32
        };
        if inset != previous {
            if y > start && w > 2 * previous {
                emit([previous, start, w - 2 * previous, y - start]);
                emit([previous, h - y, w - 2 * previous, y - start]);
            }
            start = y;
            previous = inset;
        }
    }
    if h > 2 * start {
        emit([0, start, w, h - 2 * start]);
    }
}

#[cfg(test)]
mod page_tests {
    use super::*;
    #[test]
    fn seam_is_reversible_and_never_crosses_topbar() {
        for (height, top) in [(1080, 42), (900, 0), (1171, 53), (10, 10)] {
            for i in 0..=150 {
                let p = i as f32 / 150.;
                let old = page_offset(height, top, p, false);
                let new = page_offset(height, top, p, true);
                assert_eq!(height + old, top + new);
                assert!((top..=height).contains(&(top + new)));
            }
            assert_eq!(page_offset(height, top, 0., false), 0);
            assert_eq!(page_offset(height, top, 1., true), 0);
        }
    }
    #[test]
    fn glass_has_one_non_overlapping_band_per_row() {
        for (w, h, r) in [
            (37, 15, 12),
            (640, 480, 12),
            (5, 5, 0),
            (8, 9, 25),
            (1, 4, 8),
        ] {
            let mut rows = vec![None; h as usize];
            rounded_bands(w, h, r, |[x, y, width, height]| {
                assert!(x >= 0 && width > 0 && width + 2 * x == w && height > 0);
                for i in y..y + height {
                    assert!(rows[i as usize].replace(x).is_none());
                }
            });
            assert!(rows.iter().all(Option::is_some));
            assert!(rows.iter().eq(rows.iter().rev()));
            assert_eq!(rows[h as usize / 2], Some(0));
            if r == 12 {
                assert_ne!(rows[0], Some(0));
            }
        }
    }
}

pub fn smooth(t: f32) -> f32 {
    let t = t.clamp(0., 1.);
    t * t * (3. - 2. * t)
}

/// Only apply the missing displacement. A partially hidden native panel
/// must never be translated by the same amount twice.
pub fn dock_offset(initial: i32, current: i32, progress: f32) -> i32 {
    let visible = smooth((progress - 0.03) / 0.88);
    ((initial as f32 * (1. - visible)).round() as i32 - current).max(0)
}

pub fn neighbor(active: usize, n: usize, forward: bool, wrap: bool) -> Option<usize> {
    if n < 2 || active >= n {
        return None;
    }
    match (forward, active) {
        (true, i) if i + 1 < n => Some(i + 1),
        (false, i) if i > 0 => Some(i - 1),
        (true, _) if wrap => Some(0),
        (false, _) if wrap => Some(n - 1),
        _ => None,
    }
}

pub fn slide_offsets(width: i32, forward: bool, q: f32) -> [i32; 2] {
    let span = if forward { width } else { -width };
    let dx = -(span as f32 * q.clamp(0., 1.)).round() as i32;
    [dx, dx + span]
}

/// Resolve the current bottom panel input band, newest operations first.
/// Panel reuses wl_region, erasing *all* old adds before each layout.
pub fn dock_band(height: i32, operations: impl Iterator<Item = (bool, i32, i32)>) -> i32 {
    if height <= 0 {
        return 0;
    }
    let mut top = None::<i32>;
    for (add, y, h) in operations {
        if h <= 0 {
            continue;
        }
        if add {
            if y.saturating_add(h) > 0 {
                top = Some(top.map_or(y, |prev| prev.min(y)));
            }
        } else if y <= 0 && y.saturating_add(h) >= height {
            return top.unwrap_or(height).clamp(0, height);
        }
    }
    top.unwrap_or(0).clamp(0, height)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Pages {
    pub from_apps: bool,
    pub to_apps: bool,
}

impl Pages {
    pub fn mixed(self) -> bool {
        self.from_apps != self.to_apps
    }
    pub fn at(self, commit: bool) -> bool {
        if commit { self.to_apps } else { self.from_apps }
    }
}

pub fn empty_desktop(empty: bool, sticky: bool, minimized_sticky: bool) -> bool {
    empty && !sticky && !minimized_sticky
}

impl Pages {
    /// Dynamic workspaces can disappear immediately after activation. Apps
    /// still owns a live layer. No window handle from that desktop is needed.
    pub fn keep_sources(self, from_exists: bool, to_exists: bool, released: bool) -> bool {
        (from_exists || (released && self.from_apps)) && (to_exists || (released && self.to_apps))
    }
}

pub fn dock_opacity(initial: i32, current: i32, progress: f32) -> f32 {
    if initial <= 0 || current >= initial {
        return 1.;
    }
    let amount = (initial - current.max(0)) as f32 / initial as f32;
    1. - amount * (1. - smooth(progress / 0.53))
}

/// Cap the panel reveal to the actual clearance below the lowest preview.
/// Finish the last part even if a custom workspace layout reserves no dock.
pub fn dock_reveal(initial: i32, clearance: Option<i32>, p: f32) -> f32 {
    let Some(space) = clearance.filter(|_| initial > 0) else {
        return p;
    };
    let allowed = (space.max(0) as f32 / initial as f32).min(1.);
    let limit = allowed.max(smooth((p - 0.75) / 0.25));
    p.min(limit)
}
