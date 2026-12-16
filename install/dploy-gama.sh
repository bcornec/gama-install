#!/bin/bash
#
# Deploy an gama system remotely
#
# Use default ssh config for connection 
# account should have sudo rights
#
GAMASRV=gama
PRJ=gama-install

# Some security
set -e
set -u
set -o pipefail

# git should be installed on the server
ssh $GAMASRV "sudo apt install git -y"

# idempotence
ssh $GAMASRV "rm -rf $PRJ"

# get the install repo
ssh $GAMASRV "git clone https://github.com/bcornec/$PRJ.git"

# Copy the deploy key
scp -p $HOME/.ssh/gama_deploy ${GAMASRV}:.ssh/
# Copy the private .env file
scp -p $HOME/prj/HelloAsso-GAMA/.env ${GAMASRV}:.env

# install the server
ssh $GAMASRV "cd $PRJ/install ; sudo ./install.sh -g production -w ftp.cluster121.hosting.ovh.net"
