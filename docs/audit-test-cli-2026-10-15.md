# Audit del sistema di test — cosa dicono gli agenti che l'hanno usato

15/10/2026. Due agenti intervistati (conversazioni "Audit LearnFlow e Test" e "Recupero Task
Fallito"), con il vincolo di rispondere e fermarsi, senza toccare file né lanciare comandi.
**17 punti**, raggruppati qui in 6 temi. È l'input della fase 1.

---

## In una riga

Il CLI orchestra bene quello che sta **prima** e **intorno** a un run (creare l'istanza,
sincronizzare, remotizzare, lanciare, mostrare lo stato) ed è **cieco sul ciclo di vita del
run**: freschezza dell'ambiente, avanzamento, ciclo corto, stop, raccolta dei risultati.
Tutti i workaround nascono lì.

---

## Tema 1 — L'ambiente di test mente quando è vecchio

- Dopo `moodle sync` (o un cambio plugin) la `behat.yml` resta stale e i run **mentono**:
  "No specifications found", "step already defined", "undefined". A mano: `rm behat.yml` +
  `util_single_run.php --enable`, oppure `init.php` quando l'ambiente dice "initialised for a
  different version". **Dichiarata causa n.1 dei fallimenti.**
- `init` fallisce con "This is not a behat test site" se il payload porta un `wwwroot`
  diverso da quello del sito: va rifatto senza `wwwroot`, che poi va messo solo al run.
- `behat_increasetimeout` e le altre leve d'ambiente sono state messe a mano nelle
  `config.php` delle istanze.

Manca: che `sync` invalidi la config, o che `test` rilevi lo staleness (mtime dei plugin vs
config) e **rigeneri da sé**; un'opzione per le impostazioni di prova (timeout, viewport,
profilo).

## Tema 2 — Il ciclo corto non è un comando

- `moodle test` fa sempre **tutta** la suite. Per un singolo feature o una singola classe
  bisogna conoscere `run.php --feature=` e l'invocazione phpunit interna, più il layout
  `/public`.
- `run.php --feature` **non trova** le feature fuori dallo split installato ("No
  specifications found"): per il gate D-110 si è dovuto rifare l'init con `--parallel=2`.
- `moosh` è dev-only: non si riesce a **leggere il tema attivo** del sito di test.

Manca: `test --feature` / `--filter`, `config get/set` anche su testing, eseguire una feature
singola **senza reinstallare lo split**.

## Tema 3 — Avanzamento e controllo dei job

- `job log` è bufferizzato: per un run da 500 scenari non arriva nulla fino alla fine. Un
  agente ha usato la CPU del container Selenium come proxy di "è vivo?" — sbagliato: un
  browser in stallo brucia CPU uguale.
- Nessun modo di **fermare** un job: `job` ha start/list/status/log e basta.
- `job list` è per contesto e gli id non portano il nome dell'istanza: ogni status richiede
  `--docker-context` + id.

Manca: `job tail` con contatore (N scenari, M falliti), `job stop`, **una tabella unica
cross-context** con l'istanza in colonna.

## Tema 4 — I risultati non sono un dato

- I risultati vivono nei **log grezzi**, con dentro gli HTML dump; la tabella per il cliente
  è stata ricostruita a mano.
- Stessa richiesta, indipendente, dall'altro agente: un `job report <id>` in JSON con
  scenari, passati/falliti/saltati e firme d'errore.

Manca: un risultato **strutturato** per job, più l'export JUnit.

## Tema 5 — Errori silenziosi in ingresso

- Le forme del nome plugin sono tre (`format_learnflow`, `course/format/learnflow`,
  `format/learnflow`): una forma non valida **crea in silenzio una copia doppia del plugin su
  un percorso sbagliato**. Ha inquinato un pomeriggio.
- `up <istanza> -v 502 -t -p 8507` ha creato un'istanza **senza plugin**, e l'errore è
  arrivato dopo ("is not a plugin of instance"); su istanza esistente non dice che l'ambiente
  Behat va reinstallato.
- `--BEHAT_OPTION` deve stare **prima** di `--feature` e l'help non lo dice.

Manca: rifiutare i path che non sono location plugin valide (o normalizzare con avviso),
validare le precondizioni dentro `up`.

## Tema 6 — Le celle device costruite a mano

- Payload `MOODLE_CLI_CELL` via `sh -c`, blocco cella appeso a `config.php` a mano, `base_url`
  riscritto col sed perché `http://webserver` non è risolvibile dal device, `adb reverse` a
  mano, `moodle publish` per windows.
- Il driver di un device tiene **una sessione alla volta**: due run concorrenti muoiono con
  "Could not close connection". Il CLI chiude le sessioni stale ma **non serializza** i run
  sullo stesso device.
- L'instabilità degli AVD non è colpa del CLI, ma non c'è un watchdog che li riporti su o
  avvisi in modo utile ("There are no devices online" è arrivato come errore Behat generico).

**Nota.** Con la decisione del 15/10 i device escono dall'automazione, quindi questa parte si
chiude in fase 6. Resta valido un pezzo: il bisogno di **serializzare i run che condividono
una risorsa a sessione unica** è la stessa cosa della prenotazione per **slot** (regola 4). E
i tre comandi che, secondo l'agente, avrebbero risparmiato più tempo (cella come comando
unico, sequenziale + lock, report in struttura dati) restano tre indicatori di cosa vuol dire
"un comando solo".

---

## Cosa funziona e non va toccato

- **`fleet`**: dichiara cosa la macchina può fare e **perché no**. Elimina le ipotesi.
- **`job start/status/log`** solidi anche su contesti remoti; delega SSH senza sorprese.
- **Messaggi d'errore sulle precondizioni** precisi e azionabili. Metro di stile citato
  dall'agente: l'errore di Gas Mask ("do not fight gas mask, try availablehost") — quel tono
  va bene ovunque.

---

## Cosa cambia nel piano

Quattro regole nuove (§ Regole) più una clausola dentro la regola 1:

| # | Regola | Nasce da |
|---|---|---|
| **R9** | **L'ambiente non mente.** Prima di eseguire, il CLI verifica che l'ambiente di prova corrisponda al codice (config Behat, versione, plugin montati) e lo **rigenera da sé**. Un run non parte su un ambiente vecchio, e "zero scenari" non è mai un successo. | Tema 1, Tema 3 |
| **R10** | **Il ciclo corto è un comando.** Un singolo scenario, o una singola classe, si lancia con un comando documentato. Le impostazioni di prova dell'istanza (profilo, timeout, viewport) si leggono e si scrivono dal CLI, anche sulle istanze testing. | Tema 2 |
| **R11** | **Si vede e si ferma.** Ogni job dichiara l'avanzamento mentre gira e si può fermare. | Tema 3 |
| **R12** | **I risultati sono dati.** Ogni job produce un risultato strutturato, non solo un log: scenari, esiti, firme d'errore. Il report leggibile è la sua resa, non la sua unica forma. | Tema 4 |
| R1+ | La porta unica **rifiuta in modo esplicito** quello che non capisce (nomi plugin, argomenti, precondizioni): mai una correzione silenziosa. | Tema 5 |
