# Piano — farm di test Moodle, solo Docker

Autore: Joanna. Data: 15/10/2026. Stato: **regole approvate da Mattia**, in esecuzione.
Input dell'audit: `docs/audit-test-cli-2026-10-15.md`.

---

## 1. Obiettivo

Un solo comando lancia i test. Il CLI `moodle` decide da sé quante e quali risorse usare,
le prepara, esegue, raccoglie i risultati e ripulisce. Nessun file nella home, nessun
passaggio a mano. La macchina viene saturata restando entro le sue capacità, non oltre.

---

## 2. Vocabolario

| Termine | Significato |
|---|---|
| **Istanza** | una copia di Moodle in Docker. Il "palazzo". |
| **Slot** | un sito di prova dentro un'istanza, con database e cartella propri. La "stanza". |
| **Postazione** | slot in uso, cioè un test che gira adesso. |
| **Pool caldo** | gli slot già preparati e pronti a partire. |
| **Job** | un lavoro che il CLI lancia e sorveglia: un test, una suite, un controllo. |

---

## 3. Le regole

**R1. Una sola porta d'ingresso.** I test si lanciano solo con il comando `moodle`. Nessuno
script nella home, nessuna sequenza a mano: se il comando non sa fare una cosa, si estende il
comando. E quella porta **rifiuta in modo esplicito** quello che non capisce (nome plugin,
argomenti, precondizioni): mai una correzione silenziosa.

**R2. La macchina dichiara la sua capacità.** Prima di ogni run: core, memoria libera, disco,
carico attuale. Quante parti in parallelo si calcola da lì, non si scrive a mano.

**R3. Saturata, non superata.** Il comando tiene il carico vicino al numero di core; se lo
supera, riduce da solo.

**R4. Prenotazione per slot.** L'unità di capacità è lo **slot**, non l'istanza: due lavori
possono stare sulla stessa istanza solo su slot diversi, e mai sullo stesso slot.

**R5. La divisione si decide una volta sola.** Una testa divide la suite, lo stesso piano vale
per tutte le postazioni, e alla fine c'è un **controllo di copertura**: nessuno scenario
mancante, nessuno doppio.

**R6. Un risultato unico.** Un riepilogo per la run, non N registri da leggere a mano.

**R7. I dispositivi stanno fuori dall'automazione.** Solo Docker. VM Windows ed emulatori
Android restano spenti, uso manuale se servono.

**R8. Il CLI si collauda da solo.** Un banco di prova che verifica anche i casi che **devono**
fallire.

