#!/bin/bash

set -e
set -u
set -o pipefail

#
GAMAWEBPORT=443
GAMAWEBPROTO="https"

usage() {
    echo "install.sh [-h][-g groupname][-w gamaweb[:gamawebport[:gamawebproto]]][-u user][-d domain][-e VAR=VALUE]...[-k][-c]"
    echo " "
    echo "where:"
    echo "-w gamaweb   is the FQDN of the GAMA Web server"
    echo "             potentially with a port (default $GAMAWEBPORT)."
    echo "             potentially with a proto (default $GAMAWEBPROTO)"
    echo "             example: gamaweb.example.org  "
    echo " "
    echo "-g groupname is the ansible group_vars name to be used"
    echo "             example: production, staging, test, ...  "
    echo "             if empty using 'production'                "
    echo " "
    echo "-k           if used, force the re-creation of ssh keys for"
    echo "             the previously created admin user"
    echo "             if not used keep the existing keys in place if any"
    echo "             (backed up and restored)"
    echo "             if the name of the admin user is changed, new keys "
    echo "             systematically re-created"
    echo " "
    echo "-c           if used, force insecured curl communications"
    echo "             this is particularly useful for self-signed certificate"
    echo "             on https services"
    echo "             if not used keep curl verification, preventing self-signed"
    echo "             certificates to work"
    echo " "
    echo "-u user      is the name of the admin user for the GAMA server"
    echo "             example: mygamadmin "
    echo "             if empty using gamadmin               "
    echo " "
    echo "-d domain    is the public DNS name served by Caddy (HTTPS)"
    echo "             example: gama.example.org "
    echo "             if empty using GAMADOMAIN of ansible/group_vars/all.yml"
    echo " "
    echo "-e VAR=VALUE sets any ansible variable of ansible/group_vars/all.yml"
    echo "             (can be repeated, value without spaces)"
    echo "             example: -e GAMAMAIL=admin@example.org -e GAMAREBOOT=false"
    echo " "
    echo " "
    echo "Example:"
    echo "  ./install.sh -g test -u gamamgr"
}

echo "install.sh called with $*"
installlog="install.sh $*"
# Run as root
g=""
u=""
w=""
k=""
GAMAGENKEYS=0
GAMAINSECURE=0
GAMADOMAIN=""
GAMAEXTRAVARS=""

while getopts "w:g:u:d:e:hkc" option; do
    case "${option}" in
        g)
            g=${OPTARG}
            ;;
        w)
            w=${OPTARG}
            ;;
        u)
            u=${OPTARG}
            ;;
        d)
            GAMADOMAIN=${OPTARG}
            ;;
        e)
            if ! echo "${OPTARG}" | grep -qE '^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*$'; then
                echo "Invalid -e argument '${OPTARG}' (expected VAR=VALUE without spaces)"
                exit 1
            fi
            GAMAEXTRAVARS="$GAMAEXTRAVARS -e ${OPTARG}"
            ;;
        k)
            GAMAGENKEYS=1
            ;;
        c)
            GAMAINSECURE=1
            ;;
        h)
            usage
            exit 0
            ;;
        *)
            usage
            exit -1
            ;;
    esac
done
shift $((OPTIND-1))

if [ ! -z "${w}" ]; then
    GAMAWEBFQDN="`echo ${w} | cut -d: -f1`"
    res=`echo "${w}" | { grep ':' || true; }`
    if [ _"$res" != _"" ]; then
        GAMAWEBPORT="`echo ${w} | cut -d: -f2`"
        PROTO="`echo ${w} | cut -d: -f3`"
        if [ _"$PROTO" = _"http" ] || [ _"$PROTO" = _"https" ]; then
            GAMAWEBPROTO=$PROTO
        fi
    fi
fi

if [ ! -z "${u}" ]; then
    export GAMAUSER="${u}"
else
    export GAMAUSER="gamadmin"
fi

if [ ! -z "${g}" ]; then
    GAMAGROUP="${g}"
else
    GAMAGROUP="production"
