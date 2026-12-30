// SPDX-License-Identifier: MIT
use super::*;

impl Manager {
    pub(super) fn maintenance(&self) -> Element<'_, Message> {
        let p = self.prefs;
        let mut maintenance = section().title("Gestione").add(
            builder("Preferenze iniziali")
                .description("Riattiva tutte le gesture del progetto.")
                .control(
                    button::standard("Reimposta").on_press_maybe(
                        (self.writable && p != Preferences::default())
                            .then_some(Message::Ask(Operation::Defaults)),
                    ),
                ),
        );
        if self.browser.gate == Gate::Deferred {
            maintenance = maintenance.add(
                builder("Aggiornamento rimandato")
                    .description(self.browser.label.clone())
                    .control(
                        button::suggested("Aggiorna ora")
                            .on_press(Message::Ask(Operation::Install)),
                    ),
            );
        }
        maintenance = maintenance.add(
            builder("Gestore COSMIC Gestures")
                .description(if self.browser.gate == Gate::LauncherDeferred {
                    "Aggiornamento rimandato"
                } else {
                    "Controlla la versione del gestore su GitHub."
                })
                .control(
                    button::standard("Aggiorna gestore")
                        .on_press(Message::Ask(Operation::Launcher)),
                ),
        );
        if let Some(button) = self.restore_button() {
            maintenance = maintenance.add(button);
        }
        maintenance.into()
    }

    fn restore_button(&self) -> Option<Element<'_, Message>> {
        (self.system.restore && self.browser.worker.is_none()).then(|| {
            button::destructive("Ripristina backup")
                .on_press(Message::Ask(Operation::Restore))
                .into()
        })
    }

    pub(super) fn activation(&self) -> Element<'_, Message> {
        let mut content = widget::column::with_capacity(10)
            .spacing(16)
            .padding(28)
            .push(widget::text::title3("COSMIC Gestures"))
            .push(widget::text::body(&self.system.title));
        if let Some(worker) = &self.browser.worker {
            content = content.push(widget::text::body(if worker.token.is_some() {
                "Download e verifica del pacchetto…"
            } else {
                "Verifica della versione compatibile più recente…"
            }));
            if let Some(progress) = self.browser.progress {
                content = content
                    .push(widget::determinate_linear(progress))
                    .push(widget::text::body(format!("{:.0}%", progress * 100.)));
            } else {
                content = content.push(widget::indeterminate_linear());
            }
            content = content.push(button::standard("Annulla").on_press(Message::Abort));
        } else {
            let (title, detail) = match self.browser.gate {
                Gate::Launcher(_) => (
                    "Aggiorna COSMIC Gestures",
                    "È disponibile una nuova versione del gestore. Dopo l’aggiornamento chiudi e riapri l’app.",
                ),
                Gate::Restart => (
                    "Riapri COSMIC Gestures",
                    "Completa l’aggiornamento nel terminale, poi chiudi e riapri l’app. Non serve uscire dalla sessione.",
                ),
                Gate::Terminal => (
                    "Completa l’operazione nel terminale",
                    "Dopo la sostituzione del pacchetto salva il lavoro, esci dalla sessione e accedi di nuovo.",
                ),
                Gate::Install => (
                    "Prima installazione",
                    "Per usare le gesture devi installare il compositor modificato. Conferma nel terminale, poi esci dalla sessione e accedi di nuovo.",
                ),
                Gate::Update(0) => (
                    "Aggiornamento richiesto",
                    "Hai esaurito i rinvii. Aggiorna il compositor e accedi di nuovo per aprire le preferenze.",
                ),
                Gate::Update(_) => (
                    "Aggiornamento disponibile",
                    "Puoi aggiornare ora o continuare con la versione attiva fino alla prossima apertura del gestore.",
                ),
                Gate::Relogin => (
                    "Attivazione in attesa",
                    "Il compositor installato non risulta attivo. Salva il lavoro, esci dalla sessione e accedi di nuovo a COSMIC.",
                ),
                _ => ("Preferenze bloccate", "Verifica la connessione e riprova."),
            };
            content = content
                .push(widget::text::title4(title))
                .push(widget::text::body(detail))
                .push(widget::text::body(&self.browser.label))
                .push(widget::text::body(&self.notice));
            if matches!(self.browser.gate, Gate::Install | Gate::Update(_)) && self.system.install {
                content = content.push(
                    button::suggested(if self.browser.gate == Gate::Install {
                        "Scarica e installa"
                    } else {
                        "Aggiorna ora"
                    })
                    .on_press(Message::Ask(Operation::Install)),
                );
            }
            if matches!(self.browser.gate, Gate::Launcher(_) | Gate::Locked) {
                content = content.push(
                    button::suggested("Aggiorna gestore")
                        .on_press(Message::Ask(Operation::Launcher)),
                );
            }
            if let Gate::Update(n @ 1..) | Gate::Launcher(n @ 1..) = self.browser.gate {
                content = content.push(
                    button::standard(format!("Rimanda · {n} disponibili")).on_press(Message::Defer),
                );
            }
            if self.browser.gate != Gate::Restart {
                content = content.push(button::standard("Verifica").on_press(Message::Reload));
            }
            content = content.push_maybe(self.restore_button());
        }
        widget::scrollable(content).height(Length::Fill).into()
    }
}
