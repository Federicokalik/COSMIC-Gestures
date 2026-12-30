// SPDX-License-Identifier: GPL-3.0-only
use crate::{
    input::gestures::{
        SwipeAction,
        overview_motion::{self, Settle, Transition},
    },
    shell::SeatExt,
    state::State,
    utils::quirks::{app_grid_is_open, workspace_overview_is_open},
};
use calloop::timer::{TimeoutAction, Timer};
use smithay::output::Output;
use std::time::{Duration, Instant};

const BUS: &str = "busctl --user --timeout=1s call com.system76.CosmicWorkspaces /com/system76/CosmicWorkspaces com.system76.CosmicWorkspaces";
const POLL: Duration = Duration::from_millis(12);
const TIMEOUT: Duration = Duration::from_secs(2);

impl State {
    fn schedule_overview_render(&mut self) {
        let shell = self.common.shell.read();
        for output in shell.outputs() {
            self.backend.schedule_render(output);
        }
    }

    pub(crate) fn overview_command_fallback(&mut self, grid: bool, show: bool) {
        if grid {
            self.spawn_command(
                if show {
                    "cosmic-app-library input"
                } else {
                    "cosmic-app-library close"
                }
                .to_owned(),
            );
        } else if show {
            self.spawn_command(format!("{BUS} Show >/dev/null 2>&1 || cosmic-workspaces"));
        } else {
            self.spawn_command(format!("{BUS} Hide >/dev/null 2>&1"));
        }
    }

    pub(super) fn begin_overview_swipe(&mut self, grid: bool, closing: bool) {
        let prefs = self
            .common
            .gesture_state
            .as_ref()
            .map(|g| g.preferences)
            .unwrap_or_default();
        let (next, already_present) = {
            let mut shell = self.common.shell.write();
            let previous = shell.workspace_overview_progress;
            if shell.session_lock.is_some()
                || previous.is_some_and(|s| !(s.next_swipe_ready() || (grid && s.reversible())))
            {
                return;
            }
            let out = shell.seats.last_active().active_output();
            let overview = workspace_overview_is_open(&out);
            let apps = app_grid_is_open(&out);
            // The previous release can finish between gesture begin and
            // direction lock. Never re-open a page in the wrong direction.
            let empty = prefs.adaptive_apps()
                && shell
                    .workspaces
                    .sets
                    .get(&out)
                    .is_some_and(|s| s.opens_apps(s.active));
            let direct = previous.filter(|s| s.reversible()).map_or(
                empty && !overview && ((!closing && !apps) || (grid && closing && apps)),
                |s| s.direct_apps,
            );
            let grid = grid || direct;
            if grid && ((closing && !apps) || (!closing && !overview && !direct)) {
                return;
            }
            for (output, set) in shell.workspaces.sets.iter_mut() {
                set.overview_slide = None;
                if !closing && !overview && !apps {
                    set.dock_hidden = if prefs.dock {
                        crate::utils::quirks::dock_hidden_distance(output)
                    } else {
                        0
                    };
                    if let Ok(value) = set.dock_clearance.get_mut() {
                        *value = None;
                    }
                }
            }
            let mut next = Transition::from_gesture(grid, closing, previous);
            next.direct_apps = direct;
            shell.workspace_overview_progress = Some(next);
            (next, if grid && !closing { apps } else { overview })
        };
        let grid = next.grid;
        if (!closing || (grid && !next.direct_apps)) && !already_present {
            self.common
                .dbus_state
                .overview_request(grid && !closing, true, next.id);
        }
        self.schedule_overview_render();
    }

    pub(super) fn update_overview_swipe(&mut self, action: SwipeAction, delta: f64) {
        let closing = matches!(action, SwipeAction::HideOverview | SwipeAction::HideGrid);
        {
            let mut shell = self.common.shell.write();
            if shell.session_lock.is_some() {
                return;
            }
            let Some(s) = &mut shell.workspace_overview_progress else {
                return;
            };
            if s.closing != closing || !s.track(delta) {
                return;
            }
        }
        self.schedule_overview_render();
    }

