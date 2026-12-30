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
        if let Some(worker) = &self.browser.worker {
            let label = if worker.token.is_some() {
                "Download e verifica"
            } else {
                "Ricerca release"
            };
            maintenance = maintenance
                .add(builder(label).control(button::standard("Annulla").on_press(Message::Abort)));
            if let Some(progress) = self.browser.progress {
                maintenance = maintenance
                    .add(widget::text::body(format!("{:.0}%", progress * 100.)))
                    .add(widget::determinate_linear(progress));
            } else {
                maintenance = maintenance.add(widget::indeterminate_linear());
            }
        } else {
            maintenance = maintenance.add(
                builder("Release disponibili")
                    .control(button::standard("Cerca su GitHub").on_press(Message::Browse)),
            );
            if !self.browser.labels.is_empty() {
                maintenance = maintenance.add(widget::dropdown(
                    self.browser.labels.as_slice(),
                    self.browser.selected,
                    Message::Select,
                ));
                maintenance = maintenance.add(
                    button::suggested("Scarica e installa").on_press_maybe(
                        (self.system.install && self.browser.token().is_some())
                            .then_some(Message::Ask(Operation::Install)),
                    ),
                );
            }
        }
        if self.system.restore && self.browser.worker.is_none() {
            maintenance = maintenance.add(
                builder("Torna al pacchetto precedente")
                    .description("Usa il backup creato dal gestore. Le preferenze restano salvate.")
                    .control(
                        button::destructive("Ripristina")
                            .on_press(Message::Ask(Operation::Restore)),
                    ),
            );
        }

        maintenance.into()
    }
}
