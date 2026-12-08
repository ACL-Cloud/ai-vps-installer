# ai-vps-installer

Votre propre IA privée façon ChatGPT sur un VPS, en une commande. Le script regarde le serveur (CPU, RAM, GPU), choisit le meilleur modèle ouvert qui tient, installe [Ollama](https://ollama.com) et [Open WebUI](https://openwebui.com), télécharge et règle le modèle, le met derrière un HTTPS automatique et crée votre compte admin.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
```

Vos conversations restent sur votre serveur : pas de clé d'API, pas de coût par message, aucune donnée envoyée à un tiers.

[English version](README.md)

## Voir d'abord ce qu'il installerait

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash -s -- --plan --lang fr
```

```
==> Matériel détecté
  ✓ CPU : Intel(R) Xeon(R) CPU E5-2690 0 @ 2.90GHz, 4 cœurs, sans AVX2 (plus lent)
  ✓ RAM : 7947 MB, swap 4095 MB, disque 31 GB libre
  ✓ GPU : aucun, le modèle tourne sur le CPU

==> Modèle
  ✓ qwen3.5:4b  (Qwen 3.5 4B, catalogue 2026-12-08)
  ✓ téléchargement ~3 GB, contexte 8192 tokens, correct sur CPU, quelques mots par seconde
```

## Comment le modèle est choisi

L'installeur calcule la mémoire disponible pour le modèle (la RAM moins environ 1,8 Go pour le système et Open WebUI, ou 92 % de la VRAM sur GPU) et prend le premier modèle de la liste qui tient avec son cache de contexte :

| RAM du serveur (sans GPU) | Modèle | Téléchargement |
|---|---|---|
| 2 à 5 Go | `qwen3.5:0.8b` | 1,2 Go |
| 6 Go | `qwen3.5:2b` | 2,7 Go |
| 8 Go | `qwen3.5:4b` | 3,3 Go |
| 12 à 16 Go | `qwen3.5:9b` | 6,6 Go |
| 20 Go | `gpt-oss:20b` (MoE) | 14 Go |
| 24 Go | `qwen3:30b-a3b` (MoE) | 19 Go |
| 32 Go et plus | `qwen3.6:35b-a3b` (MoE) | 23 Go |

Sur CPU, les modèles à mélange d'experts (MoE) sont privilégiés : ils ne lisent que 3 à 4 milliards de paramètres par mot, donc un MoE de 30B répond à peu près aussi vite qu'un modèle dense de 4B, en étant bien plus capable. Les modèles denses de plus de 10B sont écartés sur CPU, trop lents. Avec 2 cœurs ou moins, l'installeur reste à 4B.

Avec un GPU NVIDIA (pilote installé) ou AMD (ROCm), la liste monte jusqu'à `qwen3.6:27b`, `gpt-oss:120b` et `qwen3.5:122b-a10b` selon la VRAM, et le NVIDIA Container Toolkit est installé pour vous.

Vous pouvez toujours choisir : `--model gemma4:12b`, en ajouter avec `--add-model deepseek-r1:7b`, ou plus tard `ai-ctl pull <modèle>`. Tout tag de [ollama.com/library](https://ollama.com/library) fonctionne.

## Ce qu'il met en place

- **Ollama** (fixé sur la dernière version) avec flash attention, un cache KV q8_0 (moitié moins de mémoire qu'en f16), un seul modèle en mémoire et une fenêtre de contexte calculée selon la mémoire libre (4k à 32k). Son API n'écoute que sur `127.0.0.1:11434`.
- **Open WebUI** (version fixée) relié à Ollama, votre modèle par défaut, inscriptions fermées, télémétrie coupée. Le compte admin est créé au premier démarrage ; son mot de passe est écrit dans `/root/ai-vps-credentials.txt` (droits 600) et retiré de la configuration dès que la connexion fonctionne.
- **Caddy** dans `/opt/edge-proxy` pour le HTTPS Let's Encrypt, sur votre domaine ou sur un nom gratuit `ai.<ip>.sslip.io`. Partagé avec [n8n-installer](https://github.com/ACL-Cloud/n8n-installer).
- Un **fichier swap** (4 Go) sur les serveurs de moins de 8 Go de RAM sans swap, après confirmation.
- Une **réponse de test** du modèle avant la fin, pour savoir qu'il tourne vraiment.

## Au quotidien

```bash
sudo ai-ctl status            # conteneurs, modèle chargé, RAM, disque
sudo ai-ctl models            # modèles téléchargés
sudo ai-ctl pull gemma4:12b   # ajoute un modèle, il apparaît dans Open WebUI
sudo ai-ctl rm qwen3.5:2b
sudo ai-ctl update            # dernières versions d'Ollama et d'Open WebUI, conversations et modèles gardés
sudo ai-ctl logs
sudo ai-ctl uninstall         # garde modèles et conversations ; --purge les supprime
```

Pour inviter des personnes : Panneau d'administration > Utilisateurs, ou rouvrez les inscriptions dans Panneau d'administration > Réglages (les nouveaux comptes attendent votre validation).

## L'utiliser depuis du code

Open WebUI fournit une API compatible OpenAI protégée par clés : Réglages > Compte > Clés d'API, puis :

```bash
curl https://votre-domaine/api/chat/completions \
  -H "Authorization: Bearer sk-..." -H "Content-Type: application/json" \
  -d '{"model":"gpt-oss:20b","messages":[{"role":"user","content":"Bonjour"}]}'
```

Sur le serveur lui-même, l'API Ollama brute est sur `http://127.0.0.1:11434`.

## Options

| Option | Défaut | |
|---|---|---|
| `--domain NOM` | `ai.<ip>.sslip.io` | Domaine qui pointe vers le serveur |
| `--email ADRESSE` | `admin@<domaine>` | Identifiant admin, aussi pour les avis Let's Encrypt |
| `--model TAG` | le meilleur qui tient | Modèle principal |
| `--add-model TAG` | | Modèle en plus, répétable |
| `--ctx N` | selon la mémoire libre | Fenêtre de contexte en tokens |
| `--cpu` | GPU si présent | Ignore le GPU |
| `--no-proxy` | Caddy | Open WebUI reste sur `127.0.0.1:3000` derrière votre proxy |
| `--swap TAILLE` | proposé sous 8 Go | Taille du swap |
| `--plan` | | Affiche le matériel et le choix, sans rien changer |
| `-y`, `--yes` | | Aucune question |
| `--lang en\|fr` | selon `$LANG` | Langue des messages |

## Prérequis

- Debian 11/12/13, Ubuntu 20.04 à 26.04, Rocky Linux ou AlmaLinux 8 à 10, x86_64 ou arm64
- 2 Go de RAM minimum, 4 Go ou plus pour des réponses utiles ; un CPU avec AVX2 est bien plus rapide
- Sur x86, un CPU qui expose x86-64-v2 (SSE4.2, POPCNT), nécessaire à Open WebUI. Certains VPS affichent un CPU générique `kvm64` sans ces instructions : l'installeur s'arrête avec un message clair, demandez à votre hébergeur le type de CPU `host`
- Disque libre : environ 8 Go plus la taille du modèle
- Ports 80 et 443 joignables depuis internet pour le certificat

## FAQ

**Quelle vitesse sans GPU ?** Mesuré sur la VM de test ci-dessus (4 cœurs d'un Xeon E5-2690, sans AVX2, un cas lent) : `qwen3.5:4b` écrit 6 tokens par seconde, `qwen3.5:0.8b` 8. Les CPU récents avec AVX2 ou AVX-512 et plus de cœurs vont nettement plus vite, et les modèles MoE (`gpt-oss:20b`, `qwen3:30b-a3b`) ne lisent que 3 à 4 milliards de paramètres par mot, donc tournent à peu près à la vitesse d'un modèle dense de 4B. Suffisant pour discuter, résumer ou poser des questions de code ; c'est un GPU qui rend les longues réponses instantanées.

**Mon GPU n'est pas détecté.** Installez le pilote NVIDIA (`nvidia-smi` doit marcher) ou ROCm, redémarrez et relancez l'installeur : il garde vos réglages et passe sur le GPU.

**Puis-je faire tourner un modèle plus gros que ma mémoire ?** Pas bien sur un serveur : le swap le rend très lent. Voyez [llm-vram-offload](https://github.com/ACL-Cloud/llm-vram-offload) pour savoir ce qui tient, et [local-ai-setup](https://github.com/ACL-Cloud/local-ai-setup) pour un PC de bureau.

**Des automatisations ?** [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) ajoute n8n sur le même serveur ; installez-le après celui-ci (ou relancez-le) et l'identifiant Ollama de n8n fonctionne avec `http://ollama:11434`.

## Tests

```bash
bash -n install.sh && shellcheck install.sh
```

Chaque version est installée sur une VM Debian 13 neuve à côté de [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) : `--plan`, installation complète, réponse de test, conversation par l'API d'Open WebUI, n8n qui joint Ollama, relances, `ai-ctl status` et `uninstall`.

## Contribuer

La liste des modèles est en haut de `install.sh` (`CPU_MODELS`, `GPU_MODELS`) : de nouveaux modèles ouverts sortent chaque mois, les pull requests qui la mettent à jour avec des vitesses mesurées sont les plus utiles. Gardez `shellcheck` propre et les messages en anglais et en français (`T "..." "..."`). Les idées vont dans les [Discussions](https://github.com/ACL-Cloud/ai-vps-installer/discussions).

## Hébergement

Besoin d'un serveur ? Cet installeur est testé sur les [VPS IA ACLClouds](https://aclclouds.com/fr/vps/llm?utm_source=github&utm_campaign=ai-vps-installer) ; l'offre 8 Go fait tourner `qwen3.5:4b`, l'offre 16 Go `qwen3.5:9b`, et n8n tient à côté de l'un ou l'autre.

## Licence

MIT, (c) ACLClouds. Ollama est sous licence MIT, Open WebUI a [sa propre licence](https://github.com/open-webui/open-webui/blob/main/LICENSE), et chaque modèle a ses conditions (affichées sur sa page Ollama).
