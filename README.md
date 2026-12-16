# gama-install

Installation et maintien en conformité des serveurs de l'association **GAMA** (Debian 13).

Ce dépôt prépare un serveur « from scratch » : il crée l'utilisateur d'administration,
récupère les dépôts nécessaires (site web `gama-web`, application `HelloAsso-GAMA`,
et ce dépôt lui-même), puis déroule des playbooks Ansible qui installent les paquets,
sécurisent la machine (SSH, fail2ban, shorewall) et contrôlent sa conformité.

| Dépôt | Rôle | Accès |
|-------|------|-------|
| [`gama-install`](https://github.com/bcornec/gama-install) | ce dépôt : installation du serveur | public |
| [`gama-web`](https://github.com/bcornec/gama-web) | site web de l'association | public |
| `HelloAsso-GAMA` | application GAMA | **privé** (clé de déploiement) |

## Contenu du dépôt

```
install/    scripts shell d'installation (point d'entrée : install.sh)
ansible/    playbooks, rôles (system, gama), inventaire, variables, modèles
sys/        fichiers de configuration déployés sur le serveur (fail2ban, service, scripts)
skel/       squelette de l'utilisateur (.bashrc, .profile, .ssh/...)
```

## Prérequis

- Serveur **Debian 13** (le script choisit `install-system-<distribution>-<version>.sh`
  d'après `/etc/os-release`), avec un accès SSH et un compte disposant de `sudo`.
- Accès Internet vers GitHub et les miroirs Debian.
- Pour le dépôt privé `HelloAsso-GAMA` : une **clé de déploiement** (deploy key) en lecture seule,
  ajoutée dans *Settings > Deploy keys* du dépôt, stockée sur votre poste dans `~/.ssh/gama_deploy`.

## Installation

### À distance (recommandé)

`install/dploy-gama.sh` pilote tout depuis votre poste :

```bash
cd install
./dploy-gama.sh
```

Il utilise l'hôte SSH nommé `gama` de votre `~/.ssh/config` (à adapter dans le script
via `GAMASRV`) et fait successivement :

1. installation de `git` sur le serveur ;
2. suppression d'un éventuel ancien clone de `gama-install` (idempotence) ;
3. clonage de `gama-install` ;
4. copie de votre clé `~/.ssh/gama_deploy` sur le serveur ;
5. lancement de `sudo ./install.sh -g production -w <serveur-web>`.

### Directement sur le serveur

```bash
git clone https://github.com/bcornec/gama-install.git
cd gama-install/install
sudo ./install.sh -g production -w <serveur-web>
```

Le script doit être lancé **via `sudo`** (il lit `SUDO_USER`).

### Options de `install.sh`

| Option | Signification |
|--------|---------------|
| `-g groupe` | groupe Ansible / `group_vars` à utiliser (`production` par défaut) |
| `-w hote[:port[:proto]]` | serveur web GAMA (port 443 et protocole `https` par défaut) |
| `-u utilisateur` | compte d'administration à créer (`gamadmin` par défaut) |
| `-k` | force la recréation des clés SSH de cet utilisateur (sinon elles sont conservées) |
| `-c` | curl en mode non sécurisé (`-k`), pour un certificat auto-signé |
| `-h` | aide |

> **Première installation : deux passages.** La clé de déploiement doit déjà être présente
> dans `~/.ssh/gama_deploy` de l'utilisateur qui lance `sudo`. Sinon le script s'arrête avec
> « To initialize ssh keys correctly, you have to run the installer twice » : placez la clé,
> puis relancez.

## Ce que fait l'installation

1. **`install.sh`** (root) : lit les options, détecte la distribution, crée l'utilisateur
   d'administration (mot de passe aléatoire écrit dans `~/.gamainstall/<utilisateur>` de
   l'utilisateur appelant, droit `sudo` sans mot de passe), prépare `/var/backups/gama`,
   journalise dans `~/.gamainstall/install.log`.
2. **`install-system-debian*.sh`** (root) : installe les paquets de base (`ansible`, `git`,
   `jq`, `openssh-server`, `perl`, `psmisc`).
3. **`install-system-common.sh`** (utilisateur d'administration) : clone `gama-web` et
   `gama-install`, reprend ou génère les clés SSH, écrit `~/.ssh/config`
   (alias `github-gama` avec la clé `gama_deploy`), enregistre l'empreinte de `github.com`
   et clone le dépôt privé `HelloAsso-GAMA`.
4. **`install-system.sh`** : génère `gama.sh` et `gama.yml` dans `/usr/local` (variables
   d'environnement et variables Ansible), installe les collections `community.general` et
   `ansible.posix`, puis lance `ansible-playbook ... install_gama.yml`
   et enfin le contrôle de conformité `gama-check-srv`.

### Ce que configurent les playbooks

- **Paquets** (`install_pkgs.yml`) : outils d'administration, `postfix`, `mutt`, `fail2ban`,
  `shorewall`, `ntpsec`, et les dépendances Python de l'application (flask, gunicorn, ...).
- **Système** (rôle `system`) : limites de ressources, paramètres `sysctl`, `sshd_config`,
  squelette utilisateur, éditeur par défaut, NTP.
- **Sécurité** : jail et filtre `fail2ban` dédiés à GAMA (port 443), règles `shorewall`
  (SSH, HTTP, HTTPS), configuration `sshutout`.
- **Maintenance** : mises à jour système quotidiennes (`sys/gama-upd.apt`) et contrôle de
  conformité quotidien (`gama-check-srv`), tous deux lancés par cron.
- **Docker** (`install_docker.yml`) : dépôt et paquets Docker, groupe `docker` pour
  l'administrateur (fichier disponible, à intégrer selon besoin).

## Personnalisation

- **`install/install.repo`** : dépôts et branches utilisés à l'installation. Pour utiliser
  un dépôt privé, une branche de test ou un fork, copiez-le en `install/install.priv` :
  ce fichier, s'il existe, est lu après `install.repo` et surcharge ses variables.
- **`ansible/inventory`** : groupes de machines (`production`, `gama-web`...). Le groupe
  passé à `-g` doit y exister.
- **`ansible/group_vars/all.yml`** : variables communes (par exemple `GAMALOCAL: /usr/local`).
  Une copie commentée est ajoutée dans `/usr/local/etc/gama.yml` pour l'administrateur.
- **`ansible/templates/shorewall/`** : interface réseau (`ens3` par défaut) et règles de pare-feu.
  Adaptez le nom de l'interface si besoin.

## Après l'installation

Rejouer la mise en conformité du serveur à tout moment (en tant qu'utilisateur d'administration) :

```bash
/usr/local/bin/gama-check-srv
```

Le script recharge `gama.sh` et rejoue le playbook `ansible/gama.yml` (rôles `system` et `gama`).
Pour tout réinstaller, relancez `install.sh` : l'utilisateur d'administration existant est
supprimé puis recréé (ses clés SSH sont conservées sauf avec `-k`).

Journaux : `~/.gamainstall/install.log` (dernière installation) et
`~/.gamainstall/all-install.log` (historique des versions installées).

## Points d'attention

- `install.sh` **supprime et recrée** l'utilisateur d'administration, termine ses processus
  et réécrit `/etc/sudoers.d/<utilisateur>` : à ne lancer que sur un serveur dédié.
- Le mot de passe initial de l'administrateur est généré aléatoirement et écrit en clair
  dans `~/.gamainstall/<utilisateur>` : changez-le ou supprimez ce fichier.
- Les clés de déploiement ne doivent **jamais** être commitées : elles restent sur votre poste
  et sur le serveur dans `~/.ssh/`.

## Licence

GNU General Public License, version 2 (voir [`LICENSE`](LICENSE)).
