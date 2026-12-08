#!/usr/bin/env bash
# install.sh - your own private ChatGPT-style AI on a VPS, in one command.
#
# Detects the server (CPU, RAM, GPU), picks the best open model that fits,
# installs Ollama and Open WebUI with Docker, downloads and tunes the model,
# puts everything behind automatic HTTPS (Caddy, Let's Encrypt) and creates
# your admin account. Works with your own domain, or with none thanks to a
# free <your-ip>.sslip.io name.
#
# Debian 11/12/13, Ubuntu 20.04/22.04/24.04/26.04, Rocky Linux / AlmaLinux 8/9/10.
# CPU-only servers, NVIDIA GPUs and AMD GPUs (ROCm).
#
# Source: https://github.com/ACL-Cloud/ai-vps-installer
# License: MIT (c) ACLClouds

set -Eeuo pipefail

SCRIPT_VERSION="1.1.0"
REPO_URL="https://github.com/ACL-Cloud/ai-vps-installer"
ABOUT_URL="https://aclclouds.com/en/vps/llm?utm_source=github&utm_medium=cli&utm_campaign=ai-vps-installer"
CATALOG_DATE="2026-12-08"

# ---------------------------------------------------------------- paths
AI_DIR=/opt/ai
EDGE_DIR=/opt/edge-proxy           # shared Caddy, also used by ACL-Cloud/n8n-installer
EDGE_NET=edge
LOG_FILE=/var/log/ai-vps-installer.log
CRED_FILE=/root/ai-vps-credentials.txt
CLI_BIN=/usr/local/bin/ai-ctl

# -------------------------------------------------------------- options
ACTION=install
DOMAIN=""
EMAIL=""
ADMIN_EMAIL=""
MODEL=""
MODEL_FROM_USER=0
EXTRA_MODELS=()
CTX=""
SPEED=15
GPU_MODE=auto
NO_PROXY=0
ASSUME_YES=0
SWAP_SIZE=""
UI_LANG=""
PURGE=0
OLLAMA_VERSION=""
WEBUI_VERSION=""
MEASURED_TPS=""

# -------------------------------------------------------------- model catalogue
# tag | download MB (Q4) | MB read per token (active weights) | label
# Ordered best first. The installer takes the first model that fits in memory
# AND is expected to write at least --speed tokens/s (default 15), then
# measures the real speed after the download and steps down if needed.
# Small recent models with a plain transformer architecture (Qwen 3, Gemma 3)
# are much faster on CPU than hybrid ones (Qwen 3.5, LFM, ternary) when the
# CPU has no AVX2. Measured speeds: README.md.
CPU_MODELS=(
  "qwen3.6:35b-a3b|23000|2000|Qwen 3.6 35B-A3B (MoE, 3B active)"
  "gpt-oss:20b|14000|2400|gpt-oss 20B (MoE, 3.6B active)"
  "qwen3:8b|5200|5200|Qwen 3 8B"
  "qwen3:4b|2600|2600|Qwen 3 4B"
  "qwen3:1.7b|1400|1400|Qwen 3 1.7B"
  "gemma3:1b|815|815|Gemma 3 1B"
  "qwen3:0.6b|523|523|Qwen 3 0.6B"
  "gemma3:270m|292|292|Gemma 3 270M (very small, simple tasks)"
)
GPU_MODELS=(
  "qwen3.5:122b-a10b|81000|6000|Qwen 3.5 122B-A10B"
  "gpt-oss:120b|65000|3500|gpt-oss 120B"
  "qwen3.6:35b-a3b|23000|2000|Qwen 3.6 35B-A3B"
  "qwen3.6:27b|18000|18000|Qwen 3.6 27B"
  "gpt-oss:20b|14000|2400|gpt-oss 20B"
  "gemma4:12b|7700|7700|Gemma 4 12B"
  "qwen3:8b|5200|5200|Qwen 3 8B"
  "qwen3:4b|2600|2600|Qwen 3 4B"
  "qwen3:1.7b|1400|1400|Qwen 3 1.7B"
)

