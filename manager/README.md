# COSMIC Gestures per COSMIC 1.12.0

Il gestore è scritto in Rust con libcosmic. È un’app di configurazione. Puoi chiuderla dopo aver salvato le preferenze.

## Avvio

Dalla radice del progetto, se esiste già il binario, basta eseguire il secondo comando.

```bash
cargo build --locked --manifest-path manager/Cargo.toml -j 2
./manager/target/debug/cosmic-gestures
```

Per aggiungerlo alle applicazioni del tuo utente, esegui `python3 manager/menu.py`. Per rimuovere solo la voce dal menu usa `python3 manager/menu.py --remove`. Il collegamento punta alla build locale. Se sposti il progetto, rimuovi il collegamento prima di spostarlo, poi ricompila e registralo di nuovo. Il gestore richiede questa cartella per aprire il programma di installazione.

## Prima attivazione

Con la v8 gli interruttori salvano le preferenze per il prossimo aggiornamento. **Installa** apre una conferma e poi COSMIC Terminal. Lo script controlla la distribuzione, la versione e la disponibilità di una copia esatta del pacchetto in uso. Compila con due processi e chiede conferma tramite Pacman. Sono necessari una distribuzione Arch compatibile, `base-devel`, Python 3, Rust, Git, COSMIC Terminal e le dipendenze indicate nel [PKGBUILD](../packaging/arch/PKGBUILD). Accedi nuovamente a COSMIC al termine. Non serve riavviare il PC.

Se il pacchetto attuale manca nella cache di Pacman, il gestore cerca anche `build/rollback/cosmic-comp-<versione>-x86_64.pkg.tar.zst` nella radice del progetto. Usa esclusivamente un archivio fidato. La versione comprende l'eventuale epoch. Questo file locale è escluso da Git. In alternativa, usa l'installazione da terminale documentata nel [README](../README.md) con `--rollback-package` e conserva la directory di lavoro scelta.

## Interruttori

Le impostazioni sono salvate in `~/.config/cosmic/io.github.Federicokalik.CosmicGestures/v1/gestures`, oppure sotto `XDG_CONFIG_HOME`. Con il compositor 0.9 le modifiche vengono lette al gesto successivo. Il gesto già iniziato conserva le impostazioni precedenti.

- **Gesture a tre dita** disattiva tutte le azioni a tre dita del progetto. Le quattro dita continuano a funzionare. Restano installate le modifiche grafiche del compositor.
- **Cambia spazio di lavoro** controlla gli swipe laterali dal desktop. **Cambia spazio nella panoramica** controlla quelli dalla panoramica e dalla griglia.
- **Mostra gli spazi di lavoro** controlla gli swipe verticali. **Griglia delle applicazioni** abilita il secondo swipe. **Apri subito le app negli spazi vuoti** abilita il comportamento adattivo anche quando cambi spazio.
- **Mostra il dock gradualmente** controlla l'animazione del dock nascosto. Il pulsante Applicazioni sul dock e l'orientamento degli spazi sono opzioni separate dell'installer da terminale, `--dock` e `--horizontal`.
- **Reimposta** riattiva tutti gli interruttori. Le scelte subordinate vengono conservate mentre il controllo principale è disattivato. **Aggiorna** rilegge lo stato del pacchetto e le preferenze.

## Ripristino

Per tornare al pacchetto precedente, premi **Aggiorna** e poi **Ripristina**. Se prima avevi la v8, tornerai alla v8. Il gestore conserva i backup delle installazioni avviate dall'app in `~/.local/share/cosmic-gestures/manager/`, oppure sotto `XDG_DATA_HOME`. Per gli aggiornamenti manuali serve la rispettiva cartella di ripristino.

Anche da una console TTY, dalla radice di questo progetto puoi eseguire il comando seguente per ripristinare l'ultimo pacchetto salvato dal gestore.

```bash
bash cosmic-gestures.sh --rollback "${XDG_DATA_HOME:-$HOME/.local/share}/cosmic-gestures/manager/current"
```

La versione e il binario devono corrispondere al backup. Se Pacman ha nel frattempo aggiornato COSMIC, verifica i pacchetti della distribuzione prima di procedere. Dopo il ripristino accedi nuovamente alla sessione.

## Sviluppo

Apri la cartella che contiene `AGENTS.md` in Codex o Claude Code. Segui la [guida per lo sviluppo](../AGENTS.md) per rigenerare e collaudare la patch. La versione 0.9 è sperimentale. La schermata qui sotto è prodotta dai test con il renderer di libcosmic, con dati di esempio per la v8.

![Preferenze di COSMIC Gestures](../docs/screenshots/manager.png)
