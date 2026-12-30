// SPDX-License-Identifier: MIT
mod backend;
#[path = "../../compositor/overlay/src/input/gestures/preferences.rs"]
pub mod preferences;
mod releases;
mod ui;

use backend::{Feature, Operation, System};
use cosmic::iced::{Length, Size};
use cosmic::prelude::*;
use cosmic::widget::{
    self, button,
    settings::{item::builder, section},
};
use cosmic::{Core, app, executor};
use preferences::Preferences;
use releases::Gate;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    if std::env::args().nth(1).as_deref() == Some("--status") {
        let system = System::inspect();
        println!("{}\n{}", system.title, system.detail);
        return Ok(());
    }
    app::run::<Manager>(app::Settings::default().size(Size::new(740., 740.)), ())?;
    Ok(())
}

#[derive(Clone, Debug)]
enum Message {
    Toggle(Feature, bool),
    Reload,
    Defer,
    Tick,
    Abort,
    Ask(Operation),
    Confirm,
    Cancel,
}

struct Manager {
    core: Core,
    prefs: Preferences,
    system: System,
    notice: String,
    writable: bool,
    confirm: Option<Operation>,
    browser: releases::Browser,
}

impl Manager {
    fn check(&mut self, defer: bool) {
        self.writable = false;
        self.confirm = None;
        self.notice = self.browser.start(None, defer).err().unwrap_or_default();
    }

    fn unlocked(&self) -> bool {
        matches!(
            self.browser.gate,
            Gate::Ready | Gate::Deferred | Gate::LauncherDeferred
        ) && self.browser.worker.is_none()
    }

    fn load(&mut self) {
        match backend::config().and_then(|cfg| backend::read(&cfg)) {
            Ok(prefs) => {
                self.prefs = prefs;
                self.writable = true;
                self.notice.clear();
            }
            Err(err) => {
                self.writable = false;
                self.notice =
                    format!("Preferenze non leggibili. Correggi il file e aggiorna. {err}");
            }
        }
    }

    fn save(&mut self, change: Option<(Feature, bool)>) {
        match backend::config().and_then(|cfg| backend::save(&cfg, change)) {
            Ok(prefs) => {
                self.prefs = prefs;
                self.notice.clear();
            }
            Err(err) => {
                self.writable = false;
                self.notice = format!("Salvataggio non riuscito. Aggiorna per riprovare. {err}");
            }
        }
    }
}

impl cosmic::Application for Manager {
    type Executor = executor::Default;
    type Flags = ();
    type Message = Message;
    const APP_ID: &'static str = preferences::APP_ID;

    fn core(&self) -> &Core {
        &self.core
    }
    fn core_mut(&mut self) -> &mut Core {
        &mut self.core
    }

    fn init(core: Core, _: ()) -> (Self, app::Task<Message>) {
        let mut this = Self {
            core,
            system: System::inspect(),
            prefs: Preferences::default(),
            writable: false,
            notice: String::new(),
            confirm: None,
            browser: Default::default(),
        };
        this.check(false);
        this.set_header_title("COSMIC Gestures".into());
        let task = if let Some(id) = this.core.main_window_id() {
            this.set_window_title("COSMIC Gestures".into(), id)
        } else {
            app::Task::none()
        };
        (this, task)
    }

    fn subscription(&self) -> cosmic::iced::Subscription<Message> {
        if self.browser.worker.is_some() {
            cosmic::iced::time::every(std::time::Duration::from_millis(100)).map(|_| Message::Tick)
        } else {
            cosmic::iced::Subscription::none()
        }
    }

    fn update(&mut self, message: Message) -> app::Task<Message> {
        match message {
            Message::Defer
                if matches!(self.browser.gate, Gate::Update(1..) | Gate::Launcher(1..)) =>
            {
                self.check(true)
            }
            Message::Defer => (),
            Message::Abort => {
                self.browser.cancel();
                self.notice = "Operazione annullata".into();
            }
            Message::Tick => {
                if let Some(result) = self.browser.tick() {
                    self.notice = match result {
                        Ok(Some(token)) => self
                            .system
                            .launch(Operation::Install, Some(&token))
                            .err()
                            .unwrap_or_else(|| {
                                self.browser.gate = Gate::Terminal;
                                self.writable = false;
                                "Download verificato. Conferma nel terminale, poi premi Verifica."
                                    .into()
                            }),
                        Ok(None) if self.browser.token().is_none() => {
                            "Nessuna build compatibile. Le preferenze restano salvate.".into()
                        }
                        Ok(None) => {
                            if self.unlocked() {
                                self.load();
                            }
                            std::mem::take(&mut self.notice)
                        }
                        Err(e) => format!("Operazione non riuscita. {e}"),
                    };
                }
            }
            Message::Toggle(field, value) if self.writable && self.unlocked() => {
                self.save(Some((field, value)))
            }
            Message::Toggle(..) => (),
            Message::Reload => {
                self.system = System::inspect();
                self.check(false);
            }
            Message::Ask(action) => {
                if self.browser.worker.is_none()
                    && match action {
                        Operation::Defaults => self.unlocked() && self.writable,
                        Operation::Install => matches!(
                            self.browser.gate,
                            Gate::Install | Gate::Update(_) | Gate::Deferred
                        ),
                        Operation::Launcher => true,
                        Operation::Restore => self.system.restore,
                    }
                {
                    self.confirm = Some(action);
                }
            }
            Message::Cancel => self.confirm = None,
            Message::Confirm => match self.confirm.take() {
                Some(Operation::Defaults) if self.writable && self.unlocked() => self.save(None),
                Some(Operation::Install) => {
                    if let Some(token) = self.browser.token() {
                        self.notice = self
                            .browser
                            .start(Some(token), false)
                            .err()
                            .unwrap_or_default();
                    }
                }
                Some(Operation::Defaults) => (),
                Some(Operation::Launcher) => {
                    self.browser.gate = Gate::Restart;
                    self.writable = false;
                    self.notice = self
                        .system
                        .launch(Operation::Launcher, None)
                        .err()
                        .unwrap_or_default();
                }
                Some(action) => {
                    self.browser.gate = Gate::Terminal;
                    self.writable = false;
                    self.notice = match self.system.launch(action, None) {
                        Ok(()) => {
                            "Segui le istruzioni nel terminale. Al termine premi Verifica.".into()
                        }
                        Err(e) => format!("Operazione non riuscita. {e}"),
                    }
                }
                None => (),
            },
        }
        app::Task::none()
    }