# -------------------------------------------------------------- i18n / output
detect_lang() {
  if [[ -z $UI_LANG ]]; then
    case "${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}" in
      fr*) UI_LANG=fr ;; de*) UI_LANG=de ;; es*) UI_LANG=es ;; it*) UI_LANG=it ;; pt*) UI_LANG=pt ;; ru*) UI_LANG=ru ;; *) UI_LANG=en ;;
    esac
  fi
}
# T "english" "français" "deutsch" "español" "italiano" "português" "русский"
T() {
  local i
  case $UI_LANG in fr) i=2 ;; de) i=3 ;; es) i=4 ;; it) i=5 ;; pt) i=6 ;; ru) i=7 ;; *) i=1 ;; esac
  printf '%s' "${!i:-$1}"
}
# label padded to a fixed width, counted in characters so accents and Cyrillic align
pad() { local n=${#1}; printf "%s%*s" "$1" $(( n < 18 ? 18 - n : 1 )) ""; }

if [[ -t 1 ]]; then B=$'\e[1m'; D=$'\e[2m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'; else B='' D='' G='' Y='' R='' N=''; fi
log()  { printf '%s\n' "$*" >>"$LOG_FILE" 2>/dev/null || true; }
say()  { printf '%s\n' "$*"; log "$*"; }
step() { printf '\n%s==> %s%s\n' "$B" "$*" "$N"; log "==> $*"; }
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; log "ok: $*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*" >&2; log "warn: $*"; }
die()  { printf '%s%s:%s %s\n' "$R" "$(T Error Erreur Fehler Error Errore Erro Ошибка)" "$N" "$*" >&2; log "error: $*"; exit 1; }
trap 'die "$(T "line $LINENO failed: $BASH_COMMAND (details in $LOG_FILE)" "la ligne $LINENO a échoué : $BASH_COMMAND (détails dans $LOG_FILE)" "Zeile $LINENO fehlgeschlagen: $BASH_COMMAND (Details in $LOG_FILE)" "la línea $LINENO falló: $BASH_COMMAND (detalles en $LOG_FILE)" "riga $LINENO non riuscita: $BASH_COMMAND (dettagli in $LOG_FILE)" "a linha $LINENO falhou: $BASH_COMMAND (detalhes em $LOG_FILE)" "ошибка в строке $LINENO: $BASH_COMMAND (подробности в $LOG_FILE)")"' ERR

ask() {
  local q=$1 def=${2:-}
  if (( ASSUME_YES )) || [[ ! -t 0 ]]; then REPLY=$def; return; fi
  read -r -p "  $q ${def:+[$def] }" REPLY
  REPLY=${REPLY:-$def}
}
confirm() {
  (( ASSUME_YES )) && return 0
  [[ -t 0 ]] || return 0
  local a; read -r -p "  $1 [Y/n] " a
  [[ -z $a || $a =~ ^[YyOoJjSsДд] ]]
}

usage() {
  cat <<EOF
${B}ai-vps-installer${N} $SCRIPT_VERSION - $(T "your own private AI chat (Ollama + Open WebUI) with HTTPS in one command" "votre propre IA privée (Ollama + Open WebUI) en HTTPS en une commande" "deine eigene private KI (Ollama + Open WebUI) mit HTTPS in einem Befehl" "tu propia IA privada (Ollama + Open WebUI) con HTTPS en un solo comando" "la tua IA privata (Ollama + Open WebUI) con HTTPS in un solo comando" "a sua própria IA privada (Ollama + Open WebUI) com HTTPS num só comando" "свой приватный ИИ-чат (Ollama + Open WebUI) с HTTPS одной командой")

$(T "Usage" "Utilisation" "Verwendung" "Uso" "Uso" "Utilização" "Использование"): sudo bash install.sh [options]
       ai-ctl <status|models|pull MODEL|rm MODEL|update|logs|uninstall>

$(T "Install options" "Options d'installation" "Installationsoptionen" "Opciones de instalación" "Opzioni di installazione" "Opções de instalação" "Параметры установки"):
  --domain NAME        $(T "domain pointing to this server (default: <ip>.sslip.io)" "domaine qui pointe vers ce serveur (défaut : <ip>.sslip.io)" "Domain, die auf diesen Server zeigt (Standard: <ip>.sslip.io)" "dominio que apunta a este servidor (por defecto: <ip>.sslip.io)" "dominio che punta a questo server (predefinito: <ip>.sslip.io)" "domínio que aponta para este servidor (predefinição: <ip>.sslip.io)" "домен, указывающий на этот сервер (по умолчанию: <ip>.sslip.io)")
  --email ADDRESS      $(T "admin login e-mail, also used for Let's Encrypt notices" "e-mail de connexion admin, aussi pour les avis Let's Encrypt" "Admin-Login-E-Mail, auch für Let's-Encrypt-Hinweise" "correo de acceso del administrador, también para los avisos de Let's Encrypt" "e-mail di accesso dell'amministratore, usata anche per gli avvisi di Let's Encrypt" "e-mail de acesso do administrador, também para os avisos do Let's Encrypt" "e-mail для входа администратора, также для уведомлений Let's Encrypt")
  --model TAG          $(T "Ollama model to install (default: the best that fits, see --plan)" "modèle Ollama à installer (défaut : le meilleur qui tient, voir --plan)" "zu installierendes Ollama-Modell (Standard: das beste, das passt, siehe --plan)" "modelo de Ollama a instalar (por defecto: el mejor que cabe, ver --plan)" "modello Ollama da installare (predefinito: il migliore che ci sta, vedi --plan)" "modelo Ollama a instalar (predefinição: o melhor que cabe, ver --plan)" "модель Ollama для установки (по умолчанию: лучшая из подходящих, см. --plan)")
  --add-model TAG      $(T "also download this model (repeatable)" "télécharge aussi ce modèle (répétable)" "dieses Modell zusätzlich herunterladen (wiederholbar)" "descargar también este modelo (repetible)" "scarica anche questo modello (ripetibile)" "transferir também este modelo (repetível)" "также скачать эту модель (можно повторять)")
  --speed N            $(T "target speed in tokens/s (default 15, 0 = biggest model that fits)" "vitesse visée en tokens/s (défaut 15, 0 = le plus gros modèle qui tient)" "Zielgeschwindigkeit in Tokens/s (Standard 15, 0 = größtes Modell, das passt)" "velocidad objetivo en tokens/s (por defecto 15, 0 = el modelo más grande que cabe)" "velocità obiettivo in token/s (predefinito 15, 0 = il modello più grande che ci sta)" "velocidade alvo em tokens/s (predefinição 15, 0 = o maior modelo que cabe)" "целевая скорость в токенах/с (по умолчанию 15, 0 = самая большая подходящая модель)")
  --ctx N              $(T "context window in tokens (default: from free memory)" "fenêtre de contexte en tokens (défaut : selon la mémoire libre)" "Kontextfenster in Tokens (Standard: nach freiem Speicher)" "ventana de contexto en tokens (por defecto: según la memoria libre)" "finestra di contesto in token (predefinito: in base alla memoria libera)" "janela de contexto em tokens (predefinição: conforme a memória livre)" "окно контекста в токенах (по умолчанию: по свободной памяти)")
  --cpu                $(T "ignore the GPU" "ignore le GPU" "GPU ignorieren" "ignorar la GPU" "ignora la GPU" "ignorar a GPU" "не использовать GPU")
  --no-proxy           $(T "no Caddy: Open WebUI on 127.0.0.1:3000 behind your own proxy" "sans Caddy : Open WebUI sur 127.0.0.1:3000 derrière votre proxy" "ohne Caddy: Open WebUI auf 127.0.0.1:3000 hinter deinem eigenen Proxy" "sin Caddy: Open WebUI en 127.0.0.1:3000 detrás de tu propio proxy" "senza Caddy: Open WebUI su 127.0.0.1:3000 dietro il tuo proxy" "sem Caddy: Open WebUI em 127.0.0.1:3000 atrás do seu proxy" "без Caddy: Open WebUI на 127.0.0.1:3000 за вашим прокси")
  --swap SIZE          $(T "create a swap file, e.g. 4G" "crée un fichier swap, ex. 4G" "Swap-Datei anlegen, z. B. 4G" "crear un archivo swap, p. ej. 4G" "crea un file di swap, es. 4G" "criar um ficheiro swap, ex. 4G" "создать файл подкачки, например 4G")
  -y, --yes            $(T "no questions, use defaults" "aucune question, valeurs par défaut" "keine Fragen, Standardwerte verwenden" "sin preguntas, valores por defecto" "nessuna domanda, valori predefiniti" "sem perguntas, valores predefinidos" "без вопросов, значения по умолчанию")
  --lang en|fr|de|es|it|pt|ru $(T "language of messages" "langue des messages" "Sprache der Meldungen" "idioma de los mensajes" "lingua dei messaggi" "idioma das mensagens" "язык сообщений")

$(T "Other actions" "Autres actions" "Weitere Aktionen" "Otras acciones" "Altre azioni" "Outras ações" "Другие действия"):
  --plan               $(T "show the detected hardware and the model it would pick, change nothing" "affiche le matériel détecté et le modèle choisi, sans rien changer" "erkannte Hardware und gewähltes Modell anzeigen, nichts ändern" "mostrar el hardware detectado y el modelo elegido, sin cambiar nada" "mostra l'hardware rilevato e il modello scelto, senza cambiare nulla" "mostrar o hardware detetado e o modelo escolhido, sem alterar nada" "показать найденное оборудование и выбранную модель, ничего не меняя")
  --status | --models | --pull TAG | --rm TAG | --update | --logs | --uninstall [--purge]
  -h, --help | --version | --about

$(T "Examples" "Exemples" "Beispiele" "Ejemplos" "Esempi" "Exemplos" "Примеры"):
  curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
  sudo bash install.sh --domain ai.example.com --email you@example.com
  sudo bash install.sh --plan
  sudo ai-ctl pull gemma4:12b

$(T "Need a server for it? AI VPS from ACLClouds" "Besoin d'un serveur ? VPS IA chez ACLClouds" "Brauchst du einen Server dafür? KI-VPS von ACLClouds" "¿Necesitas un servidor? VPS para IA de ACLClouds" "Ti serve un server? VPS per IA di ACLClouds" "Precisa de um servidor? VPS para IA da ACLClouds" "Нужен сервер? VPS для ИИ от ACLClouds"): $ABOUT_URL
EOF
}

parse_args() {
  while (($#)); do
    case $1 in
      --domain) DOMAIN=${2:?}; shift ;;
      --email) EMAIL=${2:?}; shift ;;
      --model) MODEL=${2:?}; MODEL_FROM_USER=1; shift ;;
      --add-model) EXTRA_MODELS+=("${2:?}"); shift ;;
      --ctx) CTX=${2:?}; shift ;;
      --speed) SPEED=${2:?}; shift ;;
      --cpu) GPU_MODE=cpu ;;
      --no-proxy) NO_PROXY=1 ;;
      --swap) SWAP_SIZE=${2:?}; shift ;;
      -y|--yes) ASSUME_YES=1 ;;
      --lang) UI_LANG=${2:?}; shift
              [[ $UI_LANG =~ ^(en|fr|de|es|it|pt|ru)$ ]] || { UI_LANG=en; die "--lang: en, fr, de, es, it, pt or ru"; } ;;
      --plan|plan) ACTION=plan ;;
      --status|status) ACTION=status ;;
      --models|models) ACTION=models ;;
      --pull|pull) ACTION=pull; MODEL=${2:?}; shift ;;
      --rm|rm) ACTION='rm'; MODEL=${2:?}; shift ;;
      --update|update) ACTION=update ;;
      --logs|logs) ACTION=logs ;;
      --uninstall|uninstall) ACTION=uninstall ;;
      --purge) PURGE=1 ;;
      --version) echo "$SCRIPT_VERSION"; exit 0 ;;
      --about) ACTION=about ;;
      -h|--help|help) ACTION=help ;;
      *) detect_lang; die "$(T "unknown option: $1 (see --help)" "option inconnue : $1 (voir --help)" "unbekannte Option: $1 (siehe --help)" "opción desconocida: $1 (ver --help)" "opzione sconosciuta: $1 (vedi --help)" "opção desconhecida: $1 (ver --help)" "неизвестный параметр: $1 (см. --help)")" ;;
    esac
    shift
  done
  [[ -z $CTX || $CTX =~ ^[0-9]+$ ]] || die "--ctx: number expected"
  [[ $SPEED =~ ^[0-9]+$ ]] || die "--speed: number expected"
  [[ -z $MODEL || $MODEL =~ ^[A-Za-z0-9._/-]+(:[A-Za-z0-9._-]+)?$ ]] || die "invalid model name: $MODEL"
}

# ------------------------------------------------------------ system
need_root() { [[ $EUID -eq 0 ]] || die "$(T "run as root: sudo bash install.sh" "lancez en root : sudo bash install.sh" "als root ausführen: sudo bash install.sh" "ejecútalo como root: sudo bash install.sh" "esegui come root: sudo bash install.sh" "execute como root: sudo bash install.sh" "запустите от root: sudo bash install.sh")"; }

OS_ID="" PKG=""
detect_os() {
  [[ -r /etc/os-release ]] || die "unsupported system (no /etc/os-release)"
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID=$ID
  case $OS_ID in
    debian|ubuntu) PKG=apt ;;
    rocky|almalinux|rhel|centos|fedora) PKG=dnf ;;
    *) case " ${ID_LIKE:-} " in *" debian "*) PKG=apt ;; *" rhel "*|*" fedora "*) PKG=dnf ;; *) die "$(T "unsupported distribution: $OS_ID" "distribution non prise en charge : $OS_ID" "nicht unterstützte Distribution: $OS_ID" "distribución no compatible: $OS_ID" "distribuzione non supportata: $OS_ID" "distribuição não suportada: $OS_ID" "дистрибутив не поддерживается: $OS_ID")" ;; esac ;;
  esac
}

wait_pkg_lock() {
  local waited=0
  while pgrep -x 'apt|apt-get|dpkg|dnf|yum' >/dev/null 2>&1 || pgrep -f '/usr/bin/unattended-upgrade( |$)' >/dev/null 2>&1; do
    (( waited == 0 )) && say "  $(T "waiting for the system package manager to finish (automatic updates)..." "attente de la fin du gestionnaire de paquets (mises à jour automatiques)..." "warte, bis der Paketmanager fertig ist (automatische Updates)..." "esperando a que termine el gestor de paquetes (actualizaciones automáticas)..." "attendo che il gestore dei pacchetti finisca (aggiornamenti automatici)..." "a aguardar que o gestor de pacotes termine (atualizações automáticas)..." "ожидание завершения менеджера пакетов (автоматические обновления)...")"
    (( waited >= 600 )) && die "$(T "the package manager has been busy for 10 minutes" "le gestionnaire de paquets est occupé depuis 10 minutes" "der Paketmanager ist seit 10 Minuten belegt" "el gestor de paquetes lleva 10 minutos ocupado" "il gestore dei pacchetti è occupato da 10 minuti" "o gestor de pacotes está ocupado há 10 minutos" "менеджер пакетов занят уже 10 минут")"
    sleep 5; waited=$((waited + 5))
  done
}

pkg_install() {
  wait_pkg_lock
  if [[ $PKG == apt ]]; then
    DEBIAN_FRONTEND=noninteractive apt-get update -qq >>"$LOG_FILE" 2>&1
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@" >>"$LOG_FILE" 2>&1
  else
    dnf install -y -q "$@" >>"$LOG_FILE" 2>&1
  fi
}

