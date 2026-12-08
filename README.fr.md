# ai-vps-installer

Votre propre IA privée façon ChatGPT sur un VPS, en une commande. Le script regarde le serveur (CPU, RAM, GPU), choisit le meilleur modèle ouvert qui tient et répond assez vite, installe [Ollama](https://ollama.com) et [Open WebUI](https://openwebui.com), télécharge et règle le modèle, le met derrière un HTTPS automatique et crée votre compte admin.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/ai-vps-installer/main/install.sh | sudo bash
```

Vos conversations restent sur votre serveur : pas de clé d'API, pas de coût par message, aucune donnée envoyée à un tiers.

[English](README.md) · [Français](README.fr.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Русский](README.ru.md)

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
  ✓ gemma3:1b  (Gemma 3 1B, catalogue 2026-12-08)
  ✓ téléchargement ~1 GB, contexte 32768 tokens, environ 18 tokens/s attendus (mesuré après le téléchargement)
  ✓ objectif : 15 tokens/s (modifiable avec --speed N)
```

## Comment le modèle est choisi

La vitesse d'abord. Une IA qui écrit 15 tokens par seconde ou plus paraît instantanée ; à 5, elle paraît en panne, même si le modèle est plus malin. L'installeur :

1. garde les modèles qui tiennent en mémoire (la RAM moins environ 1,8 Go pour le système et Open WebUI, ou 92 % de la VRAM sur GPU),
2. estime la vitesse de chacun selon le CPU (cœurs, AVX2) ou le GPU, et prend le meilleur modèle qui devrait atteindre l'objectif, **15 tokens/s** par défaut,
3. le télécharge, **mesure sa vraie vitesse** sur votre serveur, et passe à un modèle plus léger s'il est sous 80 % de l'objectif.

La liste privilégie les petits modèles récents à architecture transformer classique (Qwen 3, Gemma 3) : sur un CPU sans AVX2, ils sont plusieurs fois plus rapides que les architectures hybrides de même taille.

Mesuré sur la VM de test (4 cœurs d'un Xeon E5-2690, sans AVX2, DDR3 : un cas lent), vitesse d'écriture en tokens/s :

| Modèle | Téléchargement | 4 cœurs | 2 cœurs |
|---|---|---|---|
| `gemma3:270m` | 0,3 Go | 48 | 33 |
| `qwen3:0.6b` | 0,5 Go | 27 | 17 |
| `gemma3:1b` | 0,8 Go | 19 | 11 |
| `qwen3:1.7b` | 1,4 Go | 12 | 7 |
| `llama3.2:1b` | 1,3 Go | 14 | 10 |
| `qwen3.5:0.8b` | 1,2 Go | 8 | 8 |
| `qwen3.5:4b` | 3,3 Go | 6 | |

Ce qu'il choisit avec l'objectif par défaut (15 tokens/s) :

| Serveur | Modèle |
|---|---|
| 2 cœurs, sans AVX2 | `qwen3:0.6b` |
| 4 cœurs, sans AVX2 | `gemma3:1b` |
| 4 cœurs avec AVX2, ou 8 cœurs sans | `qwen3:1.7b` |
| 8 cœurs avec AVX2, 16 Go | `qwen3:4b` |
| 16 cœurs et plus avec AVX2, 32 Go et plus | `qwen3.6:35b-a3b` (MoE, 3B actifs) |
| GPU NVIDIA / AMD | jusqu'à `qwen3.6:27b`, `gpt-oss:120b`, `qwen3.5:122b-a10b` selon la VRAM |

Plus rapide ? `--speed 40` prend un modèle plus léger. Plus malin et plus lent ? `--speed 8`, ou `--speed 0` pour le plus gros modèle qui tient. Ou choisissez vous-même : `--model qwen3:4b` (sans contrôle de vitesse), ajoutez-en avec `--add-model deepseek-r1:7b`, ou plus tard `ai-ctl pull <modèle>`. Tout tag de [ollama.com/library](https://ollama.com/library) fonctionne, et chaque modèle téléchargé apparaît dans Open WebUI.

Avec un GPU NVIDIA (pilote installé), le NVIDIA Container Toolkit est installé pour vous ; les GPU AMD utilisent la version ROCm d'Ollama.

## Ce qu'il met en place

- **Ollama** (fixé sur la dernière version) avec flash attention, un cache KV q8_0 (moitié moins de mémoire qu'en f16), un seul modèle en mémoire et une fenêtre de contexte calculée selon la mémoire libre (4k à 32k). Son API n'écoute que sur `127.0.0.1:11434`.
- **Open WebUI** (version fixée) relié à Ollama, votre modèle par défaut, inscriptions fermées, télémétrie coupée. Le compte admin est créé au premier démarrage ; son mot de passe est écrit dans `/root/ai-vps-credentials.txt` (droits 600) et retiré de la configuration dès que la connexion fonctionne.
- **Caddy** dans `/opt/edge-proxy` pour le HTTPS Let's Encrypt, sur votre domaine ou sur un nom gratuit `ai.<ip>.sslip.io`. Partagé avec [n8n-installer](https://github.com/ACL-Cloud/n8n-installer).
- Un **fichier swap** (4 Go) sur les serveurs de moins de 8 Go de RAM sans swap, après confirmation.
- Une **réponse de test** et une mesure de vitesse avant la fin, pour savoir qu'il tourne vraiment, et à quelle vitesse.

## Au quotidien

```bash
sudo ai-ctl status            # conteneurs, modèle chargé, RAM, disque
sudo ai-ctl models            # modèles téléchargés
sudo ai-ctl pull gemma4:12b   # ajoute un modèle, il apparaît dans Open WebUI
sudo ai-ctl rm qwen3:0.6b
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
  -d '{"model":"gemma3:1b","messages":[{"role":"user","content":"Bonjour"}]}'
```

Sur le serveur lui-même, l'API Ollama brute est sur `http://127.0.0.1:11434`.

## Options

| Option | Défaut | |
|---|---|---|
| `--domain NOM` | `ai.<ip>.sslip.io` | Domaine qui pointe vers le serveur |
| `--email ADRESSE` | `admin@<domaine>` | Identifiant admin, aussi pour les avis Let's Encrypt |
| `--speed N` | 15 | Vitesse visée en tokens/s ; 0 = le plus gros modèle qui tient |
| `--model TAG` | le meilleur qui tient | Modèle principal, sans contrôle de vitesse |
| `--add-model TAG` | | Modèle en plus, répétable |
| `--ctx N` | selon la mémoire libre | Fenêtre de contexte en tokens |
| `--cpu` | GPU si présent | Ignore le GPU |
| `--no-proxy` | Caddy | Open WebUI reste sur `127.0.0.1:3000` derrière votre proxy |
| `--swap TAILLE` | proposé sous 8 Go | Taille du swap |
| `--plan` | | Affiche le matériel et le choix, sans rien changer |
| `-y`, `--yes` | | Aucune question |
| `--lang en\|fr\|de\|es\|it\|pt\|ru` | selon `$LANG` | Langue des messages |

## Prérequis

- Debian 11/12/13, Ubuntu 20.04 à 26.04, Rocky Linux ou AlmaLinux 8 à 10, x86_64 ou arm64
- 2 Go de RAM minimum, 4 Go ou plus pour des réponses utiles ; un CPU avec AVX2 est bien plus rapide
- Sur x86, un CPU qui expose x86-64-v2 (SSE4.2, POPCNT), nécessaire à Open WebUI. Certains VPS affichent un CPU générique `kvm64` sans ces instructions : l'installeur s'arrête avec un message clair, demandez à votre hébergeur le type de CPU `host`
- Disque libre : environ 8 Go plus la taille du modèle
- Ports 80 et 443 joignables depuis internet pour le certificat

## FAQ

**Quelle vitesse sans GPU ?** Voir le tableau plus haut : sur un CPU lent de 4 cœurs sans AVX2, un modèle de 1B écrit environ 19 tokens par seconde et un modèle de 4B environ 6. La vitesse dépend surtout de la bande passante mémoire et de la taille du modèle : les CPU récents avec AVX2 ou AVX-512, plus de cœurs et de la DDR5 vont nettement plus vite. L'installeur la mesure sur votre serveur et l'affiche à la fin.

**Un modèle de 1B, ça sert à quelque chose ?** Pour discuter, reformuler, résumer, traduire, poser de courtes questions de code et pour les automatisations n8n (classer, extraire, répondre), oui. Pour du raisonnement long, prenez un plus gros modèle avec `--speed 5` ou un GPU.

**Quelles langues parle-t-elle ?** L'interface Open WebUI suit la langue du navigateur de chaque utilisateur (plus de 50 langues, modifiable dans Réglages > Général). Les modèles de la liste sont multilingues : Gemma 3 couvre 140 langues et Qwen 3 119, ils répondent donc dans la langue de votre question. Chaque version est testée avec des questions en anglais, français, espagnol, allemand, italien et portugais. L'installeur lui-même parle anglais, français, allemand, espagnol, italien, portugais et russe : selon la langue du serveur ou avec `--lang fr`.

**Mon GPU n'est pas détecté.** Installez le pilote NVIDIA (`nvidia-smi` doit marcher) ou ROCm, redémarrez et relancez l'installeur : il garde vos réglages et passe sur le GPU.

**Puis-je faire tourner un modèle plus gros que ma mémoire ?** Pas bien sur un serveur : le swap le rend très lent. Voyez [llm-vram-offload](https://github.com/ACL-Cloud/llm-vram-offload) pour savoir ce qui tient, et [local-ai-setup](https://github.com/ACL-Cloud/local-ai-setup) pour un PC de bureau.

**Des automatisations ?** [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) ajoute n8n sur le même serveur ; installez-le après celui-ci (ou relancez-le) et l'identifiant Ollama de n8n fonctionne avec `http://ollama:11434`.

## Tests

```bash
bash -n install.sh && shellcheck install.sh
```

Chaque version est installée sur une VM Debian 13 neuve à côté de [n8n-installer](https://github.com/ACL-Cloud/n8n-installer) : `--plan`, installation complète, test de vitesse et passage à un modèle plus léger, réponses en six langues, conversation par l'API d'Open WebUI, n8n qui joint Ollama, relances, `ai-ctl status` et `uninstall`.

## Contribuer

La liste des modèles est en haut de `install.sh` (`CPU_MODELS`, `GPU_MODELS`, avec les Mo lus par token qui servent à l'estimation) : de nouveaux modèles ouverts sortent chaque mois, les pull requests qui la mettent à jour avec des vitesses mesurées sont les plus utiles. Gardez `shellcheck` propre et les messages dans les 7 langues (`T "english" "français" "deutsch" "español" "italiano" "português" "русский"` ; l'anglais sert de secours quand une traduction manque). Les idées vont dans les [Discussions](https://github.com/ACL-Cloud/ai-vps-installer/discussions).

## Hébergement

Besoin d'un serveur ? Cet installeur est testé sur les [VPS IA ACLClouds](https://aclclouds.com/fr/vps/llm?utm_source=github&utm_campaign=ai-vps-installer) ; les petites offres font tourner un modèle de 1B à vitesse de discussion, et n8n tient à côté.

## Licence

MIT, (c) ACLClouds. Ollama est sous licence MIT, Open WebUI a [sa propre licence](https://github.com/open-webui/open-webui/blob/main/LICENSE), et chaque modèle a ses conditions (affichées sur sa page Ollama).
