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
    case "${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}" in fr*) UI_LANG=fr ;; *) UI_LANG=en ;; esac
  fi
}
T() { if [[ $UI_LANG == fr ]]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

if [[ -t 1 ]]; then B=$'\e[1m'; D=$'\e[2m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'; else B='' D='' G='' Y='' R='' N=''; fi
log()  { printf '%s\n' "$*" >>"$LOG_FILE" 2>/dev/null || true; }
say()  { printf '%s\n' "$*"; log "$*"; }
step() { printf '\n%s==> %s%s\n' "$B" "$*" "$N"; log "==> $*"; }
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; log "ok: $*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*" >&2; log "warn: $*"; }
die()  { printf '%sError:%s %s\n' "$R" "$N" "$*" >&2; log "error: $*"; exit 1; }
trap 'die "$(T "line $LINENO failed: $BASH_COMMAND (details in $LOG_FILE)" "la ligne $LINENO a échoué : $BASH_COMMAND (détails dans $LOG_FILE)")"' ERR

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
  [[ -z $a || $a =~ ^[YyOo] ]]
}

usage() {
  cat <<EOF
${B}ai-vps-installer${N} $SCRIPT_VERSION - $(T "your own private AI chat (Ollama + Open WebUI) with HTTPS in one command" "votre propre IA privée (Ollama + Open WebUI) en HTTPS en une commande")

$(T "Usage" "Utilisation"): sudo bash install.sh [options]
       ai-ctl <status|models|pull MODEL|rm MODEL|update|logs|uninstall>

$(T "Install options" "Options d'installation"):
  --domain NAME        $(T "domain pointing to this server (default: <ip>.sslip.io)" "domaine qui pointe vers ce serveur (défaut : <ip>.sslip.io)")
  --email ADDRESS      $(T "admin login e-mail, also used for Let's Encrypt notices" "e-mail de connexion admin, aussi pour les avis Let's Encrypt")
  --model TAG          $(T "Ollama model to install (default: the best that fits, see --plan)" "modèle Ollama à installer (défaut : le meilleur qui tient, voir --plan)")
  --add-model TAG      $(T "also download this model (repeatable)" "télécharge aussi ce modèle (répétable)")
  --speed N            $(T "target speed in tokens/s (default 15, 0 = biggest model that fits)" "vitesse visée en tokens/s (défaut 15, 0 = le plus gros modèle qui tient)")
  --ctx N              $(T "context window in tokens (default: from free memory)" "fenêtre de contexte en tokens (défaut : selon la mémoire libre)")
  --cpu                $(T "ignore the GPU" "ignore le GPU")
  --no-proxy           $(T "no Caddy: Open WebUI on 127.0.0.1:3000 behind your own proxy" "sans Caddy : Open WebUI sur 127.0.0.1:3000 derrière votre proxy")
  --swap SIZE          $(T "create a swap file, e.g. 4G" "crée un fichier swap, ex. 4G")
  -y, --yes            $(T "no questions, use defaults" "aucune question, valeurs par défaut")
  --lang en|fr         $(T "language of messages" "langue des messages")

$(T "Other actions" "Autres actions"):
  --plan               $(T "show the detected hardware and the model it would pick, change nothing" "affiche le matériel détecté et le modèle choisi, sans rien changer")
  --status | --models | --pull TAG | --rm TAG | --update | --logs | --uninstall [--purge]
  -h, --help | --version | --about

$(T "Examples" "Exemples"):
  curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
  sudo bash install.sh --domain ai.example.com --email you@example.com
  sudo bash install.sh --plan
  sudo ai-ctl pull gemma4:12b

$(T "Need a server for it? AI VPS from ACLClouds" "Besoin d'un serveur ? VPS IA chez ACLClouds"): $ABOUT_URL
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
      --lang) UI_LANG=${2:?}; shift ;;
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
      *) detect_lang; die "$(T "unknown option: $1 (see --help)" "option inconnue : $1 (voir --help)")" ;;
    esac
    shift
  done
  [[ -z $CTX || $CTX =~ ^[0-9]+$ ]] || die "--ctx: number expected"
  [[ $SPEED =~ ^[0-9]+$ ]] || die "--speed: number expected"
  [[ -z $MODEL || $MODEL =~ ^[A-Za-z0-9._/-]+(:[A-Za-z0-9._-]+)?$ ]] || die "invalid model name: $MODEL"
}

