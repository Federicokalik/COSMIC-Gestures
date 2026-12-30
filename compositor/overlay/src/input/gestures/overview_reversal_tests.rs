// SPDX-License-Identifier: GPL-3.0-only
// Standalone test crate. No compositor, D-Bus service or GPU required.
#[allow(dead_code)]
#[path = "overview_motion.rs"]
mod motion;
use motion::*;
use std::time::{Duration, Instant};

fn seam(s: Transition, t: Instant, height: i32, top: i32) -> i32 {
    let q = s.frame(t).1.unwrap();
    let boundary = top + page_offset(height, top, q, true);
    assert_eq!(height + page_offset(height, top, q, false), boundary);
    boundary
}

#[test]
fn reverse_replays_each_physical_pixel() {
    let t = Instant::now();
    for (height, top) in [(1080, 40), (1200, 54), (933, 37), (2160, 96)] {
        let mut forward = Transition::new(true, false);
        let mut backward = Transition::new(true, true);
        let mut path = Vec::new();
        for n in 0..=600 {
            forward.track(n as f64 / 4.);
            path.push(seam(forward, t, height, top));
        }
        for n in 0..=600 {
            backward.track(n as f64 / 4.);
            assert_eq!(path[600 - n], seam(backward, t, height, top));
        }
    }
}

#[test]
fn held_fingers_ignore_client_arrival_and_time() {
    for closing in [false, true] {
        let mut s = Transition::new(true, closing);
        let t = Instant::now();
        assert!(s.track(39.));
        let y = seam(s, t, 980, 80);
        assert_eq!(y, if closing { 314 } else { 746 });
        for ms in [1, 8, 17, 100, 150, 500, 5000] {
            assert_eq!(seam(s, t + Duration::from_millis(ms), 980, 80), y);
        }
        assert!(!s.animating());
        assert!(!s.track(39.));
        assert!(s.track(33.));
        assert_eq!(seam(s, t, 980, 80) - y, if closing { -36 } else { 36 });
    }
}

#[test]
fn both_ends_reverse_immediately_without_dead_travel() {
    for closing in [false, true] {
        let mut s = Transition::new(true, closing);
        s.track(246.);
        let y = seam(s, s.id, 980, 80);
        assert!(s.track(245.));
        assert_eq!((seam(s, s.id, 980, 80) - y).abs(), 6);
        s.track(142.);
        assert_eq!(s.release(0., false, !closing), closing);
        assert_eq!(s.release(2700., true, !closing), closing);
        s.track(-42.);
        assert!(s.track(-41.));
        assert!(!s.track(f64::NAN));
    }
}

#[test]
fn second_swipe_inherits_first_release_continuously() {
    let mut old = Transition::new(false, false);
    let time = Instant::now();
    old.flight = Some((time, Settle::new(0.62, 1., 2.)));
    let mut next = Transition::from_gesture(true, false, Some(old));
    next.track(15.);
    for ms in 0..=270 {
        let now = time + Duration::from_millis(ms);
        let (p, q) = next.frame(now);
        assert_eq!(p, old.frame(now).0);
        assert_eq!(q, Some(0.1));
    }
}

#[test]
fn regrab_and_cancel_during_inertia() {
    for upper in [true, false] {
        let mut old = Transition::new(true, !upper);
        let goal = if upper { 1. } else { 0. };
        old.flight = Some((Instant::now(), Settle::new(0.5, goal, 0.)));
        assert!(old.reversible());
        let before = old.sample();
        let mut new = Transition::from_gesture(true, upper, Some(old));
        let after = old.sample();
        assert!((before.min(after)..=before.max(after)).contains(&new.position));
        let first = new.position;
        new.track(15.);
        let distance = if upper { -0.1 } else { 0.1 };
        assert!((new.position - first - distance).abs() < 0.00001);
        assert_eq!(new.release(0., true, !upper), upper);
        old.retiring = true;
        assert!(!old.reversible());
    }
}

