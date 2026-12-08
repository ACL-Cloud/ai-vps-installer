# ai-vps-installer

Your own private ChatGPT-style AI on a VPS, in one command. The script looks at the server (CPU, RAM, GPU), picks the best open model that fits, installs [Ollama](https://ollama.com) and [Open WebUI](https://openwebui.com), downloads and tunes the model, puts it behind automatic HTTPS and creates your admin account.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
```

Your conversations stay on your server: no API key, no per-message cost, no data sent to a third party.

[Version française](README.fr.md)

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
  ✓ qwen3.5:4b  (Qwen 3.5 4B, catalogue 2026-12-08)
  ✓ download ~3 GB, context 8192 tokens, fine on CPU, a few words per second
```

## How the model is chosen

The installer computes the memory left for the model (RAM minus about 1.8 GB for the system and Open WebUI, or 92% of VRAM on a GPU) and takes the first model of the list that fits with its context cache:

| Server RAM (no GPU) | Model | Download |
|---|---|---|
| 2 to 5 GB | `qwen3.5:0.8b` | 1.2 GB |
| 6 GB | `qwen3.5:2b` | 2.7 GB |
| 8 GB | `qwen3.5:4b` | 3.3 GB |
| 12 to 16 GB | `qwen3.5:9b` | 6.6 GB |
| 20 GB | `gpt-oss:20b` (MoE) | 14 GB |
| 24 GB | `qwen3:30b-a3b` (MoE) | 19 GB |
| 32 GB and more | `qwen3.6:35b-a3b` (MoE) | 23 GB |

On CPU, mixture-of-experts (MoE) models are preferred: they only read 3 to 4 billion parameters per word, so a 30B MoE answers about as fast as a 4B dense model while being much smarter. Dense models above 10B are skipped on CPU because they answer too slowly. With 2 cores or fewer, the installer stays at 4B.

With an NVIDIA GPU (driver installed) or an AMD GPU (ROCm), the list goes up to `qwen3.6:27b`, `gpt-oss:120b` and `qwen3.5:122b-a10b` depending on VRAM, and the NVIDIA Container Toolkit is installed for you.

You can always choose: `--model gemma4:12b`, add more with `--add-model deepseek-r1:7b`, or later `ai-ctl pull <model>`. Any tag from [ollama.com/library](https://ollama.com/library) works.

## What it sets up

- **Ollama** (pinned to the latest release) with flash attention, a q8_0 KV cache (half the memory of f16), one model in memory, and a context window sized from the free memory (4k to 32k). Its API listens on `127.0.0.1:11434` only.
- **Open WebUI** (pinned) connected to Ollama, with your model as the default, sign-up closed, telemetry off. The admin account is created at first start; its password is written to `/root/ai-vps-credentials.txt` (mode 600) and removed from the configuration once the login works.
- **Caddy** in `/opt/edge-proxy` for HTTPS with Let's Encrypt, on your domain or on a free `ai.<ip>.sslip.io` name. Shared with [n8n-installer](https://github.com/ACL-Cloud/n8n-installer).
- A **swap file** (4 GB) on servers under 8 GB of RAM without swap, after asking.
- A **test answer** from the model before finishing, so you know it really runs.

## Daily use

```bash
sudo ai-ctl status            # containers, loaded model, RAM, disk
sudo ai-ctl models            # downloaded models
sudo ai-ctl pull gemma4:12b   # add a model, it shows up in Open WebUI
sudo ai-ctl rm qwen3.5:2b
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
  -d '{"model":"gpt-oss:20b","messages":[{"role":"user","content":"Hello"}]}'
```

On the server itself, the raw Ollama API is at `http://127.0.0.1:11434`.

## Options

| Option | Default | |
|---|---|---|
| `--domain NAME` | `ai.<ip>.sslip.io` | Domain pointing to the server |
| `--email ADDRESS` | `admin@<domain>` | Admin login, also Let's Encrypt notices |
| `--model TAG` | best that fits | Main model |
| `--add-model TAG` | | Extra model, repeatable |
| `--ctx N` | from free memory | Context window in tokens |
| `--cpu` | GPU if found | Ignore the GPU |
| `--no-proxy` | Caddy | Open WebUI stays on `127.0.0.1:3000` behind your own proxy |
| `--swap SIZE` | asked under 8 GB | Swap file size |
| `--plan` | | Show hardware and choice, change nothing |
| `-y`, `--yes` | | No questions |
| `--lang en\|fr` | from `$LANG` | Message language |

## Requirements

- Debian 11/12/13, Ubuntu 20.04 to 26.04, Rocky Linux or AlmaLinux 8 to 10, x86_64 or arm64
- 2 GB of RAM minimum, 4 GB or more for useful answers; a CPU with AVX2 is much faster
- On x86, a CPU that exposes x86-64-v2 (SSE4.2, POPCNT), which Open WebUI needs. Some VPS show a generic `kvm64` CPU without it: the installer stops with a clear message, ask your provider for the `host` CPU type
- Free disk: about 8 GB plus the model size
- Ports 80 and 443 reachable from the internet for the certificate

## FAQ

**How fast is it without a GPU?** Measured on the test VM above (4 cores of a Xeon E5-2690, no AVX2, a slow case): `qwen3.5:4b` writes 6 tokens per second, `qwen3.5:0.8b` 8. Recent CPUs with AVX2 or AVX-512 and more cores are clearly faster, and MoE models (`gpt-oss:20b`, `qwen3:30b-a3b`) read only 3 to 4 billion parameters per word, so they run at about the speed of a 4B dense model. Good enough for chat, summaries and code questions; a GPU is what makes long answers instant.

**My GPU is not detected.** Install the NVIDIA driver (`nvidia-smi` must work) or ROCm, reboot, and run the installer again: it keeps your settings and switches to the GPU.

**Can I run a model bigger than my memory?** Not well on a server: swapping makes it crawl. See [llm-vram-offload](https://github.com/ACL-Cloud/llm-vram-offload) to see what fits, and [local-ai-setup](https://github.com/ACL-Cloud/local-ai-setup) for a desktop PC.

**Automations?** [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) adds n8n on the same server; install it after this one (or run it again) and the Ollama credential in n8n works with `http://ollama:11434`.

## Tests

```bash
bash -n install.sh && shellcheck install.sh
```

Each release is installed on a fresh Debian 13 VM next to [n8n-installer](https://github.com/ACL-Cloud/n8n-installer): `--plan`, a full install, a test answer, a chat through the Open WebUI API, n8n reaching Ollama, re-runs, `ai-ctl status` and `uninstall`.

## Contributing

The model list is at the top of `install.sh` (`CPU_MODELS`, `GPU_MODELS`): new open models come out every month, pull requests that update it with measured speeds are the most useful. Keep `shellcheck` clean and messages in English and French (`T "..." "..."`). Ideas go to [Discussions](https://github.com/ACL-Cloud/ai-vps-installer/discussions).

## Hosting

Need a server for it? This installer is tested on [ACLClouds AI VPS](https://aclclouds.com/en/vps/llm?utm_source=github&utm_campaign=ai-vps-installer); the 8 GB plan runs `qwen3.5:4b`, the 16 GB plan `qwen3.5:9b`, and n8n fits next to either.

## License

MIT, (c) ACLClouds. Ollama is MIT-licensed, Open WebUI has [its own license](https://github.com/open-webui/open-webui/blob/main/LICENSE), and each model has its own terms (shown on its Ollama page).
