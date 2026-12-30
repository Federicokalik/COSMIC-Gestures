// SPDX-License-Identifier: MIT
use crate::preferences::{APP_ID, KEY, Preferences, VERSION};
use cosmic::cosmic_config::{Config, ConfigGet, ConfigSet, Error};
use std::path::Path;
use std::process::Command;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Feature {
    Enabled,
    Desktop,
    Overview,
    Apps,
    Adaptive,
    Lateral,
    Dock,
}

impl Feature {
    pub fn available(self, p: Preferences) -> bool {
        match self {
            Self::Enabled => true,
            Self::Apps | Self::Dock => p.enabled && p.overview,
            Self::Adaptive => p.enabled && p.overview && p.apps,
            _ => p.enabled,
        }
    }

    fn set(self, p: &mut Preferences, value: bool) {
        match self {
            Self::Enabled => p.enabled = value,
            Self::Desktop => p.desktop_swipe = value,
            Self::Overview => p.overview = value,
            Self::Apps => p.apps = value,
            Self::Adaptive => p.adaptive = value,
            Self::Lateral => p.overview_swipe = value,
            Self::Dock => p.dock = value,
        }
    }
}

pub fn config() -> Result<Config, Error> {
    Config::new(APP_ID, VERSION)
}

pub fn read(cfg: &Config) -> Result<Preferences, Error> {
    match cfg.get_local(KEY) {
        Err(Error::NotFound) => Ok(Preferences::default()),
        result => result,
    }
}

/// Re-read before changing a single field. A malformed file must not be overwritten.
pub fn save(cfg: &Config, change: Option<(Feature, bool)>) -> Result<Preferences, Error> {
    let mut current = read(cfg)?;
    if let Some((feature, value)) = change {
        if !feature.available(current) {
            return Ok(current);
        }
        feature.set(&mut current, value);
    } else {
        current = Preferences::default();
    }
    cfg.set(KEY, current)?;
    Ok(current)
}

#[derive(Clone, Copy, Debug)]
pub enum Operation {
    Install,
    Restore,
    Defaults,
}

const DRIVER: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/transaction.sh");

pub struct System {
    pub title: String,
    pub detail: String,
    pub install: bool,
    pub restore: bool,
}

impl System {
    pub fn inspect() -> Self {
        let version = Command::new("pacman")
            .args(["-Q", "cosmic-comp"])
            .output()
            .ok()
            .filter(|o| o.status.success())
            .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_owned())
            .unwrap_or_else(|| "cosmic-comp non rilevato".into());
        let installed = std::fs::read_to_string("/usr/share/cosmic-gestures/preferences-version")
            .is_ok_and(|s| s.trim() == VERSION.to_string());
        let check = Command::new("bash").args([DRIVER, "status"]).output();
        let status = match check {
            Ok(o) if o.status.success() => String::from_utf8_lossy(&o.stdout).trim().to_owned(),
            Ok(o) => String::from_utf8_lossy(&o.stderr)
                .lines()
                .last()
                .unwrap_or("")
                .to_owned(),
            Err(e) => e.to_string(),
        };
        let install = !installed && status == "install";
        let restore = installed && status == "restore";
        let detail = if installed {
            let suffix = if restore {
                ""
            } else {
                " Backup del gestore non disponibile."
            };
            format!(
                "Supporto installato. Dopo il primo accesso con la nuova versione, le modifiche valgono dal gesto successivo.{suffix}"
            )
        } else if install {
            "Puoi salvare le preferenze ora. Per attivarle, installa la versione 0.9 e accedi di nuovo a COSMIC.".into()
        } else {
            format!("Preferenze inattive. Installazione non disponibile. {status}")
        };
        Self {
            title: version,
            detail,
            install,
            restore,
        }
    }

    pub fn launch(&self, action: Operation) -> Result<(), String> {
        let arg = match action {
            Operation::Install if self.install => "install",
            Operation::Restore if self.restore => "restore",
            _ => return Err("Operazione non disponibile. Aggiorna lo stato.".into()),
        };
        if !Path::new(DRIVER).is_file() {
            return Err("Progetto spostato. Ricompila l’app dalla nuova cartella.".into());
        }
        let mut child = Command::new("cosmic-term")
            .args(["--", "bash", DRIVER, arg])
            .spawn()
            .map_err(|e| format!("Impossibile aprire COSMIC Terminal. {e}"))?;
        std::thread::spawn(move || {
            let _ = child.wait();
        });
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs, path::PathBuf};
    fn fixture(name: &str) -> (tempfile::TempDir, Config, PathBuf) {
        let tmp = tempfile::Builder::new().prefix(name).tempdir().unwrap();
        let cfg = Config::with_custom_path(APP_ID, VERSION, tmp.path().into()).unwrap();
        let path = tmp.path().join("cosmic").join(APP_ID).join("v1").join(KEY);
        (tmp, cfg, path)
    }

    #[test]
    fn settings_round_trip_and_reset() {
        let (_dir, cfg, path) = fixture("gestures");
        assert_eq!(read(&cfg).unwrap(), Preferences::default());
        for f in [
            Feature::Adaptive,
            Feature::Apps,
            Feature::Dock,
            Feature::Overview,
            Feature::Lateral,
            Feature::Desktop,
            Feature::Enabled,
        ] {
            save(&cfg, Some((f, false))).unwrap();
        }
        let p = read(&cfg).unwrap();
        assert!(!p.enabled && !p.apps && !p.desktop_swipe && !p.overview);
        assert!(!p.adaptive && !p.dock && !p.overview_swipe);
        assert!(!p.capture(false, false) && !p.adaptive_apps());
        assert_eq!(save(&cfg, Some((Feature::Apps, true))).unwrap(), p);
        assert!(path.exists());
        save(&cfg, None).unwrap();
        assert_eq!(read(&cfg).unwrap(), Preferences::default());
    }

    #[test]
    fn separate_reader_observes_atomic_updates() {
        use std::{sync::mpsc, time::Duration};
        let (dir, writer, _) = fixture("watch");
        let reader = Config::with_custom_path(APP_ID, VERSION, dir.path().into()).unwrap();
        let (send, recv) = mpsc::channel();
        let _watcher = reader
            .watch(move |cfg, keys| {
                if keys.iter().any(|key| key == KEY) {
                    let _ = send.send(read(cfg).unwrap());
                }
            })
            .unwrap();
        let expected = save(&writer, Some((Feature::Enabled, false))).unwrap();
        let observed = recv.recv_timeout(Duration::from_secs(3)).unwrap();
        assert_eq!(observed, expected);
        assert!(!observed.enabled);
    }

    #[test]
    fn invalid_or_newer_file_is_preserved() {
        let (_dir, cfg, path) = fixture("invalid");
        for bad in ["***", "(future_option:true)"] {
            fs::write(&path, bad).unwrap();
            assert!(save(&cfg, Some((Feature::Enabled, false))).is_err());
            assert_eq!(fs::read_to_string(&path).unwrap(), bad);
        }
        fs::write(&path, "(enabled:false)").unwrap();
        let p = read(&cfg).unwrap();
        assert!(!p.enabled && p.overview && p.dock);
    }
}