#[test]
fn mirrored_release_with_identical_velocity() {
    let t = Instant::now();
    for speed in [0., 1.4, 4., 10.] {
        let mut a = Transition::new(true, false);
        let mut b = Transition::new(true, true);
        a.flight = Some((t, Settle::new(0.375, 1., speed)));
        b.flight = Some((t, Settle::new(0.625, 0., -speed)));
        for us in (0..=300_000).step_by(1000) {
            let time = t + Duration::from_micros(us);
            let sum = seam(a, time, 1171, 37) + seam(b, time, 1171, 37);
            assert!((sum - 1208).abs() <= 1);
        }
    }
}

#[test]
fn dock_never_displaces_a_visible_panel() {
    for step in 0..=150 {
        let p = step as f32 / 150.;
        assert_eq!(dock_offset(0, 0, p), 0);
        assert_eq!(dock_offset(57, 57, p), 0);
        assert_eq!(dock_offset(57, 30, p), (dock_offset(57, 0, p) - 30).max(0));
    }
}

#[test]
fn dock_follows_progress_and_stops_before_landing() {
    let mut last = 64;
    assert_eq!(dock_offset(64, 0, 0.), 64);
    for step in 0..=150 {
        let p = step as f32 / 150.;
        let y = dock_offset(64, 0, p);
        assert!(y <= last && last - y <= 1);
        assert_eq!(y, dock_offset(64, 0, p));
        last = y;
    }
    assert_eq!(dock_offset(64, 0, 0.92), 0);
    assert_eq!(last, 0);
    assert!(Transition::new(false, false).revealing_dock());
    assert!(!Transition::new(false, true).revealing_dock());
    assert!(!Transition::new(true, false).revealing_dock());
}

#[test]
fn workspace_bounds_and_wraparound() {
    for wrap in [false, true] {
        for forward in [true, false] {
            assert_eq!(neighbor(0, 0, forward, wrap), None);
            assert_eq!(neighbor(0, 1, forward, wrap), None);
            assert_eq!(neighbor(4, 4, forward, wrap), None);
        }
        assert_eq!(neighbor(2, 4, true, wrap), Some(3));
        assert_eq!(neighbor(2, 4, false, wrap), Some(1));
        assert_eq!(neighbor(3, 4, true, wrap), wrap.then_some(0));
        assert_eq!(neighbor(0, 4, false, wrap), wrap.then_some(3));
    }
}

#[test]
fn adjacent_workspaces_share_one_moving_edge() {
    for width in [1366, 1920, 2257, 2560, 3840] {
        for i in 0..=150 {
            let p = i as f32 / 150.;
            let [a, b] = slide_offsets(width, true, p);
            assert_eq!(a + width, b);
            assert_eq!(slide_offsets(width, false, p), [-a, -b]);
            assert_eq!(slide_offsets(width, true, 0.), [0, width]);
            assert_eq!(slide_offsets(width, false, 1.), [width, 0]);
        }
    }
}

#[test]
fn exact_endpoints_with_late_frames() {
    for from in [0.002, 0.17, 0.57, 0.991] {
        for target in [0., 1.] {
            for hz in [60, 90, 120, 144] {
                let s = Settle::new(from, target, 2.);
                assert_eq!(s.sample(s.duration), (target, true));
                assert_eq!(
                    s.sample(s.duration + Duration::from_secs_f64(1. / hz as f64)),
                    (target, true)
                );
            }
        }
    }
}

#[test]
fn lateral_cancel_returns_to_same_workspace() {
    let mut m = Transition::new(false, false);
    assert!(m.track(110.));
    assert!(!completes(m.position as f64 * LENGTH, 800., true));
    assert!(m.track(39.));
    assert_eq!(m.position, progress(39., false));
    assert!(!completes(39., -400., false));
    assert!(completes(39., 400., false));
    let flight = Settle::new(m.position, 0., -400. / LENGTH);
    assert_eq!(flight.sample(Duration::ZERO).0, m.position);
    assert_eq!(flight.sample(flight.duration).0, 0.);
}

#[test]
fn dock_ignores_erased_input_regions() {
    // Operations are in reverse order, like RegionAttributes.rects.iter().rev().
    let reset = (false, 0, i32::MAX);
    let shown = (true, 0, 68);
    let hidden = (true, 64, 68);
    let middle = (true, 29, 68);
    assert_eq!(dock_band(68, [hidden, reset, shown].into_iter()), 64);
    assert_eq!(dock_band(68, [shown, reset, hidden].into_iter()), 0);
    assert_eq!(
        dock_band(68, [middle, reset, hidden, reset, shown].into_iter()),
        29
    );
    assert_eq!(dock_band(68, [reset, shown].into_iter()), 68);
    assert_eq!(dock_band(68, [hidden, middle, reset].into_iter()), 29);
    assert_eq!(dock_band(68, [].into_iter()), 0);
}