rand() { local s; s=$(head -c 2048 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9'); printf '%s' "${s:0:${1:-32}}"; }
mem_mb() { awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo; }
swap_mb() { awk '/SwapTotal/ {print int($2/1024)}' /proc/meminfo; }
disk_free_gb() { df -Pk "${1:-/}" | awk 'NR==2 {print int($4/1048576)}'; }

public_ip() {
  local ip="" u
  for u in https://api.ipify.org https://ifconfig.co/ip https://icanhazip.com; do
    ip=$(curl -4 -fsS --max-time 6 "$u" 2>/dev/null | tr -d '[:space:]') || true
    [[ $ip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && { echo "$ip"; return; }
  done
  ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="src") print $(i+1)}'
}

port_owner() { ss -Hltnp "sport = :$1" 2>/dev/null | sed -n 's/.*users:(("\([^"]*\)".*/\1/p' | head -1; }

latest_release() { # latest_release owner/repo -> version without leading v
  local v
  v=$(curl -fsS --max-time 10 "https://api.github.com/repos/$1/releases/latest" 2>/dev/null \
      | sed -n 's/.*"tag_name": *"v\{0,1\}\([0-9][0-9.]*\)".*/\1/p' | head -1) || true
  printf '%s' "$v"
}

# ------------------------------------------------------------ hardware
CPU_NAME="" CORES=0 AVX2=0 RAM_MB=0 GPU_KIND=none GPU_NAME="" VRAM_MB=0
detect_hw() {
  CPU_NAME=$(awk -F': ' '/model name/ {print $2; exit}' /proc/cpuinfo 2>/dev/null || true)
  [[ -n $CPU_NAME ]] || CPU_NAME=$(uname -m)
  CORES=$(nproc 2>/dev/null || echo 1)
  grep -qw avx2 /proc/cpuinfo 2>/dev/null && AVX2=1
  [[ $(uname -m) == aarch64 ]] && AVX2=1   # NEON: fine for llama.cpp
  RAM_MB=$(mem_mb)
  if [[ $GPU_MODE != cpu ]]; then
    if command -v nvidia-smi >/dev/null && nvidia-smi -L >/dev/null 2>&1; then
      GPU_KIND=nvidia
      GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1)
      VRAM_MB=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | awk '{s+=$1} END {print int(s)}')
    elif [[ -e /dev/kfd ]] && compgen -G "/sys/class/drm/card*/device/mem_info_vram_total" >/dev/null; then
      local f total=0
      for f in /sys/class/drm/card*/device/mem_info_vram_total; do total=$(( total + $(cat "$f") / 1048576 )); done
      if (( total >= 2048 )); then GPU_KIND=amd; GPU_NAME="AMD GPU (ROCm)"; VRAM_MB=$total; fi
    elif command -v lspci >/dev/null && lspci 2>/dev/null | grep -qi 'vga.*nvidia\|3d.*nvidia'; then
      GPU_KIND=nvidia-nodriver
      GPU_NAME=$(lspci | grep -i 'nvidia' | head -1 | sed 's/.*: //')
    fi
  fi
}

# Memory the model may use, in MB: what is left after the system, Docker
# and Open WebUI (about 1.8 GB together).
budget_mb() {
  if [[ $GPU_KIND == nvidia || $GPU_KIND == amd ]]; then
    echo $(( VRAM_MB * 92 / 100 - 600 ))
  else
    echo $(( RAM_MB - 1800 ))
  fi
}

# need_mb SIZE: model file + q8_0 KV cache for 8k context + runtime buffers.
need_mb() { echo $(( $1 * 110 / 100 + 500 )); }

# entry_field TAG N: field N (1-based) of TAG in the catalogue.
entry_field() {
  local entry
  for entry in "${CPU_MODELS[@]}" "${GPU_MODELS[@]}"; do
    [[ ${entry%%|*} == "$1" ]] && { cut -d'|' -f"$2" <<<"$entry"; return; }
  done
}
model_size_mb() { local v; v=$(entry_field "$1" 2); echo "${v:-0}"; }
model_label() { local v; v=$(entry_field "$1" 4); echo "${v:-$1}"; }
on_gpu() { [[ $GPU_KIND == nvidia || $GPU_KIND == amd ]]; }

# est_tps TAG: expected tokens/s. Generation reads the active weights once per
# token, so speed is about (memory bandwidth) / (MB read per token). Measured
# on a 4-core Xeon E5-2690 without AVX2: about 15000 / MB (gemma3:1b 19 tok/s,
# qwen3:0.6b 27, gemma3:270m 48). More cores and AVX2 help, a GPU much more.
est_tps() {
  local active; active=$(entry_field "$1" 3)
  [[ -n $active ]] || { echo 0; return; }
  if on_gpu; then echo $(( 400000 / active )); return; fi
  awk -v a="$active" -v c="$CORES" -v x="${AVX2:-0}" 'BEGIN {
    if (c > 16) c = 16
    f = (c / 4) ^ 0.6; if (x) f *= 2
    printf "%d", 15000 / a * f }'
}

# Models of the list for this machine, best first.
model_list() { if on_gpu; then printf '%s\n' "${GPU_MODELS[@]}"; else printf '%s\n' "${CPU_MODELS[@]}"; fi; }

# fits TAG: model + context cache fit in the memory left.
fits() { (( $(need_mb "$(model_size_mb "$1")") <= $(budget_mb) )); }

pick_model() {
  local tag last=""
  while IFS='|' read -r tag _; do
    fits "$tag" || continue
    last=$tag
    (( SPEED == 0 || $(est_tps "$tag") >= SPEED )) && { echo "$tag"; return; }
  done < <(model_list)
  # Nothing reaches the target: the fastest model that fits.
  echo "${last:-gemma3:270m}"
}

# next_faster TAG: the next model of the list after TAG that fits.
next_faster() {
  local tag seen=0
  while IFS='|' read -r tag _; do
    (( seen )) && fits "$tag" && { echo "$tag"; return 0; }
    [[ $tag == "$1" ]] && seen=1
  done < <(model_list)
  return 1
}

# Context window: bigger when memory allows. KV cache is q8_0 (about half of f16).
pick_ctx() {
  [[ -n $CTX ]] && { echo "$CTX"; return; }
  local spare size
  size=$(model_size_mb "$1")
  spare=$(( $(budget_mb) - $(need_mb "${size:-0}") ))
  if (( spare > 6000 )); then echo 32768
  elif (( spare > 2500 )); then echo 16384
  elif (( spare > 800 )); then echo 8192
  else echo 4096; fi
}

speed_hint() {
  local t; t=$(est_tps "$1")
  (( t > 0 )) || return 0
  if on_gpu; then T "fast (GPU)" "rapide (GPU)" "schnell (GPU)" "rápido (GPU)" "veloce (GPU)" "rápido (GPU)" "быстро (GPU)"; return; fi
  T "about $t tokens/s expected (measured after the download)" "environ $t tokens/s attendus (mesuré après le téléchargement)" "etwa $t Tokens/s erwartet (nach dem Download gemessen)" "unos $t tokens/s esperados (medido tras la descarga)" "circa $t token/s previsti (misurati dopo il download)" "cerca de $t tokens/s esperados (medido após a transferência)" "ожидается около $t токенов/с (измеряется после загрузки)"
}

show_plan() {
  step "$(T "Detected hardware" "Matériel détecté" "Erkannte Hardware" "Hardware detectado" "Hardware rilevato" "Hardware detetado" "Найденное оборудование")"
  ok "CPU : $CPU_NAME, $CORES $(T "cores" "cœurs" "Kerne" "núcleos" "core" "núcleos" "ядер")$( ((AVX2)) || T ", no AVX2 (slower)" ", sans AVX2 (plus lent)" ", kein AVX2 (langsamer)" ", sin AVX2 (más lento)" ", senza AVX2 (più lento)" ", sem AVX2 (mais lento)" ", без AVX2 (медленнее)")"
  ok "RAM : $RAM_MB MB, swap $(swap_mb) MB, $(T "disk" "disque" "Festplatte" "disco" "disco" "disco" "диск") $(disk_free_gb /) GB $(T "free" "libre" "frei" "libre" "libero" "livre" "свободно")"
  case $GPU_KIND in
    nvidia|amd) ok "GPU : $GPU_NAME, $VRAM_MB MB VRAM" ;;
    nvidia-nodriver) warn "$(T "NVIDIA GPU found but no driver ($GPU_NAME): install the NVIDIA driver, reboot, run again. Using the CPU for now." "GPU NVIDIA trouvé mais sans pilote ($GPU_NAME) : installez le pilote NVIDIA, redémarrez, relancez. Le CPU est utilisé pour l'instant." "NVIDIA-GPU gefunden, aber kein Treiber ($GPU_NAME): NVIDIA-Treiber installieren, neu starten, erneut ausführen. Vorerst wird die CPU genutzt." "GPU NVIDIA encontrada pero sin controlador ($GPU_NAME): instala el controlador NVIDIA, reinicia y vuelve a ejecutar. Por ahora se usa la CPU." "GPU NVIDIA trovata ma senza driver ($GPU_NAME): installa il driver NVIDIA, riavvia ed esegui di nuovo. Per ora si usa la CPU." "GPU NVIDIA encontrada mas sem driver ($GPU_NAME): instale o driver NVIDIA, reinicie e execute novamente. Por agora é usada a CPU." "найдена GPU NVIDIA без драйвера ($GPU_NAME): установите драйвер NVIDIA, перезагрузитесь и запустите снова. Пока используется CPU.")" ;;
    *) ok "GPU : $(T "none, the model runs on the CPU" "aucun, le modèle tourne sur le CPU" "keine, das Modell läuft auf der CPU" "ninguna, el modelo funciona en la CPU" "nessuna, il modello gira sulla CPU" "nenhuma, o modelo corre na CPU" "нет, модель работает на CPU")" ;;
  esac
  local m=${MODEL:-$(pick_model)}
  step "$(T "Model" "Modèle" "Modell" "Modelo" "Modello" "Modelo" "Модель")"
  ok "$m  ($(model_label "$m"), $(T "catalogue" "catalogue" "Katalog" "catálogo" "catalogo" "catálogo" "каталог") $CATALOG_DATE)$( ((MODEL_FROM_USER)) && T " (chosen with --model)" " (choisi avec --model)" " (mit --model gewählt)" " (elegido con --model)" " (scelto con --model)" " (escolhido com --model)" " (выбрана через --model)")"
  local size; size=$(model_size_mb "$m")
  (( size > 0 )) && ok "$(T "download" "téléchargement" "Download" "descarga" "download" "transferência" "загрузка") ~$(( (size + 500) / 1000 )) GB, $(T "context" "contexte" "Kontext" "contexto" "contesto" "contexto" "контекст") $(pick_ctx "$m") tokens, $(speed_hint "$m")"
  (( MODEL_FROM_USER || SPEED == 0 )) || ok "$(T "target" "objectif" "Ziel" "objetivo" "obiettivo" "objetivo" "цель") : $SPEED tokens/s ($(T "change with --speed N" "modifiable avec --speed N" "änderbar mit --speed N" "se cambia con --speed N" "modificabile con --speed N" "altere com --speed N" "меняется через --speed N"))"
  (( size > 0 && $(need_mb "$size") > $(budget_mb) )) && warn "$(T "this model needs more memory than is free: it will be slow or fail to load" "ce modèle demande plus de mémoire que disponible : il sera lent ou ne chargera pas" "dieses Modell braucht mehr Speicher als frei ist: es wird langsam sein oder nicht laden" "este modelo necesita más memoria de la libre: irá lento o no cargará" "questo modello richiede più memoria di quella libera: sarà lento o non si caricherà" "este modelo precisa de mais memória do que a livre: ficará lento ou não carregará" "этой модели нужно больше памяти, чем свободно: она будет медленной или не загрузится")"
  (( RAM_MB < 3500 )) && warn "$(T "with less than 4 GB of RAM only very small models fit; answers stay basic" "avec moins de 4 Go de RAM seuls de très petits modèles tiennent ; les réponses restent simples" "mit weniger als 4 GB RAM passen nur sehr kleine Modelle; die Antworten bleiben einfach" "con menos de 4 GB de RAM solo caben modelos muy pequeños; las respuestas serán básicas" "con meno di 4 GB di RAM ci stanno solo modelli molto piccoli; le risposte restano semplici" "com menos de 4 GB de RAM só cabem modelos muito pequenos; as respostas ficam simples" "при менее чем 4 ГБ RAM помещаются только очень маленькие модели; ответы будут простыми")"
  return 0
}