    pub(super) fn finish_overview_swipe(&mut self, upper: bool, velocity: f64, output: Output) {
        let issued = Instant::now();
        let (transition, delay) = {
            let mut shell = self.common.shell.write();
            let Some(s) = &mut shell.workspace_overview_progress else {
                return;
            };
            if s.flight.is_some() {
                return;
            }
            let goal = if upper { 1. } else { 0. };
            let flight = Settle::new(s.position, goal, velocity / overview_motion::LENGTH);
            let delay = if s.position == goal {
                Duration::ZERO
            } else {
                flight.duration
            };
            // Start the spring-free release at the input timestamp, without
            // waiting for an IPC callback or the next 32 ms poll.
            s.flight = Some((issued, flight));
            (*s, delay)
        };
        self.schedule_overview_render();
        let grid = transition.grid;
        let mut presented = false;
        let mut hide_sent = false;
        let mut requested = false;
        let mut saw_unwanted = false;
        let result = self.common.event_loop_handle.insert_source(
            Timer::from_duration(delay),
            move |_, _, state| {
                let invalid = {
                    let shell = state.common.shell.read();
                    if shell
                        .workspace_overview_progress
                        .is_none_or(|s| s.id != transition.id)
                    {
                        return TimeoutAction::Drop;
                    }
                    shell.session_lock.is_some() || !shell.outputs().any(|o| o == &output)
                };
                if invalid || issued.elapsed() >= TIMEOUT {
                    state.common.shell.write().workspace_overview_progress = None;
                    state.schedule_overview_render();
                    return TimeoutAction::Drop;
                }
                let overview = workspace_overview_is_open(&output);
                let apps = grid && app_grid_is_open(&output);
                let wanted = match (grid, upper) {
                    (true, true) => apps,
                    (true, false) if transition.direct_apps => true,
                    (true, false) | (false, true) => overview,
                    (false, false) => true,
                };
                let unwanted = if grid && !upper {
                    apps
                } else if transition.direct_apps {
                    false
                } else {
                    (!upper || grid) && overview
                };
                saw_unwanted |= unwanted;
                // The native app client can ignore activation within 100ms
                // of a close. One idempotent retry covers rapid reversals.
                if !wanted && !hide_sent {
                    if !requested && issued.elapsed() >= Duration::from_millis(120) {
                        requested = true;
                        state.common.dbus_state.overview_request(
                            grid && upper,
                            true,
                            transition.id,
                        );
                    }
                    return TimeoutAction::ToDuration(POLL);
                }
                // Give the endpoint its own refresh before unmapping either
                // client or switching back to the settled composition path.
                if !presented && (upper || grid) {
                    presented = true;
                    state.schedule_overview_render();
                    let hz = output
                        .current_mode()
                        .map_or(60000, |m| m.refresh)
                        .clamp(24000, 360000);
                    return TimeoutAction::ToDuration(Duration::from_secs_f64(1000. / hz as f64));
                }
                if unwanted && !hide_sent {
                    // Invalidate takeover before a close is in flight.
                    if let Some(s) = &mut state.common.shell.write().workspace_overview_progress {
                        s.retiring = true;
                    }
                    hide_sent = true;
                    state
                        .common
                        .dbus_state
                        .overview_request(grid && !upper, false, transition.id);
                    state.schedule_overview_render();
                }
                // A cancelled stroke in either direction can outrun initial
                // mapping. Give the incoming client time to appear and close.
                let cancelled = transition.closing == upper;
                let late = !saw_unwanted
                    && cancelled
                    && (grid || !upper)
                    && !(transition.direct_apps && upper)
                    && issued.elapsed() < Duration::from_millis(450);
                if unwanted || late {
                    return TimeoutAction::ToDuration(POLL);
                }
                state.common.shell.write().workspace_overview_progress = None;
                state.schedule_overview_render();
                TimeoutAction::Drop
            },
        );
        if result.is_err() {
            self.common.shell.write().workspace_overview_progress = None;
            self.schedule_overview_render();
        }
    }
}

