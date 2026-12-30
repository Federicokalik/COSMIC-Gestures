// SPDX-License-Identifier: MIT
//! Stable on-disk contract shared with the settings application.
pub const APP_ID: &str = "io.github.Federicokalik.CosmicGestures";
pub const KEY: &str = "gestures";
pub const VERSION: u64 = 1;

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Deserialize, serde::Serialize)]
#[serde(default, deny_unknown_fields)]
pub struct Preferences {
    pub enabled: bool,
    pub desktop_swipe: bool,
    pub overview: bool,
    pub apps: bool,
    pub adaptive: bool,
    pub overview_swipe: bool,
    pub dock: bool,
}

impl Default for Preferences {
    fn default() -> Self {
        Self {
            enabled: true,
            desktop_swipe: true,
            overview: true,
            apps: true,
            adaptive: true,
            overview_swipe: true,
            dock: true,
        }
    }
}

impl Preferences {
    pub fn adaptive_apps(self) -> bool {
        self.enabled && self.overview && self.apps && self.adaptive
    }

    /// The direction isn't known at begin. Forward the whole stream when
    /// no three-finger action is possible on the current surface.
    pub fn capture(self, overview_open: bool, grid_open: bool) -> bool {
        self.enabled
            && if grid_open {
                self.overview_swipe || (self.overview && self.apps)
            } else if overview_open {
                self.overview_swipe || self.overview
            } else {
                self.desktop_swipe || self.overview
            }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn disabled_means_pass_through_on_every_page() {
        let p = Preferences {
            enabled: false,
            ..Default::default()
        };
        for (spaces, apps) in [(false, false), (true, false), (false, true), (true, true)] {
            assert!(!p.capture(spaces, apps));
        }
        assert!(!p.adaptive_apps());
    }

    #[test]
    fn dependencies_preserve_user_choices() {
        let mut p = Preferences::default();
        assert!(p.adaptive_apps());
        p.apps = false;
        p.overview_swipe = false;
        assert!(!p.adaptive_apps());
        assert!(!p.capture(false, true));
        assert!(p.capture(true, false));
        p.overview = false;
        assert!(!p.capture(true, false));
        assert!(p.capture(false, false));
        p.desktop_swipe = false;
        assert!(!p.capture(false, false));
        p.apps = true;
        assert!(!p.adaptive_apps());
        p.overview = true;
        assert!(p.adaptive_apps());
    }
}