# ------------------------------------------------------------ install steps
check_resources() {
  # Open WebUI's Python libraries (NumPy) need x86-64-v2 (SSE4.2, POPCNT). Some
  # VPS expose a generic "kvm64" CPU without it.
  if [[ $(uname -m) == x86_64 ]] && ! { grep -qw sse4_2 /proc/cpuinfo && grep -qw popcnt /proc/cpuinfo; }; then
    die "$(T "this CPU does not expose x86-64-v2 (SSE4.2/POPCNT), which Open WebUI needs. The VPS uses a generic virtual CPU: ask your provider for the 'host' CPU type." "ce processeur n'expose pas x86-64-v2 (SSE4.2/POPCNT), nécessaire à Open WebUI. Le VPS utilise un CPU virtuel générique : demandez à votre hébergeur le type de CPU « host »." "diese CPU bietet kein x86-64-v2 (SSE4.2/POPCNT), das Open WebUI braucht. Der VPS nutzt eine generische virtuelle CPU: frag deinen Anbieter nach dem CPU-Typ 'host'." "esta CPU no ofrece x86-64-v2 (SSE4.2/POPCNT), que Open WebUI necesita. El VPS usa una CPU virtual genérica: pide a tu proveedor el tipo de CPU 'host'." "questa CPU non espone x86-64-v2 (SSE4.2/POPCNT), necessario a Open WebUI. Il VPS usa una CPU virtuale generica: chiedi al tuo provider il tipo di CPU 'host'." "este CPU não expõe x86-64-v2 (SSE4.2/POPCNT), necessário ao Open WebUI. O VPS usa um CPU virtual genérico: peça ao seu fornecedor o tipo de CPU 'host'." "этот процессор не поддерживает x86-64-v2 (SSE4.2/POPCNT), который нужен Open WebUI. VPS использует типовой виртуальный CPU: попросите провайдера включить тип CPU 'host'.")"
  fi
  (( RAM_MB >= 1800 )) || die "$(T "at least 2 GB of RAM is needed (Open WebUI alone uses about 1 GB)" "il faut au moins 2 Go de RAM (Open WebUI seul utilise environ 1 Go)" "mindestens 2 GB RAM sind nötig (Open WebUI allein braucht etwa 1 GB)" "se necesitan al menos 2 GB de RAM (Open WebUI solo usa cerca de 1 GB)" "servono almeno 2 GB di RAM (solo Open WebUI usa circa 1 GB)" "são precisos pelo menos 2 GB de RAM (só o Open WebUI usa cerca de 1 GB)" "нужно не менее 2 ГБ RAM (один Open WebUI занимает около 1 ГБ)")"
  local size need_disk
  size=$(model_size_mb "$MODEL"); need_disk=$(( size / 1000 + 8 ))
  # Re-run: the images (and maybe the model) are already on disk.
  [[ -f $AI_DIR/compose.yml ]] && need_disk=$(( size / 1000 + 1 ))
  (( $(disk_free_gb /) >= need_disk )) || die "$(T "not enough disk: about $need_disk GB needed for the images and the model" "disque insuffisant : il faut environ $need_disk Go pour les images et le modèle" "nicht genug Speicherplatz: etwa $need_disk GB für die Images und das Modell nötig" "disco insuficiente: hacen falta unos $need_disk GB para las imágenes y el modelo" "disco insufficiente: servono circa $need_disk GB per le immagini e il modello" "disco insuficiente: são precisos cerca de $need_disk GB para as imagens e o modelo" "недостаточно места на диске: нужно около $need_disk ГБ для образов и модели")"
  if [[ -z $SWAP_SIZE ]] && (( $(swap_mb) == 0 && RAM_MB < 8000 )); then
    if confirm "$(T "No swap on this server. Create a 4 GB swap file (avoids crashes when memory is tight)?" "Pas de swap sur ce serveur. Créer un fichier swap de 4 Go (évite les plantages quand la mémoire est juste) ?" "Kein Swap auf diesem Server. 4-GB-Swap-Datei anlegen (verhindert Abstürze bei knappem Speicher)?" "No hay swap en este servidor. ¿Crear un archivo swap de 4 GB (evita caídas cuando falta memoria)?" "Nessuno swap su questo server. Creare un file di swap da 4 GB (evita crash quando la memoria è scarsa)?" "Sem swap neste servidor. Criar um ficheiro swap de 4 GB (evita falhas quando falta memória)?" "На сервере нет подкачки. Создать файл подкачки 4 ГБ (защищает от сбоев при нехватке памяти)?")"; then SWAP_SIZE=4G; fi
  fi
}

