#!/bin/bash
#
# Deploy a GAMA system remotely, fully automatically
#
# Uses your ssh configuration to reach the server (alias, user, port, jump host...).
# The account used on the server must have sudo rights.
#
# Every setting can be given, by increasing priority:
#   1. its default value in this script
#   2. an environment variable GAMADPL_*
#   3. a configuration file (shell syntax, GAMADPL_* variables), the first found among:
#        $GAMADPL_CONF, dploy-gama.conf (next to this script), ~/.config/gama/dploy.conf
#   4. a command line option
#
set -e
set -u
set -o pipefail

usage() {
    cat << EOF
Usage: $0 [options]

Target
  -s host      ssh host/alias of the server               (GAMADPL_SRV, default: gama)
  -S "opts"    extra options valid for both ssh and scp   (GAMADPL_SSHOPTS, example: "-o Port=2222 -i ~/.ssh/key")
  -t           allocate a tty (sudo asking a password)    (GAMADPL_TTY=1)

Installation (passed to install.sh)
  -g group     ansible group of the inventory             (GAMADPL_GROUP, default: production)
  -w web       GAMA web server host[:port[:proto]]        (GAMADPL_WEB, default: ftp.cluster121.hosting.ovh.net)
  -u user      admin user created on the server           (GAMADPL_USER, default: gamadmin)
  -d domain    public DNS name served by Caddy            (GAMADPL_DOMAIN, default: group_vars value)
  -e VAR=VALUE any ansible variable of group_vars/all.yml (repeatable; example: -e GAMAMAIL=a@b.org -e GAMAREBOOT=false)
  -k           force new ssh keys for the admin user      (GAMADPL_KEYS=1)
  -c           insecure curl (self-signed certificates)   (GAMADPL_INSECURE=1)

Sources and secrets
  -r url       git URL of the gama-install repository     (GAMADPL_REPO, default: https://github.com/bcornec/gama-install.git)
  -b branch    branch of gama-install to deploy           (GAMADPL_BRANCH, default: repository default)
  -A branch    branch of the GAMA app to install          (GAMADPL_APPBRANCH, default: main)
  -W branch    branch of gama-web to install              (GAMADPL_WEBBRANCH, default: main)
  -p file      install.priv file to use on the server     (GAMADPL_PRIV, default: none)
  -K file      deploy key for the private app repository  (GAMADPL_KEY, default: ~/.ssh/gama_deploy)
  -E file      .env file of the GAMA app ("" for none)    (GAMADPL_ENV, default: ~/prj/HelloAsso-GAMA/.env)

Other
  -n           dry run: show the commands without running them
  -h           this help

Example:
  $0 -s gama-test -g staging -d gama-test.example.org -e GAMAREBOOT=false -A ma-branche
EOF
}

# --- defaults --------------------------------------------------------------
GAMADPL_SRV="${GAMADPL_SRV:-gama}"
GAMADPL_SSHOPTS="${GAMADPL_SSHOPTS:-}"
GAMADPL_TTY="${GAMADPL_TTY:-0}"
GAMADPL_GROUP="${GAMADPL_GROUP:-production}"
GAMADPL_WEB="${GAMADPL_WEB:-ftp.cluster121.hosting.ovh.net}"
GAMADPL_USER="${GAMADPL_USER:-}"
GAMADPL_DOMAIN="${GAMADPL_DOMAIN:-}"
GAMADPL_KEYS="${GAMADPL_KEYS:-0}"
GAMADPL_INSECURE="${GAMADPL_INSECURE:-0}"
GAMADPL_REPO="${GAMADPL_REPO:-https://github.com/bcornec/gama-install.git}"
GAMADPL_BRANCH="${GAMADPL_BRANCH:-}"
GAMADPL_APPBRANCH="${GAMADPL_APPBRANCH:-}"
GAMADPL_WEBBRANCH="${GAMADPL_WEBBRANCH:-}"
GAMADPL_PRIV="${GAMADPL_PRIV:-}"
GAMADPL_KEY="${GAMADPL_KEY:-$HOME/.ssh/gama_deploy}"
GAMADPL_ENV="${GAMADPL_ENV-$HOME/prj/HelloAsso-GAMA/.env}"
GAMADPL_DRYRUN="${GAMADPL_DRYRUN:-0}"
EXTRAVARS=()

# --- configuration file (overrides defaults, not the environment/command line) ---
SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
for conf in "${GAMADPL_CONF:-}" "$SCRIPTDIR/dploy-gama.conf" "$HOME/.config/gama/dploy.conf"; do
    if [ -n "$conf" ] && [ -f "$conf" ]; then
        echo "Reading configuration $conf"
        # shellcheck disable=SC1090
        source "$conf"
        break
    fi
done

# --- command line -----------------------------------------------------------
while getopts "s:S:tg:w:u:d:e:kcr:b:A:W:p:K:E:nh" option; do
    case "${option}" in
        s) GAMADPL_SRV=$OPTARG ;;
        S) GAMADPL_SSHOPTS=$OPTARG ;;
        t) GAMADPL_TTY=1 ;;
        g) GAMADPL_GROUP=$OPTARG ;;
        w) GAMADPL_WEB=$OPTARG ;;
        u) GAMADPL_USER=$OPTARG ;;
        d) GAMADPL_DOMAIN=$OPTARG ;;
        e) EXTRAVARS+=("$OPTARG") ;;
        k) GAMADPL_KEYS=1 ;;
        c) GAMADPL_INSECURE=1 ;;
        r) GAMADPL_REPO=$OPTARG ;;
        b) GAMADPL_BRANCH=$OPTARG ;;
        A) GAMADPL_APPBRANCH=$OPTARG ;;
        W) GAMADPL_WEBBRANCH=$OPTARG ;;
        p) GAMADPL_PRIV=$OPTARG ;;
        K) GAMADPL_KEY=$OPTARG ;;
        E) GAMADPL_ENV=$OPTARG ;;
        n) GAMADPL_DRYRUN=1 ;;
        h) usage; exit 0 ;;
        *) usage; exit 1 ;;
    esac
