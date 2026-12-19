#!/bin/bash

# This is the second part of the installation process that is called by a specific installation script for a distribution
# Run as root

set -e
set -u
set -o pipefail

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

		# Remove directory first
		rm -rf $NREPODIR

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
# Install GAMA server - install scripts managed by the installer whatever system we install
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
ssh-keyscan -t ed25519 github.com >> .ssh/known_hosts
ssh-keygen -lf ~/.ssh/known_hosts
ssh -T git@github-gama || [ $? -eq 1 ]

# Get content for GAMA App server
clean_clone_log $GAMAAPPBRANCH $GAMAAPPREPO

# temp dir removed in caller by root to avoid issues

$GAMAINSDIR/install-system.sh