fi
export GAMAGROUP GAMAWEBFQDN GAMAWEBPORT GAMAWEBPROTO GAMADOMAIN GAMAEXTRAVARS

export GAMADISTRIB=`grep -E '^ID=' /etc/os-release | cut -d= -f2 | sed 's/"//g'`-`grep -E '^VERSION_ID=' /etc/os-release | cut -d= -f2 | sed 's/"//g'`
# Only meaningful for Ubuntu
export GAMADISTRIBNAME=`grep -E '^UBUNTU_CODENAME=' /etc/os-release | cut -d= -f2`
echo "Installing a GAMA server environment"
echo "Using groupname $GAMAGROUP"
echo "Using GAMA user $GAMAUSER"
echo "Using Web $GAMAWEBFQDN on port $GAMAWEBPORT proto $GAMAWEBPROTO"
echo "Using domain ${GAMADOMAIN:-<default from group_vars>}"
echo "Extra ansible vars:${GAMAEXTRAVARS:- none}"

SUDOUSR=${SUDO_USER:-}
# Needs to be root
if [ _"$SUDOUSR" = _"" ]; then
    echo "You need to use sudo to launch this script"
    exit -1
fi
HDIR=`grep -E "^$SUDO_USER" /etc/passwd | cut -d: -f6`
if [ _"$HDIR" = _"" ]; then
    echo "$SUDO_USER has no home directory"
    exit -1
fi

# redirect stdout/stderr to a file in the launching user directory
mkdir -p $HDIR/.gamainstall
chmod 700 $HDIR/.gamainstall
exec &> >(tee $HDIR/.gamainstall/install.log)

echo "Install starting at `date`"
echo "Using command: $installlog"
# Get path of execution
EXEPATH=`dirname "$0"`
export EXEPATH=`( cd "$EXEPATH" && pwd )`
(cd $EXEPATH && git rev-parse HEAD ; date) >> $HDIR/.gamainstall/all-install.log

source $EXEPATH/install.repo
# Overload vars if using a private one
if [ -f $EXEPATH/install.priv ]; then
    source $EXEPATH/install.priv
fi
export GAMAWEBREPO GAMAINSREPO GAMAAPPREPO
export GAMAWEBBRANCH GAMAINSBRANCH GAMAAPPBRANCH
export GAMATMPDIR=/tmp/gama.$$
# Exists on Ubuntu by default - create if not
export GAMABACKUPDIR=/var/backups/gama

# Create the GAMAUSER user
if grep -qE "^$GAMAUSER:" /etc/passwd; then
    GAMAHDIR=`grep -E "^$GAMAUSER" /etc/passwd | cut -d: -f6`

   # For idempotency, kill potentially existing jobs
   systemctl stop gama-app
   systemctl stop caddy
   # Clean potential remaining docker containers and images
   #docker --version 2>&1 /dev/null
   #if [ $? -eq 0 ]; then
       #systemctl restart docker
       #docker stop postgres
       #docker container prune -f
       #docker rmi postgres adminer
       #systemctl stop docker
   #fi

    if ps auxww | grep -qE "^$GAMAUSER"; then
       pkill -u $GAMAUSER
       sleep 1
       set +e
       pkill -9 -u $GAMAUSER
       set -e
    fi
    echo "$GAMAUSER home directory: $GAMAHDIR"
    if [ -d "$GAMAHDIR/.ssh" ]; then
        echo "Original SSH keys"
        ls -al $GAMAHDIR/.ssh/
        mkdir -p $GAMATMPDIR
        chmod 700 $GAMATMPDIR
        if [ $GAMAGENKEYS -eq 0 ] && [ -f $GAMAHDIR/.ssh/id_rsa ]; then
            echo "Copying existing SSH keys for $GAMAUSER in $GAMATMPDIR"
            cp -a $GAMAHDIR/.ssh/[a-z]* $GAMATMPDIR
        fi
	# Prepare dploy key
	if [ -f $HDIR/.ssh/gama_deploy ]; then
	    cp $HDIR/.ssh/gama_deploy $GAMATMPDIR
	fi
        chown -R $GAMAUSER $GAMATMPDIR
    fi
    userdel -f -r $GAMAUSER
    if [ -d $GAMAHDIR ] && [ _"$GAMAHDIR" != _"/" ]; then
        echo $GAMAHDIR | grep -qE '^/home'
        if [ $? -eq 0 ]; then
            rm -rf $GAMAHDIR
        fi
    fi

    # If we do not have to regenerate keys
    if [ $GAMAGENKEYS -eq 0 ] && [ -d $GAMATMPDIR ]; then
        echo "Preserved SSH keys"
        ls -al $GAMATMPDIR
    else
        echo "Generating ssh keys for pre-existing $GAMAUSER"
    fi
