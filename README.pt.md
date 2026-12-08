# ai-vps-installer

A sua própria IA privada ao estilo ChatGPT num VPS, com um único comando. O script analisa o servidor (CPU, RAM, GPU), escolhe o melhor modelo aberto que cabe e responde suficientemente depressa, instala o [Ollama](https://ollama.com) e o [Open WebUI](https://openwebui.com), descarrega e afina o modelo, coloca-o atrás de HTTPS automático e cria a sua conta de administrador.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
```

As suas conversas ficam no seu servidor: sem chave de API, sem custo por mensagem, sem dados enviados a terceiros.

[English](README.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Русский](README.ru.md)

## Ver primeiro o que seria instalado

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

## Como o modelo é escolhido

Primeiro a velocidade. Um chat que escreve 15 tokens por segundo ou mais parece instantâneo; um que escreve 5 parece avariado, mesmo que o modelo seja mais inteligente. Por isso o instalador:

1. fica com os modelos que cabem na memória (a RAM menos cerca de 1,8 GB para o sistema e o Open WebUI, ou 92% da VRAM numa GPU),
2. estima a velocidade de cada um a partir da CPU (núcleos, AVX2) ou da GPU, e escolhe o melhor modelo que deverá atingir o objetivo, **15 tokens/s** por predefinição,
3. descarrega-o, **mede a velocidade real** no seu servidor e passa para um modelo mais leve se ficar abaixo de 80% do objetivo.

A lista dá preferência a modelos pequenos e recentes com uma arquitetura transformer clássica (Qwen 3, Gemma 3): em CPUs sem AVX2 são várias vezes mais rápidos do que designs híbridos do mesmo tamanho.

Medido na VM de testes (4 núcleos de um Xeon E5-2690, sem AVX2, DDR3: um caso lento), velocidade de geração em tokens/s:

| Modelo | Download | 4 núcleos | 2 núcleos |
|---|---|---|---|
| `gemma3:270m` | 0,3 GB | 48 | 33 |
| `qwen3:0.6b` | 0,5 GB | 27 | 17 |
| `gemma3:1b` | 0,8 GB | 19 | 11 |
| `qwen3:1.7b` | 1,4 GB | 12 | 7 |
| `llama3.2:1b` | 1,3 GB | 14 | 10 |
| `qwen3.5:0.8b` | 1,2 GB | 8 | 8 |
| `qwen3.5:4b` | 3,3 GB | 6 | |

O que escolhe com o objetivo predefinido (15 tokens/s):

| Servidor | Modelo |
|---|---|
| 2 núcleos, sem AVX2 | `qwen3:0.6b` |
| 4 núcleos, sem AVX2 | `gemma3:1b` |
| 4 núcleos com AVX2, ou 8 núcleos sem | `qwen3:1.7b` |
| 8 núcleos com AVX2, 16 GB | `qwen3:4b` |
| 16+ núcleos com AVX2, 32 GB+ | `qwen3.6:35b-a3b` (MoE, 3B ativos) |
| GPU NVIDIA / AMD | até `qwen3.6:27b`, `gpt-oss:120b`, `qwen3.5:122b-a10b` consoante a VRAM |

Quer mais rapidez? `--speed 40` escolhe um modelo mais leve. Mais inteligente e mais lento? `--speed 8`, ou `--speed 0` para o maior modelo que caiba. Ou escolha você: `--model qwen3:4b` (sem verificação de velocidade), acrescente outros com `--add-model deepseek-r1:7b`, ou mais tarde com `ai-ctl pull <model>`. Funciona qualquer tag de [ollama.com/library](https://ollama.com/library), e cada modelo descarregado aparece no Open WebUI.

Com uma GPU NVIDIA (driver instalado), o NVIDIA Container Toolkit é instalado automaticamente; as GPUs AMD usam a versão ROCm do Ollama.

## O que configura

- **Ollama** (fixado na versão mais recente) com flash attention, uma cache KV q8_0 (metade da memória de f16), um modelo em memória e uma janela de contexto ajustada à memória livre (de 4k a 32k). A sua API escuta apenas em `127.0.0.1:11434`.
- **Open WebUI** (versão fixada) ligado ao Ollama, com o seu modelo como predefinido, registo fechado e telemetria desligada. A conta de administrador é criada no primeiro arranque; a palavra-passe fica em `/root/ai-vps-credentials.txt` (modo 600) e é removida da configuração assim que o início de sessão funciona.
- **Caddy** em `/opt/edge-proxy` para HTTPS com Let's Encrypt, no seu domínio ou num nome gratuito `ai.<ip>.sslip.io`. Partilhado com o [n8n-installer](https://github.com/ACL-Cloud/n8n-installer).
- Um **ficheiro de swap** (4 GB) em servidores com menos de 8 GB de RAM e sem swap, depois de perguntar.
- Uma **resposta de teste** e uma medição de velocidade antes de terminar, para saber que funciona mesmo, e a que velocidade.

## Utilização diária

```bash
sudo ai-ctl status            # containers, loaded model, RAM, disk
sudo ai-ctl models            # downloaded models
sudo ai-ctl pull gemma4:12b   # add a model, it shows up in Open WebUI
sudo ai-ctl rm qwen3:0.6b
sudo ai-ctl update            # latest Ollama and Open WebUI, chats and models kept
sudo ai-ctl logs
sudo ai-ctl uninstall         # keeps models and chats; --purge deletes them
```

Para convidar outras pessoas, adicione-as em Admin Panel > Users, ou volte a ativar o registo em Admin Panel > Settings (as contas novas aguardam a sua aprovação).

## Usar a partir de código

O Open WebUI disponibiliza uma API compatível com OpenAI protegida por chaves: Settings > Account > API keys, e depois:

```bash
curl https://your-domain/api/chat/completions \
  -H "Authorization: Bearer sk-..." -H "Content-Type: application/json" \
  -d '{"model":"gemma3:1b","messages":[{"role":"user","content":"Hello"}]}'
```

No próprio servidor, a API do Ollama em bruto está em `http://127.0.0.1:11434`.

## Opções

| Opção | Predefinição | |
|---|---|---|
| `--domain NAME` | `ai.<ip>.sslip.io` | Domínio que aponta para o servidor |
| `--email ADDRESS` | `admin@<domain>` | Login de administrador, também para os avisos do Let's Encrypt |
| `--speed N` | 15 | Velocidade-alvo em tokens/s; 0 = o maior modelo que caiba |
| `--model TAG` | o melhor que caiba | Modelo principal, sem verificação de velocidade |
| `--add-model TAG` | | Modelo adicional, pode repetir-se |
| `--ctx N` | consoante a memória livre | Janela de contexto em tokens |
| `--cpu` | GPU se existir | Ignorar a GPU |
| `--no-proxy` | Caddy | O Open WebUI fica em `127.0.0.1:3000` atrás do seu próprio proxy |
| `--swap SIZE` | perguntado abaixo de 8 GB | Tamanho do ficheiro de swap |
| `--plan` | | Mostrar o hardware e a escolha, sem alterar nada |
| `-y`, `--yes` | | Sem perguntas |
| `--lang en\|fr\|de\|es\|it\|pt\|ru` | a partir de `$LANG` | Idioma das mensagens |

## Requisitos

- Debian 11/12/13, Ubuntu 20.04 a 26.04, Rocky Linux ou AlmaLinux 8 a 10, x86_64 ou arm64
- 2 GB de RAM no mínimo, 4 GB ou mais para respostas úteis; uma CPU com AVX2 é muito mais rápida
- Em x86, uma CPU que exponha x86-64-v2 (SSE4.2, POPCNT), de que o Open WebUI precisa. Alguns VPS mostram uma CPU genérica `kvm64` sem isso: o instalador para com uma mensagem clara; peça ao seu fornecedor o tipo de CPU `host`
- Disco livre: cerca de 8 GB mais o tamanho do modelo
- Portas 80 e 443 acessíveis a partir da internet para o certificado

## Perguntas frequentes

**Que velocidade tem sem GPU?** Veja a tabela acima: numa CPU lenta de 4 núcleos sem AVX2, um modelo 1B escreve cerca de 19 tokens por segundo e um modelo 4B cerca de 6. A velocidade depende sobretudo da largura de banda da memória e do tamanho do modelo, por isso CPUs recentes com AVX2 ou AVX-512, mais núcleos e DDR5 são claramente mais rápidas. O instalador mede-a no seu servidor e mostra-a no fim.

**Um modelo 1B serve para alguma coisa?** Para conversar, reescrever, resumir, traduzir, perguntas curtas de código e automatizações n8n (classificar, extrair, responder), sim. Para raciocínios longos, use um modelo maior com `--speed 5` ou uma GPU.

**Que idiomas fala?** A interface do Open WebUI segue o idioma do browser de cada utilizador (mais de 50 idiomas, alterável em Settings > General). Os modelos da lista são multilingues: o Gemma 3 cobre 140 idiomas e o Qwen 3 119, por isso respondem no idioma em que escreve. Cada versão é testada com perguntas em inglês, francês, espanhol, alemão, italiano e português. O próprio instalador fala inglês, francês, alemão, espanhol, italiano, português e russo: conforme o idioma do servidor ou com `--lang pt`.

**A minha GPU não é detetada.** Instale o driver da NVIDIA (o `nvidia-smi` tem de funcionar) ou o ROCm, reinicie e volte a executar o instalador: mantém as suas definições e passa a usar a GPU.

**Posso correr um modelo maior do que a minha memória?** Num servidor, não bem: o swap torna-o lentíssimo. Veja o [llm-vram-offload](https://github.com/ACL-Cloud/llm-vram-offload) para saber o que cabe, e o [local-ai-setup](https://github.com/ACL-Cloud/local-ai-setup) para um PC de secretária.

**Automatizações?** O [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) junta o n8n no mesmo servidor; instale-o depois deste (ou volte a executá-lo) e a credencial Ollama no n8n funciona com `http://ollama:11434`.

## Testes

```bash
bash -n install.sh && shellcheck install.sh
```

Cada versão é instalada numa VM Debian 13 nova ao lado do [n8n-installer](https://github.com/ACL-Cloud/n8n-installer): `--plan`, uma instalação completa, o teste de velocidade e a passagem para um modelo mais leve, respostas em seis idiomas, um chat através da API do Open WebUI, o n8n a chegar ao Ollama, novas execuções, `ai-ctl status` e `uninstall`.

## Contribuir

A lista de modelos está no início de `install.sh` (`CPU_MODELS`, `GPU_MODELS`, com os MB lidos por token usados para estimar a velocidade): todos os meses saem novos modelos abertos, e os pull requests que a atualizam com velocidades medidas (o `ai-ctl` mostra-as) são os mais úteis. Mantenha o `shellcheck` sem avisos e as mensagens nos 7 idiomas (`T "english" "français" "deutsch" "español" "italiano" "português" "русский"`; se faltar uma tradução, é usado o inglês). As ideias vão para as [Discussions](https://github.com/ACL-Cloud/ai-vps-installer/discussions).

## Alojamento

Precisa de um servidor para isto? Este instalador é testado nos [VPS de IA da ACLClouds](https://aclclouds.com/pt/vps/llm?utm_source=github&utm_campaign=ai-vps-installer); os planos pequenos correm um modelo 1B à velocidade de um chat, e o n8n cabe ao lado.

## Licença

MIT, (c) ACLClouds. O Ollama tem licença MIT, o Open WebUI tem [a sua própria licença](https://github.com/open-webui/open-webui/blob/main/LICENSE), e cada modelo tem os seus próprios termos (indicados na respetiva página do Ollama).