# ------------------------------------------------------------ system
need_root() { [[ $EUID -eq 0 ]] || die "$(T "run as root: sudo bash install.sh" "lancez en root : sudo bash install.sh")"; }

OS_ID="" PKG=""
detect_os() {
  [[ -r /etc/os-release ]] || die "unsupported system (no /etc/os-release)"
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_ID=$ID
  case $OS_ID in
    debian|ubuntu) PKG=apt ;;
    rocky|almalinux|rhel|centos|fedora) PKG=dnf ;;
    *) case " ${ID_LIKE:-} " in *" debian "*) PKG=apt ;; *" rhel "*|*" fedora "*) PKG=dnf ;; *) die "$(T "unsupported distribution: $OS_ID" "distribution non prise en charge : $OS_ID")" ;; esac ;;
  esac
}

wait_pkg_lock() {
  local waited=0
  while pgrep -x 'apt|apt-get|dpkg|dnf|yum' >/dev/null 2>&1 || pgrep -f '/usr/bin/unattended-upgrade( |$)' >/dev/null 2>&1; do
    (( waited == 0 )) && say "  $(T "waiting for the system package manager to finish (automatic updates)..." "attente de la fin du gestionnaire de paquets (mises à jour automatiques)...")"
    (( waited >= 600 )) && die "$(T "the package manager has been busy for 10 minutes" "le gestionnaire de paquets est occupé depuis 10 minutes")"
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
  if on_gpu; then T "fast (GPU)" "rapide (GPU)"; return; fi
  T "about $t tokens/s expected (measured after the download)" "environ $t tokens/s attendus (mesuré après le téléchargement)"
}

show_plan() {
  step "$(T "Detected hardware" "Matériel détecté")"
  ok "CPU : $CPU_NAME, $CORES $(T "cores" "cœurs")$( ((AVX2)) || T ", no AVX2 (slower)" ", sans AVX2 (plus lent)")"
  ok "RAM : $RAM_MB MB, swap $(swap_mb) MB, $(T "disk" "disque") $(disk_free_gb /) GB $(T "free" "libre")"
  case $GPU_KIND in
    nvidia|amd) ok "GPU : $GPU_NAME, $VRAM_MB MB VRAM" ;;
    nvidia-nodriver) warn "$(T "NVIDIA GPU found but no driver ($GPU_NAME): install the NVIDIA driver, reboot, run again. Using the CPU for now." "GPU NVIDIA trouvé mais sans pilote ($GPU_NAME) : installez le pilote NVIDIA, redémarrez, relancez. Le CPU est utilisé pour l'instant.")" ;;
    *) ok "GPU : $(T "none, the model runs on the CPU" "aucun, le modèle tourne sur le CPU")" ;;
  esac
  local m=${MODEL:-$(pick_model)}
  step "$(T "Model" "Modèle")"
  ok "$m  ($(model_label "$m"), $(T "catalogue" "catalogue") $CATALOG_DATE)$( ((MODEL_FROM_USER)) && T " (chosen with --model)" " (choisi avec --model)")"
  local size; size=$(model_size_mb "$m")
  (( size > 0 )) && ok "$(T "download" "téléchargement") ~$(( (size + 500) / 1000 )) GB, $(T "context" "contexte") $(pick_ctx "$m") tokens, $(speed_hint "$m")"
  (( MODEL_FROM_USER || SPEED == 0 )) || ok "$(T "target" "objectif") : $SPEED tokens/s ($(T "change with --speed N" "modifiable avec --speed N"))"
  (( size > 0 && $(need_mb "$size") > $(budget_mb) )) && warn "$(T "this model needs more memory than is free: it will be slow or fail to load" "ce modèle demande plus de mémoire que disponible : il sera lent ou ne chargera pas")"
  (( RAM_MB < 3500 )) && warn "$(T "with less than 4 GB of RAM only very small models fit; answers stay basic" "avec moins de 4 Go de RAM seuls de très petits modèles tiennent ; les réponses restent simples")"
  return 0
}

