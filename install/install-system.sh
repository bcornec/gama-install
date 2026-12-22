#!/bin/bash
#
# This is the second part of the installation process that is called 
# as user GAMAUSER
#
#set -x
set -e
set -u
set -o pipefail

date

clean_clone_log() {

        # Now get the directory in which we cloned
        BRANCH=$1
        shift
        REPODIR=`echo "$*" | tr ' ' '\n' | tail -1`
        res=`echo $REPODIR | { grep -E "://|git@" || true; }`
        if [ _"$res" != _"" ]; then
            # REPODIR points to URL not dir
            # dir is then computed automatically
            NREPODIR=`echo "$REPODIR" | tr '/' '\n' | tail -1 | sed 's/\.git$//'`
        else
            NREPODIR="$REPODIR"
        fi

        if [ _"$NREPODIR" = _"" ]; then
            echo "Directory into which to clone is empty"
            exit -1
        fi
        if [ _"$NREPODIR" = _"/" ]; then
            echo "Directory into which to clone is /"
            exit -1
        fi
        if [ _"$NREPODIR" = _"$HOME" ]; then
            echo "Directory into which to clone is $HOME"
            exit -1
        fi

	# Remove directory first (may be owned by root)
        sudo rm -rf $NREPODIR

        # This line will clone the repo
        git clone $*

        # This line checks the correct branch out
        (cd $NREPODIR ; git checkout $BRANCH)

        # Store commit Ids for these repos
        (cd $NREPODIR ; echo "$NREPODIR: `git show --oneline | head -1 | awk '{print $1}'`")
}

# This is run as GAMAUSER user
rm -rf .ssh 

# Get content for GAMA Web server
clean_clone_log $GAMAWEBBRANCH $GAMAWEBREPO

# We'll store in install dir the data we need whatever the type we're building
clean_clone_log $GAMAINSBRANCH $GAMAINSREPO
#
# Install GAMA server
export GAMAINSREPODIR=`echo "$GAMAINSREPO" | tr '/' '\n' | tail -1 | sed 's/\.git$//'`
# This is the installation directory where install scripts are located.
export GAMAINSDIR="$HOME/$GAMAINSREPODIR/install"

