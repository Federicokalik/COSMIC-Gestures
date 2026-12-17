// SPDX-License-Identifier: MIT
#[allow(dead_code)]
#[path = "src/input/gestures/overview_motion.rs"]
mod motion;
use motion::*;
use std::time::Duration;
fn main() {
    let mut cases = 0u32;
    for hz in [48, 60, 90, 120, 144, 165, 240] {
        for to in [0f32, 1.] {
            for i in 0..=150 {
                let from = progress(i as f64, false);
                for speed in [-1700., -750., -50., 0., 50., 750., 1700.] {
                    let s = Settle::new(from, to, speed / LENGTH);
                    let mut old = from;
                    let mut lastdock = dock_offset(68, 0, old);
                    let mut lastdx = slide_offsets(1920, true, old)[0];
                    let mut settled = false;
                    for frame in 0..=hz {
                        let time = Duration::from_secs_f64(frame as f64 / hz as f64);
                        let (p, done) = s.sample(time);
                        let [a, b] = slide_offsets(1920, true, p);
                        let dock = dock_offset(68, 0, p);
                        assert_eq!(a + 1920, b);
                        assert!((p - old) * (to - from) >= -1e-6);
                        assert!((a - lastdx) as f32 * (to - from) <= 0.);
                        assert!((dock - lastdock) as f32 * (to - from) <= 0.);
                        assert!(p >= 0. && p <= 1.);
                        if done {
                            settled = true;
                            assert_eq!(p, to);
                            break;
                        }
                        old = p;
                        lastdock = dock;
                        lastdx = a;
                    }
                    assert!(settled, "transition took more than a second");
                    cases += 1;
                }
            }
        }
    }
    println!("{cases} sampled releases passed");
}
