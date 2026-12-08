# ai-vps-installer

Tu propia IA privada al estilo ChatGPT en un VPS, con un solo comando. El script analiza el servidor (CPU, RAM, GPU), elige el mejor modelo abierto que cabe y responde lo bastante rápido, instala [Ollama](https://ollama.com) y [Open WebUI](https://openwebui.com), descarga y ajusta el modelo, lo pone detrás de HTTPS automático y crea tu cuenta de administrador.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
```

Tus conversaciones se quedan en tu servidor: sin clave de API, sin coste por mensaje, sin datos enviados a terceros.

[English](README.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Русский](README.ru.md)

## Ver antes qué instalaría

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

## Cómo se elige el modelo

Primero la velocidad. Un chat que escribe 15 tokens por segundo o más parece instantáneo; uno que escribe 5 parece roto, aunque el modelo sea más listo. Por eso el instalador:

1. se queda con los modelos que caben en memoria (la RAM menos unos 1,8 GB para el sistema y Open WebUI, o el 92 % de la VRAM en una GPU),
2. estima la velocidad de cada uno a partir de la CPU (núcleos, AVX2) o de la GPU, y toma el mejor modelo que debería alcanzar el objetivo, **15 tokens/s** por defecto,
3. lo descarga, **mide la velocidad real** en tu servidor y baja a un modelo más ligero si no llega al 80 % del objetivo.

La lista da prioridad a modelos pequeños y recientes con arquitectura transformer clásica (Qwen 3, Gemma 3): en CPU sin AVX2 son varias veces más rápidos que los diseños híbridos del mismo tamaño.

Medido en la VM de pruebas (4 núcleos de un Xeon E5-2690, sin AVX2, DDR3: un caso lento), velocidad de generación en tokens/s:

| Modelo | Descarga | 4 núcleos | 2 núcleos |
|---|---|---|---|
| `gemma3:270m` | 0,3 GB | 48 | 33 |
| `qwen3:0.6b` | 0,5 GB | 27 | 17 |
| `gemma3:1b` | 0,8 GB | 19 | 11 |
| `qwen3:1.7b` | 1,4 GB | 12 | 7 |
| `llama3.2:1b` | 1,3 GB | 14 | 10 |
| `qwen3.5:0.8b` | 1,2 GB | 8 | 8 |
| `qwen3.5:4b` | 3,3 GB | 6 | |

Lo que elige con el objetivo por defecto (15 tokens/s):

| Servidor | Modelo |
|---|---|
| 2 núcleos, sin AVX2 | `qwen3:0.6b` |
| 4 núcleos, sin AVX2 | `gemma3:1b` |
| 4 núcleos con AVX2, u 8 núcleos sin | `qwen3:1.7b` |
| 8 núcleos con AVX2, 16 GB | `qwen3:4b` |
| 16+ núcleos con AVX2, 32 GB+ | `qwen3.6:35b-a3b` (MoE, 3B activos) |
| GPU NVIDIA / AMD | hasta `qwen3.6:27b`, `gpt-oss:120b`, `qwen3.5:122b-a10b` según la VRAM |

¿Lo quieres más rápido? `--speed 40` toma un modelo más ligero. ¿Más listo y más lento? `--speed 8`, o `--speed 0` para el modelo más grande que quepa. O elige tú: `--model qwen3:4b` (sin comprobar la velocidad), añade más con `--add-model deepseek-r1:7b`, o más tarde con `ai-ctl pull <model>`. Sirve cualquier tag de [ollama.com/library](https://ollama.com/library), y cada modelo descargado aparece en Open WebUI.

Con una GPU NVIDIA (con el driver instalado) se instala por ti el NVIDIA Container Toolkit; las GPU AMD usan la versión ROCm de Ollama.

## Qué configura

- **Ollama** (fijado en la última versión) con flash attention, una caché KV q8_0 (la mitad de memoria que f16), un modelo en memoria y una ventana de contexto calculada según la memoria libre (de 4k a 32k). Su API escucha solo en `127.0.0.1:11434`.
- **Open WebUI** (versión fijada) conectado a Ollama, con tu modelo por defecto, el registro cerrado y la telemetría desactivada. La cuenta de administrador se crea en el primer arranque; su contraseña se escribe en `/root/ai-vps-credentials.txt` (modo 600) y se borra de la configuración en cuanto el inicio de sesión funciona.
- **Caddy** en `/opt/edge-proxy` para HTTPS con Let's Encrypt, en tu dominio o en un nombre gratuito `ai.<ip>.sslip.io`. Compartido con [n8n-installer](https://github.com/ACL-Cloud/n8n-installer).
- Un **archivo de swap** (4 GB) en servidores con menos de 8 GB de RAM y sin swap, tras preguntar.
- Una **respuesta de prueba** y una medición de velocidad antes de terminar, para que sepas que funciona de verdad y a qué velocidad.

## Uso diario

```bash
sudo ai-ctl status            # containers, loaded model, RAM, disk
sudo ai-ctl models            # downloaded models
sudo ai-ctl pull gemma4:12b   # add a model, it shows up in Open WebUI
sudo ai-ctl rm qwen3:0.6b
sudo ai-ctl update            # latest Ollama and Open WebUI, chats and models kept
sudo ai-ctl logs
sudo ai-ctl uninstall         # keeps models and chats; --purge deletes them
```

Para invitar a otras personas, añádelas en Admin Panel > Users, o vuelve a activar el registro en Admin Panel > Settings (las cuentas nuevas esperan tu aprobación).

## Usarlo desde código

Open WebUI ofrece una API compatible con OpenAI protegida con claves: Settings > Account > API keys, y después:

```bash
curl https://your-domain/api/chat/completions \
  -H "Authorization: Bearer sk-..." -H "Content-Type: application/json" \
  -d '{"model":"gemma3:1b","messages":[{"role":"user","content":"Hello"}]}'
```

En el propio servidor, la API de Ollama sin intermediarios está en `http://127.0.0.1:11434`.

## Opciones

| Opción | Por defecto | |
|---|---|---|
| `--domain NAME` | `ai.<ip>.sslip.io` | Dominio que apunta al servidor |
| `--email ADDRESS` | `admin@<domain>` | Usuario administrador, también para los avisos de Let's Encrypt |
| `--speed N` | 15 | Velocidad objetivo en tokens/s; 0 = el modelo más grande que quepa |
| `--model TAG` | el mejor que quepa | Modelo principal, sin comprobar la velocidad |
| `--add-model TAG` | | Modelo adicional, se puede repetir |
| `--ctx N` | según la memoria libre | Ventana de contexto en tokens |
| `--cpu` | GPU si la hay | Ignorar la GPU |
| `--no-proxy` | Caddy | Open WebUI se queda en `127.0.0.1:3000` detrás de tu propio proxy |
| `--swap SIZE` | se pregunta con menos de 8 GB | Tamaño del archivo de swap |
| `--plan` | | Mostrar el hardware y la elección, sin cambiar nada |
| `-y`, `--yes` | | Sin preguntas |
| `--lang en\|fr\|de\|es\|it\|pt\|ru` | según `$LANG` | Idioma de los mensajes |

## Requisitos

- Debian 11/12/13, Ubuntu 20.04 a 26.04, Rocky Linux o AlmaLinux 8 a 10, x86_64 o arm64
- 2 GB de RAM como mínimo, 4 GB o más para respuestas útiles; una CPU con AVX2 es mucho más rápida
- En x86, una CPU que exponga x86-64-v2 (SSE4.2, POPCNT), necesario para Open WebUI. Algunos VPS muestran una CPU genérica `kvm64` sin ello: el instalador se detiene con un mensaje claro; pide a tu proveedor el tipo de CPU `host`
- Disco libre: unos 8 GB más el tamaño del modelo
- Puertos 80 y 443 accesibles desde internet para el certificado

## Preguntas frecuentes

**¿Qué velocidad tiene sin GPU?** Mira la tabla de arriba: en una CPU lenta de 4 núcleos sin AVX2, un modelo 1B escribe unos 19 tokens por segundo y un modelo 4B unos 6. La velocidad depende sobre todo del ancho de banda de memoria y del tamaño del modelo, así que las CPU recientes con AVX2 o AVX-512, más núcleos y DDR5 van claramente más rápido. El instalador la mide en tu servidor y la muestra al final.

**¿Sirve para algo un modelo 1B?** Para chatear, reescribir, resumir, traducir, preguntas cortas de código y automatizaciones de n8n (clasificar, extraer, responder), sí. Para razonamientos largos, usa un modelo más grande con `--speed 5` o una GPU.

**¿Qué idiomas habla?** La interfaz de Open WebUI sigue el idioma del navegador de cada usuario (más de 50 idiomas, se cambia en Settings > General). Los modelos de la lista son multilingües: Gemma 3 cubre 140 idiomas y Qwen 3 119, así que responden en el idioma en que escribes. Cada versión se prueba con preguntas en inglés, francés, español, alemán, italiano y portugués. El instalador habla inglés, francés, alemán, español, italiano, portugués y ruso: según el idioma del servidor o con `--lang es`.

**No detecta mi GPU.** Instala el driver de NVIDIA (`nvidia-smi` tiene que funcionar) o ROCm, reinicia y vuelve a ejecutar el instalador: conserva tus ajustes y pasa a la GPU.

**¿Puedo usar un modelo más grande que mi memoria?** En un servidor, no bien: el swap lo vuelve lentísimo. Consulta [llm-vram-offload](https://github.com/ACL-Cloud/llm-vram-offload) para ver qué cabe, y [local-ai-setup](https://github.com/ACL-Cloud/local-ai-setup) para un PC de escritorio.

**¿Automatizaciones?** [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) añade n8n en el mismo servidor; instálalo después de este (o vuelve a ejecutarlo) y la credencial de Ollama en n8n funciona con `http://ollama:11434`.

## Pruebas

```bash
bash -n install.sh && shellcheck install.sh
```

Cada versión se instala en una VM Debian 13 nueva junto a [n8n-installer](https://github.com/ACL-Cloud/n8n-installer): `--plan`, una instalación completa, la prueba de velocidad y el paso a un modelo más ligero, respuestas en seis idiomas, un chat a través de la API de Open WebUI, n8n accediendo a Ollama, reejecuciones, `ai-ctl status` y `uninstall`.

## Contribuir

La lista de modelos está al principio de `install.sh` (`CPU_MODELS`, `GPU_MODELS`, con los MB leídos por token que se usan para estimar la velocidad): cada mes salen modelos abiertos nuevos, y las pull requests que la actualizan con velocidades medidas (`ai-ctl` las muestra) son las más útiles. Deja `shellcheck` sin avisos y los mensajes en los 7 idiomas (`T "english" "français" "deutsch" "español" "italiano" "português" "русский"`; si falta una traducción, se usa el inglés). Las ideas van a [Discussions](https://github.com/ACL-Cloud/ai-vps-installer/discussions).

## Alojamiento

¿Necesitas un servidor para esto? Este instalador se prueba en los [VPS de IA de ACLClouds](https://aclclouds.com/es/vps/llm?utm_source=github&utm_campaign=ai-vps-installer); los planes pequeños ejecutan un modelo 1B a velocidad de chat, y n8n cabe a su lado.

## Licencia

MIT, (c) ACLClouds. Ollama tiene licencia MIT, Open WebUI tiene [su propia licencia](https://github.com/open-webui/open-webui/blob/main/LICENSE) y cada modelo tiene sus propias condiciones (indicadas en su página de Ollama).
