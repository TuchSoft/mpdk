# Pool di endpoint Android WebDriver (z420)

Tre device Android reali-emulati su z420, ognuno esposto come **endpoint WebDriver** che
Behat puo' usare. Servono a far girare **celle Android in parallelo** nella matrice di test
(vedi `system-moodle-test-farm`).

Verificato il **10/10/2026**. Macchina: `z420` (HP Z420, 8 core, 30 GB RAM), Ubuntu 25.10.

---

## Il vincolo che determina tutto: una sessione per device

**ChromeDriver tiene UNA SOLA sessione per device.** Non e' una limitazione aggirabile: se
provi ad aprire una seconda sessione sullo stesso device mentre la prima e' viva, ChromeDriver
risponde:

```json
{"value":{"error":"unknown error","message":"unknown error: Device emulator-5554 is already in use", ...}}
```

Conseguenza per la matrice: **due celle Android non possono stare sullo stesso device.** Da qui
i tre device e il mapping 1:1 `cella -> device -> chromedriver`.

---

## Il pool

| Cella | AVD | Device (`adb`) | Chromedriver | Porta | Unit systemd | URL (host / container) |
|---|---|---|---|---|---|---|
| 1 | `test35`  | `emulator-5554` | `124.0.6367.207` | **9515** | `android-chromedriver` | `127.0.0.1:9515` / `10.231.0.1:9515` |
| 2 | `test35b` | `emulator-5556` | `124.0.6367.207` | **9516** | `android-chromedriver-2` | `127.0.0.1:9516` / `10.231.0.1:9516` |
| 3 | `test35c` | `emulator-5558` | `124.0.6367.207` | **9517** | `android-chromedriver-3` | `127.0.0.1:9517` / `10.231.0.1:9517` |

Gli URL "container" passano dal bridge e dipendono dal gateway della rete dell'istanza: vedi
la sezione **Raggiungibilita' dai container Moodle** piu' sotto.

Le unit **emulatore** corrispondenti sono `android-emulator` (`test35`), `android-emulator-2`
(`test35b`), `android-emulator-3` (`test35c`).

Tutte e sei sono unit **transient** (`systemd-run`), quindi **non sopravvivono a un reboot**:
dopo il riavvio si riaccendono con lo script sotto.

### Identita' dei device

I tre AVD sono **omogenei**, cosi' le celle della matrice sono comparabili:

- system image `system-images;android-35;google_apis;x86_64` (API **35**)
- Chrome **`124.0.6367.219`** (nella system image, `PlayStore.enabled = no` → non si aggiorna)
- profilo hardware identico: `320x640` @ `160dpi`, `hw.cpu.ncore = 4`, `hw.ramSize = 96M`,
  `vm.heapSize = 64M`, `hw.gpu.enabled = no`, `disk.dataPartition.size = 6 GB`

`test35b`/`test35c` sono stati creati con `avdmanager` dallo **stesso** system image e con la
`config.ini` di `test35` replicata verbatim (cambiano solo `avd.id`/`avd.name`). **Non** sono
cloni della directory di `test35`: conteneva un `userdata-qemu.img.qcow2` da 1.5 GB in scrittura.

---

## Versioni: il chromedriver giusto (e il disallineamento da sapere)

Chrome nell'immagine e chromedriver **non sono lo stesso build**:

