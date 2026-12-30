# COSMIC Gestures 0.9 · Nightly

Il gestore configura le gesture a tre dita di COSMIC. Le preferenze valgono per il singolo utente. Attivare il tweak sostituisce il pacchetto di sistema `cosmic-comp` per tutti gli utenti.

## Installazione

Da una sessione COSMIC, esegui il comando senza sudo.

```bash
curl -fsSL https://raw.githubusercontent.com/Federicokalik/COSMIC-Gestures/main/install.sh | bash
```

Per aggiornare il launcher, ripeti lo stesso comando oppure scegli **Gestione → Aggiorna gestore**. Se il pulsante manca, usa il comando per il primo aggiornamento. Conferma nel terminale e riapri l’app. Per il solo gestore non serve uscire dalla sessione. Se una build aggiorna entrambi i componenti, i tre rinvii sono condivisi.

Conferma l’installazione del gestore, poi apri **COSMIC Gestures** dal menu delle applicazioni. Il compositor rimane invariato finché non confermi la sostituzione nel terminale.

## Prima attivazione

1. All’avvio il gestore verifica automaticamente la versione compatibile più recente, incluse le Nightly. La prima installazione è obbligatoria per accedere alle preferenze.
2. Controlla la distribuzione e la versione, quindi scegli **Scarica e installa**. Puoi annullare il download.
3. Leggi il riepilogo in COSMIC Terminal. Il gestore blocca l’installazione se manca il pacchetto precedente esatto o se le verifiche falliscono.
4. Dopo la conferma salva il lavoro, esci dalla sessione e accedi di nuovo. Per le successive modifiche alle preferenze basta iniziare un nuovo gesto.

## Aggiornamenti

Se è già attiva una versione precedente verificata, scegli **Aggiorna ora** oppure **Rimanda**. Hai tre rinvii per utente e per build. Ogni rinvio vale fino alla riapertura del gestore o alla prossima verifica manuale. Esauriti i rinvii, aggiorna e accedi nuovamente a COSMIC per modificare le preferenze. Se la verifica online fallisce, le preferenze restano bloccate. Il ripristino offline resta disponibile.

Il catalogo è firmato. Una Nightly supera i controlli automatici ma può ancora presentare problemi grafici. La promozione a stabile richiede l’approvazione del manutentore.

Su Arch conserva il pacchetto originale nella cache di Pacman. Su Pop!_OS e Fedora il gestore può cercare la revisione esatta nei repository prima della sostituzione. Evita di installare direttamente il pacchetto del compositor.

Su Debian, Ubuntu e derivate la compatibilità è teorica e non testata. Segnala eventuali [problemi](https://github.com/Federicokalik/COSMIC-Gestures/issues) indicando sistema, versioni e passaggi per riprodurli.

## Interruttori

Le impostazioni sono salvate in `~/.config/cosmic/io.github.Federicokalik.CosmicGestures/v1/gestures`, oppure sotto `XDG_CONFIG_HOME`. Con il compositor 0.9 le modifiche vengono lette al gesto successivo. Il gesto già iniziato conserva le impostazioni precedenti.

- **Gesture a tre dita** disattiva tutte le azioni a tre dita del progetto. Le quattro dita continuano a funzionare. Restano installate le modifiche grafiche del compositor.
- **Cambia spazio di lavoro** controlla gli swipe laterali dal desktop. **Cambia spazio nella panoramica** controlla quelli dalla panoramica e dalla griglia.
- **Mostra gli spazi di lavoro** controlla gli swipe verticali. **Griglia delle applicazioni** abilita il secondo swipe. **Apri subito le app negli spazi vuoti** abilita il comportamento adattivo anche quando cambi spazio.
- **Mostra il dock gradualmente** controlla l'animazione del dock nascosto. Il pulsante Applicazioni sul dock e l'orientamento degli spazi sono opzioni separate dell'installer da terminale, `--dock` e `--horizontal`.
- **Reimposta** riattiva tutti gli interruttori. Le scelte subordinate vengono conservate mentre il controllo principale è disattivato. **Aggiorna** rilegge lo stato del pacchetto e le preferenze.

## Ripristino

Per tornare al pacchetto precedente, premi **Aggiorna** e poi **Ripristina**. Se prima avevi la v8, tornerai alla v8. Il gestore conserva i backup delle installazioni avviate dall'app in `~/.local/share/cosmic-gestures/manager/`, oppure sotto `XDG_DATA_HOME`. Per gli aggiornamenti manuali serve la rispettiva cartella di ripristino.

Da una console TTY usa `cosmic-gestures-restore` con lo stesso utente, anche senza rete. Da un checkout usa `python3 installer/cli.py restore`. Mantieni installato il gestore fino al ripristino.

Per i backup storici del gestore Arch usa il comando seguente dalla radice del progetto.

```bash
bash cosmic-gestures.sh --rollback "${XDG_DATA_HOME:-$HOME/.local/share}/cosmic-gestures/manager/current"
```

La versione e il binario devono corrispondere al backup. Se Pacman ha nel frattempo aggiornato COSMIC, verifica i pacchetti della distribuzione prima di procedere. Dopo il ripristino accedi nuovamente alla sessione.

## Sviluppo

Per compilare il gestore e usare una copia locale consulta la [guida di sviluppo](../docs/development.md).