# ------------------------------------------------------------ install steps
check_resources() {
  # Open WebUI's Python libraries (NumPy) need x86-64-v2 (SSE4.2, POPCNT). Some
  # VPS expose a generic "kvm64" CPU without it.
  if [[ $(uname -m) == x86_64 ]] && ! { grep -qw sse4_2 /proc/cpuinfo && grep -qw popcnt /proc/cpuinfo; }; then
    die "$(T "this CPU does not expose x86-64-v2 (SSE4.2/POPCNT), which Open WebUI needs. The VPS uses a generic virtual CPU: ask your provider for the 'host' CPU type." "ce processeur n'expose pas x86-64-v2 (SSE4.2/POPCNT), nécessaire à Open WebUI. Le VPS utilise un CPU virtuel générique : demandez à votre hébergeur le type de CPU « host ».")"
  fi
  (( RAM_MB >= 1800 )) || die "$(T "at least 2 GB of RAM is needed (Open WebUI alone uses about 1 GB)" "il faut au moins 2 Go de RAM (Open WebUI seul utilise environ 1 Go)")"
  local size need_disk
  size=$(model_size_mb "$MODEL"); need_disk=$(( size / 1000 + 8 ))
  # Re-run: the images (and maybe the model) are already on disk.
  [[ -f $AI_DIR/compose.yml ]] && need_disk=$(( size / 1000 + 1 ))
  (( $(disk_free_gb /) >= need_disk )) || die "$(T "not enough disk: about $need_disk GB needed for the images and the model" "disque insuffisant : il faut environ $need_disk Go pour les images et le modèle")"
  if [[ -z $SWAP_SIZE ]] && (( $(swap_mb) == 0 && RAM_MB < 8000 )); then
    if confirm "$(T "No swap on this server. Create a 4 GB swap file (avoids crashes when memory is tight)?" "Pas de swap sur ce serveur. Créer un fichier swap de 4 Go (évite les plantages quand la mémoire est juste) ?")"; then SWAP_SIZE=4G; fi
  fi
}

make_swap() {
  [[ -n $SWAP_SIZE ]] || return 0
  (( $(swap_mb) > 0 )) && { ok "$(T "swap already present, left as is" "swap déjà présent, inchangé")"; return 0; }
  [[ $SWAP_SIZE =~ ^([0-9]+)([GM])$ ]] || die "--swap: $(T "size like 4G or 512M" "taille du type 4G ou 512M")"
  local f=/swapfile-ai mb=${BASH_REMATCH[1]}
  [[ ${BASH_REMATCH[2]} == G ]] && mb=$(( mb * 1024 ))
  step "$(T "Creating a $SWAP_SIZE swap file" "Création d'un fichier swap de $SWAP_SIZE")"
  fallocate -l "${mb}M" "$f" 2>/dev/null || dd if=/dev/zero of="$f" bs=1M count="$mb" status=none
  chmod 600 "$f"; mkswap "$f" >>"$LOG_FILE"; swapon "$f"
  grep -q "^$f " /etc/fstab || echo "$f none swap sw 0 0" >>/etc/fstab
  sysctl -q vm.swappiness=10; echo 'vm.swappiness=10' >/etc/sysctl.d/90-ai-vps-installer.conf
  ok "$(T "swap active" "swap actif") ($SWAP_SIZE)"
}