else
    echo "Generating ssh keys for non-pre-existing $GAMAUSER"
fi
useradd -U -m -s /bin/bash $GAMAUSER

# This time it exists for sure
export GAMAHDIR=`grep -E "^$GAMAUSER" /etc/passwd | cut -d: -f6`
if [ -f $HDIR/.env ]; then
    cp $HDIR/.env $GAMAHDIR
    chown -R $GAMAUSER $GAMAHDIR/.env
fi

# Manage passwd
export GAMAPWD=`cat /dev/urandom | tr -dc 'a-zA-Z0-9' | fold -w 8 | head -n 1`
echo "$GAMAUSER:$GAMAPWD" | chpasswd
echo "$GAMAUSER is $GAMAPWD" > $HDIR/.gamainstall/$GAMAUSER

# setup sudo for $GAMAUSER
cat > /etc/sudoers.d/$GAMAUSER << EOF
Defaults:$GAMAUSER !fqdn
Defaults:$GAMAUSER !requiretty
$GAMAUSER ALL=(ALL) NOPASSWD: ALL
EOF
chmod 440 /etc/sudoers.d/$GAMAUSER

export GAMAGENKEYS GAMAINSECURE

echo "Installation environment :"
echo "---------------------------"
env | grep GAMA | sort
echo "---------------------------"

# setup backup env
mkdir -p $GAMABACKUPDIR
chown -R $GAMAUSER $GAMABACKUPDIR

# Call the distribution specific install script
echo "Installing $GAMADISTRIB specificities for GAMA server"
$EXEPATH/install-system-$GAMADISTRIB.sh

# In order to be able to access install script we need correct rights on the home dir of the uid launching the script
BKPSTAT=`stat --printf '%a' $GAMAHDIR`
echo "Found $GAMAUSER home directory $GAMAHDIR with rights $BKPSTAT"
echo "Forcing temporarily open rights to access install scripts"
chmod o+x $GAMAHDIR

HDIRSTAT=`stat --printf '%a' $HDIR`
echo "Found $SUDO_USER home directory $HDIR with rights $HDIRSTAT"
echo "Forcing temporarily open rights to access install scripts"
chmod o+x $HDIR

# Now drop priviledges
# Call the common install script to finish install
echo "Installing common remaining stuff as $GAMAUSER"
su - $GAMAUSER -w GAMAGROUP,GAMAWEBFQDN,GAMADISTRIB,GAMADISTRIBNAME,GAMAUSER,GAMAWEBREPO,GAMAINSREPO,GAMAAPPREPO,GAMAWEBBRANCH,GAMAINSBRANCH,GAMAAPPBRANCH,GAMAGENKEYS,GAMAINSECURE,GAMATMPDIR,GAMAWEBPORT,GAMAWEBPROTO,GAMABACKUPDIR,GAMAHDIR,GAMADOMAIN,GAMAEXTRAVARS -c "$EXEPATH/install-system.sh"

echo "Setting up original rights for $GAMAHDIR with $BKPSTAT"
chmod $BKPSTAT $GAMAHDIR
chmod o+x $GAMAHDIR

echo "Setting up original rights for $HDIR with $HDIRSTAT"
chmod $HDIRSTAT $HDIR

# In any case remove the temp dir
rm -rf $GAMATMPDIR

echo "Install ending at `date`"