make_swap() {
  [[ -n $SWAP_SIZE ]] || return 0
  (( $(swap_mb) > 0 )) && { ok "$(T "swap already present, left as is" "swap déjà présent, inchangé" "Swap bereits vorhanden, unverändert" "swap ya presente, sin cambios" "swap già presente, lasciato com'è" "swap já presente, sem alterações" "подкачка уже есть, оставлена как есть")"; return 0; }
  [[ $SWAP_SIZE =~ ^([0-9]+)([GM])$ ]] || die "--swap: $(T "size like 4G or 512M" "taille du type 4G ou 512M" "Größe wie 4G oder 512M" "tamaño como 4G o 512M" "dimensione come 4G o 512M" "tamanho como 4G ou 512M" "размер вида 4G или 512M")"
  local f=/swapfile-ai mb=${BASH_REMATCH[1]}
  [[ ${BASH_REMATCH[2]} == G ]] && mb=$(( mb * 1024 ))
  step "$(T "Creating a $SWAP_SIZE swap file" "Création d'un fichier swap de $SWAP_SIZE" "Lege eine $SWAP_SIZE-Swap-Datei an" "Creando un archivo swap de $SWAP_SIZE" "Creo un file di swap da $SWAP_SIZE" "A criar um ficheiro swap de $SWAP_SIZE" "Создание файла подкачки $SWAP_SIZE")"
  fallocate -l "${mb}M" "$f" 2>/dev/null || dd if=/dev/zero of="$f" bs=1M count="$mb" status=none
  chmod 600 "$f"; mkswap "$f" >>"$LOG_FILE"; swapon "$f"
  grep -q "^$f " /etc/fstab || echo "$f none swap sw 0 0" >>/etc/fstab
  sysctl -q vm.swappiness=10; echo 'vm.swappiness=10' >/etc/sysctl.d/90-ai-vps-installer.conf
  ok "$(T "swap active" "swap actif" "Swap aktiv" "swap activo" "swap attivo" "swap ativo" "подкачка включена") ($SWAP_SIZE)"
}

install_docker() {
  step "Docker"
  if command -v docker >/dev/null && docker compose version >/dev/null 2>&1; then
    ok "$(T "already installed" "déjà installé" "bereits installiert" "ya instalado" "già installato" "já instalado" "уже установлено") ($(docker --version | awk '{print $3}' | tr -d ,))"
  else
    command -v curl >/dev/null || pkg_install curl
    say "  $(T "installing Docker Engine from docker.com (get.docker.com)..." "installation de Docker Engine depuis docker.com (get.docker.com)..." "installiere Docker Engine von docker.com (get.docker.com)..." "instalando Docker Engine desde docker.com (get.docker.com)..." "installo Docker Engine da docker.com (get.docker.com)..." "a instalar o Docker Engine a partir de docker.com (get.docker.com)..." "установка Docker Engine с docker.com (get.docker.com)...")"
    curl -fsSL https://get.docker.com -o /tmp/get-docker.sh
    wait_pkg_lock
    sh /tmp/get-docker.sh >>"$LOG_FILE" 2>&1
    rm -f /tmp/get-docker.sh
    ok "Docker $(docker --version | awk '{print $3}' | tr -d ,)"
  fi
  systemctl enable --now docker >>"$LOG_FILE" 2>&1 || true
  docker info >/dev/null 2>&1 || die "$(T "Docker is installed but not running" "Docker est installé mais ne tourne pas" "Docker ist installiert, läuft aber nicht" "Docker está instalado pero no funciona" "Docker è installato ma non è in esecuzione" "O Docker está instalado mas não está a correr" "Docker установлен, но не запущен")"
}

# NVIDIA: the container toolkit lets the Ollama container use the GPU.
setup_nvidia_toolkit() {
  [[ $GPU_KIND == nvidia ]] || return 0
  if docker info 2>/dev/null | grep -qi 'runtimes:.*nvidia'; then ok "NVIDIA Container Toolkit"; return 0; fi
  step "NVIDIA Container Toolkit"
  if [[ $PKG == apt ]]; then
    curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | gpg --batch --yes --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
    curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
      | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
      >/etc/apt/sources.list.d/nvidia-container-toolkit.list
  else
    curl -fsSL https://nvidia.github.io/libnvidia-container/stable/rpm/nvidia-container-toolkit.repo -o /etc/yum.repos.d/nvidia-container-toolkit.repo
  fi
  if pkg_install nvidia-container-toolkit && nvidia-ctk runtime configure --runtime=docker >>"$LOG_FILE" 2>&1; then
    systemctl restart docker
    ok "$(T "the GPU is available to containers" "le GPU est disponible pour les conteneurs" "die GPU ist für Container verfügbar" "la GPU está disponible para los contenedores" "la GPU è disponibile per i container" "a GPU está disponível para os contentores" "GPU доступна контейнерам")"
  else
    warn "$(T "could not install the NVIDIA Container Toolkit, falling back to the CPU (see $LOG_FILE)" "impossible d'installer le NVIDIA Container Toolkit, retour au CPU (voir $LOG_FILE)" "NVIDIA Container Toolkit konnte nicht installiert werden, es wird die CPU genutzt (siehe $LOG_FILE)" "no se pudo instalar NVIDIA Container Toolkit, se usa la CPU (ver $LOG_FILE)" "impossibile installare NVIDIA Container Toolkit, si usa la CPU (vedi $LOG_FILE)" "não foi possível instalar o NVIDIA Container Toolkit, é usada a CPU (ver $LOG_FILE)" "не удалось установить NVIDIA Container Toolkit, используется CPU (см. $LOG_FILE)")"
    GPU_KIND=none
  fi
}

choose_settings() {
  step "$(T "Settings" "Réglages" "Einstellungen" "Ajustes" "Impostazioni" "Definições" "Настройки")"
  local ip; ip=$(public_ip)
  if [[ -f $AI_DIR/.env ]]; then
    DOMAIN=${DOMAIN:-$(sed -n 's/^AI_DOMAIN=//p' "$AI_DIR/.env")}
  fi
  if [[ -z $DOMAIN && $NO_PROXY -eq 0 ]]; then
    local def=""; [[ -n $ip ]] && def="ai.${ip//./-}.sslip.io"
    ask "$(T "Domain for your AI (Enter = $def, a free name that points to this IP):" "Domaine pour votre IA (Entrée = $def, un nom gratuit qui pointe vers cette IP) :" "Domain für deine KI (Enter = $def, ein kostenloser Name, der auf diese IP zeigt):" "Dominio para tu IA (Intro = $def, un nombre gratuito que apunta a esta IP):" "Dominio per la tua IA (Invio = $def, un nome gratuito che punta a questo IP):" "Domínio para a sua IA (Enter = $def, um nome gratuito que aponta para este IP):" "Домен для вашего ИИ (Enter = $def, бесплатное имя, указывающее на этот IP):")" "$def"
    DOMAIN=$REPLY
  fi
  [[ $NO_PROXY -eq 1 && -z $DOMAIN ]] && DOMAIN=localhost
  [[ $DOMAIN =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || die "$(T "invalid domain: $DOMAIN" "domaine invalide : $DOMAIN" "ungültige Domain: $DOMAIN" "dominio no válido: $DOMAIN" "dominio non valido: $DOMAIN" "domínio inválido: $DOMAIN" "недопустимый домен: $DOMAIN")"
  DOMAIN=${DOMAIN,,}
  if (( ! NO_PROXY )) && [[ $DOMAIN != *.sslip.io && $DOMAIN != *.nip.io && -n $ip ]]; then
    local resolved; resolved=$(getent ahostsv4 "$DOMAIN" 2>/dev/null | awk '{print $1; exit}') || true
    if [[ -z $resolved ]]; then warn "$(T "$DOMAIN does not resolve yet: create an A record to $ip" "$DOMAIN ne résout pas encore : créez un enregistrement A vers $ip" "$DOMAIN löst noch nicht auf: lege einen A-Eintrag auf $ip an" "$DOMAIN aún no resuelve: crea un registro A hacia $ip" "$DOMAIN non risolve ancora: crea un record A verso $ip" "$DOMAIN ainda não resolve: crie um registo A para $ip" "$DOMAIN пока не резолвится: создайте A-запись на $ip")"
    elif [[ $resolved != "$ip" ]]; then warn "$(T "$DOMAIN points to $resolved, this server is $ip" "$DOMAIN pointe vers $resolved, ce serveur est $ip" "$DOMAIN zeigt auf $resolved, dieser Server ist $ip" "$DOMAIN apunta a $resolved, este servidor es $ip" "$DOMAIN punta a $resolved, questo server è $ip" "$DOMAIN aponta para $resolved, este servidor é $ip" "$DOMAIN указывает на $resolved, этот сервер — $ip")"
    else ok "$DOMAIN → $ip"; fi
  fi
  if [[ -z $ADMIN_EMAIL ]]; then
    ADMIN_EMAIL=${EMAIL:-}
    if [[ -z $ADMIN_EMAIL && -f $AI_DIR/.env ]]; then ADMIN_EMAIL=$(sed -n 's/^WEBUI_ADMIN_EMAIL=//p' "$AI_DIR/.env"); fi
    if [[ -z $ADMIN_EMAIL ]]; then
      ask "$(T "Admin login e-mail (Enter = admin@$DOMAIN):" "E-mail de connexion admin (Entrée = admin@$DOMAIN) :" "Admin-Login-E-Mail (Enter = admin@$DOMAIN):" "Correo de acceso del administrador (Intro = admin@$DOMAIN):" "E-mail di accesso dell'amministratore (Invio = admin@$DOMAIN):" "E-mail de acesso do administrador (Enter = admin@$DOMAIN):" "E-mail для входа администратора (Enter = admin@$DOMAIN):")" "admin@$DOMAIN"
      ADMIN_EMAIL=$REPLY
    fi
  fi
  [[ $ADMIN_EMAIL =~ ^[^@[:space:]]+@[^@[:space:]]+$ ]] || die "$(T "invalid e-mail: $ADMIN_EMAIL" "e-mail invalide : $ADMIN_EMAIL" "ungültige E-Mail: $ADMIN_EMAIL" "correo no válido: $ADMIN_EMAIL" "e-mail non valida: $ADMIN_EMAIL" "e-mail inválido: $ADMIN_EMAIL" "недопустимый e-mail: $ADMIN_EMAIL")"
  OLLAMA_VERSION=${OLLAMA_VERSION:-$(latest_release ollama/ollama)}
  WEBUI_VERSION=${WEBUI_VERSION:-$(latest_release open-webui/open-webui)}
  ok "Ollama ${OLLAMA_VERSION:-latest}, Open WebUI ${WEBUI_VERSION:-main}"
}

write_env() {
  install -d -m 700 "$AI_DIR"
  local env=$AI_DIR/.env secret="" pw=""
  if [[ -f $env ]]; then secret=$(sed -n 's/^WEBUI_SECRET_KEY=//p' "$env"); fi
  secret=${secret:-$(rand 48)}
  local first_install=0
  [[ -f $AI_DIR/.admin-created ]] || first_install=1
  if (( first_install )); then
    # Not confirmed yet: keep a password already handed to Open WebUI.
    [[ -f $env ]] && pw=$(sed -n 's/^WEBUI_ADMIN_PASSWORD=//p' "$env")
    pw=${pw:-$(rand 20)}
    umask 077
    printf 'Open WebUI admin (ai-vps-installer)\nURL: %s\nE-mail: %s\nPassword: %s\n' \
      "$( ((NO_PROXY)) && echo "http://127.0.0.1:3000" || echo "https://$DOMAIN")" "$ADMIN_EMAIL" "$pw" >"$CRED_FILE"
    umask 022
  fi
  local url="https://$DOMAIN"; (( NO_PROXY )) && url="http://127.0.0.1:3000"
  umask 077
  cat >"$env.new" <<EOF
# Written by ai-vps-installer $SCRIPT_VERSION ($REPO_URL). Keep it private.
AI_DOMAIN=$DOMAIN
OLLAMA_IMAGE=docker.io/ollama/ollama:${OLLAMA_VERSION:-latest}$( [[ $GPU_KIND == amd ]] && echo -rocm )
WEBUI_IMAGE=ghcr.io/open-webui/open-webui:${WEBUI_VERSION:+v}${WEBUI_VERSION:-main}
DEFAULT_MODEL=$MODEL
OLLAMA_CONTEXT_LENGTH=$(pick_ctx "$MODEL")
OLLAMA_FLASH_ATTENTION=1
OLLAMA_KV_CACHE_TYPE=q8_0
OLLAMA_KEEP_ALIVE=30m
OLLAMA_NUM_PARALLEL=1
OLLAMA_MAX_LOADED_MODELS=1
WEBUI_URL=$url
WEBUI_SECRET_KEY=$secret
WEBUI_ADMIN_EMAIL=$ADMIN_EMAIL
WEBUI_ADMIN_NAME=Admin
EOF
  (( first_install )) && echo "WEBUI_ADMIN_PASSWORD=$pw" >>"$env.new"
  if [[ -f $env ]]; then
    while IFS= read -r line; do
      [[ $line =~ ^([A-Z0-9_]+)= ]] || continue
      [[ ${BASH_REMATCH[1]} == WEBUI_ADMIN_PASSWORD ]] && continue
      grep -q "^${BASH_REMATCH[1]}=" "$env.new" || echo "$line" >>"$env.new"
    done <"$env"
  fi
  mv "$env.new" "$env"; chmod 600 "$env"
  umask 022
}

write_compose() {
  local f=$AI_DIR/compose.yml
  {
    cat <<'EOF'
# Written by ai-vps-installer. Edit freely; re-running the installer rewrites it (copy kept as compose.yml.bak).
name: ai
services:
  ollama:
    image: ${OLLAMA_IMAGE}
    restart: unless-stopped
    environment:
      OLLAMA_CONTEXT_LENGTH: ${OLLAMA_CONTEXT_LENGTH}
      OLLAMA_FLASH_ATTENTION: ${OLLAMA_FLASH_ATTENTION}
      OLLAMA_KV_CACHE_TYPE: ${OLLAMA_KV_CACHE_TYPE}
      OLLAMA_KEEP_ALIVE: ${OLLAMA_KEEP_ALIVE}
      OLLAMA_NUM_PARALLEL: ${OLLAMA_NUM_PARALLEL}
      OLLAMA_MAX_LOADED_MODELS: ${OLLAMA_MAX_LOADED_MODELS}
    volumes:
      - ollama:/root/.ollama
    ports:
      - "127.0.0.1:11434:11434"   # local API only, never public
    networks: [internal]
EOF
    case $GPU_KIND in
      nvidia) cat <<'EOF'
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]
EOF
      ;;
      amd) printf '    devices:\n      - /dev/kfd\n      - /dev/dri\n    group_add: [video]\n' ;;
    esac
    cat <<'EOF'
  open-webui:
    image: ${WEBUI_IMAGE}
    restart: unless-stopped
    depends_on: [ollama]
    environment:
      OLLAMA_BASE_URL: http://ollama:11434
      WEBUI_URL: ${WEBUI_URL}
      WEBUI_SECRET_KEY: ${WEBUI_SECRET_KEY}
      WEBUI_ADMIN_EMAIL: ${WEBUI_ADMIN_EMAIL}
      WEBUI_ADMIN_PASSWORD: ${WEBUI_ADMIN_PASSWORD:-}
      WEBUI_ADMIN_NAME: ${WEBUI_ADMIN_NAME}
      DEFAULT_MODELS: ${DEFAULT_MODEL}
      ENABLE_OPENAI_API: "false"
      ENABLE_SIGNUP: "false"
      DEFAULT_USER_ROLE: pending
      ANONYMIZED_TELEMETRY: "false"
      DO_NOT_TRACK: "true"
      SCARF_NO_ANALYTICS: "true"
    volumes:
      - open-webui:/app/backend/data
    ports:
      - "127.0.0.1:3000:8080"
EOF
    if (( NO_PROXY )); then echo "    networks: [internal]"; else echo "    networks: [internal, $EDGE_NET]"; fi
    cat <<'EOF'
volumes:
  ollama:
  open-webui:
networks:
  internal:
EOF
    (( NO_PROXY )) || printf '  %s:\n    external: true\n' "$EDGE_NET"
  } >"$f.new"
  [[ -f $f ]] && ! cmp -s "$f" "$f.new" && cp "$f" "$f.bak"
  mv "$f.new" "$f"
}

