// SPDX-License-Identifier: MIT
use crate::backend::root;
use std::{
    io::{BufRead, BufReader, Read},
    process::{Child, Command, Stdio},
    sync::mpsc::{self, Receiver},
    thread,
};

#[derive(Default)]
pub struct Browser {
    pub labels: Vec<String>,
    pub choices: Vec<Option<String>>,
    pub selected: Option<usize>,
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
        self.choices.get(self.selected?).cloned().flatten()
    }

    pub fn start(&mut self, token: Option<String>) -> Result<(), String> {
        if self.worker.is_some() {
            return Err("Operazione già in corso".into());
        }
        let mut cmd = Command::new("python3");
        cmd.arg(root().join("installer/cli.py"));
        if let Some(t) = &token {
            cmd.args(["download", t]);
        } else {
            cmd.arg("list");
            self.labels.clear();
            self.choices.clear();
            self.selected = None;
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
                if flag == "1" && self.selected.is_none() {
                    self.selected = Some(self.labels.len());
                }
                self.labels.push(label.into());
                self.choices.push((flag == "1").then(|| key.into()));
            }
        }
    }

    pub fn tick(&mut self) -> Option<Result<Option<String>, String>> {
        let mut w = self.worker.take()?;
        for line in w.lines.try_iter() {
            self.line(&line);
        }
        match w.child.try_wait() {
            Ok(None) => {
                self.worker = Some(w);
                None
            }
            Err(e) => Some(Err(e.to_string())),
            Ok(Some(status)) => {
                let err = w.output.join().unwrap_or_default();
                for line in w.lines.try_iter() {
                    self.line(&line);
                }
                if status.success() {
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
fn newest_compatible_including_preview() {
    let mut b = Browser::default();
    b.line("a 0 Incompatibile");
    b.line("b 1 Prerelease");
    b.line("c 1 Stabile");
    assert_eq!(b.token().as_deref(), Some("b"));
    b.line("progress 3 4");
    assert_eq!(b.progress, Some(0.75));
    b.selected = Some(0);
    assert!(b.token().is_none());
}