done
shift $((OPTIND-1))

# Extra variables may also come from the configuration file as an array GAMADPL_EXTRAVARS=(A=B C=D)
if [ -n "${GAMADPL_EXTRAVARS+x}" ]; then
    EXTRAVARS=("${GAMADPL_EXTRAVARS[@]}" "${EXTRAVARS[@]}")
fi

# Name of the directory created by git clone on the server
PRJ="$(basename "$GAMADPL_REPO" .git)"

# --- checks -------------------------------------------------------------------
[ -f "$GAMADPL_KEY" ] || { echo "Deploy key $GAMADPL_KEY not found (option -K)" >&2; exit 1; }
if [ -n "$GAMADPL_ENV" ] && [ ! -f "$GAMADPL_ENV" ]; then
    echo ".env file $GAMADPL_ENV not found (option -E, use -E '' to skip it)" >&2; exit 1
fi
if [ -n "$GAMADPL_PRIV" ] && [ ! -f "$GAMADPL_PRIV" ]; then
    echo "install.priv file $GAMADPL_PRIV not found (option -p)" >&2; exit 1
fi
for v in "${EXTRAVARS[@]:-}"; do
    [ -z "$v" ] && continue
    echo "$v" | grep -qE '^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*$' || { echo "Invalid -e value '$v' (VAR=VALUE, no spaces)" >&2; exit 1; }
done

# --- helpers ------------------------------------------------------------------
# shellcheck disable=SC2206
SSH=(ssh $GAMADPL_SSHOPTS)
# shellcheck disable=SC2206
SCP=(scp -p $GAMADPL_SSHOPTS)
if [ "$GAMADPL_TTY" = 1 ]; then SSH+=(-t); fi

run() {
    if [ "$GAMADPL_DRYRUN" = 1 ]; then
        printf '[dry-run]'; printf ' %q' "$@"; printf '\n'
    else
        "$@"
    fi
}

# Build the install.priv to push (user file + branch overrides given on the command line)
PRIVTMP=""
if [ -n "$GAMADPL_PRIV" ] || [ -n "$GAMADPL_APPBRANCH" ] || [ -n "$GAMADPL_WEBBRANCH" ]; then
    PRIVTMP="$(mktemp)"
    trap 'rm -f "$PRIVTMP"' EXIT
    chmod 600 "$PRIVTMP"
    [ -n "$GAMADPL_PRIV" ] && cat "$GAMADPL_PRIV" > "$PRIVTMP"
    [ -n "$GAMADPL_APPBRANCH" ] && printf 'GAMAAPPBRANCH=%q\n' "$GAMADPL_APPBRANCH" >> "$PRIVTMP"
    [ -n "$GAMADPL_WEBBRANCH" ] && printf 'GAMAWEBBRANCH=%q\n' "$GAMADPL_WEBBRANCH" >> "$PRIVTMP"
    [ -n "$GAMADPL_BRANCH" ] && printf 'GAMAINSBRANCH=%q\n' "$GAMADPL_BRANCH" >> "$PRIVTMP"
fi

# install.sh arguments
INSARGS=(-g "$GAMADPL_GROUP" -w "$GAMADPL_WEB")
[ -n "$GAMADPL_USER" ] && INSARGS+=(-u "$GAMADPL_USER")
[ -n "$GAMADPL_DOMAIN" ] && INSARGS+=(-d "$GAMADPL_DOMAIN")
[ "$GAMADPL_KEYS" = 1 ] && INSARGS+=(-k)
[ "$GAMADPL_INSECURE" = 1 ] && INSARGS+=(-c)
for v in "${EXTRAVARS[@]:-}"; do
    [ -n "$v" ] && INSARGS+=(-e "$v")
done

CLONEOPT=""
[ -n "$GAMADPL_BRANCH" ] && CLONEOPT="-b $(printf '%q' "$GAMADPL_BRANCH") "

echo "Deploying $PRJ on $GAMADPL_SRV (group $GAMADPL_GROUP, web $GAMADPL_WEB)"

# --- deployment ---------------------------------------------------------------
# git should be installed on the server
run "${SSH[@]}" "$GAMADPL_SRV" "sudo apt install git -y"

# idempotence
run "${SSH[@]}" "$GAMADPL_SRV" "rm -rf $(printf '%q' "$PRJ")"

# get the install repo
run "${SSH[@]}" "$GAMADPL_SRV" "git clone ${CLONEOPT}$(printf '%q' "$GAMADPL_REPO")"

# Copy the deploy key
run "${SSH[@]}" "$GAMADPL_SRV" "mkdir -p ~/.ssh && chmod 700 ~/.ssh"
run "${SCP[@]}" "$GAMADPL_KEY" "${GAMADPL_SRV}:.ssh/gama_deploy"

# Copy the private .env file
if [ -n "$GAMADPL_ENV" ]; then
    run "${SCP[@]}" "$GAMADPL_ENV" "${GAMADPL_SRV}:.env"
fi

# Copy the install.priv overrides
if [ -n "$PRIVTMP" ]; then
    run "${SCP[@]}" "$PRIVTMP" "${GAMADPL_SRV}:$PRJ/install/install.priv"
fi

# install the server
run "${SSH[@]}" "$GAMADPL_SRV" "cd $(printf '%q' "$PRJ")/install ; sudo ./install.sh $(printf '%q ' "${INSARGS[@]}")"