if [ $GAMAGENKEYS -eq 0 ] && [ -f "$GAMATMPDIR/id_rsa" ]; then
    # We do not have to regenerate keys and reuse existing one preserved
    echo "Keep existing ssh keys for $GAMAUSER"
    ls -al $GAMATMPDIR
    mkdir -p .ssh
    chmod 700 .ssh
    cp $GAMATMPDIR/[a-z]* .ssh
    chmod 644 .ssh/*
    chmod 600 .ssh/id_rsa
    if [ -f .ssh/gama_deploy ]; then
        chmod 600 .ssh/gama_deploy
    fi
    if [ -f .ssh/authorized_keys ]; then
        chmod 600 .ssh/authorized_keys
    fi
else
    # Setup ssh for GAMAUSER
    echo "Generating ssh keys for $GAMAUSER"
    ssh-keygen -t rsa -b 4096 -N '' -f $HOME/.ssh/id_rsa
    install -m 0600 $HOME/$GAMAINSREPODIR/skel/.ssh/authorized_keys .ssh/
    cat $HOME/.ssh/id_rsa.pub >> $HOME/.ssh/authorized_keys
fi

if [ ! -f .ssh/gama_deploy ]; then
    echo "To initialize ssh keys correctly, you have to run the installer twice"
    exit -1
fi

# Prepare the deploy key for private repo
cat > .ssh/config << EOF
Host github-gama
    HostName github.com
    HostKeyAlias github.com
    User git
    IdentityFile ~/.ssh/gama_deploy
    IdentitiesOnly yes
EOF

# Authorize now we have the dploy key
# The GitHub host key is added only once (known_hosts is preserved with the ssh keys)
touch .ssh/known_hosts
chmod 644 .ssh/known_hosts
if ! ssh-keygen -F github.com -f .ssh/known_hosts > /dev/null 2>&1; then
    ssh-keyscan -t ed25519 github.com >> .ssh/known_hosts
fi
ssh-keygen -lf .ssh/known_hosts -F github.com
ssh -T git@github-gama || [ $? -eq 1 ]


if [ ! -f $HOME/.gitconfig ]; then
    cat > $HOME/.gitconfig << EOF
# This is Git's per-user configuration file.
[user]
# Please adapt and uncomment the following lines:
name = $GAMAUSER
email = $GAMAUSER@assoc-gama.fr
EOF
fi
#
# GAMAINSDIR points to a subdir of gama-install
PGAMAINSDIR=`dirname $GAMAINSDIR`
GAMAROOTDIR=`dirname $PGAMAINSDIR`
GAMASCRIPTDIR="$PGAMAINSDIR/scripts"
GAMASYSDIR="$PGAMAINSDIR/sys"
GAMAANSIBLEDIR=$PGAMAINSDIR/ansible

# This is where gama.sh and the app will be stored
GAMALOCAL=`ansible-inventory -i $GAMAANSIBLEDIR/inventory --host $GAMAGROUP --playbook-dir $GAMAANSIBLEDIR | jq ".GAMALOCAL" | sed 's/"//g'`
GAMAAPP=`ansible-inventory -i $GAMAANSIBLEDIR/inventory --host $GAMAGROUP --playbook-dir $GAMAANSIBLEDIR | jq ".GAMAAPP" | sed 's/"//g'`
# We need to be able to create files there
sudo mkdir -p $GAMALOCAL/{etc,bin,lib,opt,sbin,share}
sudo chown $GAMAUSER $GAMALOCAL/{etc,bin,lib,opt,sbin,share}

# Clean previous install if any
rm -rf $GAMALOCAL/opt/$GAMAAPP
# Get content for GAMA App server
clean_clone_log $GAMAAPPBRANCH $GAMAAPPREPO $GAMALOCAL/opt/$GAMAAPP
# Compile app
(cd $GAMALOCAL/opt/$GAMAAPP; python3 -m compileall -q app run.py)
# Provide env file
mv $GAMAHDIR/.env $GAMALOCAL/opt/$GAMAAPP
# Lock down GAMA App
find $GAMALOCAL/opt/$GAMAAPP -type d -print0 | xargs -0 chmod 755
find $GAMALOCAL/opt/$GAMAAPP -type f -print0 | xargs -0 chmod 644
# Only space writable by GAMAUSER 
# not removed to preserve potential data files
mkdir -p $GAMALOCAL/lib/$GAMAAPP
chmod 700 $GAMALOCAL/lib/$GAMAAPP

cat > $GAMALOCAL/bin/gama.sh << EOF
#
# This is the gama.sh script, generated at install
# Please do not modify directly
#
# Name of the admin user
export GAMAUSER=$GAMAUSER

# Places where repos have been exported for GAMAUSER
export GAMAROOTDIR=$GAMAROOTDIR
#
# INSTALL PART
# The install dir has some fixed subdirs  for shared content
# gama-install (GAMAINSDIR)
#    |---------- ansible (GAMAANSIBLEDIR)
#    |---------- scripts (GAMASCRIPTDIR)
#    |---------- skel
#    |---------- sys (GAMASYSDIR)
#
export GAMAINSDIR=$GAMAINSDIR
export GAMASYSDIR=$GAMASYSDIR
export GAMASCRIPTDIR=$GAMASCRIPTDIR
export GAMAANSIBLEDIR=$GAMAANSIBLEDIR
#
export GAMAGROUP=$GAMAGROUP
export GAMABACKUPDIR=$GAMABACKUPDIR

export GAMAWEBDIR=$GAMAROOTDIR/gama-web
#
export GAMALOCAL=$GAMALOCAL
export GAMAAPP=$GAMAAPP
EOF

if [ "${GAMAINSECURE:-0}" != 0 ]; then
    cat >> $GAMALOCAL/bin/gama.sh << "EOF"

# curl should not check certificates' validity
export GAMACURLOPT="-k"
#
EOF
fi

chmod 755 $GAMALOCAL/bin/gama.sh
source $GAMALOCAL/bin/gama.sh

cd $GAMAANSIBLEDIR

# Declares shell variables as ansible variables as well
# then they can be used in playbooks
export GAMAANSPLAYOPT="-e GAMAGROUP=$GAMAGROUP -e GAMAUSER=$GAMAUSER -e GAMAWEBDIR=$GAMAWEBDIR -e GAMAANSIBLEDIR=$GAMAANSIBLEDIR -e GAMASCRIPTDIR=$GAMASCRIPTDIR -e GAMASYSDIR=$GAMASYSDIR -e GAMAINSDIR=$GAMAINSDIR -e GAMALOCAL=$GAMALOCAL -e @$GAMAANSIBLEDIR/group_vars/all.yml"

# Values given on the install.sh command line (-d, -e) come last, so they override group_vars/all.yml
if [ -n "${GAMADOMAIN:-}" ]; then
    GAMAANSPLAYOPT="$GAMAANSPLAYOPT -e GAMADOMAIN=$GAMADOMAIN"
fi
if [ -n "${GAMAEXTRAVARS:-}" ]; then
    GAMAANSPLAYOPT="$GAMAANSPLAYOPT $GAMAEXTRAVARS"
fi

cat >> $GAMALOCAL/bin/gama.sh << EOF
export GAMAANSPLAYOPT="$GAMAANSPLAYOPT"
EOF

cd $GAMAANSIBLEDIR
# Prepare variables for ansible
cat > $GAMALOCAL/etc/gama.yml << EOF
# Generated at install
# Please do not modify directly without knowing what you do
GAMAUSER: $GAMAUSER
GAMAANSIBLEDIR: $GAMAANSIBLEDIR
GAMASYSDIR: $GAMASYSDIR
GAMAINSDIR: $GAMAINSDIR
GAMAREPODIR: $HOME/$GAMAINSREPODIR
GAMASCRIPTDIR: $GAMASCRIPTDIR
GAMAINSBRANCH: $GAMAINSBRANCH
GAMAINSREPO: $GAMAINSREPO
GAMAWEBBRANCH: $GAMAWEBBRANCH
GAMAWEBREPO: $GAMAWEBREPO
GAMAGROUP: $GAMAGROUP
# 
# Installation specific values
# Modify afterwards or re-run the installer to update
#
GAMAWEBFQDN: $GAMAWEBFQDN
GAMADISTRIB: $GAMADISTRIB
GAMADISTRIBNAME: $GAMADISTRIBNAME
GAMAWEBPORT: $GAMAWEBPORT
GAMAWEBPROTO: $GAMAWEBPROTO
GAMACURLOPT: ${GAMACURLOPT:-}
EOF

if ! command -v ansible-galaxy &> /dev/null
then
    echo "ansible-galaxy could not be found, please install ansible"
    exit -1
fi

# Install ansible collections needed
ansible-galaxy collection install community.general
ansible-galaxy collection install ansible.posix

if [ -f $GAMAANSIBLEDIR/group_vars/all.yml ]; then
    # Given as an example in the generated file so admin can adapt
    perl -p -e 's|^|#|' $GAMAANSIBLEDIR/group_vars/all.yml >> $GAMALOCAL/etc/gama.yml
fi

# Automatic Installation script for the system 
CMD="ansible-playbook -i inventory --limit $GAMAGROUP $GAMAANSPLAYOPT install_gama.yml"
echo "Executing $CMD"
if ! $CMD; then
    echo "Install had errors exiting before launching startup"
    exit -1
fi

# Runs the conformity check script in install mode
sudo su - $GAMAUSER -c "$GAMALOCAL/bin/gama-check-srv"

date
