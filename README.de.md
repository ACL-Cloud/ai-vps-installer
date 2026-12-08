# ai-vps-installer

Eine eigene, private KI im Stil von ChatGPT auf einem VPS, mit einem Befehl. Das Skript schaut sich den Server an (CPU, RAM, GPU), wählt das beste offene Modell, das hineinpasst und schnell genug antwortet, installiert [Ollama](https://ollama.com) und [Open WebUI](https://openwebui.com), lädt das Modell herunter und stimmt es ab, stellt es hinter automatisches HTTPS und legt Ihr Admin-Konto an.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
```

Ihre Unterhaltungen bleiben auf Ihrem Server: kein API-Schlüssel, keine Kosten pro Nachricht, keine Daten bei Dritten.

[English](README.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Русский](README.ru.md)

## Erst ansehen, was installiert würde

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

## Wie das Modell gewählt wird

Geschwindigkeit zuerst. Ein Chat, der 15 Tokens pro Sekunde oder mehr schreibt, wirkt sofort; einer mit 5 wirkt kaputt, auch wenn das Modell klüger ist. Deshalb:

1. behält der Installer die Modelle, die in den Speicher passen (RAM minus etwa 1,8 GB für System und Open WebUI, oder 92 % des VRAM auf einer GPU),
2. schätzt die Geschwindigkeit jedes Modells anhand der CPU (Kerne, AVX2) oder der GPU und nimmt das beste Modell, das voraussichtlich das Ziel erreicht, standardmäßig **15 Tokens/s**,
3. lädt es herunter, **misst die echte Geschwindigkeit** auf Ihrem Server und weicht auf ein leichteres Modell aus, wenn sie unter 80 % des Ziels liegt.

Die Liste bevorzugt kleine, aktuelle Modelle mit klassischer Transformer-Architektur (Qwen 3, Gemma 3): Auf CPUs ohne AVX2 sind sie um ein Mehrfaches schneller als hybride Designs gleicher Größe.

Gemessen auf der Test-VM (4 Kerne eines Xeon E5-2690, ohne AVX2, DDR3: ein langsamer Fall), Generierungsgeschwindigkeit in Tokens/s:

| Modell | Download | 4 Kerne | 2 Kerne |
|---|---|---|---|
| `gemma3:270m` | 0,3 GB | 48 | 33 |
| `qwen3:0.6b` | 0,5 GB | 27 | 17 |
| `gemma3:1b` | 0,8 GB | 19 | 11 |
| `qwen3:1.7b` | 1,4 GB | 12 | 7 |
| `llama3.2:1b` | 1,3 GB | 14 | 10 |
| `qwen3.5:0.8b` | 1,2 GB | 8 | 8 |
| `qwen3.5:4b` | 3,3 GB | 6 | |

Was mit dem Standardziel (15 Tokens/s) gewählt wird:

| Server | Modell |
|---|---|
| 2 Kerne, ohne AVX2 | `qwen3:0.6b` |
| 4 Kerne, ohne AVX2 | `gemma3:1b` |
| 4 Kerne mit AVX2, oder 8 Kerne ohne | `qwen3:1.7b` |
| 8 Kerne mit AVX2, 16 GB | `qwen3:4b` |
| 16+ Kerne mit AVX2, 32 GB+ | `qwen3.6:35b-a3b` (MoE, 3B aktiv) |
| NVIDIA- / AMD-GPU | je nach VRAM bis zu `qwen3.6:27b`, `gpt-oss:120b`, `qwen3.5:122b-a10b` |

Schneller? `--speed 40` nimmt ein leichteres Modell. Klüger und langsamer? `--speed 8`, oder `--speed 0` für das größte Modell, das passt. Oder selbst wählen: `--model qwen3:4b` (ohne Geschwindigkeitsprüfung), weitere mit `--add-model deepseek-r1:7b` hinzufügen oder später mit `ai-ctl pull <model>`. Jeder Tag aus [ollama.com/library](https://ollama.com/library) funktioniert, und jedes heruntergeladene Modell erscheint in Open WebUI.

Mit einer NVIDIA-GPU (Treiber installiert) wird das NVIDIA Container Toolkit automatisch installiert; AMD-GPUs nutzen die ROCm-Variante von Ollama.

## Was eingerichtet wird

- **Ollama** (auf das neueste Release gepinnt) mit Flash Attention, einem q8_0-KV-Cache (halber Speicherbedarf gegenüber f16), einem Modell im Speicher und einem Kontextfenster, das sich nach dem freien Speicher richtet (4k bis 32k). Die API lauscht nur auf `127.0.0.1:11434`.
- **Open WebUI** (gepinnt), mit Ollama verbunden, Ihr Modell als Standard, Registrierung geschlossen, Telemetrie aus. Das Admin-Konto wird beim ersten Start angelegt; sein Passwort steht in `/root/ai-vps-credentials.txt` (Modus 600) und wird aus der Konfiguration entfernt, sobald die Anmeldung funktioniert.
- **Caddy** in `/opt/edge-proxy` für HTTPS mit Let's Encrypt, auf Ihrer Domain oder auf einem kostenlosen Namen `ai.<ip>.sslip.io`. Gemeinsam genutzt mit [n8n-installer](https://github.com/ACL-Cloud/n8n-installer).
- Eine **Swap-Datei** (4 GB) auf Servern mit weniger als 8 GB RAM ohne Swap, nach Rückfrage.
- Eine **Testantwort** und eine Geschwindigkeitsmessung zum Schluss, damit Sie wissen, dass es wirklich läuft und wie schnell.

## Im Alltag

```bash
sudo ai-ctl status            # containers, loaded model, RAM, disk
sudo ai-ctl models            # downloaded models
sudo ai-ctl pull gemma4:12b   # add a model, it shows up in Open WebUI
sudo ai-ctl rm qwen3:0.6b
sudo ai-ctl update            # latest Ollama and Open WebUI, chats and models kept
sudo ai-ctl logs
sudo ai-ctl uninstall         # keeps models and chats; --purge deletes them
```

Um andere einzuladen, unter Admin Panel > Users Personen hinzufügen oder die Registrierung unter Admin Panel > Settings wieder einschalten (neue Konten warten auf Ihre Freigabe).

## Aus eigenem Code nutzen

Open WebUI bietet eine OpenAI-kompatible API, die mit Schlüsseln geschützt ist: Settings > Account > API keys, dann:

```bash
curl https://your-domain/api/chat/completions \
  -H "Authorization: Bearer sk-..." -H "Content-Type: application/json" \
  -d '{"model":"gemma3:1b","messages":[{"role":"user","content":"Hello"}]}'
```

Auf dem Server selbst ist die rohe Ollama-API unter `http://127.0.0.1:11434` erreichbar.

## Optionen

| Option | Standard | |
|---|---|---|
| `--domain NAME` | `ai.<ip>.sslip.io` | Domain, die auf den Server zeigt |
| `--email ADDRESS` | `admin@<domain>` | Admin-Login, auch für Hinweise von Let's Encrypt |
| `--speed N` | 15 | Zielgeschwindigkeit in Tokens/s; 0 = größtes Modell, das passt |
| `--model TAG` | bestes, das passt | Hauptmodell, ohne Geschwindigkeitsprüfung |
| `--add-model TAG` | | Zusätzliches Modell, mehrfach verwendbar |
| `--ctx N` | nach freiem Speicher | Kontextfenster in Tokens |
| `--cpu` | GPU, falls vorhanden | GPU ignorieren |
| `--no-proxy` | Caddy | Open WebUI bleibt auf `127.0.0.1:3000` hinter Ihrem eigenen Proxy |
| `--swap SIZE` | Abfrage unter 8 GB | Größe der Swap-Datei |
| `--plan` | | Hardware und Auswahl anzeigen, nichts ändern |
| `-y`, `--yes` | | Keine Rückfragen |
| `--lang en\|fr\|de\|es\|it\|pt\|ru` | aus `$LANG` | Sprache der Meldungen |

## Voraussetzungen

- Debian 11/12/13, Ubuntu 20.04 bis 26.04, Rocky Linux oder AlmaLinux 8 bis 10, x86_64 oder arm64
- Mindestens 2 GB RAM, 4 GB oder mehr für brauchbare Antworten; eine CPU mit AVX2 ist deutlich schneller
- Auf x86 eine CPU mit x86-64-v2 (SSE4.2, POPCNT), die Open WebUI braucht. Manche VPS zeigen eine generische `kvm64`-CPU ohne diese Befehle: Der Installer bricht dann mit einer klaren Meldung ab; fragen Sie Ihren Anbieter nach dem CPU-Typ `host`
- Freier Speicherplatz: etwa 8 GB plus die Größe des Modells
- Ports 80 und 443 aus dem Internet erreichbar, für das Zertifikat

## FAQ

**Wie schnell ist es ohne GPU?** Siehe die Tabelle oben: Auf einer langsamen 4-Kern-CPU ohne AVX2 schreibt ein 1B-Modell etwa 19 Tokens pro Sekunde, ein 4B-Modell etwa 6. Die Geschwindigkeit hängt vor allem von der Speicherbandbreite und der Modellgröße ab, aktuelle CPUs mit AVX2 oder AVX-512, mehr Kernen und DDR5 sind also deutlich schneller. Der Installer misst sie auf Ihrem Server und zeigt sie am Ende an.

**Taugt ein 1B-Modell etwas?** Für Chat, Umformulieren, Zusammenfassungen, Übersetzungen, kurze Code-Fragen und n8n-Automatisierungen (klassifizieren, extrahieren, antworten): ja. Für längeres Schlussfolgern ein größeres Modell mit `--speed 5` oder eine GPU nehmen.

**Welche Sprachen spricht es?** Die Oberfläche von Open WebUI folgt der Browsersprache jedes Nutzers (mehr als 50 Sprachen, änderbar unter Settings > General). Die Modelle in der Liste sind mehrsprachig: Gemma 3 deckt 140 Sprachen ab, Qwen 3 119, sie antworten also in der Sprache, in der Sie schreiben. Jedes Release wird mit Fragen auf Englisch, Französisch, Spanisch, Deutsch, Italienisch und Portugiesisch getestet. Der Installer selbst spricht Englisch, Französisch, Deutsch, Spanisch, Italienisch, Portugiesisch und Russisch: automatisch nach der Sprache des Servers oder mit `--lang de`.

**Meine GPU wird nicht erkannt.** Den NVIDIA-Treiber (`nvidia-smi` muss funktionieren) oder ROCm installieren, neu starten und den Installer erneut ausführen: Er behält Ihre Einstellungen und wechselt auf die GPU.

**Kann ich ein Modell betreiben, das größer als mein Speicher ist?** Auf einem Server nicht gut: Swapping macht es extrem langsam. Mit [llm-vram-offload](https://github.com/ACL-Cloud/llm-vram-offload) sehen Sie, was passt, und [local-ai-setup](https://github.com/ACL-Cloud/local-ai-setup) ist für den Desktop-PC gedacht.

**Automatisierungen?** [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) fügt n8n auf demselben Server hinzu; installieren Sie ihn nach diesem (oder führen Sie ihn erneut aus), dann funktionieren die Ollama-Zugangsdaten in n8n mit `http://ollama:11434`.

## Tests

```bash
bash -n install.sh && shellcheck install.sh
```

Jedes Release wird auf einer frischen Debian-13-VM neben [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) installiert: `--plan`, eine vollständige Installation, der Geschwindigkeitstest und das Ausweichen auf ein leichteres Modell, Antworten in sechs Sprachen, ein Chat über die Open-WebUI-API, n8n mit Zugriff auf Ollama, erneute Läufe, `ai-ctl status` und `uninstall`.

## Mitwirken

Die Modellliste steht oben in `install.sh` (`CPU_MODELS`, `GPU_MODELS`, mit den pro Token gelesenen MB für die Geschwindigkeitsschätzung): Jeden Monat erscheinen neue offene Modelle, und Pull Requests, die die Liste mit gemessenen Geschwindigkeiten aktualisieren (`ai-ctl` gibt sie aus), helfen am meisten. `shellcheck` muss sauber bleiben, Meldungen in allen 7 Sprachen (`T "english" "français" "deutsch" "español" "italiano" "português" "русский"`; fehlt eine Übersetzung, wird Englisch verwendet). Ideen gehören in die [Discussions](https://github.com/ACL-Cloud/ai-vps-installer/discussions).

## Hosting

Sie brauchen einen Server dafür? Dieser Installer wird auf den [KI-VPS von ACLClouds](https://aclclouds.com/de/vps/llm?utm_source=github&utm_campaign=ai-vps-installer) getestet; kleine Tarife betreiben ein 1B-Modell in Chat-Geschwindigkeit, und n8n passt daneben.

## Lizenz

MIT, (c) ACLClouds. Ollama steht unter MIT-Lizenz, Open WebUI hat [eine eigene Lizenz](https://github.com/open-webui/open-webui/blob/main/LICENSE), und jedes Modell hat eigene Bedingungen (auf seiner Ollama-Seite angegeben).