install_docker() {
  step "Docker"
  if command -v docker >/dev/null && docker compose version >/dev/null 2>&1; then
    ok "$(T "already installed" "déjà installé") ($(docker --version | awk '{print $3}' | tr -d ,))"
  else
    command -v curl >/dev/null || pkg_install curl
    say "  $(T "installing Docker Engine from docker.com (get.docker.com)..." "installation de Docker Engine depuis docker.com (get.docker.com)...")"
    curl -fsSL https://get.docker.com -o /tmp/get-docker.sh
    wait_pkg_lock
    sh /tmp/get-docker.sh >>"$LOG_FILE" 2>&1
    rm -f /tmp/get-docker.sh
    ok "Docker $(docker --version | awk '{print $3}' | tr -d ,)"
  fi
  systemctl enable --now docker >>"$LOG_FILE" 2>&1 || true
  docker info >/dev/null 2>&1 || die "$(T "Docker is installed but not running" "Docker est installé mais ne tourne pas")"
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
    ok "$(T "the GPU is available to containers" "le GPU est disponible pour les conteneurs")"
  else
    warn "$(T "could not install the NVIDIA Container Toolkit, falling back to the CPU (see $LOG_FILE)" "impossible d'installer le NVIDIA Container Toolkit, retour au CPU (voir $LOG_FILE)")"
    GPU_KIND=none
  fi
}

