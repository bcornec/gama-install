#!/bin/bash

#set -x
set -e
set -u
set -o pipefail

date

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
GAMAINSANSDIR="$PGAMAINSDIR/ansible"
GAMAINSSCRIPTDIR="$PGAMAINSDIR/scripts"
GAMAINSSYSDIR="$PGAMAINSDIR/sys"
# valid on the node being installed
GAMAANSIBLEDIR=$GAMAROOTDIR/ansible

# This is where mageia.sh will be stored
GAMALOCAL=`ansible-inventory -i $GAMAANSIBLEDIR/inventory --host $GAMAGROUP --playbook-dir $GAMAANSIBLEDIR | jq ".GAMALOCAL" | sed 's/"//g'`
# We need to be able to create files there
sudo chown $GAMAUSER $GAMALOCAL/{etc,bin,sbin,share}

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
#    |---------- ansible (GAMAINSANSDIR)
#    |---------- scripts (GAMAINSSCRIPTDIR)
#    |---------- skel
#    |---------- sys (GAMAINSSYSDIR)
#
export GAMAINSDIR=$GAMAINSDIR
export GAMAINSANSDIR=$GAMAINSANSDIR
export GAMAINSSYSDIR=$GAMAINSSYSDIR
export GAMAINSSCRIPTDIR=$GAMAINSSCRIPTDIR
export GAMAANSIBLEDIR=$GAMAANSIBLEDIR
#
export GAMAGROUP=$GAMAGROUP
export GAMABACKUPDIR=$GAMABACKUPDIR

# FRONTEND PART
#    |---------- ansible (GAMAANSIBLEDIR)
#    |---------- conf
#    |---------- scripts (GAMASCRIPTDIR)
#    |---------- sys (GAMASYSDIR)
#
export GAMAWEBDIR=$GAMAROOTDIR/gama-web
#
# DERIVED DIRS valid on the node being installed
export GAMASYSDIR=$GAMAROOTDIR/gama-web/sys
export GAMASCRIPTDIR=$GAMAROOTDIR/gama-web/scripts

export GAMALOCAL=$GAMALOCAL
EOF

if [ $GAMAINSECURE != 0 ]; then
    cat >> $GAMALOCAL/bin/gama.sh << "EOF"

# curl should not check certificates' validity
export GAMACURLOPT="-k"
#
EOF

chmod 755 $GAMALOCAL/bin/gama.sh
source $GAMALOCAL/bin/gama.sh

cd $GAMAANSIBLEDIR

# Declares shell variables as ansible variables as well
# then they can be used in playbooks
export GAMAANSPLAYOPT="-e GAMAGROUP=$GAMAGROUP -e GAMAUSER=$GAMAUSER -e GAMAWEBDIR=$GAMAWEBDIR -e GAMAANSIBLEDIR=$GAMAANSIBLEDIR -e GAMASCRIPTDIR=$GAMASCRIPTDIR -e GAMASYSDIR=$GAMASYSDIR -e GAMAINSDIR=$GAMAINSDIR -e GAMAINSSCRIPTDIR=$GAMAINSSCRIPTDIR -e GAMAINSANSDIR=$GAMAINSANSDIR -e GAMAINSSYSDIR=$GAMAINSSYSDIR -e @$GAMAINSANSDIR/group_vars/all.yml"
cat >> $GAMALOCAL/bin/mageia.sh << EOF
export GAMAANSPLAYOPT="$GAMAANSPLAYOPT"
EOF

cd $GAMAANSIBLEDIR
# Prepare variables for ansible
cat > $GAMALOCAL/etc/mageia.yml << EOF
# Generated at install
# Please do not modify directly without knowing what you do
GAMAUSER: $GAMAUSER
GAMAANSIBLEDIR: $GAMAANSIBLEDIR
GAMAREPODIR: $GAMAREPODIR
GAMASYSDIR: $GAMASYSDIR
GAMAINSDIR: $GAMAINSDIR
GAMASCRIPTDIR: $GAMASCRIPTDIR
GAMAINSBRANCH: $GAMAINSBRANCH
GAMAINSREPO: $GAMAINSREPO
GAMAHDIR: $GAMAHDIR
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
GAMACURLOPT: $GAMACURLOPT
EOF

if ! command -v ansible-galaxy &> /dev/null
then
    echo "ansible-galaxy could not be found, please install ansible"
    exit -1
fi

# Install ansible collections needed
ansible-galaxy collection install community.general
ansible-galaxy collection install ansible.posix

# Inventory based on the installed system
cat > $GAMAANSIBLEDIR/inventory << EOF
[$GAMAGROUP]
$GAMAWEBFQDN ansible_connection=local
EOF

if [ -f $GAMAANSIBLEDIR/group_vars/all.yml ]; then
    # Given as an example in the generated file so admin can adapt
    perl -p -e 's|^|#|' $GAMAANSIBLEDIR/group_vars/all.yml >> $GAMALOCAL/etc/mageia.yml
fi

# Automatic Installation script for the system 
CMD="ansible-playbook -i inventory --limit $GAMAGROUP $GAMAANSPLAYOPT install_gama.yml"
echo "Executing $CMD"
$CMD
if [ $? -ne 0 ]; then
    echo "Install had errors exiting before launching startup"
    exit -1
fi

# Runs the conformity check script in install mode
sudo su - $GAMAUSER -c "$GAMALOCAL/bin/gama-check-srv"

date