    fn view(&self) -> Element<'_, Message> {
        if !self.unlocked() {
            return self.activation();
        }
        let p = self.prefs;
        let switch = |field: Feature, title: &'static str, desc: &'static str, checked: bool| {
            let active = self.writable && field.available(p);
            builder(title).description(desc).toggler_maybe(
                checked && active,
                active.then_some(move |value| Message::Toggle(field, value)),
            )
        };
        let status = section().add(
            builder(self.system.title.clone())
                .description(self.system.detail.clone())
                .control(button::standard("Verifica").on_press(Message::Reload)),
        );
        let general = section()
            .title("Touchpad")
            .add(switch(
                Feature::Enabled,
                "Gesture a tre dita",
                "Le gesture a quattro dita di COSMIC restano disponibili.",
                p.enabled,
            ))
            .add(switch(
                Feature::Desktop,
                "Cambia spazio di lavoro",
                "Scorri a destra o a sinistra dal desktop.",
                p.desktop_swipe,
            ));
        let overview = section()
            .title("Panoramica")
            .add(switch(
                Feature::Overview,
                "Mostra gli spazi di lavoro",
                "Scorri verso l’alto per aprire la panoramica e verso il basso per tornare.",
                p.overview,
            ))
            .add(switch(
                Feature::Apps,
                "Griglia delle applicazioni",
                "Scorri di nuovo verso l’alto per vedere tutte le app.",
                p.apps,
            ))
            .add(switch(
                Feature::Adaptive,
                "Apri subito le app negli spazi vuoti",
                "Vale anche quando cambi spazio scorrendo di lato.",
                p.adaptive,
            ))
            .add(switch(
                Feature::Lateral,
                "Cambia spazio nella panoramica",
                "Scorri di lato anche dalla griglia delle app.",
                p.overview_swipe,
            ))
            .add(switch(
                Feature::Dock,
                "Mostra il dock gradualmente",
                "Se il dock è nascosto, fallo comparire mentre le finestre si riducono.",
                p.dock,
            ));
        let content = widget::column::with_capacity(6)
            .spacing(16)
            .padding(20)
            .push(status)
            .push_maybe((!self.notice.is_empty()).then(|| widget::text::body(&self.notice)))
            .push(general)
            .push(overview)
            .push(self.maintenance());
        widget::scrollable(content).height(Length::Fill).into()
    }

    fn on_escape(&mut self) -> app::Task<Message> {
        self.confirm = None;
        app::Task::none()
    }

    fn dialog(&self) -> Option<Element<'_, Message>> {
        let (title, body, accept) = match self.confirm? {
            Operation::Defaults => (
                "Reimpostare le preferenze?",
                "Tutti gli interruttori verranno riattivati. Il pacchetto installato resterà invariato.",
                button::suggested("Reimposta"),
            ),
            Operation::Install => (
                self.browser.label.as_str(),
                "Il gestore scaricherà e verificherà il pacchetto. Dopo il backup, conferma la sostituzione nel terminale. Salva il lavoro e accedi di nuovo dopo l’installazione.",
                button::suggested("Scarica"),
            ),
            Operation::Launcher => (
                "Aggiornare il gestore?",
                "COSMIC Terminal verificherà la versione più recente e chiederà conferma prima di installarla. Poi chiudi e riapri COSMIC Gestures. Il compositor resterà invariato.",
                button::suggested("Apri terminale"),
            ),
            Operation::Restore => (
                "Ripristinare il compositor precedente?",
                "Il terminale verificherà il pacchetto salvato e chiederà conferma. Se usavi già le gesture v8, tornerai a quella versione. Accedi di nuovo al termine.",
                button::destructive("Apri terminale"),
            ),
        };
        Some(
            widget::dialog()
                .title(title)
                .body(body)
                .primary_action(accept.on_press(Message::Confirm))
                .secondary_action(button::standard("Annulla").on_press(Message::Cancel))
                .into(),
        )
    }
}

#[cfg(test)]
mod ui_tests;
