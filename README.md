# ai-vps-installer

Your own private ChatGPT-style AI on a VPS, in one command. The script looks at the server (CPU, RAM, GPU), picks the best open model that fits and answers fast enough, installs [Ollama](https://ollama.com) and [Open WebUI](https://openwebui.com), downloads and tunes the model, puts it behind automatic HTTPS and creates your admin account.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
```

Your conversations stay on your server: no API key, no per-message cost, no data sent to a third party.

[English](README.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Русский](README.ru.md)

## See what it would install first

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

## How the model is chosen

Speed first. A chat that writes 15 tokens per second or more feels instant; one that writes 5 feels broken, even if the model is smarter. So the installer:

1. keeps the models that fit in memory (RAM minus about 1.8 GB for the system and Open WebUI, or 92% of VRAM on a GPU),
2. estimates the speed of each one from the CPU (cores, AVX2) or the GPU, and takes the best model expected to reach the target, **15 tokens/s** by default,
3. downloads it, **measures the real speed** on your server, and steps down to a lighter model if it is under 80% of the target.

The list favours small recent models with a plain transformer architecture (Qwen 3, Gemma 3): on CPUs without AVX2 they are several times faster than hybrid designs of the same size.

Measured on the test VM (4 cores of a Xeon E5-2690, no AVX2, DDR3: a slow case), generation speed in tokens/s:

| Model | Download | 4 cores | 2 cores |
|---|---|---|---|
| `gemma3:270m` | 0.3 GB | 48 | 33 |
| `qwen3:0.6b` | 0.5 GB | 27 | 17 |
| `gemma3:1b` | 0.8 GB | 19 | 11 |
| `qwen3:1.7b` | 1.4 GB | 12 | 7 |
| `llama3.2:1b` | 1.3 GB | 14 | 10 |
| `qwen3.5:0.8b` | 1.2 GB | 8 | 8 |
| `qwen3.5:4b` | 3.3 GB | 6 | |

What it picks with the default target (15 tokens/s):

| Server | Model |
|---|---|
| 2 cores, no AVX2 | `qwen3:0.6b` |
| 4 cores, no AVX2 | `gemma3:1b` |
| 4 cores with AVX2, or 8 cores without | `qwen3:1.7b` |
| 8 cores with AVX2, 16 GB | `qwen3:4b` |
| 16+ cores with AVX2, 32 GB+ | `qwen3.6:35b-a3b` (MoE, 3B active) |
| NVIDIA / AMD GPU | up to `qwen3.6:27b`, `gpt-oss:120b`, `qwen3.5:122b-a10b` depending on VRAM |

Want it faster? `--speed 40` takes a lighter model. Smarter and slower? `--speed 8`, or `--speed 0` for the biggest model that fits. Or choose yourself: `--model qwen3:4b` (no speed check), add more with `--add-model deepseek-r1:7b`, or later `ai-ctl pull <model>`. Any tag from [ollama.com/library](https://ollama.com/library) works, and every downloaded model shows up in Open WebUI.

With an NVIDIA GPU (driver installed) the NVIDIA Container Toolkit is installed for you; AMD GPUs use the ROCm build of Ollama.

## What it sets up

- **Ollama** (pinned to the latest release) with flash attention, a q8_0 KV cache (half the memory of f16), one model in memory, and a context window sized from the free memory (4k to 32k). Its API listens on `127.0.0.1:11434` only.
- **Open WebUI** (pinned) connected to Ollama, with your model as the default, sign-up closed, telemetry off. The admin account is created at first start; its password is written to `/root/ai-vps-credentials.txt` (mode 600) and removed from the configuration once the login works.
- **Caddy** in `/opt/edge-proxy` for HTTPS with Let's Encrypt, on your domain or on a free `ai.<ip>.sslip.io` name. Shared with [n8n-installer](https://github.com/ACL-Cloud/n8n-installer).
- A **swap file** (4 GB) on servers under 8 GB of RAM without swap, after asking.
- A **test answer** and a speed measurement before finishing, so you know it really runs, and how fast.

## Daily use

```bash
sudo ai-ctl status            # containers, loaded model, RAM, disk
sudo ai-ctl models            # downloaded models
sudo ai-ctl pull gemma4:12b   # add a model, it shows up in Open WebUI
sudo ai-ctl rm qwen3:0.6b
sudo ai-ctl update            # latest Ollama and Open WebUI, chats and models kept
sudo ai-ctl logs
sudo ai-ctl uninstall         # keeps models and chats; --purge deletes them
```

To invite people, open Admin Panel > Users and add them, or turn sign-up back on in Admin Panel > Settings (new accounts wait for your approval).

## Use it from code

Open WebUI gives you an OpenAI-compatible API protected by keys: Settings > Account > API keys, then:

```bash
curl https://your-domain/api/chat/completions \
  -H "Authorization: Bearer sk-..." -H "Content-Type: application/json" \
  -d '{"model":"gemma3:1b","messages":[{"role":"user","content":"Hello"}]}'
```

On the server itself, the raw Ollama API is at `http://127.0.0.1:11434`.

## Options

| Option | Default | |
|---|---|---|
| `--domain NAME` | `ai.<ip>.sslip.io` | Domain pointing to the server |
| `--email ADDRESS` | `admin@<domain>` | Admin login, also Let's Encrypt notices |
| `--speed N` | 15 | Target speed in tokens/s; 0 = biggest model that fits |
| `--model TAG` | best that fits | Main model, no speed check |
| `--add-model TAG` | | Extra model, repeatable |
| `--ctx N` | from free memory | Context window in tokens |
| `--cpu` | GPU if found | Ignore the GPU |
| `--no-proxy` | Caddy | Open WebUI stays on `127.0.0.1:3000` behind your own proxy |
| `--swap SIZE` | asked under 8 GB | Swap file size |
| `--plan` | | Show hardware and choice, change nothing |
| `-y`, `--yes` | | No questions |
| `--lang en\|fr\|de\|es\|it\|pt\|ru` | from `$LANG` | Message language |

## Requirements

- Debian 11/12/13, Ubuntu 20.04 to 26.04, Rocky Linux or AlmaLinux 8 to 10, x86_64 or arm64
- 2 GB of RAM minimum, 4 GB or more for useful answers; a CPU with AVX2 is much faster
- On x86, a CPU that exposes x86-64-v2 (SSE4.2, POPCNT), which Open WebUI needs. Some VPS show a generic `kvm64` CPU without it: the installer stops with a clear message, ask your provider for the `host` CPU type
- Free disk: about 8 GB plus the model size
- Ports 80 and 443 reachable from the internet for the certificate

## FAQ

**How fast is it without a GPU?** See the table above: on a slow 4-core CPU without AVX2, a 1B model writes about 19 tokens per second and a 4B model about 6. Speed depends mostly on memory bandwidth and the size of the model, so recent CPUs with AVX2 or AVX-512, more cores and DDR5 go clearly faster. The installer measures it on your server and prints it at the end.

**Is a 1B model useful?** For chat, rewriting, summaries, translation, short code questions and n8n automations (classify, extract, reply), yes. For long reasoning, take a bigger model with `--speed 5` or a GPU.

**Which languages does it speak?** The Open WebUI interface follows each user's browser language (more than 50 languages, changeable in Settings > General). The models in the list are multilingual: Gemma 3 covers 140 languages and Qwen 3 119, so they answer in the language you write in. Each release is tested with questions in English, French, Spanish, German, Italian and Portuguese. The installer itself speaks English, French, German, Spanish, Italian, Portuguese and Russian: from the server's language or with `--lang`.

**My GPU is not detected.** Install the NVIDIA driver (`nvidia-smi` must work) or ROCm, reboot, and run the installer again: it keeps your settings and switches to the GPU.

**Can I run a model bigger than my memory?** Not well on a server: swapping makes it crawl. See [llm-vram-offload](https://github.com/ACL-Cloud/llm-vram-offload) to see what fits, and [local-ai-setup](https://github.com/ACL-Cloud/local-ai-setup) for a desktop PC.

**Automations?** [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) adds n8n on the same server; install it after this one (or run it again) and the Ollama credential in n8n works with `http://ollama:11434`.

## Tests

```bash
bash -n install.sh && shellcheck install.sh
```

Each release is installed on a fresh Debian 13 VM next to [n8n-installer](https://github.com/ACL-Cloud/n8n-installer): `--plan`, a full install, the speed test and the step-down to a lighter model, answers in six languages, a chat through the Open WebUI API, n8n reaching Ollama, re-runs, `ai-ctl status` and `uninstall`.

## Contributing

The model list is at the top of `install.sh` (`CPU_MODELS`, `GPU_MODELS`, with the MB read per token used for the speed estimate): new open models come out every month, pull requests that update it with measured speeds (`ai-ctl` prints them) are the most useful. Keep `shellcheck` clean and messages in all 7 languages (`T "english" "français" "deutsch" "español" "italiano" "português" "русский"`; English is the fallback when a translation is missing). Ideas go to [Discussions](https://github.com/ACL-Cloud/ai-vps-installer/discussions).

## Hosting

Need a server for it? This installer is tested on [ACLClouds AI VPS](https://aclclouds.com/en/vps/llm?utm_source=github&utm_campaign=ai-vps-installer); small plans run a 1B model at chat speed, and n8n fits next to it.

## License

MIT, (c) ACLClouds. Ollama is MIT-licensed, Open WebUI has [its own license](https://github.com/open-webui/open-webui/blob/main/LICENSE), and each model has its own terms (shown on its Ollama page).
