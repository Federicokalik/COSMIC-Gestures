// SPDX-License-Identifier: MIT
use crate::backend::root;
use std::{
    io::{BufRead, BufReader, Read},
    process::{Child, Command, Stdio},
    sync::mpsc::{self, Receiver},
    thread,
};

#[derive(Default, Debug, PartialEq, Eq, Clone, Copy)]
pub enum Gate {
    #[default]
    Locked,
    Terminal,
    Install,
    Update(u8),
    Launcher(u8),
    LauncherDeferred,
    Restart,
    Relogin,
    Ready,
    Deferred,
}

#[derive(Default)]
pub struct Browser {
    pub gate: Gate,
    pub label: String,
    token: Option<String>,
    pub worker: Option<Worker>,
    pub progress: Option<f32>,
}

pub struct Worker {
    child: Child,
    pub token: Option<String>,
    lines: Receiver<String>,
    output: thread::JoinHandle<String>,
}

impl Browser {
    pub fn token(&self) -> Option<String> {
        self.token.clone()
    }

    pub fn start(&mut self, token: Option<String>, defer: bool) -> Result<(), String> {
        if self.worker.is_some() {
            return Err("Operazione già in corso".into());
        }
        let mut cmd = Command::new("python3");
        cmd.arg(root().join("installer/cli.py"));
        if let Some(t) = &token {
            cmd.args(["download", t]);
        } else {
            cmd.arg("check");
            if defer {
                cmd.arg(self.token().ok_or("Versione mancante")?);
            }
            self.gate = Gate::Locked;
            self.token = None;
            self.label.clear();
        }
        let mut child = cmd
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| e.to_string())?;
        let stdout = child.stdout.take().unwrap();
        let mut stderr = child.stderr.take().unwrap();
        let (send, lines) = mpsc::channel();
        let output = thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                if send.send(line).is_err() {
                    break;
                }
            }
            let mut error = String::new();
            let _ = stderr.read_to_string(&mut error);
            error
        });
        self.progress = None;
        self.worker = Some(Worker {
            child,
            token,
            lines,
            output,
        });
        Ok(())
    }

    pub fn cancel(&mut self) {
        if let Some(mut worker) = self.worker.take() {
            let _ = worker.child.kill();
            let _ = worker.child.wait();
        }
    }

    fn line(&mut self, line: &str) {
        let mut parts = line.splitn(3, ' ');
        if let (Some(key), Some(flag), Some(label)) = (parts.next(), parts.next(), parts.next()) {
            if key == "progress" {
                if let (Ok(done), Ok(total)) = (flag.parse::<f32>(), label.parse::<f32>()) {
                    self.progress = (total > 0.).then(|| (done / total).clamp(0., 1.));
                }
            } else {
                self.gate = match flag {
                    "launcher-deferred" => Gate::LauncherDeferred,
                    n if n.starts_with("manager:") => match n[8..].parse() {
                        Ok(n) => Gate::Launcher(n),
                        Err(_) => return,
                    },
                    "install" => Gate::Install,
                    "ready" => Gate::Ready,
                    "deferred" => Gate::Deferred,
                    "relogin" => Gate::Relogin,
                    _ => match flag.strip_prefix("update:").and_then(|n| n.parse().ok()) {
                        Some(n) => Gate::Update(n),
                        None => return,
                    },
                };
                self.label = label.into();
                self.token = Some(key.into());
            }
        }
    }

    pub fn tick(&mut self) -> Option<Result<Option<String>, String>> {
        let mut w = self.worker.take()?;
        if w.token.is_some() {
            for line in w.lines.try_iter() {
                self.line(&line);
            }
        }
        match w.child.try_wait() {
            Ok(None) => {
                self.worker = Some(w);
                None
            }
            Err(e) => Some(Err(e.to_string())),
            Ok(Some(status)) => {
                let err = w.output.join().unwrap_or_default();
                if status.success() {
                    for line in w.lines.try_iter() {
                        self.line(&line);
                    }
                    Some(Ok(w.token))
                } else {
                    Some(Err(err.trim().to_owned()))
                }
            }
        }
    }
}

impl Drop for Browser {
    fn drop(&mut self) {
        self.cancel();
    }
}

#[test]
fn activation_messages() {
    let mut b = Browser::default();
    assert_eq!(b.gate, Gate::Locked);
    b.line("a update:0 Nightly");
    assert_eq!(b.gate, Gate::Update(0));
    b.line("progress 3 4");
    assert_eq!(b.progress, Some(0.75));
    b.line("a deferred Nightly");
    assert_eq!(b.gate, Gate::Deferred);
}