**R9. L'ambiente non mente.** Prima di eseguire, il CLI confronta ambiente di prova e codice
(config Behat, versione, plugin montati) e lo **rigenera da sé**. Un run non parte su un
ambiente vecchio, e "zero scenari" non è mai un successo. *(dall'audit: era la causa n.1 dei
fallimenti dichiarata dall'agente)*

**R10. Il ciclo corto è un comando.** Un singolo scenario, o una singola classe, si lancia con
un comando documentato. Le impostazioni che il CLI legge e scrive sono quelle **dell'ambiente
di prova** (profili Behat, timeout, viewport, prefissi, cartelle dati), **non di un sito**: su
un'istanza di test il sito **non esiste** (`up_testing` copia l'albero di Moodle, installa
composer e inizializza solo gli ambienti PHPUnit e Behat; il prefisso `m_` non viene mai
creato), quindi `admin/cli/cfg.php` e le impostazioni di sito non sono disponibili lì. La
configurazione di prova vive nelle feature e nel profilo Behat, dove è ripetibile e versionata.
*(dall'audit)*

**R11. Si vede e si ferma.** Ogni job dichiara l'avanzamento mentre gira e si può fermare.
*(dall'audit)*

**R12. I risultati sono dati.** Ogni job produce un risultato strutturato, non solo un log:
scenari, esiti, firme d'errore. Il report leggibile è la sua resa, non la sua unica forma.
*(dall'audit)*

---

## 4. Cosa entra nel giro

| Famiglia | Cos'è | Browser? | Peso | Come si parallelizza |
|---|---|---|---|---|
| **Behat** | i test di interfaccia su tema e plugin: la suite lunga | sì | pesante: un browser e circa un core per test | **slot** (R4) |
| **PHPUnit** | i test di logica | no | leggero, pochi secondi | **job isolati** |
| **Qualità statica** (`checklist`, ex `check`) | phplint, phpcs, phpmd, mustache, gulp lint | no | leggero | **job isolati** |

Due precisazioni.

**`moodle check` non fa test.** È **deprecato**: senza `--force` non esegue nulla. Il suo
successore è `moodle checklist`. Entrambi eseguono controlli di **qualità statica** con
`moodle-plugin-ci`, in serie, dentro il contenitore di una istanza. Oggi non sono collegati a
nessuna pianificazione.

**`moodle test` fa entrambi: prima PHPUnit, poi Behat.** Da qui uno spreco già misurato:
`matrix run` lancia `moodle test` **una volta per cella**, quindi esegue **PHPUnit una volta
per cella**. Con tre celle si paga tre volte lo stesso PHPUnit, che non dipende dal browser.
Va eseguito una volta e riportato una volta.

Conseguenza: **Behat consuma slot; PHPUnit e i controlli statici sono job leggeri** che il CLI
incastra nella capacità che avanza.

---

## 5. Come il CLI decide

1. **Misura**: core, memoria libera, disco, carico attuale (R2).
2. **Calcola le postazioni**: `min(core − 1, memoria disponibile / costo per test misurato)`.
   Il costo per test esce dall'esperimento (§10), non è un numero inventato.
3. **Sceglie la forma più economica**: il **minor numero di istanze** capace di offrire quelle
   postazioni. Se la misura dice che una istanza con molti slot va male, la forma cambia da sé.
4. **Guarda il pool caldo**: se basta, parte subito; se no, prepara solo gli slot mancanti.
5. **Sorveglia**: se il carico supera la soglia, non lancia il pezzo successivo e lo mette in
   coda (R3).
6. **Report unico** (§8), poi **riordino**: gli slot e le istanze preparati solo per questa run
   si spengono.

---

## 6. Overhead e risposta rapida

Il costo di "caldo" è quasi tutto **tempo di preparazione**, non risorse tenute occupate:

- una istanza accesa ma inerte: **~1,2-1,5 GB di memoria** (misurato);
- uno slot preparato: **~10 MB di cartella dati** più le sue tabelle nel database, zero CPU
  finché non gira un test (misurato su `behatrun1`: 9,3 MB).

Per riferimento, un'istanza intera è **761 MB di codice Moodle + 124 MB per 11 siti di prova**
(misurato su `learnflow-1`). Tenere slot pronti costa quindi quasi niente: quello che costa
**minuti** è *installare* uno slot, non conservarlo.

Proposta:
- **1 istanza sempre accesa con un pool caldo di 8 slot.** Oggi teniamo 6 istanze accese e
  fino a 60 siti di prova possibili, per usarne 10.
- **Test singolo**: parte subito dal pool caldo, senza preparare niente (R10).
- **Suite intera**: se le postazioni stanno nel pool parte in secondi; altrimenti il CLI
  prepara il resto (minuti) o la spezza in ondate, e lo dice.
- **Oltre il pool**: istanze aggiuntive create e distrutte dalla run.

Due misure obbligatorie, dentro il collaudo:
1. **Tempo dal comando al primo test che gira**, a pool caldo e a pool freddo.
2. **Overhead del CLI stesso**: ogni comando passa da `context_exec` (sul contesto remoto
   ri-esegue lo script via SSH) e ogni passo tocca `docker compose`. Per un test singolo questo
   è il costo dominante, ed è esattamente il caso "lancio un test e voglio la risposta adesso".

---

## 7. Divisione e copertura (R5)

1. **Una testa sola divide** la suite in K parti, una per postazione.
2. Lo **stesso** piano di divisione viene imposto a tutte le postazioni. Oggi ogni istanza lo
   ricalcola per conto suo: se le istanze non sono identiche, "la parte 1" non è la stessa cosa
   su due istanze.
3. Alla fine, **controllo di copertura**: l'unione delle parti deve essere esattamente la
   suite, senza mancanti né doppioni. Se non torna, la run è dichiarata non valida.

---

## 8. Report unico (R6, R12)

**IssueReporter** è il pezzo giusto e c'è già: libreria di Mattia, usata da `moodle-checklist`,
già presente nell'immagine del CLI.

- **Sa leggere**: JUnit, checkstyle, phpcs, sarif, sonarqube, GitLab. **Sa scrivere**: testo,
  markdown, HTML.
- Struttura **ad albero**: report radice + report figli. Per noi: radice = la run, figli =
  plugin/postazione, nipoti = i singoli difetti.
- Behat e PHPUnit **scrivono già JUnit** da soli.

Il report leggibile è la resa; sotto c'è il **risultato strutturato per job** (R12), che è la
cosa che manca oggi e che entrambi gli agenti hanno chiesto.

---

## 9. Cosa esce dal perimetro (R7)

- **Fuori dall'automazione**: emulatore Android e VM Windows. Spenti e dormienti dallo
  15/10/2026, uso manuale se servono. **Tolti dall'avvio automatico**: non tornano su da soli.
- **Via dal CLI**: celle device, indirizzi della VM, `adb`.
- **Via dalla macchina**: i foglietti nella home (`baseline.sh`, `launch-cells.sh`,
  `sync-all.sh`, `cell-prep.sh`, `dryrun.sh`).
- **Il "telefono" resta**, ma è **Chrome in emulazione mobile** dentro il contenitore: stesso
  browser, zero memoria in più, e arriva ai 375 px che ci avevano bloccato.

---

## 10. Collaudo del CLI (R8) ed esperimento

Il CLI è stato aggiornato in fretta e mai provato. Serve un banco di prova con **due istanze
finte** che verifica anche i casi che **devono** fallire: device assente, endpoint che non
risponde, run che non produce nessuno scenario, pool esaurito, divisione che non copre,
ambiente vecchio (R9), nome plugin in forma non valida (che oggi crea una copia doppia in
silenzio).

Dentro il banco, l'**esperimento delle forme**: stesso lavoro su 1×8, 2×4, 4×2 e 5×2
(quest'ultima è quella di oggi), misurando tempo, carico, memoria di picco e soprattutto
**fallimenti**. Da lì escono il costo per test e il numero di postazioni che la macchina regge:
i due numeri che l'albero di §5 usa.

---

## 11. Fasi

| # | Fase | Stato |
|---|---|---|
| 0 | **Interviste ai due agenti**: cosa non ha funzionato dal loro punto di vista | **chiusa** (verbale in `docs/audit-test-cli-2026-10-15.md`) |
| 1 | **Le regole nel repo**: questo documento, R1-R12 | **chiusa** |
| 2 | **Il livello di esecuzione**: il Mac orchestra, un payload sul nodo | **in corso** |
| 2.1 | *Il payload sul nodo*: `moodle node prepare` / `node status` (432 KB, tar sopra ssh, impronta sul contenuto) | **fatta e collaudata** |
| 2.2 | *L'esecuzione*: i comandi di compose girano sul nodo, con i percorsi del nodo | **fatta e collaudata** (`c0c848a`: con `run` spostato da parte sul nodo, `ls`/`inspect`/`fleet`/`exec` funzionano ancora dal Mac, e un marcatore scritto in un container attraverso di loro si rilegge sul nodo) |
| 2.2b | *Il modello a volumi*: albero, data root e siti di prova su volumi nominati; `versions/` resta solo per costruire | **fatta** (`d921907`), collaudata che le sei istanze della farm non cambiano; manca la prova del ciclo crea/ricrea/distruggi |
| 2.3 | *La copia dei plugin*: `sync` come copia vera da qui a lì, permessi applicati da remoto | da fare |
| 2.4 | *La verifica*: `selfcheck` controlla anche payload e percorsi | da fare |
| 3 | **Banco di prova del CLI** (R8) **sulla z420**, con dentro l'esperimento delle forme | da fare |
| 4 | **Misura della macchina + pool caldo** (§5, §6) | da fare |
| 5 | **Divisione unica + copertura** (§7) | **fatta e collaudata** (`c30a762`, `ea8ab31`, `79eb192`: 525 = 265+260, niente mancante né doppio; una divergenza vera → uscita 5 con 65 scenari nominati e niente lanciato; un filtro che non matcha **niente** rifiuta, così zero scenari non passa mai per un successo) |
| 6 | **Report unico** (§8) e risultato strutturato per job (R12) | **lo script è fatto e collaudato** (`7fe6d1c`): una riga per istanza, totali che combaciano col conteggio indipendente dei JUnit, e l'istanza senza artefatti **nominata come tale**. Manca la porta `moodle suite report` |
| 7 | **Pulizia**: foglietti via, istanze ridotte al pool | da fare |

### I comandi, per chi usa la farm

Il ciclo è tre comandi, tutti dalla porta unica (R1). Nel contesto remoto il Mac
orchestra e i comandi girano sul nodo.

```
moodle --docker-context z420 node prepare          # il nodo riceve il suo payload
moodle --docker-context z420 node status           # e dice se è allineato (impronta)
moodle --docker-context z420 sync <istanza> -P <percorso locale>:<target>
moodle --docker-context z420 suite check  --suite learnflow --tags '<tag>' --instances <a,b> --slots 1
moodle --docker-context z420 suite run    --suite learnflow --tags '<tag>' --instances <a,b> --slots 1
moodle --docker-context z420 suite report --instances <a,b>
```

Cosa **rifiuta** ciascuno, che è la parte che conta:

- `suite check` e `suite run` rifiutano quando le parti non coprono esattamente la
  suite (uscita 5, coi nomi dei buchi) e quando il filtro non matcha **niente**
  (zero scenari non è un successo, R9). Con `--check` non si apre nessun browser.
- `suite report` nomina l'istanza che non ha lasciato artefatti invece di farla
  sparire: un report che tace si legge come un passaggio.
- `sync` copia l'albero **di questa macchina** dentro il container sul nodo. Se
  l'istanza è stata registrata su un'altra macchina, il percorso salvato sta là e
  il comando rifiuta dicendo la riga esatta da eseguire con `-P`.

La fase 7 (istanze ridotte al pool) **cambia le istanze che si usano**: va fatta
quando la run che gira sulla farm ha finito, non mentre gira.

Misurato il 15/10: il payload è **432 KB in 76 file** (`moodle-docker/`, `phpmoodle/`, `scripts/`,
`moodle-cs.xml`, `predefined-moodle-host.hst`), depositato in `<remote-root>/node-payload`.
L'impronta è lo `sha256` delle righe `<percorso> <sha256>` ordinate: **solo contenuto**, quindi
due macchine con gli stessi file danno la stessa impronta. Trasporto con `tar` sopra SSH in una
cartella temporanea e poi scambio, così un'interruzione non lascia il nodo a metà.

Per il collaudo di 2.1: il caso che **deve** dire no è un file in più nel payload, e risponde
`DIFFERS` con le due impronte e il file colpevole. Un comando che non può fallire non è un
collaudo: se avesse detto "allineato" con il payload diverso, il pezzo non era finito.

Il banco sta **sulla farm**, non sul Mac: è la macchina che si misura e il cui contesto remoto
va esercitato (decisione di Mattia, 15/10).

Metodo: un worker solo riusato, una richiesta per volta, controllo fra un pezzo e l'altro,
nell'ordine che decide Mattia. Mai più di un pezzo in volo sullo stesso file. Collaudo e push
miei.

---

## 12. Due modelli che convivono (chiarito il 15/10)

Sulla farm **l'immagine per versione** (`tuchsoft/moodle:502-8.4`) esiste e **contiene** il
codice Moodle, ma per un'istanza di **test** quel codice è **nascosto**: `/var/www/html` è un
bind mount su `instances/<nome>/www`, cioè su una **copia di `versions/<versione>`**. A girare
è la copia, non l'immagine. Il codice dell'immagine si vede solo nelle istanze **dev**.

Il motivo è che un'istanza di test deve **modificare** il proprio albero (ci si sincronizzano i
plugin, `init.php` ci scrive, Behat ci mette i dati) e un'immagine è condivisa e immutabile.
La copia è voluta, non una svista.

Conseguenze da tenere presenti:

- `zip/` e `versions/` **servono ancora** e sono portanti: sono il modo in cui nasce l'albero di
  un'istanza di test.
- L'immagine serve per il **layer PHP/Apache e i tool**, e si **costruisce sul nodo** dal
  contesto di build (`phpmoodle/`, 88 KB) più il pacchetto Moodle, che il CLI sa già scaricare
  da sé (`ensure_moodle_zip`). **Nessuna immagine è pubblicata**: verificato il 15/10, né su un
  registro né su Docker Hub (404), e per la farm non serve.
- Pubblicare avrebbe senso solo per rendere una macchina nuova operativa **in secondi** invece
  che dopo una costruzione (base 2,53 GB, immagine di versione 3,64 GB, con la parte OCI8
  lenta). Con un nodo solo è una comodità, non un obbligo.

**Difetto trovato (minore, in coda).** `instance_runtime_image()` risponde
`moodlehq/moodle-php-apache:${PHP}` per le istanze di test, ma i contenitori girano
`tuchsoft/moodle:<versione>-<php>`: le stime di dimensione di un'istanza di test riportano
l'immagine sbagliata.

---

## 13. Aperto

- **Numero di slot per istanza e numero di istanze**: lo decide l'esperimento (fase 2). La
  forma di partenza proposta è quella di §6.
- **`win11-lab` e i tre AVD**: deciso il 15/10 — spenti e dormienti, niente cancellazioni,
  tolti dall'avvio automatico. I dati degli AVD (13 GB) sono spostati su `/mnt/vm`, così `sdd`
  resta libera per Docker (da 83% a 69% di occupazione).
- **Il codice della CLI vive in due posti** (Mac e farm) e la copia sulla farm è **un clone che
  deriva**, non una consegna: l'ultimo commit lì è del **10/10** mentre il Mac è al **12/10**, e
  l'unico file tenuto allineato è `run`, che la CLI copia da sé (md5 identico). Da progettare: il
  codice sulla farm diventa una **consegna verificabile**, non un secondo sorgente. *(Il primo
  pezzo è fatto: `moodle node prepare/status`, fase 2.1.)*
- **I volumi delle istanze: misurato il 15/10, la risposta è sì.** Oggi sono persistiti solo il
  codice (bind sull'host) e il database; **data root e siti di prova vivono nello strato del
  contenitore** (`mount` non li vede, `df` risponde `overlay`), quindi una ricreazione li perde e
  la run successiva li re-installa in silenzio. Prova: due contenitori identici, uno con tre volumi
  (`/var/www/html`, `/var/www/moodledata`, `/var/www/behatdata`) e uno senza, poi ricreati entrambi.
  **Quello con i volumi conserva tutto, quello senza perde tutto.** In più il volume sull'albero
  **si popola da sé col codice dell'immagine** (22 file, gli stessi) e **mantiene la proprietà
  `www-data www-data`**, quindi `www-data` scrive senza la ricetta dei permessi. Conseguenze:
  `versions/` (3,2 GB) torna a essere "quel che serve per **costruire**" invece che un dato di ogni
  nodo; spariscono le copie sull'host e la trappola dei permessi; i siti di prova non si
  re-installano più a ogni ricreazione. Costo: l'albero non è più una cartella normale sul Mac,
  quindi `sync`, ispezione e backup passano da un contenitore d'appoggio. Il **dev resta col bind**:
  lì il bind è il punto, si modifica il codice dal vivo.
- **Ed è la forma di 2.2**: con i volumi, il nodo non porta più `versions/` e i percorsi del nodo
  diventano **nomi di volume**, non cartelle dell'host.