setup_edge() {
  (( NO_PROXY )) && return 0
  step "$(T "HTTPS reverse proxy (Caddy)" "Proxy inverse HTTPS (Caddy)" "HTTPS-Reverse-Proxy (Caddy)" "Proxy inverso HTTPS (Caddy)" "Reverse proxy HTTPS (Caddy)" "Proxy inverso HTTPS (Caddy)" "Обратный прокси HTTPS (Caddy)")"
  docker network inspect "$EDGE_NET" >/dev/null 2>&1 || docker network create "$EDGE_NET" >>"$LOG_FILE"
  if [[ -z $(docker ps -q -f name='^edge-caddy$') ]]; then
    local p who
    for p in 80 443; do
      who=$(port_owner "$p")
      [[ -z $who ]] || die "$(T "port $p is already used by '$who'. Stop it, or re-run with --no-proxy and point your proxy to 127.0.0.1:3000" "le port $p est déjà utilisé par « $who ». Arrêtez-le, ou relancez avec --no-proxy et pointez votre proxy vers 127.0.0.1:3000" "Port $p wird bereits von '$who' genutzt. Beende ihn oder starte erneut mit --no-proxy und richte deinen Proxy auf 127.0.0.1:3000" "el puerto $p ya lo usa '$who'. Detenlo, o vuelve a ejecutar con --no-proxy y apunta tu proxy a 127.0.0.1:3000" "la porta $p è già usata da '$who'. Fermalo, oppure esegui di nuovo con --no-proxy e punta il tuo proxy su 127.0.0.1:3000" "a porta $p já está a ser usada por '$who'. Pare-o, ou execute novamente com --no-proxy e aponte o seu proxy para 127.0.0.1:3000" "порт $p уже занят '$who'. Остановите его или запустите снова с --no-proxy и направьте свой прокси на 127.0.0.1:3000")"
    done
  fi
  install -d "$EDGE_DIR/sites"
  if [[ ! -f $EDGE_DIR/Caddyfile ]]; then
    {
      echo "# Shared reverse proxy (ai-vps-installer / n8n-installer). One file per site in sites/."
      if [[ -n $EMAIL ]]; then printf '{\n\temail %s\n}\n\n' "$EMAIL"; fi
      echo "import /etc/caddy/sites/*.caddy"
    } >"$EDGE_DIR/Caddyfile"
  fi
  [[ -f $EDGE_DIR/compose.yml ]] || cat >"$EDGE_DIR/compose.yml" <<EOF
# Shared HTTPS reverse proxy (Caddy). Sites live in ./sites/*.caddy
name: edge
services:
  caddy:
    image: caddy:2
    container_name: edge-caddy
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./sites:/etc/caddy/sites:ro
      - caddy-data:/data
      - caddy-config:/config
    networks: [$EDGE_NET]
volumes:
  caddy-data:
  caddy-config:
networks:
  $EDGE_NET:
    external: true
EOF
  local other
  for other in "$EDGE_DIR"/sites/*.caddy; do
    [[ -f $other && $other != "$EDGE_DIR/sites/ai.caddy" ]] || continue
    if awk -v d="$DOMAIN" '$1 == d || $1 == d"," {found = 1} END {exit !found}' "$other"; then die "$(T "$DOMAIN is already used by $other: choose another --domain" "$DOMAIN est déjà utilisé par $other : choisissez un autre --domain" "$DOMAIN wird bereits von $other genutzt: wähle eine andere --domain" "$DOMAIN ya lo usa $other: elige otro --domain" "$DOMAIN è già usato da $other: scegli un altro --domain" "$DOMAIN já é usado por $other: escolha outro --domain" "$DOMAIN уже использует $other: выберите другой --domain")"; fi
  done
  cat >"$EDGE_DIR/sites/ai.caddy" <<EOF
# Open WebUI (ai-vps-installer)
$DOMAIN {
	encode zstd gzip
	request_body {
		max_size 200MB
	}
	reverse_proxy ai-open-webui-1:8080 {
		flush_interval -1
	}
}
EOF
  (cd "$EDGE_DIR" && docker compose up -d >>"$LOG_FILE" 2>&1)
  # Never leave the shared proxy broken: validate the whole config in a
  # throwaway container first, and roll our file back if it is refused.
  if ! docker run --rm -v "$EDGE_DIR/Caddyfile:/etc/caddy/Caddyfile:ro" -v "$EDGE_DIR/sites:/etc/caddy/sites:ro" \
       caddy:2 caddy validate --config /etc/caddy/Caddyfile >>"$LOG_FILE" 2>&1; then
    rm -f "$EDGE_DIR/sites/ai.caddy"
    die "$(T "the Caddy configuration is invalid, your site file was removed (see $LOG_FILE)" "la configuration Caddy est invalide, votre fichier de site a été retiré (voir $LOG_FILE)" "die Caddy-Konfiguration ist ungültig, deine Site-Datei wurde entfernt (siehe $LOG_FILE)" "la configuración de Caddy no es válida, se ha quitado tu archivo de sitio (ver $LOG_FILE)" "la configurazione di Caddy non è valida, il file del tuo sito è stato rimosso (vedi $LOG_FILE)" "a configuração do Caddy é inválida, o ficheiro do seu site foi removido (ver $LOG_FILE)" "конфигурация Caddy недействительна, файл вашего сайта удалён (см. $LOG_FILE)")"
  fi
  if [[ $(docker inspect -f '{{.State.Running}} {{.State.Restarting}}' edge-caddy 2>/dev/null) == "true false" ]]; then
    docker exec edge-caddy caddy reload --config /etc/caddy/Caddyfile >>"$LOG_FILE" 2>&1 || docker restart edge-caddy >>"$LOG_FILE"
  else
    docker restart edge-caddy >>"$LOG_FILE"
  fi
  ok "$(T "Caddy answers on ports 80 and 443" "Caddy répond sur les ports 80 et 443" "Caddy antwortet auf den Ports 80 und 443" "Caddy responde en los puertos 80 y 443" "Caddy risponde sulle porte 80 e 443" "O Caddy responde nas portas 80 e 443" "Caddy отвечает на портах 80 и 443")"
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    { ufw allow 80/tcp; ufw allow 443/tcp; ufw allow 443/udp; } >>"$LOG_FILE"; ok "UFW : 80, 443"
  elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd -q --permanent --add-service=http --add-service=https; firewall-cmd -q --reload; ok "firewalld : http, https"
  fi
}

dc() { (cd "$AI_DIR" && docker compose "$@"); }

start_stack() {
  step "$(T "Starting Ollama and Open WebUI" "Démarrage d'Ollama et d'Open WebUI" "Starte Ollama und Open WebUI" "Iniciando Ollama y Open WebUI" "Avvio di Ollama e Open WebUI" "A iniciar o Ollama e o Open WebUI" "Запуск Ollama и Open WebUI")"
  say "  $(T "pulling images (first time: 2 to 6 minutes)..." "téléchargement des images (la première fois : 2 à 6 minutes)..." "lade Images herunter (beim ersten Mal 2 bis 6 Minuten)..." "descargando imágenes (la primera vez: de 2 a 6 minutos)..." "scarico le immagini (la prima volta: da 2 a 6 minuti)..." "a transferir as imagens (da primeira vez: 2 a 6 minutos)..." "загрузка образов (в первый раз: от 2 до 6 минут)...")"
  dc pull -q >>"$LOG_FILE" 2>&1
  dc up -d --remove-orphans >>"$LOG_FILE" 2>&1
  local _
  for _ in $(seq 1 60); do curl -fsS --max-time 3 http://127.0.0.1:11434/api/version >/dev/null 2>&1 && break; sleep 2; done
  curl -fsS --max-time 3 http://127.0.0.1:11434/api/version >/dev/null 2>&1 || die "$(T "Ollama did not start: docker logs ai-ollama-1" "Ollama n'a pas démarré : docker logs ai-ollama-1" "Ollama ist nicht gestartet: docker logs ai-ollama-1" "Ollama no arrancó: docker logs ai-ollama-1" "Ollama non è partito: docker logs ai-ollama-1" "O Ollama não arrancou: docker logs ai-ollama-1" "Ollama не запустился: docker logs ai-ollama-1")"
  ok "Ollama $(curl -fsS http://127.0.0.1:11434/api/version | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
}

pull_model() { # pull_model TAG
  say "  $(T "downloading" "téléchargement de" "lade herunter" "descargando" "download di" "a transferir" "загрузка") $1 ..."
  if [[ -t 1 ]]; then
    docker exec -t ai-ollama-1 ollama pull "$1"
  else
    docker exec ai-ollama-1 ollama pull "$1" >>"$LOG_FILE" 2>&1
  fi
  ok "$1"
}

# measure_tps TAG: real generation speed in tokens/s (0 if it failed).
measure_tps() {
  local out n d
  out=$(curl -fsS --max-time 900 http://127.0.0.1:11434/api/generate \
        -d "{\"model\":\"$1\",\"prompt\":\"Write four short sentences about the sea.\",\"stream\":false,\"think\":false,\"options\":{\"num_predict\":96,\"temperature\":0}}" 2>>"$LOG_FILE") || { echo 0; return; }
  n=$(sed -n 's/.*"eval_count":\([0-9]*\).*/\1/p' <<<"$out")
  d=$(sed -n 's/.*"eval_duration":\([0-9]*\).*/\1/p' <<<"$out")
  if [[ -n $n && -n $d && $d -gt 0 ]]; then echo $(( n * 1000000000 / d )); else echo 0; fi
}