impl State {
    pub(super) fn begin_space_slide(&mut self, output: &Output, forward: bool, wrap: bool) {
        let prefs = self
            .common
            .gesture_state
            .as_ref()
            .map(|g| g.preferences)
            .unwrap_or_default();
        let mut shell = self.common.shell.write();
        let from_apps = app_grid_is_open(output);
        let spaces = workspace_overview_is_open(output);
        if shell.session_lock.is_some()
            || (!spaces && !from_apps)
            || shell
                .workspace_overview_progress
                .is_some_and(|s| !s.next_swipe_ready())
        {
            return;
        }
        let Some(set) = shell.workspaces.sets.get_mut(output) else {
            return;
        };
        let Some(idx) = overview_motion::neighbor(set.active, set.workspaces.len(), forward, wrap)
        else {
            return;
        };
        let pages = overview_motion::Pages {
            from_apps,
            to_apps: if prefs.adaptive_apps() {
                set.opens_apps(idx)
            } else {
                from_apps
            },
        };
        let mut motion = Transition::new(false, false);
        motion.lateral = true;
        set.overview_slide = Some(crate::shell::OverviewSlide {
            from: set.workspaces[set.active].handle,
            to: set.workspaces[idx].handle,
            forward,
            pages,
            motion,
        });
        if pages.mixed() {
            // The same retirement protocol as the vertical grid swipe,
            // but only the horizontal gesture owns the position.
            let mut exchange = Transition::new(true, from_apps);
            exchange.lateral = true;
            shell.workspace_overview_progress = Some(exchange);
            drop(shell);
            if pages.to_apps || !spaces {
                self.common
                    .dbus_state
                    .overview_request(pages.to_apps, true, exchange.id);
            }
        }
    }

    pub(super) fn update_space_slide(&mut self, output: &Output, delta: f64) {
        let mut shell = self.common.shell.write();
        if shell.session_lock.is_some() {
            return;
        }
        if let Some(slide) = shell
            .workspaces
            .sets
            .get_mut(output)
            .and_then(|set| set.overview_slide.as_mut())
            && slide.motion.track(delta)
        {
            if slide.pages.mixed()
                && let Some(s) = &mut shell.workspace_overview_progress
                && s.lateral
            {
                s.track(delta);
            }
            drop(shell);
            self.backend.schedule_render(output);
        }
    }

    pub(super) fn finish_space_slide(&mut self, output: &Output, velocity: f64, cancelled: bool) {
        let prefs = self
            .common
            .gesture_state
            .as_ref()
            .map(|g| g.preferences)
            .unwrap_or_default();
        let mut shell = self.common.shell.write();
        if shell.session_lock.is_some() {
            return;
        }
        let Some(set) = shell.workspaces.sets.get_mut(output) else {
            return;
        };
        let Some(slide) = set.overview_slide.filter(|s| s.motion.flight.is_none()) else {
            // The output, the overview or its destination may disappear mid-drag.
            let cancel = shell
                .workspace_overview_progress
                .filter(|s| s.lateral && s.flight.is_none());
            drop(shell);
            if let Some(s) = cancel {
                self.finish_overview_swipe(s.closing, 0., output.clone());
            }
            return;
        };
        let pages = slide.pages;
        let idx = set.workspaces.iter().position(|w| w.handle == slide.to);
        let valid = idx
            .is_some_and(|i| !prefs.adaptive_apps() || set.opens_apps(i) == pages.to_apps)
            && set.workspaces[set.active].handle == slide.from
            && if pages.from_apps {
                app_grid_is_open(output)
            } else {
                workspace_overview_is_open(output)
            };
        let p = slide.motion.position;
        let commit = valid
            && overview_motion::completes(p as f64 * overview_motion::LENGTH, velocity, cancelled);
        let target = if commit { 1. } else { 0. };
        if let Some(s) = &mut set.overview_slide {
            s.motion.flight = Some((
                Instant::now(),
                Settle::new(p, target, velocity / overview_motion::LENGTH),
            ));
        }
        let changed = commit
            && idx.is_some_and(|idx| {
                shell
                    .activate(
                        output,
                        idx,
                        crate::shell::WorkspaceDelta::new_shortcut(),
                        &mut self.common.workspace_state.update(),
                    )
                    .is_ok()
            });
        drop(shell);
        if pages.mixed() {
            self.finish_overview_swipe(
                pages.at(changed),
                if pages.from_apps { -velocity } else { velocity },
                output.clone(),
            );
        }
        self.schedule_overview_render();
    }
}
