# gama-install

Déploiement automatique et maintien en conformité du serveur de l'application **GAMA**
(inscriptions et factures HelloAsso) de l'association GAMA, sur **Debian 13**.

Depuis votre poste, une seule commande (`install/dploy-gama.sh`) prépare une machine vierge :
elle crée l'utilisateur d'administration, récupère le code (site web, application,
ce dépôt), installe les paquets, sécurise le système, configure Caddy (HTTPS automatique)
et le service `gama-app` (gunicorn), puis vérifie la conformité. Un contrôle quotidien
rejoue la même configuration par cron.

| Dépôt | Rôle | Accès |
|-------|------|-------|
| [`gama-install`](https://github.com/bcornec/gama-install) | ce dépôt : installation du serveur | public |
| [`gama-web`](https://github.com/bcornec/gama-web) | site web de l'association | public |
| `HelloAsso-GAMA` | application GAMA (Flask + gunicorn) | **privé** (clé de déploiement) |

## Sommaire

1. [Architecture](#architecture)
2. [Prérequis](#prérequis)
3. [Déploiement à distance (automatique)](#déploiement-à-distance-automatique)
4. [Déploiement local sur le serveur](#déploiement-local-sur-le-serveur)
5. [Référence des paramètres](#référence-des-paramètres)
6. [Déroulement détaillé](#déroulement-détaillé)
7. [Application et services](#application-et-services)
8. [Exploitation](#exploitation)
9. [Sécurité et fichiers sensibles](#sécurité-et-fichiers-sensibles)
10. [Limites connues](#limites-connues)

## Architecture

```
Internet ──► :80/:443  Caddy (certificat Let's Encrypt automatique)
                          │  reverse_proxy
                          ▼
                    127.0.0.1:8000  gunicorn  (service systemd gama-app, utilisateur gamadmin)
                          │
                          ▼
              /usr/local/opt/gama-app      code de l'application + .env
              /usr/local/lib/gama-app      données (invoices.sqlite3, users.json), mode 0700
```

Contenu du dépôt :

```
install/    scripts d'installation (dploy-gama.sh, install.sh, install-system*.sh, install.repo)
ansible/    playbooks, rôles (system, gama), inventaire, group_vars, modèles (Caddyfile, shorewall, ntp…)
sys/        fichiers déployés sur le serveur (unité gama-app.service.j2, fail2ban, scripts)
skel/       squelette de l'utilisateur (.bashrc, .profile, .ssh/authorized_keys…)
```

## Prérequis

**Sur votre poste** (celui qui lance le déploiement)
- Un accès SSH au serveur par un alias de votre `~/.ssh/config` (par défaut `gama`),
  avec un compte autorisé à utiliser `sudo`.
- La **clé de déploiement** du dépôt privé : `~/.ssh/gama_deploy`
  (clé publique ajoutée en lecture seule dans *Settings > Deploy keys* du dépôt `HelloAsso-GAMA`).
- Le fichier **`.env`** de l'application : `~/prj/HelloAsso-GAMA/.env` (secrets HelloAsso, etc.).

**Sur le serveur**
- Debian 13 installée, accessible en SSH. Le script choisit
  `install-system-<id>-<version>.sh` d'après `/etc/os-release` (seul `debian-13` existe).
- Accès Internet vers GitHub, les miroirs Debian, Let's Encrypt.
- Un nom de domaine pointant vers la machine, ports **80 et 443** ouverts (Caddy obtient et
  renouvelle le certificat tout seul).

## Déploiement à distance (automatique)

```bash
cd install
./dploy-gama.sh                       # valeurs par défaut
./dploy-gama.sh -n                    # simulation : affiche les commandes sans rien exécuter
./dploy-gama.sh -s gama-test -g staging -d gama-test.exemple.org -e GAMAREBOOT=false -A ma-branche
```

`dploy-gama.sh` enchaîne, sans intervention :

1. `sudo apt install git -y` sur le serveur ;
2. suppression de l'ancien clone `~/gama-install` (idempotence) ;
3. `git clone` de `gama-install` (dépôt et branche au choix) ;
4. copie de la clé de déploiement vers `~/.ssh/gama_deploy` du serveur ;
5. copie du `.env` de l'application vers `~/.env` du serveur ;
6. copie d'un `install.priv` généré (surcharges de dépôts et de branches) ;
7. `cd gama-install/install ; sudo ./install.sh <options>`.

Le script s'arrête à la première erreur. La sortie de l'installation est conservée sur le serveur
dans `~/.gamainstall/install.log`.

### Options de `dploy-gama.sh`

Chaque réglage peut être donné par **variable d'environnement** `GAMADPL_*`, par un
**fichier de configuration** ou par une **option**. Priorité croissante : valeur par défaut,
variable d'environnement, fichier de configuration, option de ligne de commande.

| Option | Variable | Défaut | Rôle |
|--------|----------|--------|------|
| `-s hote` | `GAMADPL_SRV` | `gama` | hôte ou alias SSH du serveur |
| `-S "opts"` | `GAMADPL_SSHOPTS` | | options communes à `ssh` et `scp` (ex. `"-o Port=2222 -i ~/.ssh/cle"`) |
| `-t` | `GAMADPL_TTY=1` | non | alloue un terminal (si `sudo` demande un mot de passe) |
| `-g groupe` | `GAMADPL_GROUP` | `production` | groupe de l'inventaire Ansible |
| `-w web` | `GAMADPL_WEB` | `ftp.cluster121.hosting.ovh.net` | serveur web GAMA `hote[:port[:proto]]` |
| `-u user` | `GAMADPL_USER` | `gamadmin` | utilisateur d'administration créé |
| `-d domaine` | `GAMADPL_DOMAIN` | valeur de `group_vars` | nom DNS servi par Caddy |
| `-e VAR=VAL` | `GAMADPL_EXTRAVARS=(…)` | | variable de `group_vars/all.yml` (répétable, sans espace) |
| `-k` | `GAMADPL_KEYS=1` | non | régénère les clés SSH de l'administrateur |
| `-c` | `GAMADPL_INSECURE=1` | non | curl non sécurisé (certificats auto-signés) |
| `-r url` | `GAMADPL_REPO` | dépôt public `gama-install` | dépôt d'installation (fork possible) |
| `-b branche` | `GAMADPL_BRANCH` | branche par défaut | branche de `gama-install` |
| `-A branche` | `GAMADPL_APPBRANCH` | `main` | branche de l'application |
| `-W branche` | `GAMADPL_WEBBRANCH` | `main` | branche de `gama-web` |
| `-p fichier` | `GAMADPL_PRIV` | aucun | `install.priv` à utiliser sur le serveur |
| `-K fichier` | `GAMADPL_KEY` | `~/.ssh/gama_deploy` | clé de déploiement du dépôt privé |
| `-E fichier` | `GAMADPL_ENV` | `~/prj/HelloAsso-GAMA/.env` | `.env` de l'application (`-E ""` pour aucun) |
| `-n` | `GAMADPL_DRYRUN=1` | non | simulation |

**Fichier de configuration** : copiez `install/dploy-gama.conf.example` en
`install/dploy-gama.conf` (ou `~/.config/gama/dploy.conf`, ou indiquez-le avec `GAMADPL_CONF`)
et adaptez-le. Le premier fichier trouvé est lu. Un fichier par serveur donne un déploiement
par une seule commande : `GAMADPL_CONF=~/gama-staging.conf ./dploy-gama.sh`.

## Déploiement local sur le serveur

```bash
git clone https://github.com/bcornec/gama-install.git
cd gama-install/install
# placer au préalable ~/.ssh/gama_deploy et ~/.env dans le home de l'utilisateur qui lance sudo
sudo ./install.sh -g production -w ftp.cluster121.hosting.ovh.net
```

`install.sh` doit être lancé **via `sudo`** (il lit `SUDO_USER`). Sans la clé de déploiement
dans `~/.ssh/gama_deploy`, il s'arrête avec « To initialize ssh keys correctly, you have to
run the installer twice » : placez la clé et relancez.

## Référence des paramètres

### Options de `install.sh`

| Option | Valeur par défaut | Rôle |
|--------|-------------------|------|
| `-g groupe` | `production` | groupe de l'inventaire Ansible à installer |
| `-w hote[:port[:proto]]` | port `443`, proto `https` | serveur web GAMA (`GAMAWEBFQDN`, `GAMAWEBPORT`, `GAMAWEBPROTO`) |
| `-u utilisateur` | `gamadmin` | compte d'administration créé (`GAMAUSER`) |
| `-d domaine` | `GAMADOMAIN` de `group_vars` | nom DNS servi par Caddy |
| `-e VAR=VALEUR` | | surcharge n'importe quelle variable de `group_vars/all.yml` (répétable, sans espace) |
| `-k` | non | force la régénération des clés SSH de ce compte (sinon conservées) |
| `-c` | non | curl non sécurisé (`GAMACURLOPT=-k`), pour un certificat auto-signé |
| `-h` | | aide |

Exemple : `sudo ./install.sh -g test -u gamamgr -w gama.exemple.org:8443:https -d gama-test.exemple.org -e GAMAMAIL=admin@exemple.org -e GAMAREBOOT=false -k`

Les valeurs de `-d` et `-e` sont ajoutées à la commande Ansible après `group_vars/all.yml`
(donc prioritaires) et mémorisées dans `/usr/local/bin/gama.sh` : le contrôle quotidien
`gama-check-srv` les réapplique à l'identique.

### Dépôts et branches : `install/install.repo` et `install/install.priv`

`install.repo` définit les dépôts clonés à l'installation. Un fichier `install/install.priv`,
s'il existe, est lu ensuite et **surcharge** ces variables (fork, branche de test…) :

| Variable | Défaut |
|----------|--------|
| `GAMAINSREPO` / `GAMAINSBRANCH` | `https://github.com/bcornec/gama-install.git` / `main` |
| `GAMAWEBREPO` / `GAMAWEBBRANCH` | `https://github.com/bcornec/gama-web.git` / `main` |
| `GAMAAPPREPO` / `GAMAAPPBRANCH` | `git@github-gama:bcornec/HelloAsso-GAMA.git` / `main` |

Dans `GAMAAPPREPO`, `github-gama` est l'alias SSH créé sur le serveur (clé `gama_deploy`).
Exemple de `install.priv` pour tester une branche :

```bash
GAMAAPPBRANCH="ma-branche"
GAMAINSBRANCH="revproxy"
```

### Variables Ansible : `ansible/group_vars/all.yml`

| Variable | Défaut | Rôle |
|----------|--------|------|
| `GAMALOCAL` | `/usr/local` | racine des fichiers installés (`bin`, `etc`, `lib`, `opt`) |
| `GAMAAPP` | `gama-app` | nom de l'application, du service et des dossiers |
| `GAMAMAIL` | `contact@assoc-gama.fr` | destinataire des rapports de mises à jour automatiques (`""` pour désactiver) |
| `GAMAMAILERR` | `true` | `true` : mail seulement en cas d'erreur ; `false` : à chaque changement |
| `GAMAREBOOT` | `true` | redémarrage automatique si une mise à jour l'exige |
| `GAMAREBOOTUSER` | `false` | `false` : pas de redémarrage si un utilisateur est connecté |
| `GAMADOMAIN` | `gama.assoc-gama.fr` | nom DNS servi par Caddy (certificat Let's Encrypt automatique) |
| `GAMAAPPPORT` | `8000` | port local de gunicorn, utilisé par le service et par Caddy |
| `GAMAWORKERS` | `1` | workers gunicorn (laisser à 1 : cache HelloAsso en mémoire) |
| `GAMATHREADS` | `4` | threads par worker |
| `GAMATIMEOUT` | `120` | délai d'expiration des requêtes, en secondes |

Une copie commentée de ce fichier est ajoutée à `/usr/local/etc/gama.yml`. L'heure de
redémarrage est `04:xx`, `xx` étant tiré de façon stable à partir du nom de la machine.

### Inventaire : `ansible/inventory`

Les hôtes sont en `ansible_connection=local` : le playbook s'exécute sur la machine elle-même.
Pour une autre machine, ajoutez un groupe puis appelez `install.sh -g <groupe>` :

```ini
[production]
vps-93eef01d.vps.ovh.ca ansible_connection=local

[staging]
mon-serveur-test.exemple.org ansible_connection=local
```

### Fichiers de configuration déployés

| Fichier | Paramètres à connaître |
|---------|------------------------|
| `ansible/templates/etc/Caddyfile.j2` | domaine (`GAMADOMAIN`), compression, HSTS, port du proxy inverse (`GAMAAPPPORT`) |
| `sys/gama-app.service.j2` | utilisateur, workers/threads/port/délai (`GAMAWORKERS`, `GAMATHREADS`, `GAMAAPPPORT`, `GAMATIMEOUT`), `UMask=0077`, variables `INVOICE_DATABASE` et `USERS_FILE`, chemin inscriptible `ReadWritePaths`, durcissement systemd |
| `sys/fail2ban.jail`, `fail2ban.conf`, `fail2ban.action` | prison `gama` sur le port 443 : `maxretry = 3`, `bantime`, `ignoreip` (commentés) |
| `ansible/templates/shorewall/` | interface réseau (`ens3`), règles ouvertes : SSH 22, HTTP 80, HTTPS 443 |
| `ansible/roles/system/templates/etc/sshd_config.j2` | durcissement SSH (voir « Sécurité ») |
| `ansible/templates/etc/ntp.conf.j2`, `resolv.conf.j2` | NTP ; résolveur (désactivé par défaut) |
| `ansible/roles/system/tasks/check_system.yml` | limites `nproc`/`nofile`, paramètres `sysctl` |
| `ansible/roles/system/tasks/default_ssh_key.yml` | clé SSH publique autorisée pour `root` et l'utilisateur d'administration |
| `skel/` | fichiers copiés dans `/etc/skel` |

Pour changer un de ces fichiers sur un serveur déjà installé : modifiez-le dans le dépôt,
poussez, puis, sur le serveur, `git pull` dans `~/gama-install` et lancez `gama-check-srv`.

### Variables de l'application : `.env`

Le fichier `.env` (copié dans `/usr/local/opt/gama-app/.env`) contient les secrets et réglages
de l'application HelloAsso-GAMA (identifiants HelloAsso, préfixe de facture, etc.).
Les deux chemins de données sont, eux, imposés par l'unité systemd :

```
INVOICE_DATABASE=/usr/local/lib/gama-app/invoices.sqlite3
USERS_FILE=/usr/local/lib/gama-app/users.json
```

Ne les redéfinissez pas dans le `.env`, sinon l'application pourrait viser un dossier en lecture seule.

## Déroulement détaillé

1. **`dploy-gama.sh`** (poste) : prépare le serveur et lance l'installation (voir plus haut).
2. **`install.sh`** (root, via `sudo`) : lit les options, charge `install.repo`/`install.priv`,
   journalise dans `~/.gamainstall/`. Si le compte d'administration existe déjà, il arrête
   `gama-app` et `caddy`, termine ses processus, conserve ses clés SSH (sauf `-k`) puis le
   **supprime et le recrée**. Il copie `~/.env` dans son home, génère un mot de passe
   aléatoire (écrit dans `~/.gamainstall/<utilisateur>`), crée `/etc/sudoers.d/<utilisateur>`
   (sudo sans mot de passe) et le dossier `/var/backups/gama`.
3. **`install-system-debian.sh`** (root) : tue les `apt` bloqués puis installe `perl`, `ansible`,
   `openssh-server`, `psmisc`, `git`, `jq`.
4. **`install-system.sh`** (utilisateur d'administration) :
   - clone `gama-web` et `gama-install` ; restaure ou génère les clés SSH ;
   - écrit `~/.ssh/config` (alias `github-gama`, clé `gama_deploy`), enregistre l'empreinte
     ed25519 de `github.com` et teste l'accès ;
   - lit `GAMALOCAL` et `GAMAAPP` dans l'inventaire, crée `/usr/local/{etc,bin,lib,opt,sbin,share}` ;
   - clone **l'application privée** dans `/usr/local/opt/gama-app`, la précompile
     (`compileall`), y place le `.env`, fixe les droits (755/644) et crée
     `/usr/local/lib/gama-app` (mode 700, seul dossier inscriptible) ;
   - génère `/usr/local/bin/gama.sh` et `/usr/local/etc/gama.yml`, installe les collections
     Ansible `community.general` et `ansible.posix` ;
   - lance `ansible-playbook install_gama.yml`, puis `gama-check-srv`.
5. **Ansible** (`install_gama.yml`, puis `gama.yml` via `gama-check-srv`) :
   - rôle `system` : paquets (dont `postfix`, `mutt`, `fail2ban`, `shorewall`, `ntpsec`,
     `unattended-upgrades`), limites et `sysctl`, `sshd_config`, fail2ban, règles shorewall,
     squelette utilisateur, scripts utilitaires, mises à jour automatiques de sécurité
     (`20auto-upgrades` et `52unattended-upgrades-local`), NTP, services de base, copie de
     l'unité `gama-app.service` dans `/etc/systemd/system/`, cron quotidien de conformité ;
   - rôle `gama` : paquets (`caddy`, `gunicorn`, `python3-flask`, `python3-dotenv`,
     `python3-requests`…), `/etc/caddy/Caddyfile`, activation et démarrage de `caddy` et `gama-app`.

## Application et services

| Élément | Détail |
|---------|--------|
| Service | `gama-app.service` : gunicorn, 1 worker, 4 threads, `127.0.0.1:8000`, `Restart=on-failure` |
| Pourquoi 1 seul worker | le cache HelloAsso et le compteur de connexions échouées sont en mémoire |
| Durcissement | `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, `NoNewPrivileges`, écriture limitée à `/usr/local/lib/gama-app` |
| Reverse proxy | Caddy sur 80/443, certificat Let's Encrypt automatique, HSTS |
| Mises à jour | `unattended-upgrades` quotidien, rapport par mail (`GAMAMAIL`), redémarrage automatique à `04:xx` |
| Conformité | cron quotidien à `05:00` (`gama-check-srv`), rejoue `ansible/gama.yml` |

## Exploitation

```bash
systemctl status gama-app caddy                      # état des services
sudo journalctl -u gama-app -n 50 --no-pager         # journaux de l'application
sudo journalctl -u caddy -n 50 --no-pager            # certificats, erreurs de proxy
sudo ss -ltnp 'sport = :8000'                        # qui écoute sur le port de l'application
curl -sI http://127.0.0.1:8000/ | head -3            # test direct de l'application
/usr/local/bin/gama-check-srv                        # rejouer la conformité (en tant que gamadmin)
```

Mettre à jour le code de l'application : relancez `dploy-gama.sh` (réinstallation complète) ou,
sur le serveur, mettez à jour `/usr/local/opt/gama-app` et faites
`sudo systemctl restart gama-app`.

Journaux d'installation : `~/.gamainstall/install.log` (dernier passage) et
`~/.gamainstall/all-install.log` (historique des versions installées).

**Dépannage rapide**
- `Address already in use` sur le port 8000 : un gunicorn lancé à la main occupe encore le port
  (`ss -ltnp`) ; arrêtez-le avant de relancer le service.
- `unable to open database file` : les données doivent rester sous `/usr/local/lib/gama-app`
  (seul dossier inscriptible ; il doit exister et appartenir à l'utilisateur du service).
- `connection refused` dans les journaux de Caddy : le service `gama-app` est arrêté ou en échec.

## Sécurité et fichiers sensibles

- **Ne commitez jamais** : `install/token` (jeton d'accès), la clé `gama_deploy`, le `.env`
  de l'application, votre `install/dploy-gama.conf` ni `install/install.priv` s'ils contiennent des
  informations privées. Ajoutez-les à `.gitignore`.
- La clé de déploiement est **en lecture seule** et limitée à un seul dépôt.
- `sshd` : connexion par mot de passe désactivée (`PasswordAuthentication no`), `root` par clé
  seulement. Une clé publique du mainteneur est ajoutée à `root` et à l'utilisateur
  d'administration (`default_ssh_key.yml`) : remplacez-la par la vôtre si besoin.
- L'utilisateur d'administration a `sudo` sans mot de passe ; son mot de passe initial est écrit en
  clair dans `~/.gamainstall/<utilisateur>` sur le serveur : supprimez ce fichier après lecture.
- Les secrets applicatifs sont dans `/usr/local/opt/gama-app/.env` ; les données sont en mode 0700.
- `fail2ban` bannit les adresses qui multiplient les échecs d'authentification ou les erreurs 404.

## Limites connues

- L'installation **supprime et recrée** l'utilisateur d'administration : à utiliser sur un serveur dédié.
- `install.sh` traite `-d` et `-e` sans espace dans les valeurs ; fail2ban et shorewall ne sont pas encore paramétrables par variables (fichiers à modifier directement).
- **shorewall** : paquet installé et règles déposées, mais le service n'est pas activé par défaut.
- **Courrier** : `postfix` est installé mais le relais sortant n'est pas configuré par ce dépôt
  (tâche « postfix-client » à faire) ; les rapports de mises à jour en dépendent.
- Les scripts de sauvegarde et de restauration de la base (`sys/gama-backup-db.sh.j2`,
  `gama-restore-sb.sh.j2`) sont des ébauches non terminées.
- `install.sh` suppose que les services `gama-app` et `caddy` existent lorsque le compte
  d'administration est déjà présent (les arrêts sont faits avec `set -e`).

## Licence

GNU General Public License, version 2 (voir [`LICENSE`](LICENSE)).