# The new default model goes to .env; Open WebUI and Ollama are recreated.
set_default_model() {
  sed -i -e "s/^DEFAULT_MODEL=.*/DEFAULT_MODEL=$1/" -e "s/^OLLAMA_CONTEXT_LENGTH=.*/OLLAMA_CONTEXT_LENGTH=$(pick_ctx "$1")/" "$AI_DIR/.env"
  dc up -d >>"$LOG_FILE" 2>&1
  local _
  for _ in $(seq 1 60); do curl -fsS --max-time 3 http://127.0.0.1:11434/api/version >/dev/null 2>&1 && break; sleep 2; done
  wait_webui
}

pull_models() {
  step "$(T "Downloading the model" "Téléchargement du modèle" "Modell wird heruntergeladen" "Descargando el modelo" "Download del modello" "A transferir o modelo" "Загрузка модели")"
  pull_model "$MODEL"
  local m
  for m in "${EXTRA_MODELS[@]}"; do pull_model "$m"; done
}

# Measure the real speed once Open WebUI has started (its first start keeps the
# CPU busy), and step down to a lighter model when it misses the target.
tune_speed() {
  step "$(T "Speed test" "Test de vitesse" "Geschwindigkeitstest" "Prueba de velocidad" "Test di velocità" "Teste de velocidade" "Тест скорости")"
  local tps next tries=0 first=$MODEL
  wait_webui >/dev/null; sleep 15
  measure_tps "$MODEL" >/dev/null   # warm-up: loads the model
  tps=$(measure_tps "$MODEL")
  (( tps > 0 )) || { warn "$(T "no test answer (the model may need more memory): docker logs ai-ollama-1" "pas de réponse de test (le modèle manque peut-être de mémoire) : docker logs ai-ollama-1" "keine Testantwort (das Modell braucht evtl. mehr Speicher): docker logs ai-ollama-1" "sin respuesta de prueba (quizá el modelo necesita más memoria): docker logs ai-ollama-1" "nessuna risposta di prova (forse il modello richiede più memoria): docker logs ai-ollama-1" "sem resposta de teste (o modelo pode precisar de mais memória): docker logs ai-ollama-1" "нет тестового ответа (возможно, модели не хватает памяти): docker logs ai-ollama-1")"; return 0; }
  ok "$(T "the model answers" "le modèle répond" "das Modell antwortet" "el modelo responde" "il modello risponde" "o modelo responde" "модель отвечает") : $MODEL, $tps tokens/s"
  # Too slow for the target: step down (not when chosen with --model).
  while (( !MODEL_FROM_USER && SPEED > 0 && tps * 10 < SPEED * 8 && tries < 3 )); do
    next=$(next_faster "$MODEL") || break
    warn "$(T "$tps tokens/s is under the $SPEED target: trying $next" "$tps tokens/s, sous l'objectif de $SPEED : essai de $next" "$tps Tokens/s liegt unter dem Ziel von $SPEED: versuche $next" "$tps tokens/s está por debajo del objetivo de $SPEED: probando $next" "$tps token/s è sotto l'obiettivo di $SPEED: provo $next" "$tps tokens/s está abaixo do objetivo de $SPEED: a experimentar $next" "$tps токенов/с ниже цели $SPEED: пробую $next")"
    pull_model "$next"
    docker exec ai-ollama-1 ollama rm "$MODEL" >>"$LOG_FILE" 2>&1 || true
    MODEL=$next; tries=$(( tries + 1 ))
    measure_tps "$MODEL" >/dev/null
    tps=$(measure_tps "$MODEL")
    ok "$MODEL : $tps tokens/s"
  done
  [[ $MODEL == "$first" ]] || set_default_model "$MODEL"
  MEASURED_TPS=$tps
}

wait_webui() {
  local _
  say "  $(T "waiting for Open WebUI (first start takes a minute)..." "attente d'Open WebUI (le premier démarrage prend une minute)..." "warte auf Open WebUI (der erste Start dauert eine Minute)..." "esperando a Open WebUI (el primer arranque tarda un minuto)..." "attendo Open WebUI (il primo avvio richiede un minuto)..." "a aguardar o Open WebUI (o primeiro arranque demora um minuto)..." "ожидание Open WebUI (первый запуск занимает минуту)...")"
  for _ in $(seq 1 120); do
    curl -fsS --max-time 3 http://127.0.0.1:3000/health >/dev/null 2>&1 && { ok "Open WebUI"; return 0; }
    sleep 3
  done
  dc logs --tail 30 open-webui || true
  die "$(T "Open WebUI did not start in 6 minutes (logs above)" "Open WebUI n'a pas démarré en 6 minutes (journaux ci-dessus)" "Open WebUI ist in 6 Minuten nicht gestartet (Logs oben)" "Open WebUI no arrancó en 6 minutos (registros arriba)" "Open WebUI non è partito in 6 minuti (log sopra)" "O Open WebUI não arrancou em 6 minutos (registos acima)" "Open WebUI не запустился за 6 минут (журналы выше)")"
}

# The admin account is created by Open WebUI from WEBUI_ADMIN_* on first start.
# Once it exists, remove the password from .env.
finish_admin() {
  [[ -f $AI_DIR/.admin-created ]] && return 0
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' \
    -d "{\"email\":\"$ADMIN_EMAIL\",\"password\":\"$(sed -n 's/^WEBUI_ADMIN_PASSWORD=//p' "$AI_DIR/.env")\"}" \
    http://127.0.0.1:3000/api/v1/auths/signin) || code=000
  if [[ $code == 200 ]]; then
    sed -i '/^WEBUI_ADMIN_PASSWORD=/d' "$AI_DIR/.env"
    touch "$AI_DIR/.admin-created"
    dc up -d open-webui >>"$LOG_FILE" 2>&1
    ok "$(T "admin account created" "compte admin créé" "Admin-Konto angelegt" "cuenta de administrador creada" "account amministratore creato" "conta de administrador criada" "учётная запись администратора создана") ($ADMIN_EMAIL)"
  else
    warn "$(T "could not confirm the admin login (HTTP $code); the password is in $CRED_FILE" "connexion admin non confirmée (HTTP $code) ; le mot de passe est dans $CRED_FILE" "Admin-Login konnte nicht bestätigt werden (HTTP $code); das Passwort steht in $CRED_FILE" "no se pudo confirmar el acceso del administrador (HTTP $code); la contraseña está en $CRED_FILE" "impossibile confermare l'accesso amministratore (HTTP $code); la password è in $CRED_FILE" "não foi possível confirmar o acesso do administrador (HTTP $code); a palavra-passe está em $CRED_FILE" "не удалось подтвердить вход администратора (HTTP $code); пароль в $CRED_FILE")"
  fi
}

check_https() {
  (( NO_PROXY )) && return 0
  local _ code
  for _ in $(seq 1 30); do
    code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 8 "https://$DOMAIN/health" 2>/dev/null) || code=000
    [[ $code == 200 ]] && { ok "HTTPS : https://$DOMAIN"; return 0; }
    sleep 4
  done
  warn "$(T "HTTPS is not answering yet. Check that $DOMAIN points here and ports 80/443 are open at your provider: docker logs edge-caddy" "le HTTPS ne répond pas encore. Vérifiez que $DOMAIN pointe ici et que les ports 80/443 sont ouverts chez votre hébergeur : docker logs edge-caddy" "HTTPS antwortet noch nicht. Prüfe, ob $DOMAIN hierher zeigt und die Ports 80/443 bei deinem Anbieter offen sind: docker logs edge-caddy" "HTTPS aún no responde. Comprueba que $DOMAIN apunta aquí y que los puertos 80/443 están abiertos en tu proveedor: docker logs edge-caddy" "HTTPS non risponde ancora. Verifica che $DOMAIN punti qui e che le porte 80/443 siano aperte presso il tuo provider: docker logs edge-caddy" "O HTTPS ainda não responde. Verifique que $DOMAIN aponta para aqui e que as portas 80/443 estão abertas no seu fornecedor: docker logs edge-caddy" "HTTPS пока не отвечает. Проверьте, что $DOMAIN указывает сюда и порты 80/443 открыты у провайдера: docker logs edge-caddy")"
}

install_cli() {
  local self=${BASH_SOURCE[0]:-}
  if [[ -n $self && -f $self ]]; then install -m 755 "$self" "$CLI_BIN"
  else curl -fsSL "https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh" -o "$CLI_BIN" && chmod 755 "$CLI_BIN"; fi
}