choose_settings() {
  step "$(T "Settings" "Réglages")"
  local ip; ip=$(public_ip)
  if [[ -f $AI_DIR/.env ]]; then
    DOMAIN=${DOMAIN:-$(sed -n 's/^AI_DOMAIN=//p' "$AI_DIR/.env")}
  fi
  if [[ -z $DOMAIN && $NO_PROXY -eq 0 ]]; then
    local def=""; [[ -n $ip ]] && def="ai.${ip//./-}.sslip.io"
    ask "$(T "Domain for your AI (Enter = $def, a free name that points to this IP):" "Domaine pour votre IA (Entrée = $def, un nom gratuit qui pointe vers cette IP) :")" "$def"
    DOMAIN=$REPLY
  fi
  [[ $NO_PROXY -eq 1 && -z $DOMAIN ]] && DOMAIN=localhost
  [[ $DOMAIN =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || die "$(T "invalid domain: $DOMAIN" "domaine invalide : $DOMAIN")"
  DOMAIN=${DOMAIN,,}
  if (( ! NO_PROXY )) && [[ $DOMAIN != *.sslip.io && $DOMAIN != *.nip.io && -n $ip ]]; then
    local resolved; resolved=$(getent ahostsv4 "$DOMAIN" 2>/dev/null | awk '{print $1; exit}') || true
    if [[ -z $resolved ]]; then warn "$(T "$DOMAIN does not resolve yet: create an A record to $ip" "$DOMAIN ne résout pas encore : créez un enregistrement A vers $ip")"
    elif [[ $resolved != "$ip" ]]; then warn "$(T "$DOMAIN points to $resolved, this server is $ip" "$DOMAIN pointe vers $resolved, ce serveur est $ip")"
    else ok "$DOMAIN → $ip"; fi
  fi
  if [[ -z $ADMIN_EMAIL ]]; then
    ADMIN_EMAIL=${EMAIL:-}
    if [[ -z $ADMIN_EMAIL && -f $AI_DIR/.env ]]; then ADMIN_EMAIL=$(sed -n 's/^WEBUI_ADMIN_EMAIL=//p' "$AI_DIR/.env"); fi
    if [[ -z $ADMIN_EMAIL ]]; then
      ask "$(T "Admin login e-mail (Enter = admin@$DOMAIN):" "E-mail de connexion admin (Entrée = admin@$DOMAIN) :")" "admin@$DOMAIN"
      ADMIN_EMAIL=$REPLY
    fi
  fi
  [[ $ADMIN_EMAIL =~ ^[^@[:space:]]+@[^@[:space:]]+$ ]] || die "$(T "invalid e-mail: $ADMIN_EMAIL" "e-mail invalide : $ADMIN_EMAIL")"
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
  step "$(T "HTTPS reverse proxy (Caddy)" "Proxy inverse HTTPS (Caddy)")"
  docker network inspect "$EDGE_NET" >/dev/null 2>&1 || docker network create "$EDGE_NET" >>"$LOG_FILE"
  if [[ -z $(docker ps -q -f name='^edge-caddy$') ]]; then
    local p who
    for p in 80 443; do
      who=$(port_owner "$p")
      [[ -z $who ]] || die "$(T "port $p is already used by '$who'. Stop it, or re-run with --no-proxy and point your proxy to 127.0.0.1:3000" "le port $p est déjà utilisé par « $who ». Arrêtez-le, ou relancez avec --no-proxy et pointez votre proxy vers 127.0.0.1:3000")"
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
    if awk -v d="$DOMAIN" '$1 == d || $1 == d"," {found = 1} END {exit !found}' "$other"; then die "$(T "$DOMAIN is already used by $other: choose another --domain" "$DOMAIN est déjà utilisé par $other : choisissez un autre --domain")"; fi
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
    die "$(T "the Caddy configuration is invalid, your site file was removed (see $LOG_FILE)" "la configuration Caddy est invalide, votre fichier de site a été retiré (voir $LOG_FILE)")"
  fi
  if [[ $(docker inspect -f '{{.State.Running}} {{.State.Restarting}}' edge-caddy 2>/dev/null) == "true false" ]]; then
    docker exec edge-caddy caddy reload --config /etc/caddy/Caddyfile >>"$LOG_FILE" 2>&1 || docker restart edge-caddy >>"$LOG_FILE"
  else
    docker restart edge-caddy >>"$LOG_FILE"
  fi
  ok "$(T "Caddy answers on ports 80 and 443" "Caddy répond sur les ports 80 et 443")"
  if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
    { ufw allow 80/tcp; ufw allow 443/tcp; ufw allow 443/udp; } >>"$LOG_FILE"; ok "UFW : 80, 443"
  elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd -q --permanent --add-service=http --add-service=https; firewall-cmd -q --reload; ok "firewalld : http, https"
  fi
}

dc() { (cd "$AI_DIR" && docker compose "$@"); }

start_stack() {
  step "$(T "Starting Ollama and Open WebUI" "Démarrage d'Ollama et d'Open WebUI")"
  say "  $(T "pulling images (first time: 2 to 6 minutes)..." "téléchargement des images (la première fois : 2 à 6 minutes)...")"
  dc pull -q >>"$LOG_FILE" 2>&1
  dc up -d --remove-orphans >>"$LOG_FILE" 2>&1
  local _
  for _ in $(seq 1 60); do curl -fsS --max-time 3 http://127.0.0.1:11434/api/version >/dev/null 2>&1 && break; sleep 2; done
  curl -fsS --max-time 3 http://127.0.0.1:11434/api/version >/dev/null 2>&1 || die "$(T "Ollama did not start: docker logs ai-ollama-1" "Ollama n'a pas démarré : docker logs ai-ollama-1")"
  ok "Ollama $(curl -fsS http://127.0.0.1:11434/api/version | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
}

pull_model() { # pull_model TAG
  say "  $(T "downloading" "téléchargement de") $1 ..."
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
  step "$(T "Downloading the model" "Téléchargement du modèle")"
  pull_model "$MODEL"
  local m
  for m in "${EXTRA_MODELS[@]}"; do pull_model "$m"; done
}

# Measure the real speed once Open WebUI has started (its first start keeps the
# CPU busy), and step down to a lighter model when it misses the target.
tune_speed() {
  step "$(T "Speed test" "Test de vitesse")"
  local tps next tries=0 first=$MODEL
  wait_webui >/dev/null; sleep 15
  measure_tps "$MODEL" >/dev/null   # warm-up: loads the model
  tps=$(measure_tps "$MODEL")
  (( tps > 0 )) || { warn "$(T "no test answer (the model may need more memory): docker logs ai-ollama-1" "pas de réponse de test (le modèle manque peut-être de mémoire) : docker logs ai-ollama-1")"; return 0; }
  ok "$(T "the model answers" "le modèle répond") : $MODEL, $tps tokens/s"
  # Too slow for the target: step down (not when chosen with --model).
  while (( !MODEL_FROM_USER && SPEED > 0 && tps * 10 < SPEED * 8 && tries < 3 )); do
    next=$(next_faster "$MODEL") || break
    warn "$(T "$tps tokens/s is under the $SPEED target: trying $next" "$tps tokens/s, sous l'objectif de $SPEED : essai de $next")"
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
  say "  $(T "waiting for Open WebUI (first start takes a minute)..." "attente d'Open WebUI (le premier démarrage prend une minute)...")"
  for _ in $(seq 1 120); do
    curl -fsS --max-time 3 http://127.0.0.1:3000/health >/dev/null 2>&1 && { ok "Open WebUI"; return 0; }
    sleep 3
  done
  dc logs --tail 30 open-webui || true
  die "$(T "Open WebUI did not start in 6 minutes (logs above)" "Open WebUI n'a pas démarré en 6 minutes (journaux ci-dessus)")"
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
    ok "$(T "admin account created" "compte admin créé") ($ADMIN_EMAIL)"
  else
    warn "$(T "could not confirm the admin login (HTTP $code); the password is in $CRED_FILE" "connexion admin non confirmée (HTTP $code) ; le mot de passe est dans $CRED_FILE")"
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
  warn "$(T "HTTPS is not answering yet. Check that $DOMAIN points here and ports 80/443 are open at your provider: docker logs edge-caddy" "le HTTPS ne répond pas encore. Vérifiez que $DOMAIN pointe ici et que les ports 80/443 sont ouverts chez votre hébergeur : docker logs edge-caddy")"
}

install_cli() {
  local self=${BASH_SOURCE[0]:-}
  if [[ -n $self && -f $self ]]; then install -m 755 "$self" "$CLI_BIN"
  else curl -fsSL "https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh" -o "$CLI_BIN" && chmod 755 "$CLI_BIN"; fi
}

report() {
  local url="https://$DOMAIN"; (( NO_PROXY )) && url="http://127.0.0.1:3000"
  cat <<EOF

${B}$(T "Your AI is ready" "Votre IA est prête")${N}

  ${B}$url${N}
  $(T "Log in with" "Connectez-vous avec") $ADMIN_EMAIL, $(T "password in" "mot de passe dans") $CRED_FILE
  ${D}(cat $CRED_FILE, $(T "then change it in Settings > Account" "puis changez-le dans Réglages > Compte"))${N}

  $(T "Model" "Modèle")        $MODEL, ${MEASURED_TPS:-?} tokens/s, $(T "context" "contexte") $(sed -n 's/^OLLAMA_CONTEXT_LENGTH=//p' "$AI_DIR/.env") tokens
  $(T "Local API" "API locale")    http://127.0.0.1:11434 (Ollama), $(T "OpenAI-compatible API with keys" "API compatible OpenAI avec clés") : $url/api
  $(T "Files" "Fichiers")      $AI_DIR
  $(T "Log" "Journal")        $LOG_FILE

  ai-ctl status | models | pull MODEL | rm MODEL | update | logs | uninstall

  ${D}$(T "Automate with your AI" "Automatisez avec votre IA") : https://github.com/ACL-Cloud/n8n-installer${N}
EOF
}

# ------------------------------------------------------------ other actions
require_installed() { [[ -f $AI_DIR/compose.yml ]] || die "$(T "not installed here ($AI_DIR missing)" "pas installé ici ($AI_DIR absent)")"; }

do_status() {
  require_installed
  printf '%sai-vps-installer%s  %s\n\n' "$B" "$N" "$(sed -n 's/^WEBUI_URL=//p' "$AI_DIR/.env")"
  dc ps --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}'
  echo
  docker exec ai-ollama-1 ollama ps 2>/dev/null || true
  ok "RAM $(free -m | awk '/Mem:/ {print $3"/"$2" MB"}'), $(T "disk free" "disque libre") $(disk_free_gb /) GB"
}

do_update() {
  require_installed
  detect_hw
  local o w
  o=$(latest_release ollama/ollama); w=$(latest_release open-webui/open-webui)
  [[ -n $o ]] && sed -i "s#^OLLAMA_IMAGE=docker.io/ollama/ollama:[^-]*#OLLAMA_IMAGE=docker.io/ollama/ollama:$o#" "$AI_DIR/.env"
  [[ -n $w ]] && sed -i "s#^WEBUI_IMAGE=.*#WEBUI_IMAGE=ghcr.io/open-webui/open-webui:v$w#" "$AI_DIR/.env"
  step "$(T "Updating to Ollama $o, Open WebUI $w" "Mise à jour vers Ollama $o, Open WebUI $w")"
  dc pull -q >>"$LOG_FILE" 2>&1
  dc up -d --remove-orphans >>"$LOG_FILE" 2>&1
  [[ -f $EDGE_DIR/compose.yml ]] && (cd "$EDGE_DIR" && docker compose pull -q >>"$LOG_FILE" 2>&1 && docker compose up -d >>"$LOG_FILE" 2>&1)
  docker image prune -f >>"$LOG_FILE" 2>&1 || true
  wait_webui
  ok "$(T "up to date (chats and models are kept)" "à jour (conversations et modèles gardés)")"
}

# n8n-installer attaches n8n to our network: detach it first, or n8n could
# not start again once the network is gone.
detach_n8n() {
  local f=/opt/n8n/compose.yml
  [[ -f $f ]] && grep -q 'ai_internal' "$f" || return 0
  cp "$f" "$f.bak"
  sed -i -e 's/, ai_internal\]/]/' -e '/^  ai_internal:$/,/^    external: true$/d' "$f"
  (cd /opt/n8n && docker compose up -d >>"$LOG_FILE" 2>&1) || warn "$(T "check n8n: cd /opt/n8n && docker compose up -d" "vérifiez n8n : cd /opt/n8n && docker compose up -d")"
  ok "$(T "n8n detached from the AI network" "n8n détaché du réseau de l'IA")"
}

do_uninstall() {
  require_installed
  if (( PURGE )); then
    confirm "$(T "Delete Ollama, Open WebUI AND all data (models, chats, users)?" "Supprimer Ollama, Open WebUI ET toutes les données (modèles, conversations, utilisateurs) ?")" || exit 0
    detach_n8n
    dc down -v >>"$LOG_FILE" 2>&1
  else
    confirm "$(T "Stop and remove the containers? Models and chats are kept (add --purge to delete them)." "Arrêter et supprimer les conteneurs ? Modèles et conversations sont gardés (ajoutez --purge pour les supprimer).")" || exit 0
    detach_n8n
    dc down >>"$LOG_FILE" 2>&1
  fi
  rm -f "$EDGE_DIR/sites/ai.caddy"
  docker exec edge-caddy caddy reload --config /etc/caddy/Caddyfile >>"$LOG_FILE" 2>&1 || true
  if [[ -d $EDGE_DIR/sites && -z $(ls -A "$EDGE_DIR/sites") ]]; then (cd "$EDGE_DIR" && docker compose down >>"$LOG_FILE" 2>&1) || true; fi
  if (( PURGE )); then rm -rf "$AI_DIR"; rm -f "$CRED_FILE"; fi
  ok "$(T "removed" "supprimé")"
}

main() {
  parse_args "$@"
  detect_lang
  case $ACTION in
    help) usage; exit 0 ;;
    about) echo "ai-vps-installer $SCRIPT_VERSION - $REPO_URL"; echo "$(T "Made by ACLClouds" "Fait par ACLClouds") - $ABOUT_URL"; exit 0 ;;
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
      confirm "$(T "Install $MODEL with Ollama and Open WebUI?" "Installer $MODEL avec Ollama et Open WebUI ?")" || exit 0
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