#[test]
fn adaptive_desktop_respects_minimized_and_sticky_windows() {
    assert!(empty_desktop(true, false, false));
    assert!(!empty_desktop(false, false, false));
    assert!(!empty_desktop(true, false, true));
    assert!(!empty_desktop(true, true, false));
}

#[test]
fn lateral_destination_and_cancel_preserve_original_page() {
    for from_apps in [false, true] {
        for to_apps in [false, true] {
            let pages = Pages { from_apps, to_apps };
            assert_eq!(pages.mixed(), from_apps != to_apps);
            assert_eq!(pages.at(true), to_apps);
            assert_eq!(pages.at(false), from_apps);
            if pages.mixed() {
                let mut exchange = Transition::new(true, from_apps);
                exchange.lateral = true;
                let mut slide = Transition::new(false, false);
                for i in [3., 15., 74., 100., 180., 125., 0., 11., 150.] {
                    slide.track(i);
                    exchange.track(i);
                    let apps_q = if from_apps {
                        1. - slide.position
                    } else {
                        slide.position
                    };
                    assert!((exchange.position - apps_q).abs() < 0.00001);
                }
                exchange.flight = Some((Instant::now(), Settle::new(exchange.position, 0., 0.)));
                assert!(!exchange.reversible());
            }
        }
    }
}

#[test]
fn direct_apps_reverse_without_an_intermediate_page() {
    let mut m = Transition::new(true, false);
    m.direct_apps = true;
    m.track(100.);
    assert!(m.revealing_dock());
    assert_eq!(m.frame(Instant::now()).1, Some(progress(100., false)));
    assert!(m.release(0., false, true));
    assert!(!m.release(0., true, true));
    m.flight = Some((Instant::now(), Settle::new(m.position, 1., 2.)));
    let reverse = Transition::from_gesture(true, true, Some(m));
    assert!(reverse.direct_apps);
    assert!(reverse.release(0., true, false));
    assert!(!reverse.revealing_dock());
}

#[test]
fn dynamic_workspace_collection_does_not_change_axis_midflight() {
    let pages = Pages {
        from_apps: true,
        to_apps: false,
    };
    assert!(pages.keep_sources(true, true, false));
    assert!(pages.keep_sources(false, true, true));
    assert!(!pages.keep_sources(false, true, false));
    assert!(!pages.keep_sources(true, false, true));
    let pages = Pages {
        from_apps: false,
        to_apps: true,
    };
    assert!(pages.keep_sources(true, false, true));
    assert!(!pages.keep_sources(false, true, true));
    assert!(!pages.keep_sources(true, false, false));
}

#[test]
fn dock_exposure_never_flashes_after_an_instant_native_show() {
    let mut last = 0.;
    for i in 0..=150 {
        let q = i as f32 / 150.;
        assert_eq!(dock_opacity(0, 0, q), 1.);
        assert_eq!(dock_opacity(64, 64, q), 1.);
        let opacity = dock_opacity(64, 0, q);
        assert!(opacity >= last && opacity - last < 0.02);
        last = opacity;
    }
    assert_eq!(dock_opacity(64, 0, 0.), 0.);
    assert_eq!(dock_opacity(64, 0, 0.54), 1.);
    assert_eq!(dock_opacity(64, 32, 0.), 0.5);
}

#[test]
fn dock_waits_for_real_space_even_if_panel_is_ready_first() {
    assert_eq!(dock_reveal(64, Some(0), 0.38), 0.);
    assert_eq!(dock_reveal(64, Some(16), 0.45), 0.25);
    assert_eq!(dock_reveal(64, Some(60), 0.65), 0.65);
    assert_eq!(dock_reveal(64, None, 0.2), 0.2);
    assert_eq!(dock_reveal(64, Some(0), 1.), 1.);
}