report() {
  local url="https://$DOMAIN"; (( NO_PROXY )) && url="http://127.0.0.1:3000"
  cat <<EOF

${B}$(T "Your AI is ready" "Votre IA est prête" "Deine KI ist bereit" "Tu IA está lista" "La tua IA è pronta" "A sua IA está pronta" "Ваш ИИ готов")${N}

  ${B}$url${N}
  $(T "Log in with" "Connectez-vous avec" "Anmelden mit" "Inicia sesión con" "Accedi con" "Inicie sessão com" "Войдите как") $ADMIN_EMAIL, $(T "password in" "mot de passe dans" "Passwort in" "contraseña en" "password in" "palavra-passe em" "пароль в") $CRED_FILE
  ${D}(cat $CRED_FILE, $(T "then change it in Settings > Account" "puis changez-le dans Réglages > Compte" "dann ändere es unter Einstellungen > Konto" "luego cámbiala en Ajustes > Cuenta" "poi cambiala in Impostazioni > Account" "depois altere-a em Definições > Conta" "затем смените его в Настройки > Аккаунт"))${N}

  $(pad "$(T "Model" "Modèle" "Modell" "Modelo" "Modello" "Modelo" "Модель")")$MODEL, ${MEASURED_TPS:-?} tokens/s, $(T "context" "contexte" "Kontext" "contexto" "contesto" "contexto" "контекст") $(sed -n 's/^OLLAMA_CONTEXT_LENGTH=//p' "$AI_DIR/.env") tokens
  $(pad "$(T "Local API" "API locale" "Lokale API" "API local" "API locale" "API local" "Локальный API")")http://127.0.0.1:11434 (Ollama), $(T "OpenAI-compatible API with keys" "API compatible OpenAI avec clés" "OpenAI-kompatible API mit Schlüsseln" "API compatible con OpenAI con claves" "API compatibile con OpenAI con chiavi" "API compatível com OpenAI com chaves" "API, совместимый с OpenAI, с ключами") : $url/api
  $(pad "$(T "Files" "Fichiers" "Dateien" "Archivos" "File" "Ficheiros" "Файлы")")$AI_DIR
  $(pad "$(T "Log" "Journal" "Protokoll" "Registro" "Log" "Registo" "Журнал")")$LOG_FILE

  ai-ctl status | models | pull MODEL | rm MODEL | update | logs | uninstall

  ${D}$(T "Automate with your AI" "Automatisez avec votre IA" "Automatisiere mit deiner KI" "Automatiza con tu IA" "Automatizza con la tua IA" "Automatize com a sua IA" "Автоматизируйте с вашим ИИ") : https://github.com/ACL-Cloud/n8n-installer${N}
EOF
}

# ------------------------------------------------------------ other actions
require_installed() { [[ -f $AI_DIR/compose.yml ]] || die "$(T "not installed here ($AI_DIR missing)" "pas installé ici ($AI_DIR absent)" "hier nicht installiert ($AI_DIR fehlt)" "no instalado aquí (falta $AI_DIR)" "non installato qui ($AI_DIR assente)" "não instalado aqui ($AI_DIR em falta)" "здесь не установлено (нет $AI_DIR)")"; }

do_status() {
  require_installed
  printf '%sai-vps-installer%s  %s\n\n' "$B" "$N" "$(sed -n 's/^WEBUI_URL=//p' "$AI_DIR/.env")"
  dc ps --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}'
  echo
  docker exec ai-ollama-1 ollama ps 2>/dev/null || true
  ok "RAM $(free -m | awk '/Mem:/ {print $3"/"$2" MB"}'), $(T "disk free" "disque libre" "Festplatte frei" "disco libre" "disco libero" "disco livre" "свободно на диске") $(disk_free_gb /) GB"
}

do_update() {
  require_installed
  detect_hw
  local o w
  o=$(latest_release ollama/ollama); w=$(latest_release open-webui/open-webui)
  [[ -n $o ]] && sed -i "s#^OLLAMA_IMAGE=docker.io/ollama/ollama:[^-]*#OLLAMA_IMAGE=docker.io/ollama/ollama:$o#" "$AI_DIR/.env"
  [[ -n $w ]] && sed -i "s#^WEBUI_IMAGE=.*#WEBUI_IMAGE=ghcr.io/open-webui/open-webui:v$w#" "$AI_DIR/.env"
  step "$(T "Updating to Ollama $o, Open WebUI $w" "Mise à jour vers Ollama $o, Open WebUI $w" "Aktualisiere auf Ollama $o, Open WebUI $w" "Actualizando a Ollama $o, Open WebUI $w" "Aggiornamento a Ollama $o, Open WebUI $w" "A atualizar para Ollama $o, Open WebUI $w" "Обновление до Ollama $o, Open WebUI $w")"
  dc pull -q >>"$LOG_FILE" 2>&1
  dc up -d --remove-orphans >>"$LOG_FILE" 2>&1
  [[ -f $EDGE_DIR/compose.yml ]] && (cd "$EDGE_DIR" && docker compose pull -q >>"$LOG_FILE" 2>&1 && docker compose up -d >>"$LOG_FILE" 2>&1)
  docker image prune -f >>"$LOG_FILE" 2>&1 || true
  wait_webui
  ok "$(T "up to date (chats and models are kept)" "à jour (conversations et modèles gardés)" "aktuell (Chats und Modelle bleiben erhalten)" "actualizado (se conservan los chats y modelos)" "aggiornato (chat e modelli conservati)" "atualizado (conversas e modelos mantidos)" "обновлено (чаты и модели сохранены)")"
}

# n8n-installer attaches n8n to our network: detach it first, or n8n could
# not start again once the network is gone.
detach_n8n() {
  local f=/opt/n8n/compose.yml
  [[ -f $f ]] && grep -q 'ai_internal' "$f" || return 0
  cp "$f" "$f.bak"
  sed -i -e 's/, ai_internal\]/]/' -e '/^  ai_internal:$/,/^    external: true$/d' "$f"
  (cd /opt/n8n && docker compose up -d >>"$LOG_FILE" 2>&1) || warn "$(T "check n8n: cd /opt/n8n && docker compose up -d" "vérifiez n8n : cd /opt/n8n && docker compose up -d" "prüfe n8n: cd /opt/n8n && docker compose up -d" "revisa n8n: cd /opt/n8n && docker compose up -d" "controlla n8n: cd /opt/n8n && docker compose up -d" "verifique o n8n: cd /opt/n8n && docker compose up -d" "проверьте n8n: cd /opt/n8n && docker compose up -d")"
  ok "$(T "n8n detached from the AI network" "n8n détaché du réseau de l'IA" "n8n vom KI-Netzwerk getrennt" "n8n desconectado de la red de la IA" "n8n scollegato dalla rete dell'IA" "n8n desligado da rede da IA" "n8n отключён от сети ИИ")"
}

do_uninstall() {
  require_installed
  if (( PURGE )); then
    confirm "$(T "Delete Ollama, Open WebUI AND all data (models, chats, users)?" "Supprimer Ollama, Open WebUI ET toutes les données (modèles, conversations, utilisateurs) ?" "Ollama, Open WebUI UND alle Daten (Modelle, Chats, Benutzer) löschen?" "¿Borrar Ollama, Open WebUI Y todos los datos (modelos, chats, usuarios)?" "Eliminare Ollama, Open WebUI E tutti i dati (modelli, chat, utenti)?" "Apagar o Ollama, o Open WebUI E todos os dados (modelos, conversas, utilizadores)?" "Удалить Ollama, Open WebUI И все данные (модели, чаты, пользователей)?")" || exit 0
    detach_n8n
    dc down -v >>"$LOG_FILE" 2>&1
  else
    confirm "$(T "Stop and remove the containers? Models and chats are kept (add --purge to delete them)." "Arrêter et supprimer les conteneurs ? Modèles et conversations sont gardés (ajoutez --purge pour les supprimer)." "Container stoppen und entfernen? Modelle und Chats bleiben erhalten (--purge löscht sie)." "¿Detener y quitar los contenedores? Se conservan modelos y chats (añade --purge para borrarlos)." "Fermare e rimuovere i container? Modelli e chat vengono conservati (aggiungi --purge per eliminarli)." "Parar e remover os contentores? Os modelos e as conversas são mantidos (adicione --purge para os apagar)." "Остановить и удалить контейнеры? Модели и чаты сохранятся (добавьте --purge, чтобы удалить их).")" || exit 0
    detach_n8n
    dc down >>"$LOG_FILE" 2>&1
  fi
  rm -f "$EDGE_DIR/sites/ai.caddy"
  docker exec edge-caddy caddy reload --config /etc/caddy/Caddyfile >>"$LOG_FILE" 2>&1 || true
  if [[ -d $EDGE_DIR/sites && -z $(ls -A "$EDGE_DIR/sites") ]]; then (cd "$EDGE_DIR" && docker compose down >>"$LOG_FILE" 2>&1) || true; fi
  if (( PURGE )); then rm -rf "$AI_DIR"; rm -f "$CRED_FILE"; fi
  ok "$(T "removed" "supprimé" "entfernt" "eliminado" "rimosso" "removido" "удалено")"
}

main() {
  parse_args "$@"
  detect_lang
  case $ACTION in
    help) usage; exit 0 ;;
    about) echo "ai-vps-installer $SCRIPT_VERSION - $REPO_URL"; echo "$(T "Made by ACLClouds" "Fait par ACLClouds" "Von ACLClouds" "Hecho por ACLClouds" "Fatto da ACLClouds" "Feito pela ACLClouds" "Сделано ACLClouds") - $ABOUT_URL"; exit 0 ;;
    plan) LOG_FILE=/dev/null; detect_hw; show_plan; exit 0 ;;
  esac
  need_root
  touch "$LOG_FILE" && chmod 600 "$LOG_FILE"
  case $ACTION in
    status) do_status ;;
    models) require_installed; docker exec ai-ollama-1 ollama list ;;
    pull) require_installed; pull_model "$MODEL" ;;
    rm) require_installed; docker exec ai-ollama-1 ollama rm "$MODEL" ;;
    update) do_update ;;
    logs) require_installed; dc logs -f --tail 200 ;;
    uninstall) do_uninstall ;;
    install)
      detect_os
      printf '%sai-vps-installer %s%s  %s\n' "$B" "$SCRIPT_VERSION" "$N" "$REPO_URL"
      detect_hw
      [[ -n $MODEL ]] || MODEL=$(pick_model)
      show_plan
      check_resources
      confirm "$(T "Install $MODEL with Ollama and Open WebUI?" "Installer $MODEL avec Ollama et Open WebUI ?" "$MODEL mit Ollama und Open WebUI installieren?" "¿Instalar $MODEL con Ollama y Open WebUI?" "Installare $MODEL con Ollama e Open WebUI?" "Instalar $MODEL com o Ollama e o Open WebUI?" "Установить $MODEL с Ollama и Open WebUI?")" || exit 0
      command -v curl >/dev/null || pkg_install curl ca-certificates
      command -v ss >/dev/null || pkg_install iproute2 2>/dev/null || pkg_install iproute
      if [[ $GPU_KIND == nvidia ]]; then command -v gpg >/dev/null || pkg_install gnupg; fi
      make_swap
      install_docker
      setup_nvidia_toolkit
      choose_settings
      write_env
      write_compose
      setup_edge
      start_stack
      pull_models
      wait_webui
      finish_admin
      tune_speed
      check_https
      install_cli
      report
      ;;
  esac
}

main "$@"
