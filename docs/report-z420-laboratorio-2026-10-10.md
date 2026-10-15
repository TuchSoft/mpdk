# z420 come laboratorio di test — report del 10/10/2026

Report di quello che e' stato fatto su **z420** (HP Z420, 8 core, 30 GB RAM, Ubuntu 25.10
`questing`, SSD 92 GB `/dev/sdd1`). Tre fronti: **endpoint Android per Behat**, **scheletro
delle VM**, **igiene del disco**.

Metodo: tutto via `ssh z420` da `host_bash`. `sudo -n` disponibile e usato dove serviva.
**Niente push.** Il file `run` della CLI `moodle` **non e' stato toccato** (un altro worker ci
lavora): nessuna scrittura in `/home/mattia/Progetti/Moodle_versions/run` ne' nel repo su z420.

---

## 0. Vincolo rispettato: i due dischi da 500 GB

| Disco | Mount | Stato |
|---|---|---|
| `/dev/sde1` | `/media/mattia/HD 5OOGB` | **`ro`** — mai toccato |
| `/dev/sdf` | `/media/mattia/Backup` | **`ro`** — mai toccato |

Non solo non li ho scritti: ho **verificato che il kernel rifiuta la scrittura**.

```
$ touch "/media/mattia/HD 5OOGB/.prova-scrittura"
touch: cannot touch '...': Read-only file system
$ touch "/media/mattia/Backup/.prova-scrittura"
touch: cannot touch '...': Read-only file system
```

Nessun comando di questo lavoro ha avuto come bersaglio quei due mount, e il timer di pulizia
(§3) **non li nomina**: agisce solo su `/` e sulla cache di apt/Docker.

---

## 1. Android come endpoint WebDriver

### 1.1 Chrome nell'immagine

```
$ adb shell pm list packages | grep -i chrome
package:com.android.chrome
$ adb shell dumpsys package com.android.chrome | grep versionName
    versionName=124.0.6367.219
```

**Chrome c'era gia'**: nessuna installazione necessaria. Presente anche
`com.google.android.webview` alla stessa versione (`124.0.6367.219`).

### 1.2 Il chromedriver giusto — e il disallineamento da sapere