- Chrome sul device: **`124.0.6367.219`** — build di tipo *Play*, non Chrome-for-Testing
- ChromeDriver installato: **`124.0.6367.207`** — da [Chrome for Testing](https://googlechromelabs.github.io/chrome-for-testing/)

Il build esatto `.219` **non esiste** su Chrome for Testing: il piu' alto del ramo 124 e' `.207`.
Non e' un problema, perche' **ChromeDriver verifica solo la major version**: 124 con 124 va.
Verificato a mano: la sessione risponde con `browserVersion: "124.0.6367.219"` e
`platformName: "android"` usando il driver `.207`.

Se un giorno Chrome sull'immagine cambia major, **va aggiornato il driver**:

```bash
# sul Mac (o su z420): trova il chromedriver per la major di Chrome
curl -sS https://googlechromelabs.github.io/chrome-for-testing/known-good-versions-with-downloads.json \
  | jq -r '.versions[] | select(.version|startswith("124.")) | .downloads.chromedriver[]
           | select(.platform=="linux64") | .url' | tail -1
```

Installazione attuale su z420:

- driver: `/home/mattia/chromedriver/chromedriver-linux64/chromedriver` (scompattato)
- symlink stabile: `/home/mattia/bin/chromedriver`
- log: `/home/mattia/chromedriver/chromedriver-<porta>.log`

---

## Riavvio: `android-pool-up.sh`

Dopo un reboot (o se qualcosa e' morto) tutto il pool si rialza con **un comando**:

```bash
ssh z420 /home/mattia/bin/android-pool-up.sh --wait    # alza emulatori + driver, aspetta i 3 /status
ssh z420 /home/mattia/bin/android-pool-down.sh         # spegne tutto, lascia Docker e i dischi in pace
```

> **Usa il percorso completo.** `ssh z420 <comando>` esegue una shell **non interattiva**, che su
> Ubuntu **non legge `~/.bashrc`**: `~/bin` **non e' nel `PATH`** e `ssh z420 android-pool-up.sh`
> muore con `command not found`. Verificato il 10/10/2026.

`android-pool-up.sh` vive in `/home/mattia/bin/` su z420 ed e' **idempotente**: quello che e'
gia' su lo lascia su. `--wait` ritorna **exit 0 solo se tutti e tre i `/status` sono `ready`**,
quindi e' usabile come guardia in uno script.

> **Trappola nota (bug vero, trovato e corretto il 10/10/2026).** Le unit transient morte male
> restano in stato `failed` e `systemd-run --unit=NOME` si rifiuta di riusare il nome:
> `Failed to start transient service unit: Unit android-emulator-2.service was already loaded
> or has a fragment file.` Il secondo giro di `pool-up` **falliva** per questo. Ora lo script
> fa `systemctl reset-failed` prima di ogni partenza e passa `--collect`. Se aggiungi unit
> transient a mano, fai lo stesso, o le vedrai fallire "a caso" al secondo avvio.

### Stato e prova

```bash
ssh z420 /home/mattia/bin/android-pool-stat.sh   # tabella stato + risorse, exit 0 se 3/3 ready
ssh z420 /home/mattia/android-pool-proof.sh      # prova end-to-end 3/3, exit 0 se tutto ok

# oppure a mano:
ssh z420 'ss -ltn | grep -E "951[567]"'
ssh z420 'for p in 9515 9516 9517; do curl -s http://127.0.0.1:$p/status | jq -c .value.ready; done'
```

`android-pool-stat.sh` stampa anche RAM, swap, load e RSS degli emulatori: e' il modo rapido per
accorgersi se il pool sta soffrendo.

`android-pool-proof.sh` apre **tre sessioni in parallelo**, una per device, fa caricare a
ciascuna una pagina diversa da un server locale e verifica che ognuna rilegga il **proprio**
titolo — cioe' che i device siano davvero indipendenti.

---

## Com'e' fatto un client (a mano)

```bash
# 1. sessione, agganciata al device che ci interessa
curl -sS -X POST http://127.0.0.1:9515/session \
  -H 'Content-Type: application/json' -d '{
    "capabilities": {"alwaysMatch": {"browserName": "chrome",
      "goog:chromeOptions": {
        "androidPackage": "com.android.chrome",
        "androidDeviceSerial": "emulator-5554"}}}}'
# -> {"value":{...,"sessionId":"...","capabilities":{...,"browserVersion":"124.0.6367.219",
#     "chrome":{"chromedriverVersion":"124.0.6367.207 ..."},"platformName":"android"}}}

# 2. naviga
curl -sS -X POST http://127.0.0.1:9515/session/$SID/url \
  -H 'Content-Type: application/json' -d '{"url":"https://example.com"}'
# -> {"value":null}      HTTP 200

# 3. leggi
curl -sS http://127.0.0.1:9515/session/$SID/url     # {"value":"https://example.com/"}
curl -sS http://127.0.0.1:9515/session/$SID/title   # {"value":"Example Domain"}

# 4. CHIUDI SEMPRE — altrimenti il device resta occupato e la cella successiva muore
curl -sS -X DELETE http://127.0.0.1:9515/session/$SID   # {"value":null}  HTTP 200
```

`androidPackage` e' il flag che fa entrare ChromeDriver in modalita' Android: parla col device
via `adb` (per questo `adb` deve stare nel `PATH` della unit — lo script lo imposta).

**Il server locale visto dall'emulatore:** `10.0.2.2` e' il loopback della macchina host come lo
vede l'emulatore. Un server su `127.0.0.1:8099` di z420 e' raggiungibile dal device come
`http://10.0.2.2:8099/`. Comodo per servire fixture di test senza dipendere dalla rete.

---

## Raggiungibilita' dai container Moodle (il pezzo che mancava)

**Behat di `moodle test` gira DENTRO il container webserver**, non sull'host. E ChromeDriver
ascolta su `127.0.0.1`: per il container `127.0.0.1` e' il container stesso. Quindi i tre
endpoint, cosi' come sono, **Behat non li puo' usare** — e nemmeno il gateway della rete basta,
perche' sul lato host ChromeDriver non ascolta su quell'indirizzo:

```
$ docker exec moodle-learnflow-1-webserver-1 curl -sS http://127.0.0.1:9515/status
curl: (7) Failed to connect to 127.0.0.1 port 9515 ...     # e' il container, non z420
$ docker exec ... curl -sS http://10.231.0.1:9515/status   # il gateway della rete
curl: (7) Failed to connect to 10.231.0.1 port 9515 ...
```

Il pezzo mancante e' **`android-wd-bridge`** (unit `android-wd-bridge`, script
`/home/mattia/bin/android-wd-bridge.py`): un piccolo proxy HTTP che ascolta **solo sugli
indirizzi gateway delle reti Docker** (`docker0` + `br-*`) e inoltra a `127.0.0.1:<porta>`
**riscrivendo l'header `Host`**. Lo alza e lo spegne `android-pool-up.sh` / `-down.sh`.

### Perche' un proxy HTTP e non un semplice inoltro di porta

Un inoltro TCP (socat) arriva fino a ChromeDriver e viene **rifiutato lo stesso**, perche'
ChromeDriver controlla l'header `Host` e lo vuole locale:

```
[SEVERE]: Rejecting request with non-local host: 10.231.0.1:9515
```

`--allowed-origins=*` (che pure e' impostato) **non lo risolve**: quello e' il controllo
sull'header `Origin`, un'altra cosa. E `--allowed-ips` **non accetta CIDR** (`Invalid IP
address 172.16.0.0/12. Exiting...`), mentre l'IP sorgente di un container e' l'IP **del
container**, non il gateway: filtrare per IP non e' praticabile. L'unica via e' riscrivere
`Host` in `127.0.0.1:<porta>` prima di inoltrare — da cui il proxy.

Testato da dentro il container: `POST /session` risponde
`browserVersion: "124.0.6367.219"`, `platformName: "android"`, naviga su example.com e
rilegge `Example Domain`. **Il container pilota Android.**

### URL da usare da un container

Da un container l'endpoint e' il **gateway della propria rete**, non `127.0.0.1`:

| Cella | AVD | URL dall'host | URL da un container |
|---|---|---|---|
| 1 | `test35`  | `http://127.0.0.1:9515` | `http://10.231.0.1:9515` |
| 2 | `test35b` | `http://127.0.0.1:9516` | `http://10.231.0.1:9516` |
| 3 | `test35c` | `http://127.0.0.1:9517` | `http://10.231.0.1:9517` |

`10.231.0.1` e' il gateway di `moodle-learnflow-1_default`. Per un'altra istanza il gateway
cambia (es. `172.18.0.1` per `moodle-zippy-falcon_default`) e si legge con:

```bash
docker inspect <container> -f '{{range .NetworkSettings.Networks}}{{.Gateway}}{{end}}'
```

### Sicurezza: la LAN resta fuori

Il listener e' **solo** sugli indirizzi dei bridge Docker, **mai** su `192.168.1.44`:
l'endpoint resta **irraggiungibile dalla LAN**, e questo conta perche' ChromeDriver non ha
autenticazione e chi lo raggiunge puo' pilotare un browser. Verificato:

| Da | Esito |
|---|---|
| `192.168.1.44:9515` (LAN) | **rifiutata** |
| `127.0.0.1:9515` (host) | `ready=true` |
| `10.231.0.1:9515` (container) | `ready=true` |

ChromeDriver per conto suo continua ad ascoltare **solo** su `127.0.0.1`: il bridge e' l'unica
via d'ingresso.

---

## Agganciare Behat (profilo Moodle)

`$CFG->behat_profiles` e' il gancio ufficiale: un profilo per cella, `wd_host` = porta della
cella, e le capability che identificano il device.

```php
$CFG->behat_profiles = [
    'android1' => [
        'browser' => 'chrome',
        'wd_host' => 'http://127.0.0.1:9515',
        'capabilities' => [
            'browserName' => 'chrome',
            'goog:chromeOptions' => [
                'androidPackage'      => 'com.android.chrome',
                'androidDeviceSerial' => 'emulator-5554',
            ],
        ],
    ],
    'android2' => [ /* ... 'http://127.0.0.1:9516' ... 'emulator-5556' */ ],
    'android3' => [ /* ... 'http://127.0.0.1:9517' ... 'emulator-5558' */ ],
];
```

> **Stato: non ancora esercitato.** Il **10/10/2026** e' stato verificato l'**endpoint WebDriver**
> (sessioni, navigazione, screenshot: 3/3 in parallelo). Un **run Behat di Moodle** contro questo
> pool **non e' ancora stato fatto**: da collaudare, incluso come i run paralleli
> (`admin/tool/behat/cli/init.php --parallel=N`) scelgano il profilo giusto per run.

---

## Risorse: perche' tre e non quattro

Misurato il 10/10/2026 con **3 emulatori + 3 chromedriver idle**:

| | valore |
|---|---|
| RSS emulatori | **10.5 GB** totali (~3.5 GB l'uno) |
| RAM | 30 GB: 13-14 usati, **15-16 disponibili** |
| Swap | 352 KiB su 8 GB — **mai toccato** |
| Pressure memoria | `some avg10=0.00`, `full=0.00` — nessuna sofferenza |
| Load average | ~2.7 di fondo → **7-8** con i 3 emulatori idle su 8 core |
| OOM | nessuno |

La memoria sta larga. **Il collo di bottiglia sono i core**: con la farm di container accesa il
load va a 7-8 su 8 core. `full` CPU pressure resta 0.00 (nessuna fame totale), ma **il margine
per una quarta cella Android non c'e'**: un quarto emulatore porterebbe il load sopra il numero
di core e litigherebbe con i run Behat. **Tre e' il tetto sensato.**

Costo su disco: `~/.android` = **6.7 GB** (test35 4.0 GB, test35b 1.4 GB, test35c 1.4 GB), su un
SSD da 92 GB con 41 GB liberi. Vale la pena saperlo prima di aggiungere device.

---

## Dove sono le cose su z420

| Cosa | Percorso |
|---|---|
| Android SDK | `/home/mattia/android-sdk` |
| AVD | `/home/mattia/.android/avd/{test35,test35b,test35c}.avd` |
| Chromedriver | `/home/mattia/chromedriver/chromedriver-linux64/chromedriver` |
| symlink | `/home/mattia/bin/chromedriver` |
| Script di gestione | `/home/mattia/bin/android-pool-{up,down,stat}.sh` |
| Bridge per i container | `/home/mattia/bin/android-wd-bridge.py` (unit `android-wd-bridge`) |
| Prove | `/home/mattia/android-pool-proof.sh`, `/home/mattia/android-wd-proof.sh` |
| Log driver | `/home/mattia/chromedriver/chromedriver-<porta>.log` |

Unit systemd transient: `android-emulator{,-2,-3}`, `android-chromedriver{,-2,-3}`,
`android-wd-bridge`. Sono **tutte transient**: non sopravvivono a un reboot.
