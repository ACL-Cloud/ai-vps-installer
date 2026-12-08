# ai-vps-installer

La tua IA privata in stile ChatGPT su un VPS, con un solo comando. Lo script analizza il server (CPU, RAM, GPU), sceglie il miglior modello aperto che ci sta e risponde abbastanza in fretta, installa [Ollama](https://ollama.com) e [Open WebUI](https://openwebui.com), scarica e ottimizza il modello, lo mette dietro HTTPS automatico e crea il tuo account amministratore.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
```

Le tue conversazioni restano sul tuo server: niente chiave API, nessun costo per messaggio, nessun dato inviato a terzi.

[English](README.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Русский](README.ru.md)

## Vedere prima cosa installerebbe

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash -s -- --plan
```

```
==> Detected hardware
  ✓ CPU : Intel(R) Xeon(R) CPU E5-2690 0 @ 2.90GHz, 4 cores, no AVX2 (slower)
  ✓ RAM : 7947 MB, swap 4095 MB, disk 31 GB free
  ✓ GPU : none, the model runs on the CPU

==> Model
  ✓ gemma3:1b  (Gemma 3 1B, catalogue 2026-12-08)
  ✓ download ~1 GB, context 32768 tokens, about 18 tokens/s expected (measured after the download)
  ✓ target : 15 tokens/s (change with --speed N)
```

## Come viene scelto il modello

Prima di tutto la velocità. Una chat che scrive 15 token al secondo o più sembra istantanea; una che ne scrive 5 sembra rotta, anche se il modello è più intelligente. Per questo l'installer:

1. tiene i modelli che stanno in memoria (la RAM meno circa 1,8 GB per il sistema e Open WebUI, oppure il 92% della VRAM su GPU),
2. stima la velocità di ciascuno in base alla CPU (core, AVX2) o alla GPU, e prende il modello migliore che dovrebbe raggiungere l'obiettivo, **15 token/s** di default,
3. lo scarica, **misura la velocità reale** sul tuo server e passa a un modello più leggero se resta sotto l'80% dell'obiettivo.

La lista privilegia modelli piccoli e recenti con un'architettura transformer classica (Qwen 3, Gemma 3): sulle CPU senza AVX2 sono parecchie volte più veloci dei modelli ibridi della stessa dimensione.

Misurato sulla VM di test (4 core di uno Xeon E5-2690, senza AVX2, DDR3: un caso lento), velocità di generazione in token/s:

| Modello | Download | 4 core | 2 core |
|---|---|---|---|
| `gemma3:270m` | 0,3 GB | 48 | 33 |
| `qwen3:0.6b` | 0,5 GB | 27 | 17 |
| `gemma3:1b` | 0,8 GB | 19 | 11 |
| `qwen3:1.7b` | 1,4 GB | 12 | 7 |
| `llama3.2:1b` | 1,3 GB | 14 | 10 |
| `qwen3.5:0.8b` | 1,2 GB | 8 | 8 |
| `qwen3.5:4b` | 3,3 GB | 6 | |

Cosa sceglie con l'obiettivo predefinito (15 token/s):

| Server | Modello |
|---|---|
| 2 core, senza AVX2 | `qwen3:0.6b` |
| 4 core, senza AVX2 | `gemma3:1b` |
| 4 core con AVX2, o 8 core senza | `qwen3:1.7b` |
| 8 core con AVX2, 16 GB | `qwen3:4b` |
| 16+ core con AVX2, 32 GB+ | `qwen3.6:35b-a3b` (MoE, 3B attivi) |
| GPU NVIDIA / AMD | fino a `qwen3.6:27b`, `gpt-oss:120b`, `qwen3.5:122b-a10b` a seconda della VRAM |

Più veloce? `--speed 40` prende un modello più leggero. Più intelligente e più lento? `--speed 8`, oppure `--speed 0` per il modello più grande che ci sta. Oppure scegli tu: `--model qwen3:4b` (senza controllo della velocità), aggiungine altri con `--add-model deepseek-r1:7b`, o più tardi con `ai-ctl pull <model>`. Funziona qualsiasi tag di [ollama.com/library](https://ollama.com/library), e ogni modello scaricato compare in Open WebUI.

Con una GPU NVIDIA (driver installato) il NVIDIA Container Toolkit viene installato in automatico; le GPU AMD usano la build ROCm di Ollama.

## Cosa configura

- **Ollama** (fissato all'ultima release) con flash attention, una cache KV q8_0 (metà della memoria di f16), un modello in memoria e una finestra di contesto calcolata sulla memoria libera (da 4k a 32k). La sua API ascolta solo su `127.0.0.1:11434`.
- **Open WebUI** (versione fissata) collegato a Ollama, con il tuo modello come predefinito, registrazioni chiuse e telemetria disattivata. L'account amministratore viene creato al primo avvio; la sua password viene scritta in `/root/ai-vps-credentials.txt` (modalità 600) e rimossa dalla configurazione non appena il login funziona.
- **Caddy** in `/opt/edge-proxy` per l'HTTPS con Let's Encrypt, sul tuo dominio o su un nome gratuito `ai.<ip>.sslip.io`. Condiviso con [n8n-installer](https://github.com/ACL-Cloud/n8n-installer).
- Un **file di swap** (4 GB) sui server con meno di 8 GB di RAM e senza swap, dopo averlo chiesto.
- Una **risposta di prova** e una misura della velocità prima di finire, così sai che funziona davvero, e quanto va veloce.

## Uso quotidiano

```bash
sudo ai-ctl status            # containers, loaded model, RAM, disk
sudo ai-ctl models            # downloaded models
sudo ai-ctl pull gemma4:12b   # add a model, it shows up in Open WebUI
sudo ai-ctl rm qwen3:0.6b
sudo ai-ctl update            # latest Ollama and Open WebUI, chats and models kept
sudo ai-ctl logs
sudo ai-ctl uninstall         # keeps models and chats; --purge deletes them
```

Per invitare altre persone, aggiungile da Admin Panel > Users, oppure riattiva la registrazione in Admin Panel > Settings (i nuovi account attendono la tua approvazione).

## Usarla dal codice

Open WebUI offre un'API compatibile con OpenAI protetta da chiavi: Settings > Account > API keys, poi:

```bash
curl https://your-domain/api/chat/completions \
  -H "Authorization: Bearer sk-..." -H "Content-Type: application/json" \
  -d '{"model":"gemma3:1b","messages":[{"role":"user","content":"Hello"}]}'
```

Sul server stesso, l'API di Ollama diretta è su `http://127.0.0.1:11434`.

## Opzioni

| Opzione | Predefinito | |
|---|---|---|
| `--domain NAME` | `ai.<ip>.sslip.io` | Dominio che punta al server |
| `--email ADDRESS` | `admin@<domain>` | Login amministratore, anche per gli avvisi di Let's Encrypt |
| `--speed N` | 15 | Velocità obiettivo in token/s; 0 = il modello più grande che ci sta |
| `--model TAG` | il migliore che ci sta | Modello principale, senza controllo della velocità |
| `--add-model TAG` | | Modello aggiuntivo, ripetibile |
| `--ctx N` | in base alla memoria libera | Finestra di contesto in token |
| `--cpu` | GPU se presente | Ignora la GPU |
| `--no-proxy` | Caddy | Open WebUI resta su `127.0.0.1:3000` dietro il tuo proxy |
| `--swap SIZE` | chiesto sotto gli 8 GB | Dimensione del file di swap |
| `--plan` | | Mostra hardware e scelta, senza modificare nulla |
| `-y`, `--yes` | | Nessuna domanda |
| `--lang en\|fr\|de\|es\|it\|pt\|ru` | da `$LANG` | Lingua dei messaggi |

## Requisiti

- Debian 11/12/13, Ubuntu da 20.04 a 26.04, Rocky Linux o AlmaLinux da 8 a 10, x86_64 o arm64
- Almeno 2 GB di RAM, 4 GB o più per risposte utili; una CPU con AVX2 è molto più veloce
- Su x86, una CPU che espone x86-64-v2 (SSE4.2, POPCNT), richiesto da Open WebUI. Alcuni VPS mostrano una CPU generica `kvm64` che non lo ha: l'installer si ferma con un messaggio chiaro; chiedi al tuo provider il tipo di CPU `host`
- Disco libero: circa 8 GB più la dimensione del modello
- Porte 80 e 443 raggiungibili da internet per il certificato

## FAQ

**Quanto va veloce senza GPU?** Guarda la tabella sopra: su una CPU lenta a 4 core senza AVX2, un modello 1B scrive circa 19 token al secondo e un modello 4B circa 6. La velocità dipende soprattutto dalla banda di memoria e dalla dimensione del modello, quindi le CPU recenti con AVX2 o AVX-512, più core e DDR5 vanno nettamente più veloci. L'installer la misura sul tuo server e la mostra alla fine.

**Un modello 1B serve a qualcosa?** Per chat, riscritture, riassunti, traduzioni, brevi domande sul codice e automazioni n8n (classificare, estrarre, rispondere), sì. Per ragionamenti lunghi, prendi un modello più grande con `--speed 5` o una GPU.

**Quali lingue parla?** L'interfaccia di Open WebUI segue la lingua del browser di ciascun utente (più di 50 lingue, modificabile in Settings > General). I modelli della lista sono multilingue: Gemma 3 copre 140 lingue e Qwen 3 119, quindi rispondono nella lingua in cui scrivi. Ogni release viene testata con domande in inglese, francese, spagnolo, tedesco, italiano e portoghese. L'installer parla inglese, francese, tedesco, spagnolo, italiano, portoghese e russo: in base alla lingua del server o con `--lang it`.

**La mia GPU non viene rilevata.** Installa il driver NVIDIA (`nvidia-smi` deve funzionare) o ROCm, riavvia e rilancia l'installer: mantiene le tue impostazioni e passa alla GPU.

**Posso usare un modello più grande della mia memoria?** Su un server non bene: lo swap lo rende lentissimo. Usa [llm-vram-offload](https://github.com/ACL-Cloud/llm-vram-offload) per vedere cosa ci sta, e [local-ai-setup](https://github.com/ACL-Cloud/local-ai-setup) per un PC desktop.

**Automazioni?** [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) aggiunge n8n sullo stesso server; installalo dopo questo (o rilancialo) e la credenziale Ollama in n8n funziona con `http://ollama:11434`.

## Test

```bash
bash -n install.sh && shellcheck install.sh
```

Ogni release viene installata su una VM Debian 13 nuova accanto a [n8n-installer](https://github.com/ACL-Cloud/n8n-installer): `--plan`, un'installazione completa, il test di velocità e il passaggio a un modello più leggero, risposte in sei lingue, una chat tramite l'API di Open WebUI, n8n che raggiunge Ollama, nuovi lanci, `ai-ctl status` e `uninstall`.

## Contribuire

La lista dei modelli è all'inizio di `install.sh` (`CPU_MODELS`, `GPU_MODELS`, con i MB letti per token usati per stimare la velocità): ogni mese escono nuovi modelli aperti, e le pull request che la aggiornano con velocità misurate (`ai-ctl` le mostra) sono le più utili. `shellcheck` deve restare pulito e i messaggi in tutte e 7 le lingue (`T "english" "français" "deutsch" "español" "italiano" "português" "русский"`; se manca una traduzione si usa l'inglese). Le idee vanno nelle [Discussions](https://github.com/ACL-Cloud/ai-vps-installer/discussions).

## Hosting

Ti serve un server? Questo installer è testato sui [VPS IA di ACLClouds](https://aclclouds.com/it/vps/llm?utm_source=github&utm_campaign=ai-vps-installer); i piani piccoli fanno girare un modello 1B a velocità da chat, e n8n ci sta accanto.

## Licenza

MIT, (c) ACLClouds. Ollama è sotto licenza MIT, Open WebUI ha [una propria licenza](https://github.com/open-webui/open-webui/blob/main/LICENSE), e ogni modello ha le sue condizioni (indicate nella sua pagina su Ollama).