Il build di Chrome e' `124.0.6367.219`. Su
[Chrome for Testing](https://googlechromelabs.github.io/chrome-for-testing/) **quel build non
esiste**: il piu' alto del ramo 124 e' `124.0.6367.207`. Verificato leggendo
`known-good-versions-with-downloads.json`:

```
124.0.6367.0  124.0.6367.2   124.0.6367.8   124.0.6367.29  124.0.6367.49
124.0.6367.60 124.0.6367.78  124.0.6367.91  124.0.6367.155 124.0.6367.201
124.0.6367.207     <- il massimo
```

Chrome sull'emulatore e' un build di tipo **Play**, non un build Chrome-for-Testing: sono due
distribuzioni diverse. Ho installato **`124.0.6367.207`**, che e' la scelta corretta perche'
**ChromeDriver verifica solo la major version**: 124 con 124 va, e la prova lo conferma
(`browserVersion: "124.0.6367.219"` servito dal driver `.207`).

```bash
curl -sSL -o cft.zip https://storage.googleapis.com/chrome-for-testing-public/124.0.6367.207/linux64/chromedriver-linux64.zip
# sha256 c428b34691e071e9eddc3fed3012be0ad5e2c2d4dd1fad5f8dad6ef10c840820
```

Installato in `/home/mattia/chromedriver/chromedriver-linux64/chromedriver`, con symlink stabile
`/home/mattia/bin/chromedriver`. Non c'era nessun chromedriver precedente sulla macchina.

### 1.3 Unit staccata

```
android-chromedriver.service  (transient, uid=mattia, --port=9515)
android-chromedriver-2.service (--port=9516)
android-chromedriver-3.service (--port=9517)
```

Avviate con `sudo -n systemd-run`, stesso stile della unit `android-emulator` preesistente.
ChromeDriver parla col device via `adb`, quindi la unit porta
`/home/mattia/android-sdk/platform-tools` nel `PATH` (senza, non trova `adb`).

### 1.4 La prova — che poteva fallire, e **e' fallita**

Prima prova, `POST /session`:

```json
{"value":{"capabilities":{"browserName":"chrome","browserVersion":"124.0.6367.219",
 "chrome":{"chromedriverVersion":"124.0.6367.207 (...)"},
 "goog:chromeOptions":{"debuggerAddress":"localhost:43371"},
 "platformName":"android", ...},
 "sessionId":"c9d6339fd87647701fd286d2e7154ade"}}
HTTP_CODE=200
```

Poi ho rifatto il giro **senza chiudere la prima sessione**, ed ecco la prova che il test sa
fallire — il messaggio esatto:

```json
{"value":{"error":"unknown error",
 "message":"unknown error: Device emulator-5554 is already in use","stacktrace":"#0 ..."}}
```

**Questa e' la scoperta che conta per la farm**: ChromeDriver tiene **una sola sessione per
device**. E' la ragione per cui il pool ha tre device (§1.6).

Giro pulito, end-to-end (`/home/mattia/android-wd-proof.sh`, **exit 0**):

| Passo | Risposta esatta |
|---|---|
| `POST /session` | `200`, `sessionId=5004f6d837d0ee6ccf3dd8f9f6962ed9`, `browserVersion 124.0.6367.219`, `platformName "android"` |
| `POST /session/<id>/url` `{example.com}` | `{"value":null}` — `200` |
| `GET /session/<id>/url` | `{"value":"https://example.com/"}` |
| `GET /session/<id>/title` | `{"value":"Example Domain"}` |
| `GET /session/<id>/screenshot` | `200`, PNG **320x592** |
| `DELETE /session/<id>` | `{"value":null}` — `200` |

Lo screenshot l'ho **guardato**: e' la pagina renderizzata davvero dal Chrome sull'emulatore
(viewport 320x592 = la config `hw.lcd` del device). Non e' un placeholder.

### 1.5 Riavvio

Le unit sono **transient**: non sopravvivono a un reboot. Scritti due script, installati in
`/home/mattia/bin/`:

```bash
ssh z420 /home/mattia/bin/android-pool-up.sh --wait   # alza tutto, exit 0 solo se 3/3 ready
ssh z420 /home/mattia/bin/android-pool-down.sh
ssh z420 /home/mattia/bin/android-pool-stat.sh        # stato + risorse
```

> **Bug trovato provando davvero il riavvio.** Il **primo** `down` + `up` **e' fallito**:
> `Failed to start transient service unit: Unit android-emulator-2.service was already loaded
> or has a fragment file.` Le unit transient morte male restano in stato `failed`, e
> `systemd-run --unit=NOME` rifiuta di riusare il nome preso. Il "come riavviarlo" che avevo
> scritto **non funzionava**. Corretto: `android-pool-up.sh` fa `systemctl reset-failed` prima
> di ogni partenza e passa `--collect`. Riverificato: down → up → **3/3 ready**, e poi la prova
> simultanea di nuovo **3/3 OK**.

### 1.6 Il pool: 3 device, 1:1 con i chromedriver

| Cella | AVD | Device | Chromedriver | URL |
|---|---|---|---|---|
| 1 | `test35` | `emulator-5554` | `:9515` | `http://127.0.0.1:9515` |
| 2 | `test35b` | `emulator-5556` | `:9516` | `http://127.0.0.1:9516` |
| 3 | `test35c` | `emulator-5558` | `:9517` | `http://127.0.0.1:9517` |

I due AVD nuovi sono creati con `avdmanager` dallo **stesso** system image di `test35`
(`android-35;google_apis;x86_64`) e con la **`config.ini` di `test35` replicata verbatim**
(cambiano solo `avd.id`/`avd.name`), cosi' le celle sono comparabili. **Non** sono cloni della
directory: conteneva un `userdata-qemu.img.qcow2` da 1.5 GB in scrittura, e avrei clonato uno
stato vivo e incoerente.

**Prova simultanea** — le tre sessioni aperte **in parallelo**, una per device, ognuna su una
pagina **diversa** servita in locale (l'emulatore vede il loopback dell'host come `10.0.2.2`):

| Porta | Device | sessionId | Titolo riletto dal device |
|---|---|---|---|
| 9515 | emulator-5554 | `c85caae67c8a3d141a2384dc5b8f74d3` | `Z420-ANDROID-DEV1-5554` |
| 9516 | emulator-5556 | `721850d26b11647b803c991cd01baa3c` | `Z420-ANDROID-DEV2-5556` |
| 9517 | emulator-5558 | `61d9200bebabb7f928e3562a537cdcb0` | `Z420-ANDROID-DEV3-5558` |

Ognuno ha riletto **il proprio** titolo: i device sono davvero indipendenti. Screenshot del
device 2 guardato: dice `device emulator-5556`. Tutte e tre chiuse con `DELETE` → `200`.

### 1.7 Risorse: perche' tre e non quattro

| | con 3 emulatori + 3 chromedriver |
|---|---|
| RSS emulatori | **10.3-10.5 GB** (~3.5 GB l'uno) |
| RAM | 30 GB: 13-14 usati, **16 disponibili** |
| Swap | **356 KiB** su 8 GB — mai toccato |
| Pressure memoria | `some avg10=0.00`, `full=0.00` |
| Load average | ~2.7 di fondo (prima dei device) → **~3.5-4.0 a regime** con i 3 emulatori accesi; **picchi 7-8** durante boot degli emulatori e avvio di Chrome |
| CPU pressure `full` | `0.00` — nessuna fame totale |
| OOM | nessuno |

**La memoria sta larga, il collo di bottiglia sono i core.** A regime (3 emulatori accesi, niente
sessioni attive) il load si assesta intorno a **3.5-4.0** su 8 core, con swap fermo e memory
pressure a zero: si sta comodi. Il problema sono i **picchi**: quando partono gli emulatori o
Chrome si avvia su piu' device insieme il load arriva a **7-8**, cioe' al limite dei core, e li'
litiga coi run Behat. **Il margine per una quarta cella Android non c'e'**: aggiungerebbe un
emulatore sempre acceso (load di fondo) e un picco in piu'. **Fermato a tre, come chiesto.**

Nota: `/dev/kvm` e' presente e
`emulator -accel-check` risponde *«KVM (version 12) is installed and usable»* — quindi
l'accelerazione hardware **e' attiva**. (Le mie note dicevano VT-x spento nel BIOS: nel
frattempo e' stato acceso.)

### 1.8 Raggiungibilita' dai container Moodle (il pezzo che mancava)

Qui ho trovato un difetto **nel mio stesso lavoro**, e vale la pena raccontarlo perche' cambia
il verdetto.

Lavorando nel repo ho visto che l'altro worker (quello su `run`) ha creato in giornata
`devices.conf`, il file che elenca gli endpoint WebDriver per `moodle matrix run`, e ci ha
scritto dentro i **miei** tre device — **commentati**, con questa motivazione:

> *Chrome on the Android emulators of the farm (z420). Each emulator has its own ChromeDriver;
> they listen on the host's loopback, so a container cannot reach them as written here. Bind them
> to an address on the docker bridge network ... before uncommenting.*

Aveva ragione, e il punto e' sostanziale: **Behat di `moodle test` gira DENTRO il container
webserver**, non sull'host. Un endpoint su `127.0.0.1` non e' raggiungibile da li'. Il mio
"endpoint che Behat puo' usare" **non era ancora usabile da Behat.** Verificato:

```
$ docker exec moodle-learnflow-1-webserver-1 curl -sS http://127.0.0.1:9515/status
curl: (7) Failed to connect to 127.0.0.1 port 9515 ...
$ docker exec ... curl -sS http://10.231.0.1:9515/status      # il gateway della rete
curl: (7) Failed to connect to 10.231.0.1 port 9515 ...
```

Il gateway non basta perche' sul lato host ChromeDriver non ascolta su quell'indirizzo.

**Cosa ho fatto.** Ho costruito `android-wd-bridge`: un piccolo proxy HTTP
(`/home/mattia/bin/android-wd-bridge.py`, unit `android-wd-bridge`) che ascolta **solo sugli
indirizzi gateway delle reti Docker** (`docker0` + tutte le `br-*`) e inoltra a
`127.0.0.1:<porta>`. Ricontrolla le reti ogni 30s e si riconfigura da solo, perche' una istanza
nuova crea una rete nuova.

**Due tentativi sbagliati prima di quello giusto**, entrambi istruttivi:

1. *`--allowed-ips` con CIDR* — non si puo': `Invalid IP address 172.16.0.0/12. Exiting...`, e
   non e' nemmeno concettualmente giusto, perche' l'IP sorgente di un container e' l'IP del
   container, non quello del gateway.
2. *Inoltro TCP con socat* — la connessione **arriva** a ChromeDriver, che pero' la rifiuta:
   `[SEVERE]: Rejecting request with non-local host: 10.231.0.1:9515`. ChromeDriver controlla
   l'header `Host` e lo vuole locale. `--allowed-origins=*` (che ora e' impostato) **non
   risolve**: quello e' il controllo sull'header `Origin`, un'altra cosa. Serviva un proxy HTTP
   che **riscriva `Host` in `127.0.0.1:<porta>`** — da cui il proxy Python al posto di socat.
   (`socat` resta installato: l'ho messo su per il tentativo 2 e poi non serviva piu'.)

**Prova, da DENTRO il container `moodle-learnflow-1-webserver-1`** (exit 0):

```json
POST http://10.231.0.1:9515/session
{"value":{"capabilities":{"browserName":"chrome","browserVersion":"124.0.6367.219",
 "chrome":{"chromedriverVersion":"124.0.6367.207 (...)"},
 "goog:chromeOptions":{"debuggerAddress":"localhost:39391"},"platformName":"android", ...},
 "sessionId":"a04a7866ef448d4cfa2062680a6c194d"}}

POST /session/<id>/url {"url":"https://example.com"}  -> {"value":null}
GET  /session/<id>/url                                -> {"value":"https://example.com/"}
GET  /session/<id>/title                              -> {"value":"Example Domain"}
```

**Ora si': il container pilota Android.** URL da usare da un container: `http://10.231.0.1:9515`
(gateway di `moodle-learnflow-1_default`), `:9516`, `:9517`. Per un'altra istanza cambia il
gateway (`172.18.0.1` per `moodle-zippy-falcon_default`).

**Sicurezza.** Il listener e' **solo** sugli indirizzi dei bridge Docker, **mai** su
`192.168.1.44`: l'endpoint resta **irraggiungibile dalla LAN**, e conta perche' ChromeDriver non
ha autenticazione. Verificato: LAN `rifiutata` su tutte e tre le porte; `127.0.0.1` e
`10.231.0.1` -> `ready=true`. ChromeDriver continua per conto suo ad ascoltare solo `127.0.0.1`.

**Non ho toccato `devices.conf`**: e' dell'altro worker, che ci sta lavorando in queste ore, e
un mio edit li' rischia di collidere con il suo. Le tre righe da scommentare sono, con l'URL
che ora funziona:

```
android-test35  | type=android | browser=chrome | endpoint=http://10.231.0.1:9515 | note=avd test35
android-test35b | type=android | browser=chrome | endpoint=http://10.231.0.1:9516 | note=avd test35b
android-test35c | type=android | browser=chrome | endpoint=http://10.231.0.1:9517 | note=avd test35c
```

L'ultimo centimetro e' suo (o una decisione del padre): io ho fatto in modo che la
precondizione che lui chiedeva — *"bind them to an address on the docker bridge network"* — sia
soddisfatta e verificata.

### 1.9 Cosa NON e' verificato

Ho provato l'**endpoint WebDriver**, dall'host **e da dentro un container Moodle**. **Non** ho
fatto girare un **run Behat di Moodle** contro il pool: e' il passo che resta. Il profilo
`$CFG->behat_profiles` e' documentato in
[`android-webdriver-pool.md`](android-webdriver-pool.md) con i tre profili `android1/2/3`, ma va
**esercitato**: in particolare come i run paralleli
(`admin/tool/behat/cli/init.php --parallel=N`) scelgano il profilo giusto per run, e il fatto
che un device resta **occupato** se un run muore senza `DELETE /session`.

---

## 2. Scheletro delle VM (KVM/libvirt)

### 2.1 `swtpm` e `ovmf`: **gia' installati**

Qui devo essere chiaro: **non li ho installati io, c'erano gia'**. Li ho verificati:

```
ii  ovmf                   2025.02-8ubuntu3.2
ii  swtpm                  0.7.3-0ubuntu8
ii  swtpm-tools            0.7.3-0ubuntu8
ii  libvirt-daemon-system  11.6.0-1ubuntu3.4
```

Non mi sono fermato al `dpkg -l`: ho verificato che **funzionino davvero**.

- **OVMF (UEFI)**: presenti i firmware `OVMF_CODE_4M.fd` e `OVMF_VARS_4M.fd` (che e' cio' che
  serve a Windows 11).
- **swtpm (TPM 2.0 emulato)**: avviato davvero e ha **ascoltato** sul control socket, creando
  il file di stato TPM2. Quindi e' funzionante, non solo installato:

```
$ swtpm socket --tpm2 --tpmstate dir=/tmp/swtpm-test --ctrl type=tcp,port=2322 --flags not-need-init
  ASCOLTA su :2322  -> swtpm FUNZIONA
  tpm2-00.permall   (file di stato TPM2 creato)
```

  Trappola: la sintassi `--ctrl type=tcp,port=2322,terminate` **non e' supportata** da swtpm
  0.7.3 (`Error parsing ctrl options: Unknown option 'terminate'`): quel flag e' di versioni
  piu' recenti.

- **libvirtd**: attivo, QEMU 10.1.0, rete `default` attiva.

### 2.2 Storage pool `vm` → `/mnt/vm` — **inattivo, come chiesto**

```
$ virsh pool-list --all
 Name   State      Autostart
------------------------------
 vm     inactive   no
```

Definito un pool `dir` con target `/mnt/vm` (`/etc/libvirt/storage/vm.xml`), creata la
directory, fatto `pool-build`. **Non** e' stato fatto `pool-start` e **non** e' stato messo in
autostart: il disco non c'e' ancora e `/mnt/vm` e' per ora solo una directory sul SSD.
Quando domani il disco sara' montato su `/mnt/vm`, il pool si accende con
`virsh pool-start vm`.

**Nessuna VM creata** (`virsh list --all` vuoto), come da istruzione.

---

## 3. Igiene del disco

### 3.1 Il timer

| Pezzo | Percorso |
|---|---|
| Script | `/usr/local/sbin/pulizia-disco.sh` |
| Service | `/etc/systemd/system/pulizia-disco.service` (`Type=oneshot`, `User=root`) |
| Timer | `/etc/systemd/system/pulizia-disco.timer` (`OnCalendar=daily`, `Persistent=true`) |
| Report | `/home/mattia/log-disco.log` |

`enabled` + `active`, prossima esecuzione **dom 11/10/2026 00:13**. `Persistent=true`, quindi se
la macchina era spenta all'ora prevista recupera al primo avvio; `RandomizedDelaySec=15min`
sparpaglia l'I/O.

Fa esattamente le tre cose richieste e **nient'altro**:

1. `apt-get clean`
2. `docker builder prune -f --keep-storage 5GB`
3. `docker image prune -f` — **solo immagini orfane** (dangling), **nessun `-a`**

**Mai `docker volume prune`.** Verificato che nell'unico posto in cui la parola "volume" compare
nello script sono **commenti**, non comandi:

```
10:#   - `docker volume prune`: MAI. ...
46:echo "[3/3] docker image prune -f   (solo dangling; NESSUN -a, NESSUN volume prune)"
```

E nel log della prima esecuzione i volumi risultano **intatti**: `Local Volumes 3 / 472.9MB`, poi
`2 / 328.3MB` (calati per **churn di un altro worker**, non per il timer — il timer non li tocca).
Non e' una svista che i volumi contengano i database e i dataroot delle istanze testing: un
`volume prune` distruggerebbe le istanze.

### 3.2 Prima esecuzione: numeri **prima** e **dopo**

**PRIMA** (10/10/2026 18:30:46):

```
/dev/sdd1   93297M totali   41697M usati   46817M liberi   48%
/var/cache/apt: 310M
Docker: Images 9 / 8.163GB | Containers 16 / 98.62MB
        Local Volumes 3 / 472.9MB | Build Cache 69 / 4.715GB (reclaimable 1.06GB)
```

**DOPO la prima esecuzione** (exit 0, `Result=success`, `ExecMainStatus=0`):

```
[1/3] apt-get clean
  /var/cache/apt: 310M -> 1M
  => liberati 309M
[2/3] docker builder prune -f --keep-storage 5GB
  Total:  0B
[3/3] docker image prune -f
  Total reclaimed space: 0B

/dev/sdd1   93297M totali   41328M usati   47185M liberi   47%
/var/cache/apt: 32K
Build Cache: 4.715GB   (invariata)
Local Volumes: 3 / 472.9MB   (intatti)
```

**Liberati: 369 MB** (di cui 309 MB di cache apt).

**Seconda esecuzione** (per provare che il service gira davvero e non e' solo `enabled`): exit 0,
log con 2 esecuzioni, altri **100 MB** di cache apt liberati — la cache si era riempita di nuovo
(ci avevo installato `socat`, §1.8, e altri worker fanno la loro parte). E' la dimostrazione che
il timer fa lavoro reale e non solo una volta.

### 3.3 Due cose da sapere sul risultato (importanti)

**(a) Il builder prune e' un no-op finche' la cache sta sotto i 5 GB.** `--keep-storage 5GB`
significa "trattieni fino a 5 GB di cache": la cache era **4.715 GB**, cioe' sotto soglia →
`Total: 0B`. **I ~3.3 GB di build cache che ci si aspettava di recuperare NON vengono
recuperati** da questo comando, per come e' costruito. Per liberare davvero quella cache servirebbe
una soglia piu' bassa (es. `--keep-storage 2GB`) o `docker builder prune -f --filter until=168h`.
**Non l'ho cambiato** perche' il comando era specificato cosi': e' una decisione da prendere, non
una cosa da correggere di nascosto. Il timer oggi e' quindi quasi solo "apt-get clean" (309 MB).

**(b) `--keep-storage` e' deprecato** su Docker 29.7.2 (quello installato). Il timer funziona ma
logga:

```
Flag --keep-storage has been deprecated, keep-storage flag has been changed to reserved-space
```

Da aggiornare a `--reserved-space 5GB` quando si vorra' togliere il warning.

### 3.4 Perche' il disco e' **cresciuto** dopo la pulizia

Alla fine del lavoro `df /` dice **49 GB usati / 38 GB liberi (57%)**, contro 41/46 di partenza.
Non e' colpa della pulizia (che ha liberato 369 MB), ma di:

- i **2 AVD nuovi**: ~2.8 GB (`~/.android` ora 6.7 GB: test35 4.0 + test35b 1.4 + test35c 1.4)
- **churn di altri worker**, che continua sotto i miei piedi: le immagini Docker sono passate da
  9 a 10 (8.163 → 8.959 GB), e il numero e' cambiato ancora mentre scrivevo

Nota: il valore esatto **scivola di minuto in minuto** perche' sulla macchina girano altri
worker. Quello che conta e' l'ordine di grandezza: il pool Android costa **~6.7 GB**, la build
cache Docker **4.7 GB**, su un SSD da 92 GB. Da tenere d'occhio.

---

## 4. File toccati

**Su z420:**

| Percorso | Cosa |
|---|---|
| `/home/mattia/chromedriver/chromedriver-linux64/chromedriver` | chromedriver 124.0.6367.207 |
| `/home/mattia/bin/chromedriver` | symlink al driver |
| `/home/mattia/bin/android-pool-up.sh` | alza il pool (idempotente, `--wait`) |
| `/home/mattia/bin/android-pool-down.sh` | spegne il pool e libera i nomi delle unit |
| `/home/mattia/bin/android-pool-stat.sh` | stato + risorse + controllo LAN, exit 0 se ok |
| `/home/mattia/bin/android-wd-bridge.py` | proxy che rende gli endpoint usabili dai container |
| `/home/mattia/android-pool-proof.sh` | prova 3/3 simultanea |
| `/home/mattia/android-wd-proof.sh` | prova end-to-end di un singolo endpoint |
| `~/.android/avd/test35b.avd`, `test35c.avd` (+ `.ini`) | i due AVD nuovi |
| `/srv/androiddocs/` | pagine locali per la prova di indipendenza |
| `/usr/share/doc/socat` → pacchetto `socat` | installato per un tentativo poi abbandonato (§1.8) |
| `/usr/local/sbin/pulizia-disco.sh` | script di pulizia |
| `/etc/systemd/system/pulizia-disco.{service,timer}` | unit del timer |
| `/home/mattia/log-disco.log` | report dello spazio |
| `/etc/libvirt/storage/vm.xml` | definizione pool (inattivo) |
| `/mnt/vm` | directory del pool (vuota) |

Unit systemd transient: `android-emulator{,-2,-3}`, `android-chromedriver{,-2,-3}`.
(La unit `android-probe-http` serve solo alla prova e va bene che sparisca al reboot.)

**Nel repo** (`docs/`, nuove):

- `docs/android-webdriver-pool.md` — il README dell'endpoint: pool, versioni, riavvio, profilo Behat
- `docs/report-z420-laboratorio-2026-10-10.md` — questo report

---

## 5. Aperto / da decidere

1. **Scommentare i tre device Android in `devices.conf`** con gli URL da container
   (`http://10.231.0.1:9515|9516|9517`): la precondizione che il file chiedeva e' ora
   soddisfatta (§1.8). Non l'ho fatto io perche' il file e' dell'altro worker.
2. **Il builder prune e' inerte** finche' la cache sta sotto 5 GB (§3.3a): decidere se abbassare
   `--keep-storage` o cambiare il filtro.
3. **Behat contro il pool non e' stato provato** (§1.9): il profilo va esercitato con un run vero,
   incluso il caso "run morto = device occupato".
4. **Le unit transient non sopravvivono al reboot** (`android-emulator*`, `android-chromedriver*`,
   `android-wd-bridge`): serve ricordarsi di `android-pool-up.sh`, o decidere di renderle
   persistenti (unit non-transient con `WantedBy=multi-user.target`).
5. **Quarta cella Android**: sconsigliata a 8 core (§1.7).
6. `--keep-storage` → `--reserved-space` per togliere il warning di deprecazione.
7. Il **gateway Docker cambia da istanza a istanza** (`10.231.0.1` per `learnflow-1`,
   `172.18.0.1` per `zippy-falcon`): se il pool viene usato su una istanza nuova, l'URL in
   `devices.conf` va adeguato (il bridge invece si adegua da solo).
